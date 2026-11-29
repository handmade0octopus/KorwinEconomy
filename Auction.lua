-- KorwinEconomy: the auction house, from Auctionator's database.
-- Finds what Auctionator last saw listed under what a vendor pays for it. Nothing is asked of
-- the auction house: Auctionator's own scans fill its database, and this reads it.
--
-- Which items Auctionator has prices for is the one thing its published API cannot say, so the
-- keys of its price table for this realm are read (AUCTIONATOR_PRICE_DATABASE, the realm being
-- Auctionator.State.CurrentRealm; the one realm Auctionator keeps unpacked while it runs). A key
-- that is plain digits is an item's id. Each item's price and age are then asked through the
-- published API (Auctionator.API.v1), and the most seen on sale that day is read from the
-- entry's "a" table when it has one. Everything here is read inside pcall and checked for its
-- type: if Auctionator changes how it keeps its data, the tab says it cannot read it, and
-- nothing else is touched. Nothing is ever written to Auctionator's tables.
--
-- Auctionator's database keeps one price an item, its lowest. How many are listed under what a
-- vendor pays, and what buying all of them would make, needs the listings themselves. Those the
-- client holds for any item someone has searched for: Auctionator, when a row here is clicked, or
-- the auction house's own search. They are read when they arrive (COMMODITY_SEARCH_RESULTS_* and
-- ITEM_SEARCH_RESULTS_*, with the client's getters, which send nothing to the server). This file
-- never sends a query of its own.

local KE = KorwinEconomy

local Auction = {}
KE.Auction = Auction

Auction.state = "idle" -- idle, reading, done, unavailable
Auction.deals = {} -- seen under what a vendor pays, the best first
Auction.closest = {} -- the five nearest to that, shown when nothing is
Auction.deDeals = {} -- seen under what their materials fetch disenchanted, the best first
Auction.deClosest = {} -- the five nearest to that, shown when nothing is
Auction.pending = 0 -- items whose details the client has not given yet
Auction.total = 0 -- items Auctionator has a price for
Auction.message = nil -- what became of the last reading
Auction.readAt = nil -- when it finished
Auction.stale = true -- Auctionator's prices changed since
Auction.checked = {} -- [itemID] = what its listings came to: { units, profit, lowest, partial, listings, time }
Auction.asked = {} -- [itemID] = true: a row's click asked Auctionator to list it, so the count is said in chat

local CLOSEST = 5
local CHUNK = 400 -- items looked at in one frame, so a big database does not hitch the game
local TICK = 0.5
local PATIENCE = 20 -- looks at the item details still missing: ten seconds

Auction.token = 0 -- a new reading makes the steps of an older one stale
Auction.ticks = 0

---------------------------------------------------------------------------
-- Auctionator's price table
---------------------------------------------------------------------------

-- This realm's price table, read-only; or nil and the reason.
function Auction.PriceTable()
  if not KE.Prices.HasAuctionator() then
    return nil, "Auctionator is not loaded, so there are no auction prices to look through."
  end
  local db = rawget(_G, "AUCTIONATOR_PRICE_DATABASE")
  if type(db) ~= "table" then
    return nil, "Auctionator's price database is not there yet."
  end
  local state = rawget(Auctionator, "State")
  local realm = type(state) == "table" and state.CurrentRealm or nil
  if realm ~= nil and type(db[realm]) == "table" then
    return db[realm]
  end
  -- Auctionator keeps only the realm it is on unpacked, as a table; the others are packed.
  local found
  for key, value in pairs(db) do
    if key ~= "__dbversion" and type(value) == "table" then
      if found then
        return nil, "Auctionator's database holds more than one realm unpacked, and does not say which is this one."
      end
      found = value
    end
  end
  if found then
    return found
  end
  return nil, "Auctionator has no prices for this realm yet. Scan in Auctionator first."
end

