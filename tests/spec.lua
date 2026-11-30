-- KorwinEconomy's test-suite. Run it with:  py -3.13 tests\run.py

local ADDON_DIR = ADDON_DIR

FAILURES = 0
local passed = 0

---------------------------------------------------------------------------
-- checking
---------------------------------------------------------------------------

local function Fail(message)
  FAILURES = FAILURES + 1
  __log("FAIL " .. message)
end

local function equals(actual, expected, note)
  if actual ~= expected then
    Fail(string.format("%s: expected %s, got %s", note, tostring(expected), tostring(actual)))
  end
end

local function near(actual, expected, note)
  if type(actual) ~= "number" or math.abs(actual - expected) > 0.001 then
    Fail(string.format("%s: expected %s, got %s", note, tostring(expected), tostring(actual)))
  end
end

local function has(text, note)
  if not MOCK.Contains(text) then
    Fail(string.format("%s: chat has no %q. Chat says:\n%s", note, text, MOCK.Text()))
  end
end

local function lacks(text, note)
  if MOCK.Contains(text) then
    Fail(string.format("%s: chat should not say %q. Chat says:\n%s", note, text, MOCK.Text()))
  end
end

-- text within some other text (a panel's own, which is not chat)
local function within(haystack, needle, note)
  if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
    Fail(string.format("%s: %q is not in %q", note, needle, tostring(haystack)))
  end
end

-- text absent from some other text
local function without(haystack, needle, note)
  if type(haystack) == "string" and haystack:find(needle, 1, true) then
    Fail(string.format("%s: %q should not be in %q", note, needle, haystack))
  end
end

local function test(name, body)
  local before = FAILURES
  local ok, err = pcall(body)
  if not ok then
    Fail(name .. " raised: " .. tostring(err))
  end
  if FAILURES == before then
    passed = passed + 1
  end
end

---------------------------------------------------------------------------
-- loading: the add-on, file by file as its .toc lists them, under the client's Lua 5.1
---------------------------------------------------------------------------

dofile(ADDON_DIR .. "/tests/mock_wow.lua")
local M = MOCK
local merchantFrame, merchantItemID = C_MerchantFrame, GetMerchantItemID
local tradeSkill = C_TradeSkillUI
local getAllRecipeIDs, getFilteredRecipeIDs = C_TradeSkillUI.GetAllRecipeIDs, C_TradeSkillUI.GetFilteredRecipeIDs
local getProfessionSpells = C_TradeSkillUI.GetProfessionSpells

local files = {}
for line in io.lines(ADDON_DIR .. "/KorwinEconomy.toc") do
  line = line:gsub("\r$", "")
  if line ~= "" and not line:match("^#") then
    files[#files + 1] = line
  end
end
for _, file in ipairs(files) do
  local chunk, err = loadfile(ADDON_DIR .. "/" .. file)
  if not chunk then
    error("KorwinEconomy/" .. file .. " does not compile under Lua 5.1: " .. tostring(err))
  end
  chunk("KorwinEconomy")
end
local KE = KorwinEconomy

---------------------------------------------------------------------------
-- fixtures
---------------------------------------------------------------------------

-- Stonescale Oil: 1 Stonescale Eel and 1 Leaded Vial make 2 oils. A vendor pays 1s 25c an oil.
M.DefineItem(13423, "Stonescale Oil", 125)
M.DefineItem(13422, "Stonescale Eel", 10)
M.DefineItem(3372, "Leaded Vial", 10)
M.recipes[3471] = { name = "Stonescale Oil", schematic = M.Schematic(3471, "Stonescale Oil", 13423, 2, 13422, 1, 3372, 1) }

-- an enchant makes no item
M.recipes[7418] = { name = "Enchant Bracer - Minor Health", schematic = M.Schematic(7418, "Enchant Bracer - Minor Health", nil, 1, 3372, 1) }

-- Bolt of Cloth: no vendor buys it, the auction house sells it
M.DefineItem(90005, "Bolt of Cloth", 0)
M.recipes[70005] = { name = "Bolt of Cloth", schematic = M.Schematic(70005, "Bolt of Cloth", 90005, 1, 3372, 1) }

-- a simple potion: one vial makes one
M.DefineItem(90021, "Minor Healing Potion", 10)
M.recipes[70021] = { name = "Minor Healing Potion", schematic = M.Schematic(70021, "Minor Healing Potion", 90021, 1, 3372, 1) }

-- a cold add-on: nothing saved, no prices, no profession open, the character Revered with Stormwind
local function Fresh()
  M.RunAllTimers()
  _G.KORWIN_ECONOMY_DB = nil
  KE.db = nil
  KE.LoadDatabase()
  M.auction, M.auctionAge, M.auctionatorVendor, M.itemTree = {}, {}, {}, {}
  M.documentedSkillLines, M.documentedProfessions, M.documentedSpells, M.spellCalls = {}, nil, nil, {}
  M.dbUpdateHandlers = {}
  M.reaction, M.itemTreeReady, M.itemTreeRequests = 7, true, 0
  M.profileMs = 636
  M.realm, M.playerGuid, M.normalizedRealm = "Stormrage", "Player-1-000002CD", nil
  M.merchant = {}
  M.Professions()
  Auctionator = { API = { v1 = M.auctionatorAPI }, State = { CurrentRealm = M.REALM } }
  KE.Recipe.ForgetItemDetails()
  KE.Recipe.ForgetLive()
  -- the auction house: nothing listed, its window shut, no scan in hand
  KE.Auction.Forget()
  AUCTIONATOR_PRICE_DATABASE, M.searched, M.auctionAvailable, M.auctionHouseCalls = nil, {}, {}, 0
  M.commodities, M.itemListings = {}, {}
  AuctionHouseFrame:Hide()
  M.LoadLazyItems()
  M.Clear()
  -- the panel and the minimap button are built once; every test builds its own
  local panel = KE.Panel
  panel.frame, panel.minimap, panel.items, panel.unpriced, panel.pending, panel.offset, panel.notice =
    nil, nil, {}, {}, 0, 0, nil
end

-- the Stonescale Oil example, priced: the eel at 1s 20c and the vial at 50c on the auction
-- house, Auctionator's merchant record of the vial at 36c, the oil at 2s 40c
local function StonescalePrices()
  M.auctionatorVendor[3372] = 36
  M.auction[13422], M.auction[3372], M.auction[13423] = 120, 50, 240
end

-- the character is an alchemist, her window open on alchemy
local function Alchemist(recipeIDs)
  M.Professions({ "Alchemy", 171, recipeIDs or { 3471, 70005, 7418 } })
end

-- what the add-on remembers for this character, [skillLineID] = { name, ids, time }
local function Remembered()
  local all = KE.db.recipes
  all["Korwin-Stormrage"] = all["Korwin-Stormrage"] or {}
  return all["Korwin-Stormrage"]
end

-- "3471,70005": the recipe ids of a list of { recipeID } entries, or of plain ids
local function IDs(list)
  local ids = {}
  for index, entry in ipairs(list) do
    ids[index] = type(entry) == "table" and entry.recipeID or entry
  end
  return table.concat(ids, ",")
end

-- the profession window with a recipe selected and our block refreshed
local function PaneWith(recipeID)
  Fresh()
  local _, form = M.OpenProfessions()
  StonescalePrices()
  KE.Pane.Ensure()
  M.Call(form, "Init", { recipeID = recipeID })
  M.RunTimers()
  return form, KE.Pane.block
end

local function Select(form, recipeID)
  M.Call(form, "Init", { recipeID = recipeID })
  M.RunTimers()
end

---------------------------------------------------------------------------
-- money and small helpers
---------------------------------------------------------------------------

test("money is written in copper, silver and gold", function()
  equals(KE.Money.Format(0), "0c", "zero")
  equals(KE.Money.Format(56), "56c", "copper")
  equals(KE.Money.Format(150), "1s 50c", "silver")
  equals(KE.Money.Format(123456), "12g 34s 56c", "gold")
  equals(KE.Money.Format(10000), "1g", "whole gold")
  equals(KE.Money.Format(10200), "1g 2s", "no copper")
  equals(KE.Money.Format(10050), "1g 50c", "no silver")
  equals(KE.Money.Format(300), "3s", "whole silver")
  equals(KE.Money.Format(302), "3s 02c", "copper under silver is padded")
  equals(KE.Money.Format(-150), "-1s 50c", "negative")
  equals(KE.Money.Format(nil), "?", "unknown")
  equals(KE.Money.Format(3.6), "4c", "a fraction of a copper rounds")
  equals(KE.Money.Format(36.0), "36c", "a whole number that is a float")
  equals(KE.Money.Signed(56), "+56c", "signed")
  equals(KE.Money.Signed(-10), "-10c", "signed negative")
  equals(KE.Money.Signed(nil), "?", "signed unknown")
  equals(KE.Money.SignedColored(56), "|cff1eff10+56c|r", "green")
  equals(KE.Money.SignedColored(-5), "|cffff1919-5c|r", "red")
  equals(KE.Money.SignedColored(0), "0c", "zero stays uncolored")
end)

test("how long ago is said in words", function()
  equals(KE.Since(M.now - 30), "just now", "moments")
  equals(KE.Since(M.now - 60), "1 minute ago", "one minute")
  equals(KE.Since(M.now - 300), "5 minutes ago", "minutes")
  equals(KE.Since(M.now - 4000), "1 hour ago", "one hour")
  equals(KE.Since(M.now - 100000), "1 day ago", "one day")
  equals(KE.Since(M.now - 200000), "2 days ago", "days")
  equals(KE.Since(nil), "at an unknown time", "unknown")
end)

test("a guarded call reports an error and hands back the answers", function()
  local ok, first, second = KE.Safely("Test", function() return "a", "b" end)
  equals(ok, true, "fine")
  equals(first, "a", "first answer")
  equals(second, "b", "second answer")
  M.Clear()
  ok = KE.Safely("Test", function() error("bang") end)
  equals(ok, false, "failed")
  has("Test failed:", "reported")
  KE.Print("after") -- still alive
  has("after", "alive")
end)

---------------------------------------------------------------------------
-- prices
---------------------------------------------------------------------------

test("a vendor price comes from the best source that has one", function()
  Fresh()
  equals(KE.Prices.Vendor(3372), nil, "nothing known")

  M.itemTree[3372] = { count = 0, everywhere = true, buyPrice = 200 }
  local price, source = KE.Prices.Vendor(3372)
  near(price, 170, "ItemTree's list price, discounted")
  equals(source, "estimate", "its source")

  M.auctionatorVendor[3372] = 36
  price, source = KE.Prices.Vendor(3372)
  equals(price, 36, "Auctionator's merchant record beats the estimate")
  equals(source, "auctionator", "its source")

  KE.db.vendor[3372] = { price = 34 }
  price, source = KE.Prices.Vendor(3372)
  equals(price, 34, "a price recorded here beats both")
  equals(source, "learned", "its source")

  Auctionator = nil
  KE.db.vendor[3372] = nil
  price, source = KE.Prices.Vendor(3372)
  near(price, 170, "without either record, the estimate")
  equals(source, "estimate", "its source")
  lacks("failed", "a missing Auctionator is not an error")
end)

test("ItemTree's list price is an estimate with the reputation discount", function()
  Fresh()
  M.itemTree[3372] = { count = 0, everywhere = true, buyPrice = 200 }
  near(KE.Prices.Vendor(3372), 170, "a 2s list price at Revered")
  M.reaction = 8
  near(KE.Prices.Vendor(3372), 160, "Exalted")
  M.reaction = 6
  near(KE.Prices.Vendor(3372), 180, "Honored")
  M.reaction = 4
  near(KE.Prices.Vendor(3372), 200, "Neutral pays the list price")
  M.reaction = nil
  near(KE.Prices.Vendor(3372), 170, "an unreadable standing assumes Revered")

  KE.db.opts.estimates = false
  equals(KE.Prices.Vendor(3372), nil, "switched off")
end)

test("what vendors do not sell has no estimate", function()
  Fresh()
  M.itemTree[13422] = { count = 0, everywhere = false, buyPrice = 725 }
  equals(KE.Prices.Vendor(13422), nil, "a list price alone is not a vendor")
  M.itemTree[13422].count = 3
  near(KE.Prices.Vendor(13422), 725 * 0.85, "vendors that stock it make it one")
  M.itemTreeReady = false
  equals(KE.Prices.Vendor(13422), nil, "ItemTree not ready yet")
  equals(M.itemTreeRequests, 1, "its data was asked for, once")
end)

test("the discount is read from Stormwind", function()
  Fresh()
  M.reaction = 7
  local factor, reaction, factionID = KE.Prices.DiscountFactor()
  near(factor, 0.85, "Revered")
  equals(reaction, 7, "the reaction")
  equals(factionID, 72, "Stormwind")
end)

test("auction prices come from Auctionator, and only while it is loaded", function()
  Fresh()
  StonescalePrices()
  equals(KE.Prices.Auction(13422), 120, "price")
  equals(KE.Prices.Auction(3371), nil, "never seen")
  M.auction[3372] = 0
  equals(KE.Prices.Auction(3372), nil, "a zero price is no price")
  equals(KE.Prices.HasAuctionator(), true, "loaded")
  Auctionator = nil
  equals(KE.Prices.Auction(13422), nil, "no Auctionator")
  equals(KE.Prices.HasAuctionator(), false, "not loaded")
  lacks("failed", "no error")
end)

test("a merchant visit records exact unit prices, packs included", function()
  Fresh()
  M.auctionatorVendor[3372] = 36
  M.merchant = {
    { itemID = 3372, price = 170, stackCount = 5, isPurchasable = true }, -- 5 vials for 1s 70c
    { itemID = 14341, price = 4250, stackCount = 1, isPurchasable = true },
    { itemID = 13422, price = 100, stackCount = 1, isPurchasable = false },
    { itemID = 2320, price = 100, stackCount = 1, isPurchasable = true, hasExtendedCost = true },
    { itemID = 2321, price = 100, stackCount = 1, isPurchasable = true, currencyID = 81 },
    { itemID = 2324, price = 100, stackCount = 1, isPurchasable = true, spellID = 818 },
    { spellID = 123, price = 500, stackCount = 1, isPurchasable = true },
  }
  M.FireEvent("MERCHANT_SHOW")
  near(KE.db.vendor[3372].price, 34, "the 5-pack is 34c a vial, what a Revered character pays")
  near(KE.db.vendor[14341].price, 4250, "a single item")
  equals(KE.db.vendor[13422], nil, "not purchasable")
  equals(KE.db.vendor[2320], nil, "an extended cost")
  equals(KE.db.vendor[2321], nil, "another currency")
  equals(KE.db.vendor[2324], nil, "a spell")
  has("Learned 2 vendor prices at this merchant.", "one message")
  local price, source = KE.Prices.Vendor(3372)
  near(price, 34, "it beats Auctionator's older record")
  equals(source, "learned", "source")

  M.Clear()
  M.merchant[2].price = 4000
  M.FireEvent("MERCHANT_UPDATE")
  M.FireEvent("MERCHANT_UPDATE")
  near(KE.db.vendor[14341].price, 4000, "the change is recorded")
  equals(#M.printed, 0, "but this visit already had its message")

  M.merchant[2].price = 3900 -- and the price has moved again by the next visit
  M.FireEvent("MERCHANT_SHOW")
  has("Updated 1 vendor price at this merchant.", "a changed price, said on the next visit")
  equals(#M.printed, 1, "said once")

  M.Clear()
  M.FireEvent("MERCHANT_SHOW")
  equals(#M.printed, 0, "nothing new, nothing said")
  lacks("failed", "no error")
end)

test("a merchant is read the older way when the newer call is missing", function()
  Fresh()
  C_MerchantFrame = nil
  M.merchant = { { itemID = 3372, price = 170, stackCount = 5, isPurchasable = true } }
  GetMerchantItemInfo = function(index)
    local slot = M.merchant[index]
    return "Leaded Vial", nil, slot.price, slot.stackCount, -1, slot.isPurchasable, false
  end
  KE.Prices.ScanMerchant("MERCHANT_SHOW")
  near(KE.db.vendor[3372].price, 34, "unit price")

  GetMerchantItemInfo, GetMerchantItemID = nil, nil
  KE.Prices.ScanMerchant("MERCHANT_SHOW")
  lacks("failed", "a client without the calls is no error")
  C_MerchantFrame, GetMerchantItemID, GetMerchantItemInfo = merchantFrame, merchantItemID, nil
end)

test("recorded prices can be forgotten", function()
  Fresh()
  KE.db.vendor[3372] = { price = 34 }
  KE.db.vendor[14341] = { price = 4250 }
  KE.Prices.Forget("item:3372::::::::5:::::")
  equals(KE.db.vendor[3372], nil, "by link")
  equals(KE.db.vendor[14341] ~= nil, true, "the other stays")
  KE.Prices.Forget("14341")
  equals(KE.db.vendor[14341], nil, "by id")
  KE.db.vendor[3372] = { price = 34 }
  KE.Prices.Forget("all")
  equals(next(KE.db.vendor), nil, "all")
  KE.Prices.Forget("")
  has("Usage: /korwineconomy forget", "usage")
end)

---------------------------------------------------------------------------
-- one craft
---------------------------------------------------------------------------

test("one craft: its cost, both profits and every buy-below price", function()
  Fresh()
  StonescalePrices()
  local result = KE.Recipe.Analyze(3471)
  equals(result.recipeID, 3471, "recipe")
  equals(result.name, "Stonescale Oil", "name")
  equals(result.quantity, 2, "two oils a craft")
  equals(result.complete, true, "priced")
  equals(result.pending, false, "nothing loading")
  near(result.cost, 156, "the eel at 1s 20c, the vial at 36c")
  near(result.vendorRevenue, 250, "two oils at 1s 25c")
  near(result.vendorProfit, 94, "profit if sold to a vendor")
  near(result.ahRevenue, 456, "two oils at 2s 40c, less the 5% cut")
  near(result.ahProfit, 300, "profit if sold at auction")

  local eel, vial = result.reagents[1], result.reagents[2]
  equals(eel.source, "auction", "the eel comes from the auction house")
  near(eel.breakEvenVendor, 214, "eel: 2s 50c less the vial")
  near(eel.breakEvenAH, 420, "eel, for a sale at auction")
  equals(vial.source, "auctionator", "the vial comes from a vendor, by Auctionator's record")
  near(vial.vendor, 36, "its vendor price")
  near(vial.auction, 50, "its auction price")
  near(vial.breakEvenVendor, 130, "vial: 2s 50c less the eel")
  near(vial.breakEvenAH, 336, "vial, for a sale at auction")
  equals(result.output.itemID, 13423, "output")
  equals(result.output.name, "Stonescale Oil", "output name")
end)

test("each reagent is priced wherever it is cheaper", function()
  Fresh()
  StonescalePrices()
  M.auction[3372] = 20
  local result = KE.Recipe.Analyze(3471)
  near(result.cost, 140, "a 20c vial on the auction house")
  equals(result.reagents[2].source, "auction", "source")
  near(result.vendorProfit, 110, "vendor profit")
  near(result.reagents[2].breakEvenVendor, 130, "the limit is the same either way")

  M.auction[3372] = 36 -- a tie goes to the vendor, the surer buy
  result = KE.Recipe.Analyze(3471)
  equals(result.reagents[2].source, "auctionator", "a tie keeps the vendor")
end)

test("the price recorded here beats both of Auctionator's", function()
  Fresh()
  StonescalePrices()
  KE.db.vendor[3372] = { price = 34 }
  local result = KE.Recipe.Analyze(3471)
  near(result.cost, 154, "the vial at 34c")
  near(result.vendorProfit, 96, "vendor profit")
  near(result.reagents[1].breakEvenVendor, 216, "eel: 2s 16c")
end)

test("a reagent without any price leaves the craft unpriced", function()
  Fresh()
  StonescalePrices()
  M.auction[13422] = nil
  local result = KE.Recipe.Analyze(3471)
  equals(result.complete, false, "not priced")
  equals(result.cost, nil, "no cost")
  equals(result.vendorProfit, nil, "no vendor profit")
  equals(result.ahProfit, nil, "no auction profit")
  equals(#result.missing, 1, "one reagent is the reason")
  equals(result.missing[1].name, "Stonescale Eel", "the eel")
  equals(result.reagents[1].price, nil, "unpriced")
  equals(result.reagents[2].breakEvenVendor, nil, "so no buy-below price either")
end)

test("what no vendor buys has no vendor profit", function()
  Fresh()
  KE.db.vendor[3372] = { price = 34 }
  M.auction[90005] = 500
  local result = KE.Recipe.Analyze(70005)
  equals(result.complete, true, "priced")
  equals(result.vendorRevenue, nil, "no vendor revenue")
  equals(result.vendorProfit, nil, "no vendor profit")
  near(result.ahProfit, 500 * 0.95 - 34, "the auction profit still")
end)

test("details the client is still fetching leave the craft pending", function()
  Fresh()
  StonescalePrices()
  M.items[13422].lazy = true
  equals(KE.Recipe.ItemInfo(13422), nil, "not here yet")
  local result = KE.Recipe.Analyze(3471)
  equals(result.pending, true, "pending")
  equals(result.reagents[1].name, "item 13422", "a name meanwhile")
  M.LoadLazyItems()
  result = KE.Recipe.Analyze(3471)
  equals(result.pending, false, "arrived")
  equals(result.reagents[1].name, "Stonescale Eel", "its name")
end)

test("an enchant makes no item, so there is nothing to sell", function()
  Fresh()
  local result = KE.Recipe.Analyze(7418)
  equals(result.output, nil, "no output")
  equals(result.vendorProfit, nil, "no vendor profit")
end)

test("optional, finishing and currency slots cost nothing", function()
  Fresh()
  M.recipes[70006] = { name = "Test", schematic = {
    recipeID = 70006, name = "Test", quantityMin = 1, outputItemID = 13423,
    reagentSlotSchematics = {
      { reagentType = 0, quantityRequired = 1, reagents = { { itemID = 3372 } } },
      { reagentType = 1, quantityRequired = 1, reagents = { { itemID = 13422 } } }, -- optional
      { reagentType = 2, quantityRequired = 1, reagents = { { itemID = 13422 } } }, -- finishing
      { reagentType = 0, quantityRequired = 1, reagents = { { currencyID = 61 } } }, -- a currency
      { reagentType = 0, quantityRequired = 0, reagents = { { itemID = 13422 } } },
    },
  } }
  KE.db.vendor[3372] = { price = 34 }
  M.auction[13422] = 120
  local result = KE.Recipe.Analyze(70006)
  equals(#result.reagents, 1, "one reagent is charged")
  near(result.cost, 34, "its price")
  near(result.vendorProfit, 125 - 34, "vendor profit, for the one oil it makes")
end)

test("of two reagents that fill a slot, the cheaper is priced", function()
  Fresh()
  M.DefineItem(90001, "Black Vial", 10)
  M.recipes[70007] = { name = "Test", schematic = {
    recipeID = 70007, name = "Test", quantityMin = 1, outputItemID = 13423,
    reagentSlotSchematics = {
      { reagentType = 0, quantityRequired = 2, reagents = { { itemID = 90001 }, { itemID = 3372 } } },
    },
  } }
  KE.db.vendor[3372] = { price = 34 }
  KE.db.vendor[90001] = { price = 60 }
  local result = KE.Recipe.Analyze(70007)
  equals(#result.reagents, 1, "one slot")
  equals(result.reagents[1].itemID, 3372, "the cheaper vial")
  equals(result.reagents[1].qty, 2, "two of them")
  near(result.cost, 68, "cost")
  near(result.reagents[1].breakEvenVendor, 62.5, "per vial, both at that price")
end)

test("a craft that needs nothing costs nothing", function()
  Fresh()
  M.recipes[70008] = { name = "Test", schematic = M.Schematic(70008, "Test", 13423, 1) }
  local result = KE.Recipe.Analyze(70008)
  near(result.cost, 0, "cost")
  near(result.vendorProfit, 125, "the whole sale of the one oil it makes")
end)

test("an unknown recipe has no analysis", function()
  Fresh()
  equals(KE.Recipe.Analyze(99001), nil, "no schematic")
  lacks("failed", "no error")
end)

---------------------------------------------------------------------------
-- the known recipes: the open profession
---------------------------------------------------------------------------

test("the open profession's learned recipes are read", function()
  Fresh()
  M.recipes[70999] = { name = "Not Yet Learned", learned = false, schematic = M.Schematic(70999, "Not Yet Learned", 13423, 1) }
  M.recipes[70998] = { name = "Internal", isDummyRecipe = true, schematic = M.Schematic(70998, "Internal", 13423, 1) }
  M.Professions({ "Alchemy", 171, { 3471, 70999, 70998, 70005, 3471 } })
  local open = KE.Recipe.OpenProfession()
  equals(open.skillLineID, 171, "skill line")
  equals(open.name, "Alchemy", "name")
  equals(IDs(open.recipeIDs), "3471,70005", "the learned ones, neither unlearned nor dummy, none twice")
  equals(open.filtered, false, "read unfiltered")
end)

test("a gathering entry is no craft, and is left out", function()
  Fresh()
  -- In game, Herbalism and Fishing each hold one learned entry. It buys nothing, and what
  -- turns up is the game's choosing, so it has no place in a list of what a craft earns.
  M.recipes[70997] = { name = "Herb Gathering", isGatheringRecipe = true, schematic = M.Schematic(70997, "Herb Gathering", 13423, 1) }
  M.Professions({ "Alchemy", 171, { 3471, 70997 } })
  equals(IDs(KE.Recipe.OpenProfession().recipeIDs), "3471", "only the craft is read")
  equals(IDs(KE.Recipe.Known()), "3471", "so the report never sees the other")
end)

test("nothing of the character's own open, nothing read", function()
  Fresh()
  Alchemist({ 3471 })
  M.baseProfession = nil
  equals(KE.Recipe.OpenProfession(), nil, "the window is closed")

  M.baseProfession = { professionID = 171, professionName = "Alchemy" }
  M.dataSourceChanging = true
  equals(KE.Recipe.OpenProfession(), nil, "the list is still being rebuilt")
  M.dataSourceChanging = false

  for _, flag in ipairs({ "npcCrafting", "tradeSkillGuild", "tradeSkillLinked" }) do
    M[flag] = true
    equals(KE.Recipe.OpenProfession(), nil, flag .. " is someone else's list")
    M[flag] = false
  end
  equals(KE.Recipe.OpenProfession() ~= nil, true, "her own again")
end)

test("with only the window's own filtered list to go by, it is read and said so", function()
  Fresh()
  Alchemist()
  C_TradeSkillUI.GetAllRecipeIDs = nil
  local open = KE.Recipe.OpenProfession()
  equals(open.filtered, true, "filtered")
  equals(#open.recipeIDs, 3, "read all the same")
  C_TradeSkillUI.GetAllRecipeIDs, C_TradeSkillUI.GetFilteredRecipeIDs = nil, nil
  equals(KE.Recipe.OpenProfession(), nil, "no way to read it")
  C_TradeSkillUI.GetAllRecipeIDs, C_TradeSkillUI.GetFilteredRecipeIDs = getAllRecipeIDs, getFilteredRecipeIDs
end)

---------------------------------------------------------------------------
-- the known recipes: every profession the add-on has seen
---------------------------------------------------------------------------

test("an open profession is remembered when its window is announced", function()
  Fresh()
  Alchemist()
  equals(Remembered()[171], nil, "nothing before a window is announced")
  M.FireEvent("TRADE_SKILL_SHOW")
  M.FireEvent("TRADE_SKILL_LIST_UPDATE")
  M.RunTimers() -- a burst: both reads fall due, and only the last one reads
  equals(Remembered()[171].name, "Alchemy", "remembered")
  equals(IDs(Remembered()[171].ids), "3471,70005,7418", "with its recipes")
  equals(Remembered()[171].time, M.now, "and when")

  M.professionLists[171] = {} -- a list that has not arrived yet
  M.FireEvent("TRADE_SKILL_LIST_UPDATE")
  M.RunTimers()
  equals(#Remembered()[171].ids, 3, "an empty list never replaces a remembered one")

  M.dataSourceChanging = true
  M.professionLists[171] = { 3471 }
  M.FireEvent("TRADE_SKILL_LIST_UPDATE")
  M.RunTimers()
  equals(#Remembered()[171].ids, 3, "not read while the list is being rebuilt")
  M.dataSourceChanging = false
  M.RunTimers()
  equals(IDs(Remembered()[171].ids), "3471", "read once it has settled")
  lacks("failed", "no error")
end)

test("someone else's profession window is not remembered", function()
  Fresh()
  Alchemist()
  M.tradeSkillLinked = true
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunAllTimers()
  equals(Remembered()[171], nil, "a linked list is someone else's")
  M.tradeSkillLinked = false
  M.FireEvent("TRADE_SKILL_LIST_UPDATE")
  M.RunTimers()
  equals(Remembered()[171] ~= nil, true, "her own is")
end)

test("a recipe learned later is in the next reading", function()
  Fresh()
  Alchemist({ 3471 })
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunTimers()
  equals(IDs(Remembered()[171].ids), "3471", "first reading")
  M.professionLists[171] = { 3471, 70021 }
  M.FireEvent("NEW_RECIPE_LEARNED")
  M.RunTimers()
  equals(IDs(Remembered()[171].ids), "3471,70021", "read again")
end)

test("the report draws on the open profession and the remembered ones", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471, 70005 } }, { "Cooking", 185, { 70021, 3471 } })
  Remembered()[185] = { name = "Cooking", ids = { 70021, 3471 } } -- cooking read earlier
  local known = KE.Recipe.Known()
  equals(IDs(known), "3471,70005,70021", "the open one first, then the others; nothing twice")
  equals(known[1].profession, "Alchemy", "named by the open profession")
  equals(known[3].profession, "Cooking", "named by what was remembered")

  -- the window closed, and alchemy was only ever open, never announced: its recipes are gone
  M.baseProfession, M.visibleLists[171] = nil, nil
  known = KE.Recipe.Known()
  equals(IDs(known), "70021,3471", "but the remembered profession still serves")
  equals(known[2].profession, "Cooking", "with its name")

  -- someone else's profession window open: her own remembered ones still serve
  M.baseProfession, M.visibleLists[171], M.tradeSkillLinked = { professionID = 171, professionName = "Alchemy" }, true, true
  equals(IDs(KE.Recipe.Known()), "70021,3471", "a linked list is not hers")

  -- and her own alchemy joins in once it has been read
  Remembered()[171] = { name = "Alchemy", ids = { 3471, 70005 } }
  equals(IDs(KE.Recipe.Known()), "3471,70005,70021", "both professions, nothing twice")
end)

test("the character's professions come from the spell book", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } }, { "Tailoring", 197, { 1 } })
  local found = KE.Recipe.CharacterProfessions()
  equals(#found, 2, "two professions")
  equals(found[1].name, "Alchemy", "first")
  equals(found[1].skillLineID, 171, "its skill line")
  equals(found[2].name, "Tailoring", "second")

  -- Their spell book indices are 4 and 5, not their positions 1 and 2: what the game answered
  -- goes to the log when asked (debug api), so that this is never a guess.
  M.Clear()
  KE.Report.DescribeClient()
  local log = table.concat(KE.db.log, "\n")
  for _, expected in ipairs({
    "spell book: GetProfessions() = [4, 5, nil, nil, nil]",
    "spell book: position 1 is index 4: Alchemy, skill line 171",
    "spell book: position 2 is index 5: Tailoring, skill line 197",
  }) do
    if not log:find(expected, 1, true) then
      Fail("the log lacks " .. expected .. ". It says:\n" .. log)
    end
  end

  -- A profession she lacks leaves a gap: First Aid alone is third by position, index 3 all the
  -- same. (In game this was the one profession a scan found, at index 3 = its position.)
  Fresh()
  M.Professions(nil, nil, { "First Aid", 129, { 7453 } })
  found = KE.Recipe.CharacterProfessions()
  equals(#found, 1, "one profession")
  equals(found[1].name, "First Aid", "the one she has")
  equals(found[1].skillLineID, 129, "its skill line")

  M.professionSlots = {} -- nothing in the spell book: the documented calls are the fallback
  M.documentedSkillLines = { 171, 185 }
  M.documentedProfessions = {
    [171] = { professionID = 171, professionName = "Alchemy", skillLevel = 150 },
    [185] = { professionID = 185, professionName = "Cooking", skillLevel = 0 },
  }
  found = KE.Recipe.CharacterProfessions()
  equals(#found, 1, "only the one with skill")
  equals(found[1].name, "Alchemy", "its name")

  M.documentedSkillLines = {}
  equals(#KE.Recipe.CharacterProfessions(), 0, "nothing at all")
end)

test("a client that answers nothing finds nothing, quietly", function()
  Fresh()
  equals(#KE.Recipe.Known(), 0, "no profession open, none remembered")
  KE.Report.Run("vendor")
  has("No recipes read yet. Open a profession window so the add-on can read its list - it remembers every profession it has seen - or run /korwineconomy scan.", "advice")
  C_TradeSkillUI = nil
  equals(#KE.Recipe.Known(), 0, "no trade skill API")
  equals(KE.Recipe.Analyze(3471), nil, "no analysis")
  equals(#KE.Recipe.CharacterProfessions(), 0, "no professions")
  equals(KE.Recipe.Coverage().open, nil, "nothing open")
  lacks("failed", "no error")
  C_TradeSkillUI = tradeSkill
end)

---------------------------------------------------------------------------
-- the known recipes: without opening a window, if the client allows it
---------------------------------------------------------------------------

test("a documented call that can be trusted lists a profession without its window", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471, 70005, 7418 } })
  M.baseProfession, M.visibleLists[171] = nil, nil -- its window shut, nothing remembered
  M.documentedSpells = { [171] = { 3471, 70005, 7418 } }
  equals(KE.Recipe.Live(171), nil, "nothing before asking")
  equals(KE.Recipe.ProbeWithoutOpening(), true, "every profession is had this way")
  equals(KE.Recipe.Live(171).how, "id 171", "asked for by its skill line")
  equals(IDs(KE.Recipe.Live(171).ids), "3471,70005,7418", "its learned recipes")
  equals(IDs(KE.Recipe.Known()), "3471,70005,7418", "so they are known with no window open")
  local coverage = KE.Recipe.Coverage()
  equals(coverage.read[1].name, "Alchemy", "counted as read")
  equals(coverage.read[1].when, "always", "and always fresh")
  equals(#coverage.missing, 0, "nothing left to read")
  within(table.concat(KE.db.log, "\n"), "without opening: Alchemy (id 171) gives 3 learned recipes, asked by id 171", "logged")
  equals(#M.blocked, 0, "nothing protected was asked")
end)

test("a list is trusted only as far as it is the profession's own learned recipes", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471, 70005, 7418 } })
  M.baseProfession, M.visibleLists[171] = nil, nil
  M.recipes[70999] = { name = "Not Yet Learned", learned = false, schematic = M.Schematic(70999, "Not Yet Learned", 13423, 1) }
  -- a cooking recipe, one not learned, and one of alchemy's
  M.documentedSpells = { [171] = { 70021, 70999, 3471 } }
  KE.Recipe.ProbeWithoutOpening()
  equals(KE.Recipe.Live(171) ~= nil, true, "trusted")
  equals(IDs(KE.Recipe.Live(171).ids), "3471", "for its own learned recipes only")

  -- a list with nothing of the profession's is not trusted
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } })
  M.baseProfession, M.visibleLists[171] = nil, nil
  M.documentedSpells = { [171] = { 70021 } }
  equals(KE.Recipe.ProbeWithoutOpening(), false, "not had this way")
  equals(KE.Recipe.Live(171), nil, "nothing trusted")
  within(table.concat(KE.db.log, "\n"), "without opening: Alchemy (id 171) gives nothing", "and it is said")
end)

test("a profession is only asked about while its own window is shut", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } }) -- alchemy's window is open
  M.documentedSpells = { [171] = { 3471 } }
  equals(KE.Recipe.ProbeWithoutOpening(), false, "not asked with the window open")
  equals(KE.Recipe.Live(171), nil, "nothing trusted")
  M.baseProfession, M.visibleLists[171] = nil, nil
  equals(KE.Recipe.ProbeWithoutOpening(), true, "asked once it is shut")
  equals(KE.Recipe.AllLive(), true, "and known to be had this way")
end)

test("the question is asked at login, without the player doing anything", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } })
  M.baseProfession, M.visibleLists[171] = nil, nil
  M.documentedSpells = { [171] = { 3471 } }
  M.FireEvent("PLAYER_LOGIN")
  equals(KE.Recipe.Live(171), nil, "not at once")
  M.RunAllTimers()
  equals(KE.Recipe.Live(171) ~= nil, true, "some seconds in")
  equals(#M.blocked, 0, "asking is not protected")
end)

