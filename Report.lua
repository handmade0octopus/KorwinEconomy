-- KorwinEconomy: the /korwineconomy command.
-- Ranks the recipes the add-on knows by what one craft earns, reads every profession in turn
-- on request, and has the diagnostics.

local KE = KorwinEconomy

local Report = {}
KE.Report = Report

local SORTS = {
  vendor = { field = "vendorProfit", title = "profit if sold to a vendor" },
  ah = { field = "ahProfit", title = "profit if sold at auction" },
  best = { field = "best", title = "profit, sold to a vendor or at auction" },
  de = { field = "deProfit", title = "profit if disenchanted and the materials sold at auction" },
}

-- Which reagent price limit goes with a ranking.
local BREAK_EVEN = { vendorProfit = "breakEvenVendor", ahProfit = "breakEvenAH", deProfit = "breakEvenDE" }
function Report.BreakEvenField(field)
  return BREAK_EVEN[field] or "breakEvenVendor"
end

local STANDING_NAMES = { "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }

local SAMPLE_ITEM = 3372 -- Leaded Vial: a live example from every price source

local function DaysText(days)
  return string.format("%d day%s ago", days, days == 1 and "" or "s")
end

local function SourceWord(reagent)
  if reagent.source == "auction" then
    return "the auction house"
  elseif reagent.source == "estimate" then
    return "a vendor, estimated"
  end
  return "a vendor"
end

local function YesNo(value)
  return value and "yes" or "no"
end

local function Plural(count, word)
  return string.format("%d %s%s", count, word, count == 1 and "" or "s")
end

---------------------------------------------------------------------------
-- the report
---------------------------------------------------------------------------

-- The figure a report is sorted by: one of the profits, or the higher of the two.
local function Figure(result, field)
  if field ~= "best" then
    return result[field]
  end
  local highest
  if result.vendorProfit and (not highest or result.vendorProfit > highest) then
    highest = result.vendorProfit
  end
  if result.ahProfit and (not highest or result.ahProfit > highest) then
    highest = result.ahProfit
  end
  return highest
end
Report.Figure = Figure

-- Which profit a mode ranks by.
function Report.Field(mode)
  return (SORTS[mode] or SORTS.vendor).field
end

-- "Stonescale Eel 2s 16c, Firefin 1s 20c": the most to pay for the auction-bought reagents.
local function BuyBelow(result, field, limit)
  local parts = {}
  for _, reagent in ipairs(result.reagents) do
    if reagent.source == "auction" and reagent[field] then
      if #parts == limit then
        parts[#parts + 1] = "..."
        break
      end
      if reagent[field] < 0 then
        parts[#parts + 1] = reagent.name .. " never"
      else
        parts[#parts + 1] = reagent.name .. " " .. KE.Money.Format(reagent[field])
      end
    end
  end
  return table.concat(parts, ", ")
end
Report.BuyBelowText = BuyBelow

local function OtherProfits(result, field)
  local parts = {}
  if field ~= "vendorProfit" then
    parts[#parts + 1] = "vendor " .. KE.Money.Signed(result.vendorProfit)
  end
  if field ~= "ahProfit" then
    parts[#parts + 1] = "auction " .. KE.Money.Signed(result.ahProfit)
  end
  if field ~= "deProfit" and result.deProfit then
    parts[#parts + 1] = "disenchanted " .. KE.Money.Signed(result.deProfit)
  end
  return table.concat(parts, ", ")
end

local function PrintRow(rank, result, sort)
  local parts = {
    string.format("%2d.", rank),
    KE.Money.SignedColored(Figure(result, sort.field) or 0),
    string.format("%s x%d", result.output.link or result.name, result.quantity),
    "cost " .. KE.Money.Format(result.cost),
  }
  local others = OtherProfits(result, sort.field)
  if others ~= "" then
    parts[#parts + 1] = others
  end
  local buyBelow = BuyBelow(result, Report.BreakEvenField(sort.field), 2)
  if buyBelow ~= "" then
    parts[#parts + 1] = "buy below " .. buyBelow
  end
  if result.profession then
    parts[#parts + 1] = "(" .. result.profession .. ")"
  end
  KE.Print(table.concat(parts, "  "))
end

-- Why a recipe has no figure for a ranking (field; any, when not given).
local function Unpriced(result, field)
  if result.pending then
    return "item details still loading"
  end
  if not result.complete then
    return "no auction or vendor price for " .. result.missing[1].name
  end
  if field == "deProfit" then
    if not result.disenchant then
      return "it cannot be disenchanted"
    end
    return "no auction price for its materials"
  end
  if not result.output.sellPrice or result.output.sellPrice <= 0 then
    return "vendors do not buy it"
  end
  return "no price for the result"
end
Report.Unpriced = Unpriced

-- One line on where a report's recipes come from, and what has never been read. hint, when
-- given, replaces the advice that follows the professions not read yet.
function Report.CoverageText(coverage, hint)
  if #coverage.read == 0 and #coverage.missing == 0 then
    return nil
  end
  local parts = {}
  for _, entry in ipairs(coverage.read) do
    parts[#parts + 1] = string.format("%s (%s)", entry.name, entry.when)
  end
  local text = "Recipes from: " .. table.concat(parts, ", ") .. "."
  if #coverage.missing > 0 then
    local names = {}
    for _, profession in ipairs(coverage.missing) do
      names[#names + 1] = profession.name
    end
    names = table.concat(names, ", ")
    if hint == nil then
      text = text .. " Not read yet: " .. names .. " - open their windows once, or run /korwineconomy scan."
    else
      text = text .. " Not read yet: " .. names .. "." .. (hint ~= "" and (" " .. hint) or "")
    end
  end
  return text
end

-- Prints the known recipes, best first. mode is "vendor", "ah" or "best"; everything adds
-- the recipes that have no usable price.
function Report.Run(mode, everything, attempt)
  local sort = SORTS[mode] or SORTS.vendor
  attempt = attempt or 0

  local recipes = KE.Recipe.Known()
  if #recipes == 0 then
    KE.Print("No recipes read yet. Open a profession window so the add-on can read its list - it remembers every profession it has seen - or run /korwineconomy scan.")
    return
  end

  local ranked, unranked, loading = {}, {}, 0
  for _, entry in ipairs(recipes) do
    local result = KE.Recipe.Analyze(entry.recipeID)
    if result and result.output then
      result.profession = entry.profession
      if result.pending then
        loading = loading + 1
      elseif Figure(result, sort.field) then
        ranked[#ranked + 1] = result
      else
        unranked[#unranked + 1] = result
      end
    end
  end

  -- Details of items the client has not seen this session arrive a moment later.
  if loading > 0 and attempt < 2 then
    if attempt == 0 then
      KE.Printf("Loading item details for %d recipe%s...", loading, loading == 1 and "" or "s")
    end
    C_Timer.After(1, function()
      KE.Safely("Report", Report.Run, mode, everything, attempt + 1)
    end)
    return
  end

  table.sort(ranked, function(first, second)
    return (Figure(first, sort.field) or 0) > (Figure(second, sort.field) or 0)
  end)

  local title = string.format("Known recipes by %s. One craft each, reagents at the cheaper of auction and vendor price:", sort.title)
  if not KE.Prices.HasAuctionator() then
    title = title .. " Auctionator is not loaded, so there are no auction prices."
  end
  KE.Print(title)
  local coverage = Report.CoverageText(KE.Recipe.Coverage())
  if coverage then
    KE.Print(coverage)
  end
  local shown = everything and #ranked or math.min(#ranked, KE.db.opts.rows)
  for rank = 1, shown do
    PrintRow(rank, ranked[rank], sort)
  end
  if #ranked > shown then
    KE.Printf("... and %d more. /korwineconomy all lists every one of them.", #ranked - shown)
  end

  if everything or #ranked == 0 then
    for _, result in ipairs(unranked) do
      KE.Print("  unpriced: " .. (result.output.link or result.name) .. " x" .. result.quantity .. " - " .. Unpriced(result, sort.field))
    end
  elseif #unranked > 0 then
    KE.Printf("%d recipe%s left out for lack of a price; /korwineconomy all lists them.",
      #unranked, #unranked == 1 and "" or "s")
  end
end

---------------------------------------------------------------------------
-- opening the professions: /korwineconomy scan
---------------------------------------------------------------------------

-- The client lets a profession be opened only in answer to a key press or a click. An
-- OpenTradeSkill from a timer is refused: it answers true, opens nothing, and the client
-- reports a blocked action (in game, 2026-11-28: nine in a row). So a scan opens one
-- profession, the first the add-on has not read, and has to be run again for the next.
-- What is open is read at once, and again by the recorder as its list arrives.

local SCAN_FOLLOW_UP = 1.5 -- seconds before saying what became of the open

local function Names(list)
  local names = {}
  for index, entry in ipairs(list) do
    names[index] = entry.name
  end
  return table.concat(names, ", ")
end

-- Once the list should have arrived: say what became of the open; then the report, or the panel.
local function FollowUp(entry, quiet)
  local open = KE.Recipe.OpenProfession()
  local isThisOne = open ~= nil and (open.skillLineID == entry.skillLineID or open.name == entry.name)
  local text
  if isThisOne then
    text = string.format("%s: %s.", entry.name, Plural(#open.recipeIDs, "learned recipe"))
  else
    text = string.format("The window is not on %s: open its window yourself and it is read.", entry.name)
  end
  if quiet then
    KE.Log("%s", text)
    KE.Panel.ShowNotice(text)
  else
    KE.Say(text)
    Report.Run("vendor")
  end
end

-- Reads what is open, then opens the first profession in the spell book the add-on has not
-- read. Must run in the key press or click that asked for it: the open is refused anywhere
-- else. Said in chat and followed by the report, unless quiet, as the panel asks.
function Report.ReadNext(quiet)
  local function say(text)
    if quiet then
      KE.Log("%s", text)
    else
      KE.Say(text)
    end
  end
  if InCombatLockdown and InCombatLockdown() then
    KE.Print("Not in combat: a profession's window cannot be opened then.")
    return
  end

  -- what is open now is read at once
  local open = KE.Recipe.RecordOpenProfession()
  if open then
    say(string.format("%s: %s.", open.name, Plural(#open.recipeIDs, "learned recipe")))
  end

  local coverage = KE.Recipe.Coverage()
  local unread = coverage.missing
  if #unread == 0 then
    say("Every profession has been read: " .. Names(coverage.read) .. ".")
    if not quiet then
      Report.Run("vendor")
    end
    return
  end

  local nextUp = unread[1]
  local ok, opened = pcall(C_TradeSkillUI.OpenTradeSkill, nextUp.skillLineID)
  KE.Log("scan: OpenTradeSkill(%d) for %s -> %s", nextUp.skillLineID, nextUp.name,
    ok and tostring(opened) or ("error: " .. tostring(opened)))
  if not ok or opened == false then
    say(string.format("%s: the client would not open it. Open its window yourself and it is read. Not read yet: %s.",
      nextUp.name, Names(unread)))
    return
  end

  local rest = {}
  for index = 2, #unread do
    rest[#rest + 1] = unread[index].name
  end
  local more = ""
  if #rest > 0 then
    more = " Still to read: " .. table.concat(rest, ", ") .. " - run /korwineconomy scan again for the next."
  end
  say(string.format("Opening %s; its recipes are read as its list arrives.%s", nextUp.name, more))
  C_Timer.After(SCAN_FOLLOW_UP, function()
    KE.Safely("Scan", function()
      FollowUp(nextUp, quiet)
    end)
  end)
end

-- /korwineconomy scan: ReadNext, said in chat.
function Report.Scan()
  Report.ReadNext(false)
end

---------------------------------------------------------------------------
-- diagnostics
---------------------------------------------------------------------------

local function Indent(text)
  KE.Print("    " .. text)
end

local function DescribeItem(itemID)
  local item = KE.Recipe.ItemInfo(itemID)
  local learned, cached, estimate = KE.Prices.VendorSources(itemID)
  KE.Print(string.format("%s (id %d)", item and item.link or "item " .. itemID, itemID))
  Indent("sells to a vendor for " .. KE.Money.Format(item and item.sellPrice))
  local age = KE.Prices.AuctionAge(itemID)
  Indent("auction price " .. KE.Money.Format(KE.Prices.Auction(itemID)) .. (age and ", " .. DaysText(age) or ""))
  Indent("vendor price recorded here: " .. KE.Money.Format(learned))
  Indent("vendor price in Auctionator's merchant record: " .. KE.Money.Format(cached))
  Indent("vendor price estimated from ItemTree: " .. KE.Money.Format(estimate))
  local used, source = KE.Prices.Vendor(itemID)
  Indent("vendor price used: " .. KE.Money.Format(used) .. (source and " (" .. source .. ")" or ""))
end

local function DescribeRecipe(result)
  local output = result.output
  KE.Print(string.format("%s, one craft makes %d:", output.link or result.name, result.quantity))
  for _, reagent in ipairs(result.reagents) do
    local line = string.format("%s x%d: ", reagent.link or reagent.name, reagent.qty)
    if reagent.price then
      line = line .. KE.Money.Format(reagent.price) .. " from " .. SourceWord(reagent)
    else
      line = line .. "no price"
    end
    Indent(line)
    local prices = {}
    if reagent.auction then
      prices[#prices + 1] = "auction " .. KE.Money.Format(reagent.auction)
    end
    if reagent.vendor then
      prices[#prices + 1] = "vendor " .. KE.Money.Format(reagent.vendor) .. " (" .. tostring(reagent.vendorSource) .. ")"
    end
    if #prices == 2 then
      Indent("both known: " .. table.concat(prices, ", "))
    end
    if reagent.breakEvenVendor then
      local atAuction = reagent.breakEvenAH and ", " .. KE.Money.Format(reagent.breakEvenAH) .. " at auction" or ""
      Indent(string.format("buy below %s for a profit at a vendor%s", KE.Money.Format(reagent.breakEvenVendor), atAuction))
    end
  end
  Indent("cost " .. KE.Money.Format(result.cost) .. ", sold to a vendor " ..
    KE.Money.Signed(result.vendorProfit) .. ", sold at auction " .. KE.Money.Signed(result.ahProfit))
end

local function DescribeRecordedPrices()
  local ids = {}
  for itemID in pairs(KE.db.vendor) do
    ids[#ids + 1] = itemID
  end
  table.sort(ids)
  if #ids == 0 then
    KE.Print("No vendor prices recorded yet. Visit a merchant and its wares are recorded automatically.")
    return
  end
  KE.Print(string.format("%d vendor prices recorded here:", #ids))
  local now = time()
  for _, itemID in ipairs(ids) do
    local recorded = KE.db.vendor[itemID]
    local item = KE.Recipe.ItemInfo(itemID)
    local age = recorded.time and math.floor((now - recorded.time) / 86400) or nil
    Indent(string.format("%s (id %d): %s%s", item and item.link or "item " .. itemID, itemID,
      KE.Money.Format(recorded.price), age and ", " .. DaysText(age) or ""))
  end
end

-- The professions remembered for this character, as text for a line.
local function RememberedText()
  local key = KE.Recipe.CharacterKey()
  local stored = key and KE.db.recipes[key]
  local parts = {}
  for skillLineID, entry in pairs(type(stored) == "table" and stored or {}) do
    if type(entry) == "table" then
      local count = #(entry.ids or {})
      parts[#parts + 1] = string.format("%s (id %d): %s, read %s",
        entry.name or tostring(skillLineID), skillLineID, Plural(count, "recipe"), KE.Since(entry.time))
    end
  end
  table.sort(parts)
  return table.concat(parts, "; ")
end

local function CountText(count)
  return count and string.format("%d ids", count) or "not answering"
end

-- /korwineconomy debug log: what the add-on did of late. "log clear" empties it.
function Report.ShowLog(clear)
  if clear then
    KE.db.log = {}
    KE.Print("Log cleared.")
    return
  end
  local log = KE.db.log
  if #log == 0 then
    KE.Print("The log is empty.")
    return
  end
  KE.Print(string.format("The last %s of the log:", Plural(#log, "line")))
  for _, line in ipairs(log) do
    KE.Print("  " .. line)
  end
end

-- /korwineconomy debug api: what the client answers when asked for recipes. Logged as well,
-- so it can be read from disk after a /reload.
function Report.DescribeClient()
  KE.Say("What this client answers when asked for recipes:")
  local api = C_TradeSkillUI
  local present, absent = {}, {}
  for _, name in ipairs({
    "GetAllRecipeIDs", "GetFilteredRecipeIDs", "IsDataSourceChanging", "IsNPCCrafting",
    "IsTradeSkillGuild", "IsTradeSkillLinked", "GetBaseProfessionInfo", "GetChildProfessionInfo",
    "OpenTradeSkill", "CloseTradeSkill", "GetProfessionSpells", "GetAllProfessionTradeSkillLines",
  }) do
    if api and type(api[name]) == "function" then
      present[#present + 1] = name
    else
      absent[#absent + 1] = name
    end
  end
  KE.Say("  there: " .. (#present > 0 and table.concat(present, ", ") or "none"))
  KE.Say("  missing: " .. (#absent > 0 and table.concat(absent, ", ") or "none"))

  local open = KE.Recipe.OpenProfession()
  if open then
    local how = open.filtered and ", read through the window's own filters" or ""
    KE.Say(string.format("  open now: %s (id %d), %s%s", open.name, open.skillLineID, Plural(#open.recipeIDs, "learned recipe"), how))
  else
    KE.Say("  open now: nothing of this character's own")
  end
  local function flag(name)
    if not api or type(api[name]) ~= "function" then
      return "?"
    end
    local ok, value = pcall(api[name])
    if not ok or (issecretvalue and issecretvalue(value)) then
      return "unreadable"
    end
    return YesNo(value)
  end
  KE.Say(string.format("  list rebuilding: %s, NPC crafting: %s, guild list: %s, someone else's linked list: %s",
    YesNo(KE.Recipe.IsDataSourceChanging()), flag("IsNPCCrafting"), flag("IsTradeSkillGuild"), flag("IsTradeSkillLinked")))
  local function count(name)
    if not api or type(api[name]) ~= "function" then
      return nil
    end
    local ok, ids = pcall(api[name])
    return ok and type(ids) == "table" and #ids or nil
  end
  KE.Say(string.format("  GetAllRecipeIDs: %s, GetFilteredRecipeIDs: %s",
    CountText(count("GetAllRecipeIDs")), CountText(count("GetFilteredRecipeIDs"))))

  local names = {}
  for _, profession in ipairs(KE.Recipe.CharacterProfessions(true)) do
    names[#names + 1] = string.format("%s (id %d)", profession.name, profession.skillLineID)
  end
  KE.Say("  spell book: " .. (#names > 0 and table.concat(names, ", ") or "no professions found"))
  local remembered = RememberedText()
  KE.Say("  remembered for this character: " .. (remembered ~= "" and remembered or "nothing yet"))

  -- Is there a way to list a profession's recipes without opening its window? GetProfessionSpells
  -- is documented to; what it takes for a profession is not said, so it is tried every way it
  -- might be meant, and a list is trusted only when it is the profession's own learned recipes.
  -- (In game the window read 55 for Alchemy and 46 for Cooking.)
  if api and type(api.GetProfessionSpells) == "function" then
    for _, profession in ipairs(KE.Recipe.CharacterProfessions()) do
      local got, answers = KE.Recipe.FindLive(profession)
      local trusted = got and string.format("trusted: %d learned recipes, asked by %s", #got.ids, got.how) or "nothing trusted"
      KE.Say(string.format("  without opening, %s: %s -> %s", profession.name, answers, trusted))
    end
    if type(api.GetAllProfessionTradeSkillLines) == "function" then
      local ok, skillLines = pcall(api.GetAllProfessionTradeSkillLines)
      local count = ok and type(skillLines) == "table" and #skillLines or nil
      KE.Say("  GetAllProfessionTradeSkillLines: " .. (count and count .. " skill lines" or (ok and "no table" or "error")))
    end
  end
end

-- /korwineconomy debug: the price sources, a worked example, and the recipe selected in the
-- profession window. With an item link or id: that item. With "prices": every recorded price.
function Report.Debug(argument)
  KE.Print("KorwinEconomy " .. KE.VERSION)
  KE.LoadDatabase()

  local itemID = tonumber(argument) or tonumber(tostring(argument):match("item:(%d+)"))
  if itemID then
    DescribeItem(itemID)
    return
  end
  if argument == "prices" then
    DescribeRecordedPrices()
    return
  end

  local factor, reaction, factionID = KE.Prices.DiscountFactor()
  local standing = reaction and STANDING_NAMES[reaction] or "unreadable, assumed Revered"
  KE.Print(string.format("Vendor discount on estimated prices: %d%% (faction %d, %s).",
    math.floor((1 - factor) * 100 + 0.5), factionID, standing))
  KE.Print("Auctionator: " ..
    (KE.Prices.HasAuctionator() and "linked, through its external API." or "not loaded, so there are no auction prices."))
  local recorded = 0
  for _ in pairs(KE.db.vendor) do
    recorded = recorded + 1
  end
  KE.Print(string.format("Vendor prices recorded here: %d. Estimates from ItemTree: %s.",
    recorded, KE.db.opts.estimates and "on" or "off"))
  KE.Print("Profession window: " .. (KE.Pane.form and "hooked." or "not seen yet this session."))
  local remembered = RememberedText()
  KE.Print("Recipes remembered for this character: " .. (remembered ~= "" and remembered or "nothing yet"))
  KE.Print("A worked example, " .. (KE.Prices.HasAuctionator() and "live prices:" or "as far as the sources go:"))
  DescribeItem(SAMPLE_ITEM)

  local form = KE.Pane.form
  local info = form and form.IsVisible and form:IsVisible() and form.GetRecipeInfo and form:GetRecipeInfo()
  if type(info) == "table" and info.recipeID then
    KE.Safely("Profession window update", KE.Pane.Update)
    if KE.Pane.result and KE.Pane.result.output then
      DescribeRecipe(KE.Pane.result)
    else
      KE.Print("The selected recipe makes no item, so there is nothing to price.")
    end
  else
    KE.Print("Open a profession window and select a recipe to see its breakdown here.")
  end
  KE.Print("Usage: /korwineconomy debug <item link> for one item, debug prices for every recorded vendor price, debug api for how the client lists recipes, debug log for what the add-on did of late.")
end
