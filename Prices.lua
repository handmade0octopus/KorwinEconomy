-- KorwinEconomy: prices.
-- Two kinds of prices, both read through what their add-ons publish for other add-ons.
--
-- Auction prices: Auctionator's last scan, through Auctionator.API.v1.
--
-- Vendor prices, best first:
--   learned      recorded here at a merchant: what this character was charged, so the
--                reputation discount is already in it
--   auctionator  recorded by Auctionator at a merchant on an earlier visit (same unit)
--   estimate     ItemTree's list price with this character's Stormwind discount; a last
--                resort, as the list price is for a vendor's whole pack and the pack size
--                is not published, so it can come out several times too high
-- A merchant's pack counts per item: 5 vials for 170c is 34c a vial.

local KE = KorwinEconomy

local Prices = {}
KE.Prices = Prices

-- The share of an item's list price a vendor charges at each standing
-- (the client's reaction index: 1 Hated .. 8 Exalted).
local STANDING_FACTOR = { 1, 1, 1, 1, 0.95, 0.90, 0.85, 0.80 }
-- Revered, for when the standing cannot be read.
local ASSUMED_FACTOR = 0.85

local announced = true -- at most one message per merchant visit

---------------------------------------------------------------------------
-- auction prices
---------------------------------------------------------------------------

local function AuctionatorAPI()
  return Auctionator and Auctionator.API and Auctionator.API.v1
end

function Prices.HasAuctionator()
  return AuctionatorAPI() ~= nil
end

-- Auctionator's last scanned price of an item in copper per unit, or nil.
function Prices.Auction(itemID)
  local api = AuctionatorAPI()
  if not api then
    return nil
  end
  local ok, price = pcall(api.GetAuctionPriceByItemID, KE.CALLER_ID, itemID)
  if ok and type(price) == "number" and price > 0 then
    return price
  end
  return nil
end

-- Days since Auctionator last saw the item; nil if never, or more than 21 days ago.
function Prices.AuctionAge(itemID)
  local api = AuctionatorAPI()
  if not api or type(api.GetAuctionAgeByItemID) ~= "function" then
    return nil
  end
  local ok, age = pcall(api.GetAuctionAgeByItemID, KE.CALLER_ID, itemID)
  if ok and type(age) == "number" then
    return age
  end
  return nil
end

-- Auctionator tells its callers when a scan replaces its prices.
function Prices.OnLogin()
  local api = AuctionatorAPI()
  if api and type(api.RegisterForDBUpdate) == "function" then
    pcall(api.RegisterForDBUpdate, KE.CALLER_ID, function()
      KE.Pane.RequestRefresh()
      KE.Safely("Auction house", KE.Auction.PricesChanged)
    end)
  end
end

---------------------------------------------------------------------------
-- vendor prices
---------------------------------------------------------------------------

-- What Auctionator recorded at a merchant, in copper per unit, or nil.
local function AuctionatorVendorPrice(itemID)
  local api = AuctionatorAPI()
  if not api or type(api.GetVendorPriceByItemID) ~= "function" then
    return nil
  end
  local ok, price = pcall(api.GetVendorPriceByItemID, KE.CALLER_ID, itemID)
  if ok and type(price) == "number" and price > 0 then
    return price
  end
  return nil
end

local function ItemTree()
  return type(ItemTreeAPI) == "table" and ItemTreeAPI or nil
end

-- The share of the list price a vendor charges this character, from Stormwind's standing.
-- Also gives the reaction index (nil when unreadable) and the faction id used.
function Prices.DiscountFactor()
  local factionID = (KE.db and KE.db.opts.factionID) or KE.DEFAULT_FACTION
  local reaction
  if C_Reputation and C_Reputation.GetFactionDataByID then
    local ok, data = pcall(C_Reputation.GetFactionDataByID, factionID)
    if ok and type(data) == "table" then
      reaction = data.reaction
    end
  elseif GetFactionDataByID then
    local ok, _, _, standing = pcall(GetFactionDataByID, factionID)
    if ok then
      reaction = standing
    end
  end
  return STANDING_FACTOR[reaction] or ASSUMED_FACTOR, reaction, factionID
end

-- ItemTree's list price with the discount, when ItemTree says vendors sell the item.
local function Estimate(itemID)
  local api = ItemTree()
  if not api or type(api.GetItemFacts) ~= "function" then
    return nil
  end
  if type(api.IsReady) == "function" and not api.IsReady() then
    if type(api.RequestData) == "function" then
      pcall(api.RequestData)
    end
    return nil
  end

  local ok, facts = pcall(api.GetItemFacts, itemID)
  if not ok or type(facts) ~= "table" or type(facts.vendors) ~= "table" then
    return nil
  end
  local vendors = facts.vendors
  local soldByVendors = vendors.everywhere == true or (type(vendors.count) == "number" and vendors.count > 0)
  local listPrice = tonumber(vendors.buyPrice)
  if not soldByVendors or not listPrice or listPrice <= 0 then
    return nil
  end
  return listPrice * Prices.DiscountFactor()
end

-- The cheapest known vendor price of an item and where it came from: "learned",
-- "auctionator" or "estimate". Nothing known: nil.
function Prices.Vendor(itemID)
  local recorded = KE.db and KE.db.vendor and KE.db.vendor[itemID]
  if type(recorded) == "table" and recorded.price then
    return recorded.price, "learned"
  end
  local cached = AuctionatorVendorPrice(itemID)
  if cached then
    return cached, "auctionator"
  end
  if KE.db and KE.db.opts.estimates then
    local estimate = Estimate(itemID)
    if estimate then
      return estimate, "estimate"
    end
  end
  return nil
end

-- Each vendor price source on its own, for /korwineconomy debug.
function Prices.VendorSources(itemID)
  local recorded = KE.db and KE.db.vendor and KE.db.vendor[itemID]
  return recorded and recorded.price or nil, AuctionatorVendorPrice(itemID), Estimate(itemID)
end

---------------------------------------------------------------------------
-- merchants
---------------------------------------------------------------------------

-- itemID, price per unit and link of what a merchant sells in one slot; nil for a slot
-- that is not a plain item for money (training, tokens, another currency, nothing).
local function MerchantSlot(index)
  local itemID = GetMerchantItemID and GetMerchantItemID(index)
  if not itemID then
    return nil
  end

  local info
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local ok, result = pcall(C_MerchantFrame.GetItemInfo, index)
    if ok then
      info = result
    end
  end
  if type(info) ~= "table" and GetMerchantItemInfo then
    local _, _, price, stackCount, _, isPurchasable, hasExtendedCost = GetMerchantItemInfo(index)
    info = { price = price, stackCount = stackCount, isPurchasable = isPurchasable, hasExtendedCost = hasExtendedCost }
  end
  if type(info) ~= "table" then
    return nil
  end
  if not info.isPurchasable or info.hasExtendedCost or info.currencyID or info.spellID then
    return nil
  end

  local price = tonumber(info.price)
  if not price or price <= 0 then
    return nil
  end
  local packSize = tonumber(info.stackCount) or 1
  if packSize < 1 then
    packSize = 1
  end
  return itemID, price / packSize, GetMerchantItemLink and GetMerchantItemLink(index)
end

-- Records what the open merchant sells. event is MERCHANT_SHOW or MERCHANT_UPDATE.
function Prices.ScanMerchant(event)
  if event == "MERCHANT_SHOW" then
    announced = false
  end
  if type(GetMerchantNumItems) ~= "function" or type(GetMerchantItemID) ~= "function" then
    return
  end

  local fresh, changed = 0, 0
  for index = 1, GetMerchantNumItems() do
    local ok, itemID, unit = pcall(MerchantSlot, index)
    if ok and itemID then
      local recorded = KE.db.vendor[itemID]
      if type(recorded) == "table" and recorded.price then
        if math.abs(recorded.price - unit) > 0.001 then
          recorded.price, recorded.time = unit, time()
          changed = changed + 1
        end
      else
        KE.db.vendor[itemID] = { price = unit, time = time() }
        fresh = fresh + 1
      end
    elseif not ok then
      KE.Debug("merchant slot " .. index .. ": " .. tostring(unit))
    end
  end

  if announced or (fresh == 0 and changed == 0) then
    return
  end
  announced = true
  local plural = fresh == 1 and "" or "s"
  local text
  if fresh > 0 then
    text = string.format("Learned %d vendor price%s at this merchant", fresh, plural)
    if changed > 0 then
      text = text .. string.format(" and updated %d", changed)
    end
  else
    text = string.format("Updated %d vendor price%s at this merchant", changed, changed == 1 and "" or "s")
  end
  KE.Say(text .. ".")
end

function Prices.SetEstimates(argument)
  local option = KE.db.opts
  if argument == "on" then
    option.estimates = true
  elseif argument == "off" then
    option.estimates = false
  else
    option.estimates = not option.estimates
  end
  if option.estimates then
    KE.Print("Estimated vendor prices are on: where no merchant price is known, ItemTree's list price with your reputation discount is used. It can be too high for items sold in packs.")
  else
    KE.Print("Estimated vendor prices are off: only prices seen at a merchant are used.")
  end
  KE.Panel.Refresh() -- the Options tab has a box for this
end

function Prices.Forget(argument)
  local itemID = tonumber(argument) or tonumber(tostring(argument):match("item:(%d+)"))
  if argument == "all" then
    for recordedID in pairs(KE.db.vendor) do
      KE.db.vendor[recordedID] = nil
    end
    KE.Print("Forgot every recorded vendor price.")
  elseif itemID then
    KE.db.vendor[itemID] = nil
    KE.Print("Forgot the recorded vendor price of item " .. itemID .. ".")
  else
    KE.Print("Usage: /korwineconomy forget <item link or id>, or /korwineconomy forget all")
  end
end