test("while some profession is not had that way, a window opening asks again", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } }, { "Cooking", 185, { 70021 } })
  KE.Report.Scan() -- refused: not in a key press
  M.RunAllTimers()
  equals(KE.Recipe.AllLive(), false, "nothing answered")
  -- the client changes its mind once cooking's data has been loaded by a window
  M.baseProfession, M.visibleLists[185] = { professionID = 185, professionName = "Cooking" }, true
  M.documentedSpells = { [171] = { 3471 } }
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunAllTimers()
  equals(KE.Recipe.Live(171) ~= nil, true, "alchemy is had while cooking is open")
  equals(KE.Recipe.Live(185), nil, "and cooking is not asked about while open")
end)

---------------------------------------------------------------------------
-- the block in the profession window
---------------------------------------------------------------------------

test("the block sits under Auctionator's, and follows it", function()
  local form, block = PaneWith(3471)
  equals(block:GetParent(), form, "a child of the recipe pane")
  equals(block:IsShown(), true, "shown")
  equals(block.lines[1]:GetText(), "Profit if sold to vendor: 94c", "line 1")
  equals(block.lines[2]:GetText(), "Buy below: Stonescale Eel 2s 14c", "line 2")
  equals(block:GetHeight(), 28, "two lines")
  near(block:GetTop(), form.Reagents:GetBottom() - 4, "under the reagents")

  local auctionator = M.ShowAuctionatorBlock(form, 32)
  Select(form, 3471)
  near(block:GetTop(), auctionator:GetBottom() - 4, "under Auctionator's block")
  auctionator:SetHeight(48)
  near(block:GetTop(), auctionator:GetBottom() - 4, "it follows a resize")

  auctionator:Hide()
  Select(form, 3471)
  near(block:GetTop(), form.Reagents:GetBottom() - 4, "back under the reagents")
  form.OptionalReagents:Show()
  Select(form, 3471)
  near(block:GetTop(), form.OptionalReagents:GetBottom() - 4, "under the lowest reagent container")
  lacks("failed", "no error")
end)