-- The ids of the items in a price table, smallest first.
function Auction.ItemIDs(prices)
  local ids = {}
  for key in pairs(prices) do
    local id
    if type(key) == "string" and key:match("^%d+$") then
      id = tonumber(key)
    elseif type(key) == "number" and key > 0 and key == math.floor(key) then
      id = key
    end
    if id then
      ids[#ids + 1] = id
    end
  end
  table.sort(ids)
  return ids
end

-- The most Auctionator saw on sale on the last day it saw the item, or nil.
local function Available(entry)
  if type(entry) ~= "table" or type(entry.a) ~= "table" then
    return nil
  end
  local lastDay, count
  for day, seen in pairs(entry.a) do
    local number = tonumber(day)
    if number and type(seen) == "number" and (not lastDay or number > lastDay) then
      lastDay, count = number, seen
    end
  end
  return count
end

---------------------------------------------------------------------------
-- reading
---------------------------------------------------------------------------

function Auction.Busy()
  return Auction.state == "reading"
end

-- What the panel lists: what is under a vendor's price, or with none the closest few.
function Auction.Rows()
  if #Auction.deals > 0 then
    return Auction.deals
  end
  return Auction.closest
end

-- Forgets every reading: the tests start each case cold.
function Auction.Forget()
  Auction.token = Auction.token + 1
  Auction.state, Auction.deals, Auction.closest = "idle", {}, {}
  Auction.deDeals, Auction.deClosest = {}, {}
  Auction.pending, Auction.total, Auction.message, Auction.readAt = 0, 0, nil, nil
  Auction.stale, Auction.ticks, Auction.entries, Auction.ids = true, 0, nil, nil
  Auction.checked, Auction.asked = {}, {}
end

-- An entry's figures: from its counted listings when they have been seen, else from
-- Auctionator's lowest price, as one bought at that price.
local function Apply(entry)
  local check = Auction.checked[entry.itemID]
  entry.check = check
  entry.price = check and check.lowest or entry.seenPrice
  entry.gain = entry.vendor - entry.price
  if check then
    entry.profit = check.profit
  else
    entry.profit = math.max(0, entry.gain)
  end
end

-- Sorts what has been read into deals and the closest.
local function Rank(entries)
  local deals, near = {}, {}
  for _, entry in ipairs(entries) do
    Apply(entry)
    local check = entry.check
    if check and check.units > 0 or not check and entry.gain > 0 then
      deals[#deals + 1] = entry
    elseif not (check and not check.lowest) then -- an item with nothing listed now is no deal, nor near one
      near[#near + 1] = entry
    end
  end
  -- the most to make first (all those counted under a vendor's price, or one at Auctionator's
  -- lowest), then the better gain on one, then the fresher price; the closest first by the
  -- smallest price as a share of a vendor's, then the smaller shortfall
  table.sort(deals, function(first, second)
    if first.profit ~= second.profit then
      return first.profit > second.profit
    end
    if first.gain ~= second.gain then
      return first.gain > second.gain
    end
    return (first.age or 99) < (second.age or 99)
  end)
  table.sort(near, function(first, second)
    local a, b = first.price / first.vendor, second.price / second.vendor
    if a ~= b then
      return a < b
    end
    return (first.vendor - first.price) > (second.vendor - second.price)
  end)
  local closest = {}
  for index = 1, math.min(CLOSEST, #near) do
    closest[index] = near[index]
  end
  local deDeals, deClosest = Auction.RankDisenchant(entries)
  return deals, closest, deDeals, deClosest
end

-- The same, against what an item's materials fetch at auction disenchanted (its deValue): the
-- items listed under it, the most to make first, or the five nearest to it.
function Auction.RankDisenchant(entries)
  local deals, near = {}, {}
  for _, entry in ipairs(entries) do
    local value = entry.disenchant and entry.disenchant.auction
    if value and value > 0 then
      local check = Auction.checked[entry.itemID]
      entry.deValue = value
      entry.deGain = value - entry.price
      entry.deProfit = check and check.deProfit or math.max(0, entry.deGain)
      if check and check.deUnits then
        if check.deUnits > 0 then
          deals[#deals + 1] = entry
        elseif check.lowest then
          near[#near + 1] = entry
        end
      elseif entry.deGain > 0 then
        deals[#deals + 1] = entry
      else
        near[#near + 1] = entry
      end
    end
  end
  table.sort(deals, function(first, second)
    if first.deProfit ~= second.deProfit then
      return first.deProfit > second.deProfit
    end
    return first.deGain > second.deGain
  end)
  table.sort(near, function(first, second)
    local a, b = first.price / first.deValue, second.price / second.deValue
    if a ~= b then
      return a < b
    end
    return first.deGain > second.deGain
  end)
  local closest = {}
  for index = 1, math.min(CLOSEST, #near) do
    closest[index] = near[index]
  end
  return deals, closest
end

-- What the Disenchant tab lists: what is under its disenchant value, or with none the closest.
function Auction.DeRows()
  if #Auction.deDeals > 0 then
    return Auction.deDeals
  end
  return Auction.deClosest
end

-- One line on it, for the Disenchant tab.
function Auction.DeStatus()
  if Auction.state ~= "done" then
    return Auction.Status()
  end
  local text
  if #Auction.deDeals > 0 then
    text = string.format("%d item%s listed under what their materials fetch disenchanted.", #Auction.deDeals, #Auction.deDeals == 1 and "" or "s")
  elseif #Auction.deClosest > 0 then
    text = "Nothing listed under what its materials fetch disenchanted, so the closest few are shown."
  else
    text = "Auctionator has prices for nothing that can be disenchanted."
  end
  return text .. "  (" .. tostring(date("%H:%M", Auction.readAt or time())) .. ")"
end

-- One item: an entry if it has an auction price and a vendor buys it; false if it has not;
-- nil while the client has not given its details.
local function Look(prices, itemID)
  local price = KE.Prices.Auction(itemID)
  if not price then
    return false
  end
  local item = KE.Recipe.ItemInfo(itemID)
  if not item then
    return nil
  end
  if (item.sellPrice or 0) <= 0 then
    return false
  end
  local ok, available = pcall(function()
    return Available(prices[tostring(itemID)] or prices[itemID])
  end)
  return {
    itemID = itemID, name = item.name, link = item.link,
    seenPrice = price, price = price, vendor = item.sellPrice, gain = item.sellPrice - price,
    age = KE.Prices.AuctionAge(itemID), quantity = ok and available or nil,
    -- what its materials fetch at auction, disenchanted; nil for what cannot be disenchanted
    disenchant = KE.Disenchant and KE.Disenchant.Value(itemID) or nil,
  }
end

local function Finish()
  Auction.state, Auction.readAt, Auction.stale = "done", time(), false
  local deals, closest, deDeals, deClosest = Rank(Auction.entries)
  Auction.deals, Auction.closest, Auction.deDeals, Auction.deClosest = deals, closest, deDeals, deClosest
  local text
  if #deals > 0 then
    text = string.format("%d item%s under what a vendor pays.", #deals, #deals == 1 and "" or "s")
  elseif #closest > 0 then
    text = "Nothing under what a vendor pays at Auctionator's last prices, so the closest few are shown."
  else
    text = "None of the items Auctionator has prices for is bought by a vendor."
  end
  text = text .. string.format(" Looked through %d item%s.", Auction.total, Auction.total == 1 and "" or "s")
  if Auction.pending > 0 then
    text = text .. string.format(" The details of %d never came.", Auction.pending)
  end
  Auction.message = text
  KE.Log("auction house: %s", text)
  KE.Panel.Refresh()
end

-- The items whose details were missing, looked at again.
local function Recheck(token)
  if token ~= Auction.token or not Auction.Busy() then
    return
  end
  local prices = Auction.prices
  local still = {}
  for _, itemID in ipairs(Auction.waiting) do
    local entry = Look(prices, itemID)
    if entry == nil then
      still[#still + 1] = itemID
    elseif entry then
      Auction.entries[#Auction.entries + 1] = entry
    end
  end
  if #still < #Auction.waiting then
    Auction.ticks = 0
  end
  Auction.waiting, Auction.pending = still, #still
  Auction.ticks = Auction.ticks + 1
  if #still == 0 or Auction.ticks > PATIENCE then
    Finish()
  else
    KE.Panel.Refresh()
    C_Timer.After(TICK, function()
      KE.Safely("Auction house", Recheck, token)
    end)
  end
end

-- The next lot of items, a frame from now.
local function Step(token, from)
  if token ~= Auction.token or not Auction.Busy() then
    return
  end
  local prices, ids = Auction.prices, Auction.ids
  local last = math.min(#ids, from + CHUNK - 1)
  for index = from, last do
    local entry = Look(prices, ids[index])
    if entry == nil then
      Auction.waiting[#Auction.waiting + 1] = ids[index]
    elseif entry then
      Auction.entries[#Auction.entries + 1] = entry
    end
  end
  Auction.done, Auction.pending = last, #Auction.waiting
  if last < #ids then
    C_Timer.After(0, function()
      KE.Safely("Auction house", Step, token, last + 1)
    end)
  elseif #Auction.waiting > 0 then
    Auction.ticks = 0
    KE.Panel.Refresh()
    C_Timer.After(TICK, function()
      KE.Safely("Auction house", Recheck, token)
    end)
  else
    Finish()
  end
end

-- Looks through Auctionator's prices. Answers false, and says why on the panel, when they
-- cannot be read.
function Auction.Read()
  Auction.token = Auction.token + 1
  local ok, prices, why = pcall(Auction.PriceTable)
  if not ok then
    prices, why = nil, "Auctionator's database could not be read: " .. tostring(prices)
  end
  if not prices then
    Auction.state, Auction.message, Auction.deals, Auction.closest = "unavailable", why, {}, {}
    KE.Panel.Refresh()
    return false
  end
  local listed, ids = pcall(Auction.ItemIDs, prices)
  if not listed then
    Auction.state, Auction.deals, Auction.closest = "unavailable", {}, {}
    Auction.message = "Auctionator keeps its prices in a way this version cannot read: " .. tostring(ids)
    KE.Panel.Refresh()
    return false
  end
  Auction.state, Auction.prices, Auction.ids = "reading", prices, ids
  Auction.entries, Auction.waiting, Auction.done = {}, {}, 0
  Auction.total, Auction.pending, Auction.ticks = #ids, 0, 0
  KE.Panel.Refresh()
  Step(Auction.token, 1)
  return true
end

-- How old a reading may be before it is out of date anyway: Auctionator's own searches change
-- prices without telling its callers, and other players buy and list.
Auction.MAX_AGE = 300

-- Read when asked for and out of date: on showing the tab or the window, after Auctionator's
-- prices change, or when the last reading is more than five minutes old.
function Auction.ReadIfStale()
  local old = not Auction.readAt or time() - Auction.readAt > Auction.MAX_AGE
  if (Auction.stale or old) and not Auction.Busy() then
    Auction.Read()
  end
end

-- Auctionator replaced its prices (its published RegisterForDBUpdate).
function Auction.PricesChanged()
  Auction.stale = true
  local panel = KE.Panel.frame
  local tab = KE.Panel.Tab()
  if panel and panel:IsShown() and (tab == "auction" or tab == "disenchant" and KE.Panel.DeSub() == "auction") then
    Auction.Read()
  end
end

function Auction.ItemInfoReceived()
  -- nothing to do: the waiting items are looked at again every half second
end

---------------------------------------------------------------------------
-- counting an item's listings
---------------------------------------------------------------------------

-- What listings of an item come to, against what a vendor pays for one. listings are
-- { unit, quantity }, the character's own already left out. full says whether the client has
-- them all: if not, and the dearest of those it has is still under a vendor's price, more may be.
function Auction.Tally(vendor, listings, full)
  local units, profit, lowest, dearest = 0, 0, nil, nil
  for _, listing in ipairs(listings) do
    local unit, quantity = listing.unit, listing.quantity
    if quantity > 0 then
      lowest = (not lowest or unit < lowest) and unit or lowest
      dearest = (not dearest or unit > dearest) and unit or dearest
      if unit < vendor then
        units = units + quantity
        profit = profit + (vendor - unit) * quantity
      end
    end
  end
  return {
    units = units, profit = profit, lowest = lowest, listings = #listings, time = time(),
    partial = not full and dearest ~= nil and dearest < vendor,
  }
end

-- Keeps what an item's listings came to, and shows it.
local function Record(itemID, listings, full)
  local item = KE.Recipe.ItemInfo(itemID)
  if not item or (item.sellPrice or 0) <= 0 then
    return
  end
  local check = Auction.Tally(item.sellPrice, listings, full)
  Auction.checked[itemID] = check
  -- and against what its materials fetch disenchanted, when it can be
  local disenchant = KE.Disenchant and KE.Disenchant.Value(itemID)
  if disenchant and disenchant.auction and disenchant.auction > 0 then
    local de = Auction.Tally(disenchant.auction, listings, full)
    check.deUnits, check.deProfit, check.dePartial = de.units, de.profit, de.partial
  end
  local text
  if check.units > 0 then
    text = string.format("%s: %s%d listed under what a vendor pays; %s if all are bought and sold to a vendor.",
      item.name, check.partial and "at least " or "", check.units, KE.Money.Signed(check.profit))
  elseif check.lowest then
    text = string.format("%s: nothing listed under what a vendor pays (%s); the lowest is %s.",
      item.name, KE.Money.Format(item.sellPrice), KE.Money.Format(check.lowest))
  else
    text = item.name .. ": nothing listed now."
  end
  if check.deUnits and check.deUnits > 0 then
    text = text .. string.format(" Disenchanted: %s%d under what the materials fetch, %s if all are bought.",
      check.dePartial and "at least " or "", check.deUnits, KE.Money.Signed(check.deProfit))
  end
  KE.Log("listings: %s", text)
  if Auction.asked[itemID] then
    Auction.asked[itemID] = nil
    KE.Print(text)
  end
  if Auction.state == "done" and Auction.entries then
    Auction.deals, Auction.closest, Auction.deDeals, Auction.deClosest = Rank(Auction.entries)
  end
  KE.Panel.Refresh()
end

-- A commodity's listings, which the client keeps cheapest first.
function Auction.CommodityResults(itemID)
  local house = C_AuctionHouse
  if type(itemID) ~= "number" or not house or type(house.GetNumCommoditySearchResults) ~= "function" then
    return
  end
  local listings = {}
  for index = 1, house.GetNumCommoditySearchResults(itemID) or 0 do
    local result = house.GetCommoditySearchResultInfo(itemID, index)
    if type(result) == "table" and type(result.unitPrice) == "number" and type(result.quantity) == "number" then
      local quantity = result.quantity - (tonumber(result.numOwnerItems) or 0)
      listings[#listings + 1] = { unit = result.unitPrice, quantity = math.max(0, quantity) }
    end
  end
  local full = type(house.HasFullCommoditySearchResults) ~= "function" or house.HasFullCommoditySearchResults(itemID)
  Record(itemID, listings, full)
end

-- An item's listings: each a whole auction, its buyout for all it holds. Those with no buyout,
-- and the character's own, are left out.
function Auction.ItemResults(itemKey)
  local house = C_AuctionHouse
  local itemID = type(itemKey) == "table" and itemKey.itemID or nil
  if type(itemID) ~= "number" or not house or type(house.GetNumItemSearchResults) ~= "function" then
    return
  end
  local listings = {}
  for index = 1, house.GetNumItemSearchResults(itemKey) or 0 do
    local result = house.GetItemSearchResultInfo(itemKey, index)
    if type(result) == "table" and type(result.buyoutAmount) == "number" and type(result.quantity) == "number"
      and result.quantity > 0 and not result.containsOwnerItem then
      listings[#listings + 1] = { unit = result.buyoutAmount / result.quantity, quantity = result.quantity }
    end
  end
  local full = type(house.HasFullItemSearchResults) ~= "function" or house.HasFullItemSearchResults(itemKey)
  Record(itemID, listings, full)
end

function Auction.SearchResults(event, arg1)
  if event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED" then
    Auction.CommodityResults(arg1)
  else
    Auction.ItemResults(arg1)
  end
end

---------------------------------------------------------------------------
-- showing
---------------------------------------------------------------------------

-- How long ago Auctionator saw a price.
function Auction.AgeText(age)
  if age == nil then
    return "age unknown"
  elseif age <= 0 then
    return "seen today"
  elseif age == 1 then
    return "seen yesterday"
  end
  return string.format("seen %d days ago", age)
end

-- One line on the reading, for the panel.
function Auction.Status()
  local state = Auction.state
  if state == "reading" then
    if Auction.done < Auction.total then
      return string.format("Looking through Auctionator's prices: %d of %d...", Auction.done, Auction.total)
    end
    return string.format("Looked through %d items. Waiting for the details of %d...", Auction.total, Auction.pending)
  elseif state == "done" then
    return (Auction.message or "") .. "  (" .. tostring(date("%H:%M", Auction.readAt or time())) .. ")"
  elseif state == "unavailable" then
    return Auction.message or "Auctionator's prices cannot be read."
  end
  return "Auctionator's prices have not been looked through yet."
end

-- Shows an item's listings: Auctionator searches for it, through its published API, when the
-- auction house is open.
function Auction.Search(entry)
  local name = entry and entry.name
  if not name then
    return
  end
  local frame = rawget(_G, "AuctionHouseFrame")
  if not (frame and frame.IsShown and frame:IsShown()) then
    KE.Print("Open the auction house to see the listings of " .. name .. ".")
    return
  end
  local api = Auctionator and Auctionator.API and Auctionator.API.v1
  if api and type(api.MultiSearchExact) == "function" then
    Auction.asked[entry.itemID] = true -- what its listings come to is said when they arrive
    local ok, err = pcall(api.MultiSearchExact, KE.CALLER_ID, { name })
    if not ok then
      KE.Print("Auctionator would not search for " .. name .. ": " .. tostring(err))
    end
    return
  end
  KE.Print("Search the auction house for " .. name .. " yourself: Auctionator is not loaded.")
end