test("the lines of the block", function()
  Fresh()
  StonescalePrices()
  local function Lines()
    return KE.Pane.BuildLines(KE.Recipe.Analyze(3471))
  end

  local lines = Lines()
  equals(#lines, 2, "two lines")
  equals(lines[1][1], "Profit if sold to vendor: 94c", "vendor profit")
  equals(lines[1][2], 0.2, "green")
  equals(lines[2][1], "Buy below: Stonescale Eel 2s 14c", "buy below")

  M.auction[13422] = 300
  lines = Lines()
  equals(lines[1][1], "Profit if sold to vendor: -86c", "a loss")
  equals(lines[1][2], 1, "red")
  equals(lines[2][1], "Buy below: Stonescale Eel 2s 14c", "the limit ignores the eel's own price")

  M.auction[13422] = 214
  lines = Lines()
  equals(lines[1][1], "Profit if sold to vendor: 0c", "bought at the limit")
  equals(lines[1][2], 1, "white")

  KE.db.vendor[3372] = { price = 20 }
  M.auction[3372] = nil
  lines = Lines()
  equals(lines[2][1], "Buy below: Stonescale Eel 2s 30c", "a cheaper vial leaves more for the eel")

  KE.db.vendor[3372] = { price = 300 } -- a vial that alone costs more than the oils it fills
  lines = Lines()
  equals(lines[1][1], "Profit if sold to vendor: -2s 64c", "2s 50c less 1s 20c and 3s")
  equals(lines[2][1], "Buy below: Stonescale Eel never", "no eel price would profit")

  M.auction[13422] = nil
  lines = Lines()
  equals(lines[1][1], "Profit if sold to vendor: no price for Stonescale Eel", "an unpriced reagent")
  equals(#lines, 1, "no buy-below line")

  lines = KE.Pane.BuildLines(KE.Recipe.Analyze(70005))
  equals(lines[1][1], "Profit if sold to vendor: vendors do not buy this", "unsellable")
  equals(#lines, 1, "one line")

  KE.db.vendor[3372] = { price = 34 }
  M.recipes[70009] = { name = "Test", schematic = M.Schematic(70009, "Test", 13423, 2, 3372, 1) }
  lines = KE.Pane.BuildLines(KE.Recipe.Analyze(70009))
  equals(lines[1][1], "Profit if sold to vendor: 2s 16c", "nothing bought at auction")
  equals(#lines, 1, "no buy-below line")

  M.items[13422].lazy = true
  KE.Recipe.ForgetItemDetails()
  lines = Lines()
  equals(lines[1][1], "Profit if sold to vendor: ...", "details still loading")
  equals(lines[1][2], 0.65, "grey")
  equals(#lines, 1, "one line")
end)

test("more than two auction reagents are counted, not all named", function()
  Fresh()
  M.DefineItem(90011, "Firefin", 4)
  M.DefineItem(90012, "Blackmouth Oil", 4)
  M.recipes[70010] = { name = "Test", schematic = M.Schematic(70010, "Test", 13423, 2, 13422, 1, 90011, 1, 90012, 1) }
  M.auction[13422], M.auction[90011], M.auction[90012] = 10, 20, 30
  local lines = KE.Pane.BuildLines(KE.Recipe.Analyze(70010))
  equals(lines[1][1], "Profit if sold to vendor: 1s 90c", "2s 50c less 60c")
  equals(lines[2][1], "Buy below: Stonescale Eel 2s, Firefin 2s 10c, ...", "two, then the rest")
end)

test("nothing to sell, nothing to show", function()
  local form = PaneWith(3471)
  Select(form, 7418)
  equals(KE.Pane.block:IsShown(), false, "an enchant hides the block")

  Select(form, 3471)
  equals(KE.Pane.block:IsShown(), true, "shown again")

  ProfessionsFrame:Hide()
  Select(form, 3471)
  equals(KE.Pane.block:IsShown(), false, "a closed window hides it")
  ProfessionsFrame:Show()
  Select(form, 3471)
  equals(KE.Pane.block:IsShown(), true, "an open one shows it")

  KE.Pane.SetEnabled("off")
  M.RunTimers()
  equals(KE.Pane.block:IsShown(), false, "switched off")
  has("The block in the profession window is off.", "said so")
  KE.Pane.SetEnabled("")
  M.RunTimers()
  equals(KE.Pane.block:IsShown(), true, "switched back on")
end)

test("the tooltip explains the figures", function()
  local _, block = PaneWith(3471)
  block.scripts.OnEnter()
  equals(GameTooltip.shown, true, "shown")
  equals(GameTooltip.owner, block, "owned by the block")
  local text = GameTooltip:Text()
  for _, expected in ipairs({
    "[Stonescale Oil]|h|r",
    "One craft makes 2. A vendor pays 1s 25c each.",
    "[Stonescale Eel]|h|r x1  |  1s 20c",
    "auction 1s 20c; buy below 2s 14c (4s 20c to sell the result at auction)",
    "[Leaded Vial]|h|r x1  |  36c",
    "auction 50c, vendor 36c - the vendor price is used; buy below 1s 30c (3s 36c to sell the result at auction)",
    "Cost to craft  |  1s 56c",
    "Sold to a vendor  |  2s 50c",
    "Profit if sold to vendor  |  |cff1eff10+94c|r",
    "Sold at auction, after the 5% cut  |  4s 56c",
    "Profit if sold at auction  |  |cff1eff10+3s|r",
    "A buy-below price holds while the other reagents keep theirs.",
  }) do
    if not text:find(expected, 1, true) then
      Fail("the tooltip lacks " .. expected .. ". It says:\n" .. text)
    end
  end
  block.scripts.OnLeave()
  equals(GameTooltip.shown, false, "hidden")
end)

test("the tooltip marks an estimated vendor price", function()
  local _, block = PaneWith(3471)
  M.auctionatorVendor[3372], M.auction[3372] = nil, nil -- no price but ItemTree's
  M.itemTree[3372] = { count = 0, everywhere = true, buyPrice = 200 }
  Select(KE.Pane.form, 3471)
  block.scripts.OnEnter()
  local text = GameTooltip:Text()
  -- 2s list price at Revered is 1s 70c; with the eel at 1s 20c the oils sell for 2s 50c
  for _, expected in ipairs({
    "vendor 1s 70c (estimated); buy below 1s 30c (3s 36c to sell the result at auction)",
    "Cost to craft  |  2s 90c",
  }) do
    if not text:find(expected, 1, true) then
      Fail("the tooltip lacks " .. expected .. ". It says:\n" .. text)
    end
  end
  equals(KE.Pane.block.lines[1]:GetText(), "Profit if sold to vendor: -40c", "the block uses the estimate")

  M.auction[3372] = 200 -- the estimate is still the cheaper, so it is the one used
  Select(KE.Pane.form, 3471)
  block.scripts.OnEnter()
  text = GameTooltip:Text()
  if not text:find("auction 2s, vendor 1s 70c (estimated) - the estimated vendor price is used", 1, true) then
    Fail("the tooltip should say which price is used. It says:\n" .. text)
  end
end)

test("the tooltip names a reagent that has no price", function()
  local _, block = PaneWith(3471)
  M.auction[13422] = nil
  Select(KE.Pane.form, 3471)
  block.scripts.OnEnter()
  local text = GameTooltip:Text()
  for _, expected in ipairs({
    "[Stonescale Eel]|h|r x1  |  no price",
    "Cost to craft  |  incomplete",
    "No auction or vendor price for Stonescale Eel",
    "Profit if sold to vendor  |  ?",
  }) do
    if not text:find(expected, 1, true) then
      Fail("the tooltip lacks " .. expected .. ". It says:\n" .. text)
    end
  end
  if text:find("buy below", 1, true) then
    Fail("there is no buy-below price without a cost.\n" .. text)
  end
end)

test("Blizzard's events keep the block current", function()
  Fresh()
  local _, form = M.OpenProfessions()
  StonescalePrices()
  M.FireEvent("ADDON_LOADED", "Blizzard_Professions")
  equals(KE.Pane.form, form, "hooked as the profession add-on loads")

  form:Init({ recipeID = 3471 }) -- Blizzard's own call, without our hook
  equals(KE.Pane.block:IsShown(), false, "not yet: the refresh waits a moment")
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunTimers()
  equals(KE.Pane.block.lines[1]:GetText(), "Profit if sold to vendor: 94c", "shown by the event")

  M.items[13422].lazy = true
  KE.Recipe.ForgetItemDetails()
  Select(form, 3471)
  equals(KE.Pane.block.lines[1]:GetText(), "Profit if sold to vendor: ...", "waiting for details")
  M.LoadLazyItems()
  M.FireEvent("GET_ITEM_INFO_RECEIVED", 13422)
  equals(KE.Pane.block.lines[1]:GetText(), "Profit if sold to vendor: ...", "not before the refresh")
  M.RunTimers()
  equals(KE.Pane.block.lines[1]:GetText(), "Profit if sold to vendor: 94c", "the details arrived")
  lacks("failed", "no error")
end)

test("a fresh Auctionator scan refreshes the block", function()
  PaneWith(3471)
  M.FireEvent("PLAYER_LOGIN")
  M.auction[13422] = 10
  M.AuctionatorScan()
  equals(KE.Pane.block.lines[1]:GetText(), "Profit if sold to vendor: 94c", "not before the refresh")
  M.RunTimers()
  equals(KE.Pane.block.lines[1]:GetText(), "Profit if sold to vendor: 2s 04c", "the eel at 10c")
  M.CloseProfessions()
end)

---------------------------------------------------------------------------
-- the report
---------------------------------------------------------------------------

test("the report ranks the known recipes", function()
  Fresh()
  Alchemist()
  StonescalePrices()
  M.auction[90005] = 500

  KE.Report.Run("vendor")
  has("Known recipes by profit if sold to a vendor. One craft each, reagents at the cheaper of auction and vendor price:", "title")
  has("+94c  [Stonescale Oil] x2  cost 1s 56c  auction +3s  buy below Stonescale Eel 2s 14c  (Alchemy)", "the row")
  has("1 recipe left out for lack of a price; /korwineconomy all lists them.", "the unsellable one")
  lacks("Enchant Bracer", "an enchant is not listed")

  M.Clear()
  KE.Report.Run("ah")
  has("Known recipes by profit if sold at auction.", "title")
  has("+4s 39c  [Bolt of Cloth] x1  cost 36c  vendor ?", "first, at 4s 75c less the cut and the vial")
  has("+3s  [Stonescale Oil] x2  cost 1s 56c  vendor +94c  buy below Stonescale Eel 4s 20c", "second")
  lacks("left out", "everything is ranked")

  M.DefineItem(90022, "Ghost Dye", 10)
  M.DefineItem(90023, "Ghost Mushroom", 2)
  M.recipes[70022] = { name = "Ghost Dye", schematic = M.Schematic(70022, "Ghost Dye", 90022, 1, 90023, 1, 3372, 1) }
  M.professionLists[171] = { 3471, 70005, 7418, 70022 }
  M.Clear()
  KE.Report.Run("best", true)
  has("Known recipes by profit, sold to a vendor or at auction.", "title")
  has("+4s 39c  [Bolt of Cloth] x1  cost 36c  vendor ?, auction +4s 39c", "first: an auction profit alone still ranks")
  has("+3s  [Stonescale Oil] x2  cost 1s 56c  vendor +94c, auction +3s  buy below Stonescale Eel 2s 14c", "second")

  M.Clear()
  KE.Report.Run("vendor", true)
  has("unpriced: [Bolt of Cloth] x1 - vendors do not buy it", "why the cloth has no vendor figure")
  has("unpriced: [Ghost Dye] x1 - no auction or vendor price for Ghost Mushroom", "and why the dye has none")
end)

test("the report says which professions it draws on, and which were never read", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471, 70005, 7418 } }, { "Tailoring", 197, { 1 } })
  Remembered()[185] = { name = "Cooking", ids = { 70021 }, time = M.now - 300 }
  local coverage = KE.Recipe.Coverage()
  equals(coverage.read[1].name, "Alchemy", "first by name")
  equals(coverage.read[1].when, "open now", "it is open")
  equals(coverage.read[2].name, "Cooking", "second")
  equals(coverage.read[2].when, "5 minutes ago", "read earlier")
  equals(coverage.missing[1].name, "Tailoring", "never read")
  StonescalePrices()
  KE.Report.Run("vendor")
  has("Recipes from: Alchemy (open now), Cooking (5 minutes ago). Not read yet: Tailoring - open their windows once, or run /korwineconomy scan.", "the coverage line")
end)

test("with every profession accounted for, the coverage line has nothing to ask", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } }, { "Cooking", 185, { 70021 } })
  Remembered()[185] = { name = "Cooking", ids = { 70021 }, time = M.now - 30 }
  KE.Report.Run("vendor")
  has("Recipes from: Alchemy (open now), Cooking (just now).", "the coverage line")
  lacks("Not read yet", "nothing missing")
end)

test("the report waits for item details it does not have yet", function()
  Fresh()
  Alchemist()
  StonescalePrices()
  M.items[13422].lazy = true
  KE.Report.Run("vendor")
  has("Loading item details for 1 recipe...", "waits")
  lacks("Known recipes by", "no report yet")
  equals(#M.timers, 1, "a retry is on its way")
  M.LoadLazyItems()
  M.RunTimers()
  has("Known recipes by profit if sold to a vendor", "the report")
  has("+94c", "with the recipe")
  equals(#M.timers, 0, "and no more waiting")
end)

test("the report gives up waiting after two tries", function()
  Fresh()
  Alchemist()
  StonescalePrices()
  M.items[13422].lazy = true
  KE.Report.Run("vendor")
  M.RunTimers()
  M.RunTimers()
  has("Known recipes by profit if sold to a vendor", "printed")
  lacks("[Stonescale Oil] x2", "without the recipe whose details never came")
  equals(#M.timers, 0, "no retry left")
end)

test("the report shows as many rows as asked, and all of them on request", function()
  Fresh()
  Alchemist({ 3471, 70021 })
  StonescalePrices()
  KE.db.vendor[3372] = { price = 34 }
  KE.db.opts.rows = 1
  KE.Report.Run("vendor")
  has("+96c  [Stonescale Oil] x2  cost 1s 54c  auction +3s 02c  buy below Stonescale Eel 2s 16c", "the best one")
  has("... and 1 more. /korwineconomy all lists every one of them.", "the rest is counted")
  lacks("[Minor Healing Potion]", "not the second")

  M.Clear()
  SlashCmdList.KORWINECONOMY("all")
  has("Known recipes by profit, sold to a vendor or at auction.", "every ranked recipe, by the better profit")
  has("+3s 02c  [Stonescale Oil] x2  cost 1s 54c  vendor +96c, auction +3s 02c", "the first")
  has("-24c  [Minor Healing Potion] x1  cost 34c  vendor -24c, auction ?", "and a loss, not cut off at one row")
  lacks("more.", "nothing left out")
end)

test("without Auctionator, the report says so", function()
  Fresh()
  Alchemist({ 3471, 70021 })
  KE.db.vendor[3372] = { price = 34 }
  Auctionator = nil
  KE.Report.Run("vendor")
  has("Auctionator is not loaded, so there are no auction prices.", "said in the title")
  has("-24c  [Minor Healing Potion] x1  cost 34c  auction ?", "priced from the vendor alone")
  has("1 recipe left out for lack of a price", "the eel cannot be priced")
end)

---------------------------------------------------------------------------
-- opening the professions: the scan
---------------------------------------------------------------------------

test("a scan reads what is open, and opens the next profession not read yet", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471, 70005, 7418 } }, { "Cooking", 185, { 70021 } })
  StonescalePrices()
  M.Command("scan")
  has("Alchemy: 3 learned recipes.", "what is open is read at once")
  has("Opening Cooking; its recipes are read as its list arrives.", "the first one not read is opened")
  equals(#M.opened, 1, "one open per key press: the client refuses the rest")
  equals(M.opened[1], 185, "cooking")
  equals(#M.blocked, 0, "nothing was refused")
  equals(M.closed, 0, "and nothing of hers was closed")
  M.RunAllTimers()
  has("Cooking: 1 learned recipe.", "and read once its list had arrived")
  has("Known recipes by profit if sold to a vendor", "then the report")
  has("[Minor Healing Potion] x1", "with cooking's recipe")
  has("Recipes from: Alchemy (just now), Cooking (open now).", "both accounted for, and the window left where it is")

  M.Clear()
  M.Command("scan")
  has("Every profession has been read: Alchemy, Cooking.", "nothing left to open")
  equals(#M.opened, 1, "so nothing more was")
  has("Known recipes by profit", "and the report")
  equals(#M.blocked, 0, "nothing refused all along")
end)

test("a scan names what is still to read", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } }, { "Cooking", 185, { 70021 } }, { "Tailoring", 197, { 1 } })
  M.Command("scan")
  has("Opening Cooking; its recipes are read as its list arrives. Still to read: Tailoring - run /korwineconomy scan again for the next.", "the rest")
  M.RunAllTimers()
  M.Command("scan")
  has("Opening Tailoring;", "the next one, on the next key press")
  has("Opening Tailoring; its recipes are read as its list arrives.", "with nothing left to name")
  equals(#M.opened, 2, "one at a time")
  equals(M.opened[2], 197, "tailoring")
end)

test("a scan never opens a profession outside a key press", function()
  -- In game (v1.0.3, v1.0.4): every OpenTradeSkill from a timer was refused, and the client
  -- reported it in chat: the "interface problem" the owner kept seeing.
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } }, { "Cooking", 185, { 70021 } })
  KE.Report.Scan() -- as a timer or an event would call it: no key press
  equals(#M.blocked, 1, "the client refuses it")
  M.RunAllTimers()
  has("AddOn 'KorwinEconomy' tried to call the protected function 'C_TradeSkillUI:OpenTradeSkill'.", "and says so, in chat")
  has("The window is not on Cooking: open its window yourself and it is read.", "and the add-on owns up")
  local log = table.concat(KE.db.log, "\n")
  if not log:find("ADDON_ACTION_BLOCKED: KorwinEconomy tried to call C_TradeSkillUI:OpenTradeSkill", 1, true) then
    Fail("the refusal should be in the log. It says:\n" .. log)
  end

  -- what the add-on runs when the command is typed: the open, in the key press itself
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } }, { "Cooking", 185, { 70021 } })
  M.Command("scan")
  M.RunAllTimers()
  M.Command("scan")
  equals(#M.blocked, 0, "nothing refused")
  equals(#M.opened, 1, "and one opened")
end)

test("a scan will not open anything in combat", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } }, { "Cooking", 185, { 70021 } })
  M.inCombat = true
  M.Command("scan")
  has("Not in combat: a profession's window cannot be opened then.", "said")
  equals(#M.opened, 0, "nothing opened")
  equals(#M.blocked, 0, "nothing refused")
  M.inCombat = false
end)

test("a scan says when the client will not open a profession", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } }, { "Fishing", 356 })
  M.Command("scan")
  has("Fishing: the client would not open it. Open its window yourself and it is read. Not read yet: Fishing.", "said")
  equals(#M.timers, 0, "nothing is left waiting")
end)

test("a scan's look back never hangs on an error", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } }, { "Cooking", 185, { 70021 } })
  M.Command("scan")
  local look = KE.Recipe.OpenProfession
  KE.Recipe.OpenProfession = function()
    error("bang")
  end
  M.RunAllTimers()
  has("Scan failed:", "reported")
  if not table.concat(KE.db.log, "\n"):find("Scan failed:", 1, true) then
    Fail("the error should be in the log")
  end
  KE.Recipe.OpenProfession = look
end)

test("the log keeps what a scan did", function()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471 } }, { "Cooking", 185, { 70021 } })
  M.Command("scan")
  M.RunAllTimers()
  local log = table.concat(KE.db.log, "\n")
  for _, expected in ipairs({
    "remembered Alchemy (id 171): 1 learned recipes",
    "scan: OpenTradeSkill(185) for Cooking -> true",
    "remembered Cooking (id 185): 1 learned recipes",
  }) do
    if not log:find(expected, 1, true) then
      Fail("the log lacks " .. expected .. ". It says:\n" .. log)
    end
  end
  if not KE.db.log[1]:match("^%d%d:%d%d:%d%d%s+0%.636 ") then
    Fail("log lines should carry the wall-clock second and the seconds since the client started. The first is: "
      .. tostring(KE.db.log[1]))
  end

  M.Clear()
  KE.Report.ShowLog()
  has("scan: OpenTradeSkill(185) for Cooking -> true", "printed on request")
  has("The last ", "says how many")
end)


test("the log keeps to its size, and can be emptied", function()
  Fresh()
  KE.Report.ShowLog()
  has("The log is empty.", "empty")
  for index = 1, 250 do
    KE.Log("line %d", index)
  end
  equals(#KE.db.log, KE.LOG_SIZE, "no longer than that")
  equals(KE.db.log[1]:match(" line (%d+)$"), "51", "the oldest are dropped")
  M.Clear()
  KE.Report.ShowLog(true)
  has("Log cleared.", "cleared")
  equals(#KE.db.log, 0, "empty again")
end)



---------------------------------------------------------------------------
-- the minimap button and the panel
---------------------------------------------------------------------------

-- an alchemist and a cook, the cook not read yet, logged in: the minimap button
local function LoginAndOpen()
  Fresh()
  M.Professions({ "Alchemy", 171, { 3471, 70005, 7418 } }, { "Cooking", 185, { 70021 } })
  StonescalePrices()
  M.FireEvent("PLAYER_LOGIN")
  return KE.Panel.minimap
end

-- both professions read, the panel open
local function PanelWithBoth()
  local button = LoginAndOpen()
  M.Command("scan")
  M.RunAllTimers()
  M.Click(button)
  return KE.Panel.frame
end

test("a button sits on the minimap after login, and opens the report", function()
  local button = LoginAndOpen()
  equals(button ~= nil, true, "made at login")
  equals(button:GetParent(), Minimap, "on the minimap")
  equals(button:IsShown(), true, "shown")
  equals(button:GetPoint(1), "CENTER", "pinned to it")
  equals(KE.Panel.frame, nil, "no panel until asked")
  equals(#M.blocked, 0, "and nothing protected asked for")

  M.Click(button)
  local panel = KE.Panel.frame
  equals(panel ~= nil and panel:IsShown(), true, "the panel opens")
  equals(panel.rows[1].rank:GetText(), "1.", "the best recipe first")
  within(panel.rows[1].name:GetText(), "[Stonescale Oil]|h|r x2 |cff808080(Alchemy)|r", "its link, what a craft makes, its profession")
  equals(panel.rows[1].vendor:GetText(), "|cff1eff10+94c|r", "sold to a vendor")
  equals(panel.rows[1].auction:GetText(), "|cff1eff10+3s|r", "sold at auction")
  equals(panel.rows[1].buy:GetText(), "Stonescale Eel 2s 14c", "what to pay below")
  equals(panel.rows[2]:IsShown(), false, "one recipe priced so far")
  equals(panel.page:GetText(), "1-1 of 1", "the count")
  equals(panel.read:GetText(), "Read next: Cooking (1 to go)", "the button names the next profession")
  within(panel.status:GetText(), "Recipes from: Alchemy (open now). Not read yet: Cooking.", "what the list draws on")
  equals(table.concat(UISpecialFrames, ","), "KorwinEconomyPanel", "Escape closes it")
  equals(#M.blocked, 0, "nothing protected asked for")

  M.Click(button)
  equals(panel:IsShown(), false, "closed again by the button")
  M.Click(button)
  equals(panel:IsShown(), true, "and reopened")
end)

test("the panel shows the logo at its top, the name beside it, everything below it", function()
  local panel = PanelWithBoth()
  local logo = panel.logo
  equals(logo ~= nil, true, "a logo on the panel")
  equals(logo:GetTexture(), "Interface\\AddOns\\KorwinEconomy\\Media\\Logo.tga", "the add-on's own picture")
  equals(logo:GetWidth(), 64, "this wide")
  equals(logo:GetHeight(), 64, "this tall")
  local left, top = panel:Position()
  local logoLeft, logoTop = logo:Position()
  near(logoLeft, left + 16, "in the corner")
  near(logoTop, top - 10, "at the top")
  -- the name beside the logo, the version under the name, none of it on the logo
  local titleLeft, titleTop = panel.title:Position()
  equals(panel.title:GetText(), "KorwinEconomy", "the name")
  near(titleLeft, logoLeft + 64 + 12, "the name to the right of the logo")
  near(titleTop, logoTop - 14, "near its top")
  within(panel.version:GetText(), KE.VERSION, "the version")
  local versionLeft, versionTop = panel.version:Position()
  near(versionLeft, titleLeft, "under the name")
  equals(versionTop <= titleTop - 18, true, "below it")
  local logoHeight = logo:GetHeight()
  equals(versionTop - 14 >= logoTop - logoHeight, true, "and within the logo's height")
  -- the rest of the panel starts under the logo and ends above its foot
  local _, statusTop = panel.status:Position()
  equals(statusTop <= logoTop - logoHeight, true, "the status line below the logo")
  near(statusTop, top - 82, "where it was put")
  local _, firstRowTop = panel.rows[1]:Position()
  local _, buttonTop = panel.read:Position()
  equals(firstRowTop < buttonTop - 24, true, "the rows below the buttons")
  equals(panel.rows[14]:GetBottom() > panel.hint:GetTop(), true, "the last row clear of the foot")
  equals(panel:GetHeight(), 490, "tall enough for all of it")
  -- the layout still shows the recipes as before
  within(panel.rows[1].name:GetText(), "[Stonescale Oil]", "the best recipe first")
  equals(panel.page:GetText(), "1-2 of 2", "the count")
end)

test("the .toc tells the add-on list, and CurseForge, what the add-on is", function()
  local meta = {}
  for line in io.lines(ADDON_DIR .. "/KorwinEconomy.toc") do
    local key, value = line:match("^## ([%w%-]+):%s*(.-)%s*$")
    if key then
      meta[key] = value
    end
  end
  equals(meta.Title, "KorwinEconomy", "its name")
  equals(meta.Interface, "16001", "WoW: Forever's interface number")
  equals(meta.Author, "handmade0octopus", "its author")
  equals(meta.Notes ~= nil and meta.Notes ~= "", true, "a line on what it does")
  equals(meta.Version ~= nil and meta.Version ~= "", true, "a version")
  equals(meta.SavedVariables, "KORWIN_ECONOMY_DB", "what it saves")
  equals(meta.OptionalDeps, "Auctionator, ItemTree", "what it uses when they are there")
  -- the picture the add-on list draws beside the name (the client asks for "IconTexture")
  local picture = "Interface\\AddOns\\KorwinEconomy\\Media\\Logo.tga"
  equals(meta.IconTexture, picture, "named")
  equals(PanelWithBoth().logo:GetTexture(), picture, "the same one the panel shows")
  -- and it is there, a TGA every client reads: uncompressed, 32 bits a pixel, square
  local relative = meta.IconTexture and meta.IconTexture:gsub("\\", "/"):match("^Interface/AddOns/KorwinEconomy/(.+)$")
  equals(relative ~= nil, true, "inside the add-on's own folder")
  local file = relative and io.open(ADDON_DIR .. "/" .. relative, "rb")
  if not file then
    Fail("the logo is missing from the folder")
    return
  end
  local data = file:read("*a")
  file:close()
  equals(string.byte(data, 2), 0, "no colour map")
  equals(string.byte(data, 3), 2, "uncompressed true colour")
  local width = string.byte(data, 13) + string.byte(data, 14) * 256
  local height = string.byte(data, 15) + string.byte(data, 16) * 256
  equals(width, height, "square")
  equals(width, 128, "128 wide: sharp at 64, clean at 20")
  equals(string.byte(data, 17), 32, "32 bits a pixel")
  equals(string.byte(data, 18), 8, "all of them alpha, rows from the bottom")
  equals(#data, 18 + width * height * 4, "as long as its pixels")
  -- every file the .toc loads is there too
  for line in io.lines(ADDON_DIR .. "/KorwinEconomy.toc") do
    local listed = line:gsub("\r$", "")
    if listed ~= "" and not listed:match("^#") then
      local handle = io.open(ADDON_DIR .. "/" .. listed, "rb")
      equals(handle ~= nil, true, "the folder holds " .. listed)
      if handle then
        handle:close()
      end
    end
  end
end)

test("the add-on's own files keep to plain ASCII, which the client's fonts all have", function()
  -- A character outside it may be one the game's fonts lack: the arrow characters that were
  -- the scroll buttons' text in 0.9.1 and 0.9.2 came out as empty boxes in game.
  local offenders = {}
  for line in io.lines(ADDON_DIR .. "/KorwinEconomy.toc") do
    local file = line:gsub("\r$", "")
    if file ~= "" and not file:match("^#") then
      local handle = assert(io.open(ADDON_DIR .. "/" .. file, "rb"))
      local number = 0
      for text in handle:lines() do
        number = number + 1
        if text:find("[\128-\255]") then
          offenders[#offenders + 1] = file .. ":" .. number
        end
      end
      handle:close()
    end
  end
  equals(table.concat(offenders, ", "), "", "every file")
end)

test("the scroll buttons wear the client's own page arrows, and carry no text", function()
  local panel = PanelWithBoth()
  -- The four textures the client's page buttons use (Blizzard_SharedXML,
  -- SharedUIPanelTemplates.xml), so these look like the rest of its scroll buttons.
  local up, down = "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-", "Interface\\Buttons\\UI-SpellbookIcon-NextPage-"
  equals(panel.up.normalTexture, up .. "Up", "up, as it lies")
  equals(panel.up.pushedTexture, up .. "Down", "pressed")
  equals(panel.up.disabledTexture, up .. "Disabled", "out of reach")
  equals(panel.up.highlightTexture, "Interface\\Buttons\\UI-Common-MouseHilight", "lit under the mouse")
  equals(panel.down.normalTexture, down .. "Up", "down, as it lies")
  equals(panel.down.pushedTexture, down .. "Down", "pressed")
  equals(panel.down.disabledTexture, down .. "Disabled", "out of reach")
  equals(panel.up:GetText(), "", "no text up")
  equals(panel.down:GetText(), "", "and none down")
  equals(panel.up:GetWidth(), 32, "the client's own size")
  equals(panel.down:GetHeight(), 32, "for both")
  -- one tidy row from the up button to the panel's right edge
  local panelLeft = panel:Position()
  local upLeft = panel.up:Position()
  local pageLeft = panel.page:Position()
  local downLeft = panel.down:Position()
  near(upLeft + 32 + 8, pageLeft, "the count right of up")
  near(pageLeft + 110 + 8, downLeft, "and left of down")
  near(downLeft + 32, panelLeft + 760 - 12, "which ends 12 short of the edge")
  local hintLeft = panel.hint:Position()
  equals(hintLeft + panel.hint:GetWidth() < upLeft, true, "the foot's text stops short of the buttons")
  -- they still do their work, and say what it is
  M.Click(panel.up)
  equals(panel.page:GetText(), "1-2 of 2", "nothing above the first row")
  M.Click(panel.down)
  equals(panel.page:GetText(), "1-2 of 2", "nor below the last")
  panel.up.scripts.OnEnter(panel.up)
  within(GameTooltip:Text(), "Scroll up", "the tooltip")
  panel.up.scripts.OnLeave(panel.up)
  equals(GameTooltip.shown, false, "gone again")
end)

test("the panel has four tabs, and each shows what is its own", function()
  local panel = PanelWithBoth()
  equals(KE.Panel.Tab(), "recipes", "the recipes to begin with")
  equals(panel.tabs.recipes.locked, true, "the tab marked")
  equals(panel.reread:IsShown(), false, "no auction button on the recipes")
  equals(panel.auctionNote:IsShown(), false, "nor its note")
  equals(panel.read:IsShown(), true, "their read button")
  equals(panel.modes.de, nil, "three rankings: disenchanting has a tab of its own")
  equals(panel.subtabs.auction:IsShown(), false, "the Disenchant tab's buttons not here")
  equals(panel.paneBox:IsShown(), false, "the settings are on the Options tab")
  within(panel.headings[2]:GetText(), "Recipe", "their headings")
  -- the right of the top band holds the three tabs, clear of the close button and of the name
  local panelLeft = panel:Position()
  near(panel.tabs.options:Position() + 76, panelLeft + 760 - 44, "the tabs end clear of the close button")
  near(panel.tabs.disenchant:Position() + 92 + 6, panel.tabs.options:Position(), "and sit side by side")
  near(panel.tabs.auction:Position() + 116 + 6, panel.tabs.disenchant:Position(), "all four")
  near(panel.tabs.recipes:Position() + 76 + 6, panel.tabs.auction:Position(), "in order")
  equals(panel.tabs.recipes:Position() > panel.title:Position() + 220, true, "clear of the name")
  -- the row of buttons fits: the refresh ends inside the panel
  equals(panel.refresh:Position() + 76 < panelLeft + 760 - 16, true, "the refresh inside the panel")
  -- over to the auction house
  M.Click(panel.tabs.auction)
  equals(KE.db.opts.panelTab, "auction", "kept")
  equals(panel.tabs.auction.locked, true, "that tab marked")
  equals(panel.tabs.recipes.locked, false, "and the other not")
  equals(panel.read:IsShown(), false, "the read button gone")
  equals(panel.modes.vendor:IsShown(), false, "the sort buttons")
  equals(panel.refresh:IsShown(), false, "the refresh")
  equals(panel.reread:IsShown(), true, "the button to look again there")
  equals(panel.auctionNote:IsShown(), true, "and where the prices come from")
  within(panel.auctionNote:GetText(), "Nothing is asked of the auction house", "said plainly")
  within(panel.headings[2]:GetText(), "Item", "the headings")
  within(panel.headings[3]:GetText(), "Lowest price, each", "of the list")
  within(panel.headings[5]:GetText(), "Profit", "and its last column")
  within(panel.status:GetText(), "Auctionator's price database is not there yet.", "no database in this test")
  within(panel.hint:GetText(), "every listing under a vendor's price is counted", "the foot")
  equals(panel.rows[1]:IsShown(), false, "nothing to list")
  equals(panel.page:GetText(), "0-0 of 0", "none")
  -- kept over a reload, like the rest of the panel
  KE.Panel.frame = nil
  KE.Panel.Open()
  equals(KE.Panel.Tab(), "auction", "the tab it was left on")
  equals(KE.Panel.frame.tabs.auction.locked, true, "marked from the start")
  -- and back
  M.Click(KE.Panel.frame.tabs.recipes)
  equals(KE.db.opts.panelTab, "recipes", "kept")
  equals(KE.Panel.frame.read:IsShown(), true, "the read button back")
  equals(KE.Panel.frame.reread:IsShown(), false, "the auction button gone")
  -- and the Options tab: the settings, no list
  M.Click(KE.Panel.frame.tabs.options)
  local frame = KE.Panel.frame
  equals(frame.tabs.options.locked, true, "marked")
  equals(frame.paneBox:IsShown(), true, "the box for the profession window")
  equals(frame.options.deTooltip.box:IsShown(), true, "the one for item tooltips")
  equals(frame.read:IsShown(), false, "no read button")
  equals(frame.rows[1]:IsShown(), false, "no rows")
  equals(frame.headings[2]:IsShown(), false, "no headings")
  equals(frame.up:IsShown(), false, "no arrows")
  equals(frame.page:IsShown(), false, "no count")
  within(frame.status:GetText(), "Settings", "it says what it is")
  M.Click(frame.tabs.recipes)
  equals(frame.headings[2]:IsShown(), true, "the headings back on the recipes")
  equals(frame.up:IsShown(), true, "and the arrows")
  within(KE.Panel.frame.rows[1].name:GetText(), "[Stonescale Oil]", "the recipes as they were")
end)

test("a box in the panel turns the block in the profession window off, and on", function()
  LoginAndOpen()
  local _, form = M.OpenProfessions()
  KE.Pane.Ensure()
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunAllTimers()
  M.Call(form, "Init", { recipeID = 3471 })
  M.RunTimers()
  equals(KE.Pane.block:IsShown(), true, "the block is in the profession window")
  KE.Panel.Open()
  local panel = KE.Panel.frame
  M.Click(panel.tabs.options)
  equals(panel.paneBox:GetChecked(), true, "the box is ticked")
  within(panel.options.pane.label:GetText(), "Block in the profession window", "and says what it is for")
  -- unticked: the block goes, and the panel alone has the figures
  M.Click(panel.paneBox)
  equals(KE.db.opts.pane, false, "kept")
  M.RunTimers()
  equals(KE.Pane.block:IsShown(), false, "the block is gone")
  M.Click(panel.tabs.recipes)
  within(panel.rows[1].name:GetText(), "[Stonescale Oil]", "the panel still has them")
  equals(panel.rows[1].vendor:GetText(), "|cff1eff10+94c|r", "with the figure")
  M.Click(panel.tabs.options)
  M.Click(panel.paneBox)
  equals(KE.db.opts.pane, true, "and back")
  M.RunTimers()
  equals(KE.Pane.block:IsShown(), true, "the block is back")
  -- the command does the same, and the box follows it
  SlashCmdList.KORWINECONOMY("pane off")
  M.RunTimers()
  equals(KE.Pane.block:IsShown(), false, "off by the command")
  equals(panel.paneBox:GetChecked(), false, "the box says so")
  M.CloseProfessions()
end)

test("the buttons change what the list ranks by, and what it lists", function()
  local panel = PanelWithBoth()
  M.auction[90005] = 500 -- the cloth sells at auction, to 4s 75c before the cut
  -- three recipes: oil (vendor +94c, auction +3s), potion (vendor -26c, no auction price),
  -- cloth (no vendor buys it, auction +4s 39c)
  equals(panel.modes.vendor.locked, true, "ranking by vendor profit to begin with")
  equals(panel.rows[1].rank:GetText(), "1.", "oil first")
  within(panel.rows[2].name:GetText(), "[Minor Healing Potion]", "then the potion")
  equals(panel.rows[2].vendor:GetText(), "|cffff1919-26c|r", "a loss, in red")
  equals(panel.rows[3]:IsShown(), false, "the cloth has no vendor figure")
  within(panel.hint:GetText(), "1 recipe with no usable price", "and is counted")

  M.Click(panel.modes.ah)
  equals(KE.db.opts.panelMode, "ah", "kept")
  equals(panel.modes.ah.locked, true, "marked")
  within(panel.rows[1].name:GetText(), "[Bolt of Cloth]", "the cloth first at auction")
  equals(panel.rows[1].auction:GetText(), "|cff1eff10+4s 39c|r", "its auction profit")
  equals(panel.rows[1].vendor:GetText(), "|cff808080none|r", "which no vendor has a figure for")
  equals(panel.rows[1].buy:GetText(), "", "and nothing bought at auction, so nothing to pay below")
  equals(panel.rows[3]:IsShown(), false, "the potion has no auction figure")
  within(panel.hint:GetText(), "1 recipe with no usable price", "and is counted")

  M.Click(panel.modes.best)
  within(panel.rows[1].name:GetText(), "[Bolt of Cloth]", "the cloth first by the better profit")
  equals(panel.rows[3]:IsShown(), true, "and nothing left out")

  M.Click(panel.modes.vendor)
  within(panel.rows[1].name:GetText(), "[Stonescale Oil]", "back to the oil first")
  -- and those with no figure are listed on request, after the others
  M.Click(panel.unpriced)
  equals(KE.db.opts.includeUnpriced, true, "kept")
  equals(panel.rows[3]:IsShown(), true, "listed")
  within(panel.rows[3].buy:GetText(), "vendors do not buy it", "with the reason")
  without(panel.hint:GetText(), "with no usable price", "and no longer counted in the hint")
  M.Click(panel.unpriced)
  equals(panel.rows[3]:IsShown(), false, "and gone again")
end)

test("the panel's button reads a profession in the click that pressed it", function()
  local button = LoginAndOpen()
  M.Click(button)
  local panel = KE.Panel.frame
  equals(panel.read:GetText(), "Read next: Cooking (1 to go)", "what it will do")
  M.Click(panel.read)
  equals(table.concat(M.opened, ","), "185", "cooking opened")
  equals(#M.blocked, 0, "nothing refused: a click is a key press")
  lacks("Opening Cooking", "nothing in chat from a button")
  M.RunAllTimers()
  within(table.concat(KE.db.log, "\n"), "Cooking: 1 learned recipe.", "but the log has it")
  within(panel.status:GetText(), "Cooking: 1 learned recipe.", "the panel says what became of it")
  within(panel.status:GetText(), "Recipes from: Alchemy (just now), Cooking (open now).", "and what it draws on now")
  equals(panel.read:GetText(), "All professions read", "the button is done")
  equals(panel.read:IsEnabled(), false, "and cannot be pressed again")
  equals(panel.rows[2]:IsShown(), true, "cooking's recipe is in the list")
  equals(M.baseProfession.professionID, 185, "the window left on cooking")
  lacks("failed", "no error")
end)

test("a recipe row opens that recipe in the profession window", function()
  local panel = PanelWithBoth()
  M.Click(panel.rows[1])
  equals(table.concat(M.openedRecipes, ","), "3471", "asked for in the click")
  -- hovering shows the breakdown
  panel.rows[1].scripts.OnEnter(panel.rows[1])
  equals(panel.rows[1].shade:IsShown(), true, "the row is shaded")
  within(GameTooltip:Text(), "Profit if sold to vendor", "with the breakdown")
  within(GameTooltip:Text(), "+94c", "the figure")
  panel.rows[1].scripts.OnLeave(panel.rows[1])
  equals(GameTooltip.shown, false, "hidden again")
  equals(panel.rows[1].shade:IsShown(), false, "unshaded")
  -- but never outside a click
  KE.Panel.OpenRecipe(panel.rows[1].result)
  equals(#M.openedRecipes, 1, "not asked for again")
  equals(M.blocked[#M.blocked], "C_TradeSkillUI:OpenRecipe", "the client refuses that")
end)

test("the list scrolls with the wheel and the buttons", function()
  local button = LoginAndOpen()
  -- sixteen potions at 64c each, after the oil at 94c (ids well clear of every other fixture)
  for index = 1, 16 do
    local id = 99000 + index
    M.DefineItem(id, string.format("Potion %02d", index), 100)
    M.recipes[79000 + index] = { name = string.format("Potion %02d", index), schematic = M.Schematic(79000 + index, string.format("Potion %02d", index), id, 1, 3372, 1) }
    M.professionLists[171][#M.professionLists[171] + 1] = 79000 + index
  end
  M.Click(button)
  local panel = KE.Panel.frame
  equals(panel.page:GetText(), "1-14 of 17", "a page of seventeen")
  equals(panel.rows[14]:IsShown(), true, "fourteen rows")
  equals(panel.up:IsEnabled(), false, "at the top")
  panel.scripts.OnMouseWheel(panel, -1)
  equals(panel.page:GetText(), "4-17 of 17", "the wheel moves three rows")
  within(panel.rows[1].name:GetText(), "[Potion 03]", "the fourth recipe is now first: the oil, then two potions")
  M.Click(panel.up)
  equals(panel.page:GetText(), "1-14 of 17", "up a page")
  panel.scripts.OnMouseWheel(panel, -1)
  M.Click(panel.down)
  equals(panel.page:GetText(), "4-17 of 17", "down stops at the end, three rows on")
  equals(panel.down:IsEnabled(), false, "nothing further down")
  equals(panel.rows[14]:IsShown(), true, "the page is still full")
end)

test("the panel keeps where it was left, and the button its place", function()
  local button = LoginAndOpen()
  M.Click(button)
  local panel = KE.Panel.frame
  panel.scripts.OnDragStop(panel)
  equals(KE.db.opts.panelPoint[1], "CENTER", "where the panel was left")
  equals(KE.db.opts.panelPoint[4], 0, "and how far")
  -- the button dragged to the top of the minimap: what is kept is the angle
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", 0, 84)
  button.scripts.OnDragStop(button)
  near(KE.db.opts.minimapAngle, 90, "the angle round the minimap")
  -- both honoured when they are made again
  KE.Panel.frame, KE.Panel.minimap = nil, nil
  KE.Panel.Open()
  local point, _, relativePoint = KE.Panel.frame:GetPoint(1)
  equals(point .. "-" .. tostring(relativePoint), "CENTER-CENTER", "the panel back where it was left")
  M.FireEvent("PLAYER_LOGIN")
  local _, _, _, offsetX, offsetY = KE.Panel.minimap:GetPoint(1)
  near(offsetX, 0, "straight above the minimap's centre")
  near(offsetY, 84, "on its edge: half its width and a little more")
  KE.Panel.Close()
end)

test("the minimap button can be hidden, and stays hidden", function()
  local button = LoginAndOpen()
  M.Command("minimap")
  equals(button:IsShown(), false, "hidden")
  equals(KE.db.opts.minimap, false, "kept")
  M.Command("minimap")
  equals(button:IsShown(), true, "and shown again")
  M.Command("minimap")
  KE.Panel.minimap = nil
  M.FireEvent("PLAYER_LOGIN")
  equals(KE.Panel.minimap:IsShown(), false, "hidden after a reload too")
  -- the tooltip says what is left to read
  KE.Panel.minimap.scripts.OnEnter(KE.Panel.minimap)
  within(GameTooltip:Text(), "Not read yet: Cooking.", "so")
  KE.Panel.minimap.scripts.OnLeave(KE.Panel.minimap)
end)

test("details still on their way are waited for", function()
  local button = LoginAndOpen()
  M.items[13422].lazy = true
  KE.Recipe.ForgetItemDetails()
  M.Click(button)
  local panel = KE.Panel.frame
  equals(panel.rows[1]:IsShown(), false, "nothing shown while the eel's details are loading")
  within(panel.hint:GetText(), "Waiting for the details of 1 recipe...", "and it says so")
  M.LoadLazyItems()
  M.RunAllTimers()
  equals(panel.rows[1]:IsShown(), true, "then the recipe")
end)

---------------------------------------------------------------------------
-- the auction house
---------------------------------------------------------------------------

-- Auctionator's database with these prices, as it holds it while it runs
local function Database(prices, available)
  M.auction = prices
  M.auctionAvailable = available or {}
  return M.AuctionatorDatabase()
end

-- Looks through the database, frame after frame, to the end.
local function ReadToEnd()
  local started = KE.Auction.Read()
  M.RunAllTimers()
  return started
end

test("Auctionator's database is read, and nothing is asked of the auction house", function()
  Fresh()
  M.DefineItem(90031, "Pricey Gem", 100)
  -- the vial under what a vendor pays, the eel under it too, the oil over it, the cloth bought
  -- by no vendor, a gem with a price but no vendor price either way
  Database({ [3372] = 1, [13422] = 5, [13423] = 240, [90005] = 7, [90031] = 101 }, { [3372] = 200 })
  M.auctionAge[3372], M.auctionAge[13422] = 0, 3
  M.Clear()
  equals(ReadToEnd(), true, "read")
  equals(KE.Auction.state, "done", "finished")
  equals(KE.Auction.total, 5, "five items: the gear and pet keys are not items")
  local deals = KE.Auction.deals
  equals(#deals, 2, "two under a vendor's price")
  within(deals[1].name, "Leaded Vial", "the best gain for one first")
  near(deals[1].gain, 9, "nine copper a vial")
  equals(deals[1].quantity, 200, "Auctionator saw up to two hundred on its last day")
  equals(deals[1].age, 0, "today")
  within(deals[2].name, "Stonescale Eel", "then the eel")
  equals(deals[2].quantity, nil, "of which it kept no count")
  equals(#KE.Auction.closest, 2, "the oil and the gem are near it; the cloth has no vendor price")
  equals(M.auctionHouseCalls, 0, "not one call to the auction house")
  within(table.concat(KE.db.log, "\n"), "auction house: 2 items under what a vendor pays", "logged")
  lacks("failed", "no error")
  -- what is in Auctionator's tables is left as it was
  equals(AUCTIONATOR_PRICE_DATABASE[M.REALM]["3372"].m, 1, "the price untouched")
  equals(AUCTIONATOR_PRICE_DATABASE["Other-Realm"], "packed", "and another realm's data not unpacked")
end)

test("with nothing under a vendor's price, the five closest to it are shown", function()
  Fresh()
  local prices, list = {}, { 150, 101, 300, 102, 120, 110, 100 }
  for index, price in ipairs(list) do
    M.DefineItem(92000 + index, string.format("Dear Item %d", index), 100)
    prices[92000 + index] = price
  end
  Database(prices)
  ReadToEnd()
  equals(#KE.Auction.deals, 0, "nothing under a vendor's price")
  local closest = KE.Auction.closest
  equals(#closest, 5, "the five closest")
  equals(closest[1].itemID, 92007, "the one at its vendor's price")
  equals(closest[2].itemID, 92002, "then the smallest share over it: one percent")
  equals(closest[3].itemID, 92004, "two")
  equals(closest[4].itemID, 92006, "ten")
  equals(closest[5].itemID, 92005, "twenty")
  equals(KE.Auction.Rows() == closest, true, "and those are what the panel lists")
  within(KE.Auction.Status(), "the closest few are shown", "said")
  -- closest is by share of the vendor's price, not by copper
  Fresh()
  M.DefineItem(92023, "Dear Low", 100)
  M.DefineItem(92024, "Dear High", 1000)
  Database({ [92023] = 120, [92024] = 1100 })
  ReadToEnd()
  equals(KE.Auction.closest[1].itemID, 92024, "ten percent over")
  equals(KE.Auction.closest[2].itemID, 92023, "before twenty percent over, twenty copper short")
end)

test("a big database is looked through a few hundred items a frame", function()
  Fresh()
  local prices = {}
  for index = 1, 1000 do
    M.DefineItem(96000 + index, string.format("Bulk %d", index), 10)
    prices[96000 + index] = 5
  end
  Database(prices)
  KE.Auction.Read()
  equals(KE.Auction.Busy(), true, "not all in one frame")
  within(KE.Auction.Status(), "Looking through Auctionator's prices: 400 of 1000...", "and the panel says how far")
  M.RunAllTimers()
  equals(KE.Auction.state, "done", "finished")
  equals(#KE.Auction.deals, 1000, "every item")
end)

test("items the client has not seen yet are waited for", function()
  Fresh()
  M.DefineItem(93001, "Slow Eel", 50, true)
  M.DefineItem(93002, "Dear Vial", 20)
  Database({ [93001] = 10, [93002] = 25 })
  KE.Auction.Read()
  equals(KE.Auction.pending, 1, "one waited for")
  within(KE.Auction.Status(), "Waiting for the details of 1", "said")
  M.ItemArrives(93001)
  M.RunAllTimers()
  equals(KE.Auction.state, "done", "finished")
  within(KE.Auction.deals[1].name, "Slow Eel", "the eel is in")
  -- details that never come end the reading with what did, and say so
  Fresh()
  M.DefineItem(93001, "Slow Eel", 50, true)
  Database({ [93001] = 10 })
  M.Clear()
  ReadToEnd()
  equals(KE.Auction.state, "done", "given up waiting")
  within(KE.Auction.Status(), "The details of 1 never came.", "said how many")
end)

test("what cannot be read is said, and breaks nothing", function()
  Fresh()
  KE.Auction.Read()
  equals(KE.Auction.state, "unavailable", "no database yet")
  within(KE.Auction.Status(), "Auctionator's price database is not there yet.", "said")
  -- the realm unnamed: the one unpacked realm is taken
  Database({ [3372] = 1 })
  Auctionator.State = nil
  ReadToEnd()
  equals(#KE.Auction.deals, 1, "found all the same")
  -- two unpacked and none named: not guessed
  AUCTIONATOR_PRICE_DATABASE["Other-Realm"] = {}
  KE.Auction.Read()
  equals(KE.Auction.state, "unavailable", "not guessed")
  within(KE.Auction.Status(), "more than one realm", "said why")
  -- none for this realm
  AUCTIONATOR_PRICE_DATABASE = { __dbversion = 7, ["Other-Realm"] = "packed" }
  KE.Auction.Read()
  within(KE.Auction.Status(), "Scan in Auctionator first.", "said what to do")
  -- a table of another shape
  Auctionator.State = { CurrentRealm = M.REALM }
  AUCTIONATOR_PRICE_DATABASE = { __dbversion = 7, [M.REALM] = setmetatable({}, { __pairs = function() error("odd") end, __index = function() error("odd") end }) }
  KE.Auction.Read()
  equals(KE.Auction.state ~= "reading", true, "no reading stuck half way")
  -- without Auctionator
  Auctionator = nil
  KE.Auction.Read()
  within(KE.Auction.Status(), "Auctionator is not loaded", "said")
  lacks("failed", "no error in chat")
end)

test("the tab reads when first shown, and again when Auctionator's prices change", function()
  local button = LoginAndOpen()
  Database({ [3372] = 1, [13422] = 5 })
  M.Click(button)
  local panel = KE.Panel.frame
  M.Click(panel.tabs.auction)
  M.RunAllTimers()
  equals(panel.page:GetText(), "1-2 of 2", "read on showing the tab")
  within(panel.rows[1].name:GetText(), "[Leaded Vial]", "the item")
  equals(panel.rows[1].vendor:GetText(), "1c", "Auctionator's lowest price")
  equals(panel.rows[1].auction:GetText(), "10c", "what a vendor pays")
  within(panel.rows[1].buy:GetText(), "|cff1eff10+9c|r each", "the gain")
  within(panel.status:GetText(), "2 items under what a vendor pays", "what was found")
  -- shown again: not read again, nothing having changed
  local token = KE.Auction.token
  M.Click(panel.tabs.recipes)
  M.Click(panel.tabs.auction)
  equals(KE.Auction.token, token, "not read again")
  -- Auctionator scans and replaces its prices: read again, the tab being shown
  Database({ [3372] = 1, [13422] = 5, [13423] = 100 })
  M.AuctionatorScan()
  M.RunAllTimers()
  equals(panel.page:GetText(), "1-3 of 3", "the oil is in")
  -- the button reads again by hand
  Database({ [3372] = 1 })
  M.Click(panel.reread)
  M.RunAllTimers()
  equals(panel.page:GetText(), "1-1 of 1", "read again")
  -- hover: the item, the figures, and how old the price is
  M.auctionAge[3372] = 2
  M.Click(panel.reread)
  M.RunAllTimers()
  within(panel.rows[1].buy:GetText(), "seen 2 days ago", "the age on the row")
  panel.rows[1].scripts.OnEnter(panel.rows[1])
  within(GameTooltip:Text(), "[Leaded Vial]", "the item")
  within(GameTooltip:Text(), "Auctionator keeps only the lowest price, seen 2 days ago.", "a warning that it is one price, and old")
  panel.rows[1].scripts.OnLeave(panel.rows[1])
  -- click: Auctionator shows its listings, with the auction house open
  M.Click(panel.rows[1])
  equals(#M.searched, 0, "not with the house shut")
  has("Open the auction house to see the listings of Leaded Vial.", "said")
  M.OpenAuctionHouse()
  M.Click(panel.rows[1])
  equals(M.searched[1][1], "Leaded Vial", "asked through Auctionator's published API")
  equals(M.auctionHouseCalls, 0, "and still nothing asked of the auction house")
end)

test("an item's listings, once searched, are counted: every one under a vendor's price, and the profit on all", function()
  local button = LoginAndOpen()
  -- Auctionator's lowest: the vial at 1c (a vendor pays 10c), the eel at 5c (10c), the oil at 240c (125c)
  Database({ [3372] = 1, [13422] = 5, [13423] = 240 })
  M.Click(button)
  local panel = KE.Panel.frame
  M.Click(panel.tabs.auction)
  M.RunAllTimers()
  within(panel.rows[1].name:GetText(), "[Leaded Vial]", "before counting: the better gain on one first")
  within(panel.rows[1].buy:GetText(), "|cff1eff10+9c|r each", "only one at the lowest price is claimed")
  within(panel.rows[1].buy:GetText(), "lowest only", "and it says so")
  -- the eel searched (Auctionator listing it, on a click): 20 at 2c, 30 at 6c, 50 at 12c, 5 of the
  -- 20 at 2c being the character's own
  M.OpenAuctionHouse()
  M.Click(panel.rows[2])
  M.Clear()
  M.CommoditySearched(13422, { full = true,
    { quantity = 20, unitPrice = 2, numOwnerItems = 5 }, { quantity = 30, unitPrice = 6 }, { quantity = 50, unitPrice = 12 } })
  local check = KE.Auction.checked[13422]
  equals(check.units, 45, "fifteen at 2c and thirty at 6c; her own five left out, none at 12c")
  equals(check.profit, 15 * 8 + 30 * 4, "eight copper on each at 2c, four on each at 6c")
  equals(check.lowest, 2, "the lowest listed")
  equals(check.partial, false, "every listing was there")
  has("Stonescale Eel: 45 listed under what a vendor pays; +2s 40c if all are bought and sold to a vendor.", "said in chat: it was asked for")
  equals(M.auctionHouseCalls, 0, "not one query sent")
  -- the eel now makes more than the vial at its one lowest: first
  within(panel.rows[1].name:GetText(), "[Stonescale Eel]", "ranked by what all of them make")
  within(panel.rows[1].buy:GetText(), "|cff1eff10+2s 40c|r for 45", "the profit and how many")
  within(panel.rows[1].buy:GetText(), "counted", "and when it was counted")
  equals(panel.rows[1].vendor:GetText(), "2c", "the lowest listed now")
  panel.rows[1].scripts.OnEnter(panel.rows[1])
  within(GameTooltip:Text(), "All of them bought and sold to a vendor  |  |cff1eff10+2s 40c|r", "the tooltip has the total")
  within(GameTooltip:Text(), "Counted from 3 listings", "and what it came from")
  panel.rows[1].scripts.OnLeave(panel.rows[1])

  -- an item searched by someone else, not from a row: counted all the same, nothing said in chat
  M.Clear()
  M.CommoditySearched(3372, { full = true, { quantity = 4, unitPrice = 15 } })
  equals(KE.Auction.checked[3372].units, 0, "none under a vendor's price now")
  lacks("Leaded Vial:", "not asked for, so not said")
  equals(panel.page:GetText(), "1-1 of 1", "the vial is no deal now; the eel is the one left")
  within(panel.rows[1].name:GetText(), "[Stonescale Eel]", "the eel alone is a deal")

  -- not every listing in yet, and the dearest of those in still under a vendor's price: at least
  M.CommoditySearched(13422, { full = false, { quantity = 10, unitPrice = 3 } })
  equals(KE.Auction.checked[13422].partial, true, "more may be under")
  within(panel.rows[1].buy:GetText(), "for 10+", "said with a plus")
  -- not all in, but the dearest in already over: the count is whole
  M.CommoditySearched(13422, { full = false, { quantity = 10, unitPrice = 3 }, { quantity = 1, unitPrice = 50 } })
  equals(KE.Auction.checked[13422].partial, false, "nothing cheaper can follow")
  -- nothing listed any more
  M.CommoditySearched(13422, { full = true })
  equals(KE.Auction.checked[13422].lowest, nil, "nothing")
  equals(#KE.Auction.deals, 0, "no deal left")
  equals(M.auctionHouseCalls, 0, "and still no query sent")
end)

test("listings of an item that is no commodity are counted by their buyout", function()
  Fresh()
  M.DefineItem(97001, "Old Sword", 500)
  Database({ [97001] = 100 })
  ReadToEnd()
  M.ItemSearched(97001, { full = true,
    { quantity = 1, buyoutAmount = 100 }, { quantity = 1, buyoutAmount = 450 },
    { quantity = 1, buyoutAmount = 50, containsOwnerItem = true }, { quantity = 1, buyoutAmount = nil } })
  local check = KE.Auction.checked[97001]
  equals(check.units, 2, "two under 5s: her own and the one with no buyout left out")
  equals(check.profit, 400 + 50, "4s and 50c")
  equals(check.lowest, 100, "the lowest buyout that can be had")
  within(KE.Auction.deals[1].name, "Old Sword", "a deal")
  equals(M.auctionHouseCalls, 0, "no query sent")
end)

---------------------------------------------------------------------------
-- disenchanting
---------------------------------------------------------------------------

-- The materials, as the client has them: every one sells to a vendor for 1c.
local DE_MATERIALS = {
  [10940] = "Strange Dust", [10939] = "Greater Magic Essence", [10978] = "Small Glimmering Shard",
  [10998] = "Lesser Astral Essence", [11138] = "Small Glowing Shard", [20725] = "Nexus Crystal",
}
for id, name in pairs(DE_MATERIALS) do
  M.DefineItem(id, name, 1)
end
-- a green cloak of item level 20, a green sword of 25, a blue ring of 33, a purple of 62
M.DefineItem(90100, "Bright Cloak", 150, false, { quality = 2, itemLevel = 20, classID = 4 })
M.DefineItem(90101, "Forester's Blade", 300, false, { quality = 2, itemLevel = 25, classID = 2 })
M.DefineItem(90102, "Glowing Ring", 500, false, { quality = 3, itemLevel = 33, classID = 4 })
M.DefineItem(90103, "Purple Helm", 9000, false, { quality = 4, itemLevel = 62, classID = 4 })
M.DefineItem(90104, "White Shirt", 20, false, { quality = 1, itemLevel = 20, classID = 4 })
M.recipes[70100] = { name = "Bright Cloak", schematic = M.Schematic(70100, "Bright Cloak", 90100, 1, 3372, 1) }

local function IDsOf(outcomes)
  local parts = {}
  for _, outcome in ipairs(outcomes or {}) do
    parts[#parts + 1] = string.format("%d %.3f x%.1f", outcome.itemID, outcome.chance, outcome.count)
  end
  return table.concat(parts, ", ")
end

test("what an item disenchants into, by its quality, level and kind", function()
  equals(IDsOf(KE.Disenchant.Outcomes(4, 2, 20)), "10940 0.750 x2.5, 10939 0.200 x1.5, 10978 0.050 x1.0",
    "green armour of 20: dust mostly, Greater Magic Essence, now and then a shard")
  equals(IDsOf(KE.Disenchant.Outcomes(2, 2, 20)), "10940 0.200 x2.5, 10939 0.750 x1.5, 10978 0.050 x1.0",
    "a green weapon of 20: the dust and essence chances the other way round")
  equals(IDsOf(KE.Disenchant.Outcomes(4, 2, 25)), "10940 0.750 x5.0, 10998 0.150 x1.5, 10978 0.100 x1.0",
    "green armour of 25: Lesser Astral Essence")
  equals(IDsOf(KE.Disenchant.Outcomes(2, 2, 25)), "10940 0.150 x5.0, 10939 0.750 x1.5, 10978 0.100 x1.0",
    "a green weapon of 25: Greater Magic Essence on Forever, not astral")
  equals(IDsOf(KE.Disenchant.Outcomes(4, 3, 33)), "11138 1.000 x1.0", "a blue of 33: one Small Glowing Shard")
  equals(IDsOf(KE.Disenchant.Outcomes(4, 4, 62)), "20725 1.000 x1.5", "a purple of 62: one or two Nexus Crystals")
  equals(KE.Disenchant.Outcomes(4, 1, 20), nil, "a white item: nothing")
  equals(KE.Disenchant.Outcomes(7, 2, 20), nil, "a green trade good: nothing")
  equals(KE.Disenchant.Outcomes(4, 2, 4), nil, "a green below level 5: nothing")
  equals(KE.Disenchant.Outcomes(4, 4, 30), nil, "a purple below 40: no band, nothing guessed")
  equals(IDsOf(KE.Disenchant.Outcomes(2, 2, 70)), "16204 0.220 x3.5, 16203 0.750 x2.5, 14344 0.030 x1.0",
    "above the table: its last band")
end)

test("a disenchant's worth: its materials sold to a vendor, and at auction after the cut", function()
  Fresh()
  M.auction[10940], M.auction[10939], M.auction[10978] = 30, 100, 200
  local value = KE.Disenchant.Value(90100)
  -- 0.75 x 2.5 + 0.20 x 1.5 + 0.05 x 1, at 1c each
  near(value.vendor, 2.225, "to a vendor: the materials' 1c each")
  -- (0.75 x 2.5 x 30 + 0.20 x 1.5 x 100 + 0.05 x 200) x 0.95
  near(value.auction, 96.25 * 0.95, "at auction, after the 5% cut")
  equals(value.unpriced, 0, "every material priced")
  equals(KE.Disenchant.Text(value), "2c / 91c", "vendor / auction")
  equals(KE.Disenchant.Text(value, 2), "4c / 1s 83c", "and for two")
  -- a material without an auction price counts as nothing, and says so
  M.auction[10978] = nil
  value = KE.Disenchant.Value(90100)
  equals(value.unpriced, 1, "one unpriced")
  within(KE.Disenchant.Text(value), "at least", "so the auction value is a least")
  -- none priced: no auction value at all
  M.auction = {}
  equals(KE.Disenchant.Text(KE.Disenchant.Value(90100)), "2c / ?", "a question mark")
  -- things that are not disenchanted show nothing
  equals(KE.Disenchant.Value(90104), nil, "a white shirt")
  equals(KE.Disenchant.Value(3372), nil, "a vial")
  equals(KE.Disenchant.Value(13423), nil, "an oil")
  -- an item the game refuses, as ItemTree knows it
  ItemTreeAPI.NoDisenchant = function(itemID) return itemID == 90100 end
  equals(KE.Disenchant.Value(90100), nil, "refused by the game")
  ItemTreeAPI.NoDisenchant = nil
  equals(KE.Disenchant.Value(90100) ~= nil, true, "and with no word from ItemTree, judged by the table")
  -- a material whose details have not come: no vendor value yet
  M.items[10939].lazy = true
  KE.Recipe.ForgetItemDetails()
  value = KE.Disenchant.Value(90100)
  equals(value.pending, true, "waiting")
  equals(value.vendor, nil, "no vendor value yet")
  M.LoadLazyItems()
end)

test("the profession window shows a disenchant line only for what can be disenchanted", function()
  local form, block = PaneWith(70100)
  M.auction[10940], M.auction[10939], M.auction[10978] = 30, 100, 200
  Select(form, 70100)
  -- the cloak's vial comes from a vendor, so there is no buy-below line: the disenchant line is the second
  equals(block.lines[2]:IsShown(), true, "a line for the cloak")
  equals(block.lines[2]:GetText(), "Disenchant: 2c / 91c", "its materials to a vendor / at auction")
  equals(block.lines[3]:IsShown(), false, "and no more")
  equals(block:GetHeight(), 28, "the block two lines high")
  block.scripts.OnEnter(block)
  within(GameTooltip:Text(), "Materials sold to a vendor", "the tooltip has the breakdown")
  within(GameTooltip:Text(), "75% Strange Dust x2.5", "with each material")
  within(GameTooltip:Text(), "An average over many disenchants", "and says it is an average")
  block.scripts.OnLeave(block)
  -- the oil cannot be disenchanted: no line, nothing in the tooltip
  Select(form, 3471)
  equals(block.lines[3]:IsShown(), false, "the oil has its two lines and no third")
  for index = 1, 2 do
    without(block.lines[index]:GetText(), "Disenchant", "nor in another line")
  end
  block.scripts.OnEnter(block)
  without(GameTooltip:Text(), "Disenchanted", "nor in the tooltip")
  block.scripts.OnLeave(block)
  M.CloseProfessions()
end)

test("an auction house item that can be disenchanted says what it is worth so", function()
  local button = LoginAndOpen()
  M.auction[90101] = 50
  M.auction[10940], M.auction[10939], M.auction[10978] = 30, 100, 200
  Database({ [90101] = 50, [3372] = 1 })
  M.Click(button)
  local panel = KE.Panel.frame
  M.Click(panel.tabs.auction)
  M.RunAllTimers()
  local blade, vial
  for index = 1, 2 do
    local text = panel.rows[index].name:GetText()
    if text:find("Forester", 1, true) then blade = panel.rows[index] elseif text:find("Leaded", 1, true) then vial = panel.rows[index] end
  end
  blade.scripts.OnEnter(blade)
  within(GameTooltip:Text(), "Disenchanted, one", "the blade can be disenchanted")
  within(GameTooltip:Text(), "75% Greater Magic Essence x1.5", "into Greater Magic Essence, mostly")
  blade.scripts.OnLeave(blade)
  vial.scripts.OnEnter(vial)
  without(GameTooltip:Text(), "Disenchanted", "the vial cannot")
  vial.scripts.OnLeave(vial)
end)
-- a tailor who makes the cloak (green, disenchantable) and, oddly, the oil (not), both read
local function Tailor()
  Fresh()
  M.Professions({ "Tailoring", 197, { 70100, 3471 } })
  StonescalePrices()
  M.auction[10940], M.auction[10939], M.auction[10978] = 30, 100, 200
  M.FireEvent("PLAYER_LOGIN")
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunAllTimers()
  return KE.Panel.minimap
end

test("the Disenchant tab's professions list: recipes by what a craft makes disenchanted", function()
  local button = Tailor()
  local cloak = KE.Recipe.Analyze(70100)
  -- the materials of one cloak, at auction after the cut, less the vial it costs (36c, from a vendor)
  near(cloak.deRevenue, 96.25 * 0.95, "what the materials fetch")
  near(cloak.deProfit, 96.25 * 0.95 - 36, "less the cost")
  equals(KE.Recipe.Analyze(3471).deProfit, nil, "the oil cannot be disenchanted")
  M.Click(button)
  local panel = KE.Panel.frame
  M.Click(panel.tabs.disenchant)
  M.Click(panel.subtabs.professions)
  equals(KE.db.opts.panelTab, "disenchant", "the tab kept")
  equals(KE.db.opts.deSub, "professions", "and the list")
  equals(panel.subtabs.professions.locked, true, "marked")
  equals(panel.subtabs.auction.locked, false, "and the other not")
  equals(panel.deReread:IsShown(), false, "no look at prices for recipes")
  equals(panel.read:IsShown(), false, "nor the Recipes tab's buttons")
  equals(panel.headings[3]:GetText(), "Materials, at auction", "its headings")
  equals(panel.headings[4]:GetText(), "Profit", "the profit")
  within(panel.rows[1].name:GetText(), "[Bright Cloak]", "the cloak")
  equals(panel.rows[1].vendor:GetText(), "91c", "its materials at auction")
  equals(panel.rows[1].auction:GetText(), "|cff1eff10+55c|r", "+55c, less the vial")
  equals(panel.rows[2]:IsShown(), false, "the oil left out")
  within(panel.status:GetText(), "1 recipe makes something that can be disenchanted; 1 makes nothing that can.", "counted")
  -- the Recipes tab is as it was
  M.Click(panel.tabs.recipes)
  equals(panel.headings[4]:GetText(), "Sold at auction", "its own headings")
  within(panel.rows[1].name:GetText(), "[Bright Cloak]", "the cloak first there too: a vendor pays 1s 50c for it")
  -- and in chat
  M.Clear()
  M.Command("de")
  has("Known recipes by profit if disenchanted and the materials sold at auction", "the ranking in chat")
  has("[Bright Cloak] x1", "the cloak")
end)

test("with no recipe that makes disenchantable gear, the professions list says so", function()
  local button = LoginAndOpen() -- an alchemist and a cook
  M.Click(button)
  M.Click(KE.Panel.frame.tabs.disenchant)
  M.Click(KE.Panel.frame.subtabs.professions)
  equals(KE.Panel.frame.rows[1]:IsShown(), false, "nothing listed")
  within(KE.Panel.frame.status:GetText(), "None of your known recipes makes anything that can be disenchanted.", "and why")
end)

test("the Disenchant tab's auction list: items under what their materials fetch disenchanted", function()
  local button = LoginAndOpen()
  -- the sword (green weapon of 25): its materials fetch, at auction after the cut,
  -- (0.15 x 5 x 30 + 0.75 x 1.5 x 100 + 0.10 x 200) x 0.95 = 155 x 0.95 = 147.25
  Database({ [90101] = 100, [90100] = 200, [10940] = 30, [10939] = 100, [10978] = 200, [3372] = 1 })
  M.Click(button)
  local panel = KE.Panel.frame
  M.Click(panel.tabs.disenchant)
  M.Click(panel.subtabs.auction)
  M.RunAllTimers()
  equals(panel.deReread:IsShown(), true, "the look at prices again")
  equals(panel.headings[4]:GetText(), "Disenchanted, each", "its headings")
  within(panel.rows[1].name:GetText(), "[Forester's Blade]", "the blade: 1s listed, 1s 47c disenchanted")
  equals(panel.rows[1].vendor:GetText(), "1s", "its lowest price")
  equals(panel.rows[1].auction:GetText(), "1s 47c", "what it fetches disenchanted")
  within(panel.rows[1].buy:GetText(), "|cff1eff10+47c|r each", "the gain on one")
  equals(panel.rows[2]:IsShown(), false, "the cloak (2s, 91c disenchanted) is no deal; the vial cannot be disenchanted")
  within(panel.status:GetText(), "1 item listed under what their materials fetch disenchanted.", "said")
  -- counted when its listings are searched: two under 1s 47c, one over, against the disenchant value
  M.ItemSearched(90101, { full = true, { quantity = 1, buyoutAmount = 90 }, { quantity = 1, buyoutAmount = 120 }, { quantity = 1, buyoutAmount = 400 } })
  local check = KE.Auction.checked[90101]
  equals(check.deUnits, 2, "two under what the materials fetch")
  near(check.deProfit, (147.25 - 90) + (147.25 - 120), "and what buying both makes")
  within(panel.rows[1].buy:GetText(), "for 2", "the row says so")
  within(panel.rows[1].buy:GetText(), "counted", "counted")
  -- with nothing under, the closest few, as on the Auction house tab
  Database({ [90101] = 300, [10940] = 30, [10939] = 100, [10978] = 200 })
  KE.Auction.checked = {}
  M.Click(panel.deReread)
  M.RunAllTimers()
  within(panel.rows[1].name:GetText(), "[Forester's Blade]", "the blade, the closest")
  within(panel.status:GetText(), "the closest few are shown", "said")
  equals(M.auctionHouseCalls, 0, "and nothing asked of the auction house")
end)

test("the window reads Auctionator's prices again when it is reopened on old data", function()
  local button = LoginAndOpen()
  Database({ [3372] = 1 })
  M.Click(button)
  M.Click(KE.Panel.frame.tabs.auction)
  M.RunAllTimers()
  equals(KE.Panel.frame.page:GetText(), "1-1 of 1", "read")
  M.Click(button) -- closed
  -- Auctionator's prices change while the window is shut, without a word to its callers
  Database({ [3372] = 1, [13422] = 5 })
  local token = KE.Auction.token
  M.Click(button)
  M.RunAllTimers()
  equals(KE.Auction.token, token, "reopened at once: the reading is fresh, kept")
  M.Click(button)
  M.now = M.now + 301 -- five minutes later
  M.Click(button)
  M.RunAllTimers()
  equals(KE.Panel.frame.page:GetText(), "1-2 of 2", "reopened later: read again, the eel in")
end)
test("the Options tab: each box sets what it says, at once", function()
  local button = LoginAndOpen()
  M.Click(button)
  local panel = KE.Panel.frame
  M.Click(panel.tabs.options)
  local options = panel.options
  equals(options.pane.box:GetChecked(), true, "the block on")
  equals(options.deTooltip.box:GetChecked(), false, "disenchant on item tooltips off to begin with")
  equals(options.unpriced.box:GetChecked(), false, "recipes with no price not listed")
  equals(options.minimap.box:GetChecked(), true, "the minimap button shown")
  equals(options.estimates.box:GetChecked(), true, "estimates on")
  for _, key in ipairs({ "pane", "deTooltip", "unpriced", "minimap", "estimates" }) do
    equals(options[key].note:GetText() ~= "", true, key .. " says what it does")
  end
  M.Click(options.deTooltip.box)
  equals(KE.db.opts.deTooltip, true, "item tooltips on")
  M.Click(options.minimap.box)
  equals(KE.db.opts.minimap, false, "the minimap button off")
  equals(button:IsShown(), false, "and gone at once")
  M.Click(options.minimap.box)
  equals(button:IsShown(), true, "and back")
  M.Click(options.estimates.box)
  equals(KE.db.opts.estimates, false, "estimates off")
  M.Click(options.unpriced.box)
  equals(KE.db.opts.includeUnpriced, true, "recipes with no price listed")
  -- the boxes follow a change made elsewhere
  M.Command("estimates on")
  equals(options.estimates.box:GetChecked(), true, "the command's change shown")
  -- and the settings are kept across a reload, the tab too
  KE.Panel.frame = nil
  KE.Panel.Open()
  equals(KE.Panel.Tab(), "options", "the tab it was left on")
  equals(KE.Panel.frame.options.deTooltip.box:GetChecked(), true, "the setting")
  -- each box, one under the other, inside the panel
  local panelLeft, panelTop = KE.Panel.frame:Position()
  local _, last = KE.Panel.frame.options.estimates.note:Position()
  equals(last - 16 > panelTop - 490, true, "the last note inside the panel")
end)

test("the game's item tooltips get the disenchant value only when chosen, and only for what can be disenchanted", function()
  Tailor()
  local before = #M.itemPostCalls
  equals(before >= 1, true, "hooked at login, the way this client lets add-ons add to tooltips")
  M.FireEvent("PLAYER_LOGIN")
  equals(#M.itemPostCalls, before, "and only once")
  -- off, as it starts: nothing added
  without(M.HoverItem(90100), "Disenchant", "nothing while the option is off")
  KE.db.opts.deTooltip = true
  within(M.HoverItem(90100), "Disenchant: 2c / 91c", "the cloak: vendor / auction")
  within(M.HoverItem(90100, ItemRefTooltip), "Disenchant: 2c / 91c", "a linked item too")
  without(M.HoverItem(13423), "Disenchant", "the oil: nothing")
  without(M.HoverItem(90104), "Disenchant", "a white shirt: nothing")
  -- another add-on's tooltip is left alone
  local other = M.NewRegion(nil)
  other.lines = {}
  other.AddLine = GameTooltip.AddLine
  M.RunItemPostCalls(other, 90100)
  equals(#other.lines, 0, "not ours to add to")
  -- this add-on's own item tooltip has the full breakdown, and not the line twice
  Database({ [90100] = 50, [10940] = 30, [10939] = 100, [10978] = 200 })
  KE.Panel.Open()
  M.Click(KE.Panel.frame.tabs.auction)
  M.RunAllTimers()
  local row = KE.Panel.frame.rows[1]
  row.scripts.OnEnter(row)
  local text = GameTooltip:Text()
  within(text, "Disenchanted, one", "the breakdown")
  without(text, "Disenchant: 2c", "and no extra line")
  row.scripts.OnLeave(row)
  -- and the next item tooltip has it again
  within(M.HoverItem(90100), "Disenchant: 2c / 91c", "back on the game's tooltips")
  KE.db.opts.deTooltip = false
  lacks("failed", "no error")
end)
test("the add-on is in the game's Options > AddOns list, and its page opens the add-on's options", function()
  Fresh()
  M.settingsCategories = {}
  KE.Panel.settingsCategory, KE.Panel.settingsPage = nil, nil
  M.FireEvent("PLAYER_LOGIN")
  equals(#M.settingsCategories, 1, "one page")
  local category = M.settingsCategories[1]
  equals(category.name, "KorwinEconomy", "named")
  equals(category.addon, true, "among the add-ons")
  M.FireEvent("PLAYER_LOGIN")
  equals(#M.settingsCategories, 1, "and only once")
  -- the game's options open on it; its button gives way to the add-on's window, on Options
  SettingsPanel:Show()
  category.frame:Show()
  M.Click(KE.Panel.settingsPage.open)
  equals(SettingsPanel:IsShown(), false, "the game's options closed")
  equals(KE.Panel.frame:IsShown(), true, "the add-on's window open")
  equals(KE.Panel.Tab(), "options", "on its Options tab")
  -- with the minimap button hidden, it is still the way in
  KE.Panel.Close()
  KE.db.opts.minimap = false
  M.Click(KE.Panel.settingsPage.open)
  equals(KE.Panel.frame:IsShown(), true, "open all the same")
  -- a client without the Settings API: nothing registered, nothing broken
  local settings = Settings
  Settings = nil
  KE.Panel.settingsCategory = nil
  equals(KE.Panel.RegisterSettings(), false, "not registered")
  Settings = settings
  lacks("failed", "no error")
end)

test("the minimap's add-on list opens the window, the minimap button hidden or not", function()
  Fresh()
  local meta = {}
  for line in io.lines(ADDON_DIR .. "/KorwinEconomy.toc") do
    local key, value = line:match("^## ([%w%-]+):%s*(.-)%s*$")
    if key then meta[key] = value end
  end
  equals(meta.AddonCompartmentFunc, "KorwinEconomy_OnAddonCompartmentClick", "the .toc names the click")
  equals(meta.AddonCompartmentFuncOnEnter, "KorwinEconomy_OnAddonCompartmentEnter", "the hover")
  equals(meta.AddonCompartmentFuncOnLeave, "KorwinEconomy_OnAddonCompartmentLeave", "and the leave")
  for _, name in ipairs({ meta.AddonCompartmentFunc, meta.AddonCompartmentFuncOnEnter, meta.AddonCompartmentFuncOnLeave }) do
    equals(type(_G[name]), "function", name .. " is there for the game to call")
  end
  KE.db.opts.minimap = false
  _G[meta.AddonCompartmentFunc]("KorwinEconomy", "LeftButton")
  equals(KE.Panel.frame:IsShown(), true, "open")
  _G[meta.AddonCompartmentFunc]("KorwinEconomy", "LeftButton")
  equals(KE.Panel.frame:IsShown(), false, "and closed again")
  _G[meta.AddonCompartmentFuncOnEnter]("KorwinEconomy", UIParent)
  within(GameTooltip:Text(), "KorwinEconomy", "a tooltip")
  _G[meta.AddonCompartmentFuncOnLeave]()
  equals(GameTooltip.shown, false, "gone")
end)

test("/korwineconomy options opens the Options tab", function()
  Fresh()
  M.Command("options")
  equals(KE.Panel.frame:IsShown(), true, "open")
  equals(KE.Panel.Tab(), "options", "on Options")
  M.Clear()
  M.Command("help")
  has("/korwineconomy options - the settings (also in the game's Options > AddOns)", "in the help")
end)
test("counting a set of listings", function()
  local check = KE.Auction.Tally(100, { { unit = 99, quantity = 2 }, { unit = 100, quantity = 5 }, { unit = 30, quantity = 1 } }, true)
  equals(check.units, 3, "two at 99c and one at 30c; not those at exactly the vendor's price")
  equals(check.profit, 2 + 70, "a copper on each of two, seventy on one")
  equals(check.lowest, 30, "the lowest")
  check = KE.Auction.Tally(100, {}, true)
  equals(check.units, 0, "none")
  equals(check.lowest, nil, "nothing listed")
end)
test("/korwineconomy deals opens the auction house tab and reads Auctionator's prices", function()
  Fresh()
  Database({ [3372] = 1 })
  M.Command("deals")
  M.RunAllTimers()
  equals(KE.Panel.Tab(), "auction", "the tab")
  equals(KE.Panel.frame:IsShown(), true, "the panel open")
  within(KE.Panel.frame.rows[1].name:GetText(), "[Leaded Vial]", "listed")
  M.Clear()
  M.Command("help")
  has("/korwineconomy deals - what Auctionator last saw listed under what a vendor pays", "help")
end)

test("a panel that cannot be built is not left half drawn", function()
  Fresh()
  local createFrame = CreateFrame
  local made = 0
  CreateFrame = function(...)
    made = made + 1
    if made == 12 then
      error("the client refused")
    end
    return createFrame(...)
  end
  M.Clear()
  SlashCmdList.KORWINECONOMY("")
  CreateFrame = createFrame
  has("Command failed:", "said in chat")
  equals(KE.Panel.frame, nil, "nothing kept")
  equals(KorwinEconomyPanel:IsShown(), false, "what was made is hidden")
  -- and the next try builds it whole
  SlashCmdList.KORWINECONOMY("")
  equals(KE.Panel.frame:IsShown(), true, "built")
  equals(KE.Panel.frame.rows[14] ~= nil, true, "to the last row")
  equals(KE.Panel.frame.up ~= nil, true, "and the arrows")
end)

---------------------------------------------------------------------------
-- the command
---------------------------------------------------------------------------

test("the slash commands route", function()
  Fresh()
  Alchemist()
  StonescalePrices()
  local command = SlashCmdList.KORWINECONOMY
  equals(SLASH_KORWINECONOMY1, "/korwineconomy", "slash")
  equals(SLASH_KORWINECONOMY2, "/keconomy", "short slash")

  command("")
  equals(KE.Panel.frame ~= nil and KE.Panel.frame:IsShown(), true, "the report panel opens")
  command("")
  equals(KE.Panel.frame:IsShown(), false, "and closes")
  M.Clear()
  command("chat")
  has("Known recipes by profit if sold to a vendor", "the report in chat")
  M.Clear()
  command("  ah  ")
  has("Known recipes by profit if sold at auction", "ah")
  M.Clear()
  command("best")
  has("Known recipes by profit, sold to a vendor or at auction", "best")
  M.Clear()
  command("help")
  has("/korwineconomy ah|best|de|all - the other rankings, in chat (de: disenchanted)", "help")
  has("/korwineconomy scan - read what is open, and open the next profession not read yet", "help mentions the scan")
  M.Clear()
  command("bogus")
  has("/korwineconomy debug - price sources", "help for an unknown command")
  M.Clear()
  command("7")
  equals(KE.db.opts.rows, 7, "rows")
  has("Known recipes by profit if sold to a vendor", "and a report")
  M.Clear()
  command("500")
  equals(KE.db.opts.rows, 50, "rows are capped")
  M.Clear()
  command("estimates off")
  equals(KE.db.opts.estimates, false, "estimates")
  has("Estimated vendor prices are off", "said")
  M.Clear()
  command("estimates")
  equals(KE.db.opts.estimates, true, "toggled back")
  M.Clear()
  command("pane off")
  equals(KE.db.opts.pane, false, "the block")
  has("The block in the profession window is off.", "said")
  M.Clear()
  command("forget all")
  has("Forgot every recorded vendor price.", "forgotten")
  M.Clear()
  command("debug api")
  has("What this client answers when asked for recipes:", "debug api")
  M.Clear()
  M.Command("scan")
  has("Alchemy: 3 learned recipes.", "scan: what is open is read")
  has("Every profession has been read: Alchemy.", "scan: nothing left to open")
  M.RunAllTimers()
  M.Clear()
  M.Command("debug log")
  has("remembered Alchemy (id 171): 3 learned recipes", "the log on request")
  M.Clear()
  command("debug log clear")
  has("Log cleared.", "cleared")
  equals(#KE.db.log, 0, "empty")
  M.Clear()
  command("debug log")
  has("The log is empty.", "says so")
  M.Clear()
  command("debug prices")
  has("No vendor prices recorded yet. Visit a merchant", "prices still routed")
  M.Clear()
  command("debug item:3372::::::::5:::::")
  has("[Leaded Vial] (id 3372)", "an item still routed")
end)

test("a command that fails says so instead of breaking", function()
  Fresh()
  local run = KE.Report.Run
  KE.Report.Run = function()
    error("boom")
  end
  SlashCmdList.KORWINECONOMY("chat")
  has("Command failed:", "reported")
  KE.Report.Run = run
end)

test("debug describes the sources and the selected recipe", function()
  PaneWith(3471)
  KE.db.vendor[3372] = { price = 34 }
  M.itemTree[3372] = { count = 0, everywhere = true, buyPrice = 200 }
  M.auctionAge[3372] = 3
  KE.Report.Debug("")
  has("KorwinEconomy 0.9.0-test", "version")
  has("Vendor discount on estimated prices: 15% (faction 72, Revered).", "discount")
  has("Auctionator: linked, through its external API.", "Auctionator")
  has("Vendor prices recorded here: 1. Estimates from ItemTree: on.", "counts")
  has("Profession window: hooked.", "the window")
  has("Recipes remembered for this character: nothing yet", "nothing remembered")
  has("[Leaded Vial] (id 3372)", "the example")
  has("sells to a vendor for 10c", "what a vendor pays for it")
  has("auction price 50c, 3 days ago", "its auction price")
  has("vendor price recorded here: 34c", "recorded")
  has("vendor price in Auctionator's merchant record: 36c", "Auctionator's")
  has("vendor price estimated from ItemTree: 1s 70c", "the estimate")
  has("vendor price used: 34c (learned)", "the one used")
  has("[Stonescale Oil], one craft makes 2:", "the recipe")
  has("[Stonescale Eel] x1: 1s 20c from the auction house", "the eel")
  has("buy below 2s 16c for a profit at a vendor, 4s 22c at auction", "its buy-below prices")
  has("[Leaded Vial] x1: 34c from a vendor", "the vial")
  has("both known: auction 50c, vendor 34c (learned)", "both its prices")
  has("cost 1s 54c, sold to a vendor +96c, sold at auction +3s 02c", "the totals")
  has("debug api for how the client lists recipes", "points at debug api")
  lacks("failed", "no error")
  M.CloseProfessions()
end)

test("debug names the professions it remembers", function()
  Fresh()
  Alchemist({ 3471 })
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunTimers()
  Remembered()[185] = { name = "Cooking", ids = { 70021, 70005 }, time = M.now - 200000 }
  KE.Report.Debug("")
  has("Recipes remembered for this character: Alchemy (id 171): 1 recipe, read just now; Cooking (id 185): 2 recipes, read 2 days ago", "remembered")
end)

test("debug has an item, every recorded price, or advice", function()
  Fresh()
  M.CloseProfessions()
  StonescalePrices()
  KE.Report.Debug("item:3372::::::::5:::::")
  has("[Leaded Vial] (id 3372)", "the item")
  has("vendor price recorded here: ?", "none recorded")
  has("vendor price in Auctionator's merchant record: 36c", "Auctionator's")

  M.Clear()
  KE.Report.Debug("")
  has("Open a profession window and select a recipe to see its breakdown here.", "advice, no window open")

  M.Clear()
  KE.Report.Debug("prices")
  has("No vendor prices recorded yet. Visit a merchant", "none recorded")

  KE.db.vendor[3372] = { price = 34, time = time() - 2 * 86400 }
  M.Clear()
  KE.Report.Debug("prices")
  has("1 vendor prices recorded here:", "listed")
  has("[Leaded Vial] (id 3372): 34c, 2 days ago", "with its age")
end)

test("debug api says what the client answers", function()
  Fresh()
  Alchemist()
  KE.Report.DescribeClient()
  has("there: GetAllRecipeIDs, GetFilteredRecipeIDs, IsDataSourceChanging", "the calls that are there")
  has("missing: none", "and the ones that are not")
  has("open now: Alchemy (id 171), 3 learned recipes", "the open profession")
  has("list rebuilding: no, NPC crafting: no, guild list: no, someone else's linked list: no", "the flags")
  has("GetAllRecipeIDs: 3 ids, GetFilteredRecipeIDs: 3 ids", "the lists")
  has("spell book: Alchemy (id 171)", "the spell book")
  has("remembered for this character: nothing yet", "nothing remembered")
  has("without opening, Alchemy: id 171=0, id+line=0, enum 3=0, enum+line=0 -> nothing trusted", "the documented call, tried every way, answering nothing")
  has("GetAllProfessionTradeSkillLines: 0 skill lines", "as it did in game at first")

  -- should any way of asking answer, the probe shows which
  M.Clear()
  M.documentedSpells = { [171] = { 3471, 3478 }, [3] = { 3471 } }
  M.documentedSkillLines = { 171 }
  M.documentedProfessions = { [171] = { professionID = 171, professionName = "Alchemy", skillLevel = 150, profession = 3 } }
  KE.Report.DescribeClient()
  has("without opening, Alchemy: id 171=2, id+line=2, enum 3=1, enum+line=1, info 3=1, info+line=1 -> trusted: 1 learned recipes, asked by id 171",
    "every way's count, and the first list that is the profession's own")
  has("GetAllProfessionTradeSkillLines: 1 skill lines", "the skill lines it answers")
  M.documentedSpells, M.documentedSkillLines, M.documentedProfessions = nil, {}, nil

  M.Clear()
  C_TradeSkillUI.GetProfessionSpells = nil
  M.baseProfession, M.tradeSkillLinked = nil, true
  KE.Report.DescribeClient()
  has("missing: GetProfessionSpells", "says which call is missing")
  has("open now: nothing of this character's own", "nothing open")
  lacks("without opening", "and does not try what is not there")
  lacks("failed", "no error")
  C_TradeSkillUI.GetProfessionSpells, M.tradeSkillLinked = getProfessionSpells, false
end)

---------------------------------------------------------------------------
-- the saved variables
---------------------------------------------------------------------------

test("what the client saves is the table the add-on filled", function()
  Fresh()
  _G.KORWIN_ECONOMY_DB, KE.db = nil, nil -- the first ever load: nothing saved, nothing loaded
  equals(type(KE.LoadDatabase()), "table", "a table to work in")
  KE.db.vendor[3372] = { price = 34 }
  Alchemist({ 3471 })
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunTimers()
  KE.Log("a line")

  -- The client saves the global at every /reload, and hands it back afterwards. A table the
  -- add-on built but never put into the global would be lost, and the file would read "nil".
  local saved = _G.KORWIN_ECONOMY_DB
  equals(type(saved), "table", "the global holds the table")
  if type(saved) == "table" then
    equals(saved, KE.db, "the very table the add-on filled")
    KE.db = nil
    equals(KE.LoadDatabase(), saved, "the same table comes back")
    equals(saved.vendor[3372].price, 34, "a recorded price")
    equals(IDs(saved.recipes["Korwin-Stormrage"][171].ids), "3471", "a remembered profession")
    if not saved.log[#saved.log]:match(" a line$") then
      Fail("the log line should have been kept. The last is: " .. tostring(saved.log[#saved.log]))
    end
  end
end)

test("saved variables survive, and every option has a default", function()
  Fresh()
  _G.KORWIN_ECONOMY_DB = {
    vendor = { [3372] = { price = 34 } },
    recipes = { ["Korwin-Stormrage"] = { [171] = { name = "Alchemy", ids = { 3471 } } } },
    opts = { rows = "30" },
  }
  KE.db = nil
  local saved = KE.LoadDatabase()
  equals(saved.vendor[3372].price, 34, "a recorded price")
  equals(IDs(saved.recipes["Korwin-Stormrage"][171].ids), "3471", "a remembered profession")
  equals(saved.opts.rows, 30, "the rows")
  equals(saved.opts.estimates, true, "estimates default to on")
  equals(saved.opts.pane, true, "the block to on")
  equals(saved.opts.debug, false, "debug to off")

  _G.KORWIN_ECONOMY_DB = "broken"
  KE.db = nil
  saved = KE.LoadDatabase()
  equals(type(saved.vendor), "table", "vendor prices rebuilt")
  equals(type(saved.recipes), "table", "remembered professions rebuilt")
  equals(KE.LoadDatabase(), saved, "and kept")
end)

test("each character's remembered professions are her own", function()
  Fresh()
  Alchemist({ 3471 })
  M.playerName = "Templar"
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunTimers()
  equals(KE.db.recipes["Korwin-Stormrage"], nil, "not under Korwin")
  equals(KE.db.recipes["Templar-Stormrage"][171] ~= nil, true, "under Templar")
  M.playerName = nil
  equals(KE.Recipe.CharacterKey(), nil, "nobody before the player is in the world")
  equals(IDs(KE.Recipe.Known()), "3471", "but what is open is still read")
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunTimers()
  equals(next(KE.db.recipes["Templar-Stormrage"]), 171, "and nothing new was filed under anyone")
  M.playerName = "Korwin"
end)

test("a character is keyed by her realm's number when the realm has no name", function()
  Fresh()
  M.realm = "" -- what this client answers since patch 1.60.1.71037
  equals(KE.Recipe.CharacterKey(), "Korwin-realm1", "the number in her GUID stands in for the realm")
  -- on Classic-style clients the GUID spells the realm's name in hexadecimal instead
  M.playerGuid = "Player-4B6F7277696E-000002CD"
  equals(KE.Recipe.CharacterKey(), "Korwin-Korwin", "Korwin, decoded")
  M.playerGuid = "Player-ABC-1" -- half a byte is not a name
  equals(KE.Recipe.CharacterKey(), "Korwin-realmABC", "so it stays a number")
  M.playerGuid = "Player-00FF00-1" -- nor are bytes no name is made of
  equals(KE.Recipe.CharacterKey(), "Korwin-realm00FF00", "nor is that")
  M.playerGuid = "nonsense"
  equals(KE.Recipe.CharacterKey(), "Korwin", "and with nothing to go on, her name alone")
  M.normalizedRealm = "Korwin" -- should a normalized name exist after all, it is used
  equals(KE.Recipe.CharacterKey(), "Korwin-Korwin", "the normalized name")
  M.normalizedRealm, M.playerGuid = nil, nil
  equals(KE.Recipe.CharacterKey(), "Korwin", "the name alone")
  M.realm, M.playerGuid = "Stormrage", "Player-1-000002CD"
end)

test("two characters of one name on different realms are not mixed up", function()
  Fresh()
  M.realm = ""
  Alchemist({ 3471 })
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunTimers()
  M.playerGuid = "Player-2-00000ABC" -- the same name on another realm
  equals(KE.db.recipes["Korwin-realm2"], nil, "the other realm knows nothing of these recipes")
  M.realm = "Stormrage"
end)

test("what an earlier version filed under a name alone is moved to the proper key", function()
  Fresh()
  M.realm = ""
  KE.db.recipes["Korwin-"] = { [129] = { name = "First Aid", ids = { 7453, 7454 }, time = 1 } }
  Alchemist({ 3471 })
  M.FireEvent("TRADE_SKILL_SHOW")
  M.RunTimers()
  equals(KE.db.recipes["Korwin-"], nil, "the old key is gone")
  local stored = KE.db.recipes["Korwin-realm1"]
  equals(stored[129] ~= nil, true, "First Aid kept")
  equals(stored[171] ~= nil, true, "and alchemy added beside it")
  M.realm = "Stormrage"
end)

__log(string.format("%d tests passed, %d failed, Lua %s", passed, FAILURES, _VERSION))
