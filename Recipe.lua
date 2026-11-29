-- KorwinEconomy: recipes.
-- Turns a recipe's schematic into priced reagents and the figures Pane.lua and Report.lua
-- show: what one craft costs, what it earns sold to a vendor or at auction, and the most that
-- can be paid for each reagent before an earning is gone, the others held at their price.
-- The last section is where the known recipes come from.

local KE = KorwinEconomy

local Recipe = {}
KE.Recipe = Recipe

local itemDetails = {} -- this session's item details, [itemID] = { name, link, sellPrice, quality, itemLevel, classID }

---------------------------------------------------------------------------
-- items
---------------------------------------------------------------------------

-- name, link, vendor sale price, quality, item level and class of an item:
-- { name, link, sellPrice, quality, itemLevel, classID }.
-- The client has to fetch the details of an item it has not seen this session, so the first
-- answer is nil; by then the request is on its way (GET_ITEM_INFO_RECEIVED says when done).
function Recipe.ItemInfo(itemID)
  local known = itemDetails[itemID]
  if known then
    return known
  end

  -- The client answers itemName, itemLink, quality, itemLevel, ..., sellPrice (the eleventh),
  -- classID (the twelfth). pcall's own answer comes first, so each is one further on.
  local answers
  if C_Item and C_Item.GetItemInfo then
    answers = { pcall(C_Item.GetItemInfo, itemID) }
  elseif GetItemInfo then
    answers = { pcall(GetItemInfo, itemID) }
  end
  local name, link, sellPrice, quality, itemLevel, classID
  if answers and answers[1] then
    name, link, quality, itemLevel = answers[2], answers[3], answers[4], answers[5]
    sellPrice, classID = answers[12], answers[13]
  end
  if not name then
    return nil
  end

  local entry = {
    name = name, link = link, sellPrice = tonumber(sellPrice) or 0,
    quality = tonumber(quality), itemLevel = tonumber(itemLevel), classID = tonumber(classID),
  }
  itemDetails[itemID] = entry
  return entry
end

-- Drops the session's item details (the tests use it to replay a cold start).
function Recipe.ForgetItemDetails()
  itemDetails = {}
end

---------------------------------------------------------------------------
-- schematics
---------------------------------------------------------------------------

-- The reagents a craft always uses up, as { itemIDs = { the alternatives }, qty = n }.
-- Optional and finishing slots are left out: a craft does not need them.
local function ConsumedReagents(schematic)
  local slots = {}
  local basicType = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic or 0
  local list = type(schematic) == "table" and schematic.reagentSlotSchematics
  if type(list) ~= "table" then
    return slots
  end
  for _, slot in ipairs(list) do
    local quantity = tonumber(slot.quantityRequired) or 0
    if quantity > 0 and type(slot.reagents) == "table" and (slot.reagentType == nil or slot.reagentType == basicType) then
      local itemIDs = {}
      for _, reagent in ipairs(slot.reagents) do
        local itemID = reagent.itemID or (type(reagent.reagent) == "table" and reagent.reagent.itemID)
        if itemID then
          itemIDs[#itemIDs + 1] = itemID
        end
      end
      if #itemIDs > 0 then
        slots[#slots + 1] = { itemIDs = itemIDs, qty = quantity }
      end
    end
  end
  return slots
end

---------------------------------------------------------------------------
-- one craft
---------------------------------------------------------------------------

-- The reagent of a slot at its cheapest: every alternative is priced at the lower of its
-- auction and vendor price, and the least expensive one is kept. Of two equal prices the
-- vendor's is kept: it is the surer buy.
local function CheapestReagent(itemIDs, quantity, pending)
  local best, alternatives = nil, {}
  for _, itemID in ipairs(itemIDs) do
    local vendor, vendorSource = KE.Prices.Vendor(itemID)
    local auction = KE.Prices.Auction(itemID)
    local price, source
    if auction and vendor then
      if auction < vendor then
        price, source = auction, "auction"
      else
        price, source = vendor, vendorSource
      end
    elseif auction then
      price, source = auction, "auction"
    elseif vendor then
      price, source = vendor, vendorSource
    end

    local item = Recipe.ItemInfo(itemID)
    if not item then
      pending = true
    end
    local entry = {
      itemID = itemID,
      qty = quantity,
      name = (item and item.name) or ("item " .. itemID),
      link = item and item.link,
      auction = auction,
      vendor = vendor,
      vendorSource = vendorSource,
      price = price,
      source = source,
    }
    alternatives[#alternatives + 1] = entry
    if price and (not best or price < best.price) then
      best = entry
    end
  end
  return best or alternatives[1], pending
end

-- Analyses one craft of a recipe. schematic is optional: the profession window's copy of it.
-- Returns nil when the client has no schematic for the recipe, else a table:
--   recipeID, name, quantity   the recipe and what one craft makes
--   output                     { itemID, name, link, sellPrice, auction }, or nil for an enchant
--   reagents                   per consumed slot: { itemID, name, link, qty, price, source,
--                              auction, vendor, vendorSource, breakEvenVendor, breakEvenAH }
--   cost                       the reagents' price, nil if one of them has none
--   complete, missing          false and the unpriced reagents when a price is missing
--   pending                    true while item details are still arriving
--   vendorRevenue, vendorProfit   selling the craft's output to a vendor
--   ahRevenue, ahProfit           selling it at auction, the house's cut taken off
--   deRevenue, deProfit           disenchanting it and selling the materials at auction
--   disenchant                    one of the output disenchanted (Disenchant.Value), or nil when it
--                                 cannot be disenchanted
function Recipe.Analyze(recipeID, schematic)
  local api = C_TradeSkillUI
  if not api then
    return nil
  end

  local info
  if type(api.GetRecipeInfo) == "function" then
    local ok, recipeInfo = pcall(api.GetRecipeInfo, recipeID)
    if ok then
      info = recipeInfo
    end
  end
  if type(schematic) ~= "table" and type(api.GetRecipeSchematic) == "function" then
    local ok, recipeSchematic = pcall(api.GetRecipeSchematic, recipeID, false)
    if ok then
      schematic = recipeSchematic
    end
  end
  if type(schematic) ~= "table" then
    return nil
  end

  local result = {
    recipeID = recipeID,
    name = (type(info) == "table" and info.name) or schematic.name or ("recipe " .. tostring(recipeID)),
    quantity = tonumber(schematic.quantityMin) or 1,
    output = nil,
    reagents = {},
    cost = nil,
    complete = true,
    missing = {},
    pending = false,
  }

  local outputID = schematic.outputItemID
  if not outputID and type(api.GetRecipeOutputItemData) == "function" then
    local ok, output = pcall(api.GetRecipeOutputItemData, recipeID)
    if ok and type(output) == "table" then
      outputID = output.itemID
    end
  end
  if outputID then
    local item = Recipe.ItemInfo(outputID)
    if not item then
      result.pending = true
    end
    result.output = {
      itemID = outputID,
      name = item and item.name,
      link = item and item.link,
      sellPrice = item and item.sellPrice,
      auction = KE.Prices.Auction(outputID),
    }
    -- KE.Disenchant may be missing: a file added to a running game is found only after a restart
    if item and KE.Disenchant then
      result.disenchant = KE.Disenchant.Value(outputID)
    end
  end

  local cost = 0
  for _, slot in ipairs(ConsumedReagents(schematic)) do
    local reagent
    reagent, result.pending = CheapestReagent(slot.itemIDs, slot.qty, result.pending)
    result.reagents[#result.reagents + 1] = reagent
    if reagent.price then
      cost = cost + reagent.price * reagent.qty
    else
      result.complete = false
      result.missing[#result.missing + 1] = reagent
    end
  end

  local output = result.output
  if output and output.sellPrice and output.sellPrice > 0 then
    result.vendorRevenue = output.sellPrice * result.quantity
  end
  if output and output.auction then
    result.ahRevenue = output.auction * result.quantity * (1 - KE.AH_CUT)
  end
  -- disenchanted, all a craft makes, the materials sold at auction (the cut already taken off)
  if result.disenchant and result.disenchant.auction then
    result.deRevenue = result.disenchant.auction * result.quantity
  end
  if result.complete then
    result.cost = cost
    if result.vendorRevenue then
      result.vendorProfit = result.vendorRevenue - cost
    end
    if result.ahRevenue then
      result.ahProfit = result.ahRevenue - cost
    end
    if result.deRevenue then
      result.deProfit = result.deRevenue - cost
    end
    -- Each reagent may cost the craft everything the others leave of an earning.
    for _, reagent in ipairs(result.reagents) do
      local others = cost - reagent.price * reagent.qty
      if result.vendorRevenue then
        reagent.breakEvenVendor = (result.vendorRevenue - others) / reagent.qty
      end
      if result.ahRevenue then
        reagent.breakEvenAH = (result.ahRevenue - others) / reagent.qty
      end
      if result.deRevenue then
        reagent.breakEvenDE = (result.deRevenue - others) / reagent.qty
      end
    end
  end
  return result
end

---------------------------------------------------------------------------
-- the known recipes: the open profession
---------------------------------------------------------------------------

-- This client keeps the recipes of one profession at a time: those of the window it has
-- open. They are read with GetAllRecipeIDs, which is missing from the client's API dump but
-- is what it serves (the documented GetProfessionSpells answered nothing on 1.60.1.71139).
-- So the add-on reads the open profession, remembers each one it has seen, and
-- /korwineconomy scan opens them all in turn.

local function TradeSkill()
  return C_TradeSkillUI or nil
end

-- True while the client is rebuilding the open list; it announces a list in bursts.
function Recipe.IsDataSourceChanging()
  local api = TradeSkill()
  return api ~= nil and type(api.IsDataSourceChanging) == "function" and api.IsDataSourceChanging() or false
end

-- False for a list of someone else's recipes: a linked profession, a guild's, an NPC's.
-- A flag can come back as a secret value, which cannot even be tested for truth; the caller
-- keeps this call under pcall and treats an error as "not her own".
local function IsOwnList(api)
  for _, name in ipairs({ "IsNPCCrafting", "IsTradeSkillGuild", "IsTradeSkillLinked" }) do
    if type(api[name]) == "function" then
      local ok, flag = pcall(api[name])
      if ok and flag then
        return false
      end
    end
  end
  return true
end

-- The profession whose window the client has open, with the recipes the character has
-- learned in it: { skillLineID, name, recipeIDs, filtered }. Nil when nothing of the
-- character's own is open, or the client is still rebuilding the list. filtered is true when
-- only the window's own, search-filtered list could be read.
function Recipe.OpenProfession()
  local api = TradeSkill()
  if not api then
    return nil
  end
  local listAll = type(api.GetAllRecipeIDs) == "function" and api.GetAllRecipeIDs or nil
  local listFunction = listAll or (type(api.GetFilteredRecipeIDs) == "function" and api.GetFilteredRecipeIDs or nil)
  if not listFunction or Recipe.IsDataSourceChanging() then
    return nil
  end
  local base = type(api.GetBaseProfessionInfo) == "function" and api.GetBaseProfessionInfo() or nil
  local ownOK, own = pcall(IsOwnList, api)
  if type(base) ~= "table" or not base.professionID or base.professionID == 0 or not (ownOK and own) then
    return nil
  end

  local learned, seen = {}, {}
  local ok, ids = pcall(listFunction)
  for _, recipeID in ipairs(ok and type(ids) == "table" and ids or {}) do
    if not seen[recipeID] then
      seen[recipeID] = true
      local okInfo, info = pcall(api.GetRecipeInfo, recipeID)
      -- A gathering entry (Herbalism and Fishing each have one) is no craft: nothing is bought,
      -- and what turns up is the game's choosing.
      if okInfo and type(info) == "table" and info.learned and not info.isDummyRecipe and not info.isGatheringRecipe then
        learned[#learned + 1] = recipeID
      end
    end
  end
  return {
    skillLineID = base.professionID,
    name = base.professionName or tostring(base.professionID),
    recipeIDs = learned,
    filtered = listAll == nil,
  }
end

---------------------------------------------------------------------------
-- the known recipes: every profession the add-on has seen
---------------------------------------------------------------------------

local READ_DELAY = 0.8 -- the client announces a list in bursts; read once they have settled

local readToken = 0 -- only the read asked for last is carried out

-- The realm out of a player's GUID, "Player-<realm>-<character>"; nil when there is nothing
-- to read. On some clients the realm part is the realm's name spelled in hexadecimal
-- (Korwin = 4B6F7277696E); on others it is the realm's number.
local function RealmFromGUID(guid)
  local token = type(guid) == "string" and guid:match("^Player%-(%x+)%-") or nil
  if not token then
    return nil
  end
  if token:match("^%d+$") then
    return "realm" .. token
  end
  local decoded
  if #token % 2 == 0 then
    decoded = token:gsub("%x%x", function(pair)
      return string.char(tonumber(pair, 16))
    end)
  end
  if decoded and #decoded >= 2 and not decoded:find("[^%w '%-]") then
    return decoded
  end
  return "realm" .. token
end

-- "Name-Realm": who the character is, the key her professions are remembered under. On this
-- client the realm has no name to be had by asking (patch 1.60.1.71037 made GetRealmName and
-- GetNormalizedRealmName answer ""), so it is read out of her GUID instead.
function Recipe.CharacterKey()
  local name = UnitName and UnitName("player")
  if not name then
    return nil
  end
  local realm = ""
  if GetNormalizedRealmName then
    realm = GetNormalizedRealmName() or ""
  end
  if realm == "" and GetRealmName then
    realm = GetRealmName() or ""
  end
  if realm == "" and UnitGUID then
    realm = RealmFromGUID(UnitGUID("player")) or ""
  end
  if realm ~= "" then
    return name .. "-" .. realm
  end
  return name
end

-- Where this character's professions are remembered: [skillLineID] = { name, ids, time }.
local function StoredProfessions()
  local key = Recipe.CharacterKey()
  local all = KE.db and KE.db.recipes
  if not key or type(all) ~= "table" then
    return nil
  end
  if type(all[key]) ~= "table" then
    -- Builds before the fourth day's (0.9.0) filed a character under her name alone, the realm being unnamed.
    local bare = UnitName and UnitName("player")
    local moved = bare and (all[bare .. "-"] or all[bare]) or nil
    if type(moved) == "table" then
      all[bare .. "-"], all[bare] = nil, nil
    end
    all[key] = type(moved) == "table" and moved or {}
  end
  return all[key]
end

-- Remembers what the open profession's window holds, and gives it back (see OpenProfession).
-- An empty list is not stored: it nearly always means the data has not arrived yet.
function Recipe.RecordOpenProfession()
  local open = Recipe.OpenProfession()
  local stored = StoredProfessions()
  if not open or not stored or #open.recipeIDs == 0 then
    return nil
  end
  local before = stored[open.skillLineID]
  if not before or before.name ~= open.name or #(before.ids or {}) ~= #open.recipeIDs then
    KE.Log("remembered %s (id %d): %d learned recipes", open.name, open.skillLineID, #open.recipeIDs)
  end
  stored[open.skillLineID] = { name = open.name, ids = open.recipeIDs, time = time() }
  return open
end

-- Reads the open profession once its list has settled. Called for every trade skill event.
function Recipe.ReadOpenProfessionSoon()
  readToken = readToken + 1
  local token = readToken
  local function read(attempt)
    if token ~= readToken then
      return -- a later event asked as well; that read will do
    end
    if Recipe.IsDataSourceChanging() and attempt < 10 then
      C_Timer.After(READ_DELAY, function()
        read(attempt + 1)
      end)
      return
    end
    KE.Safely("Profession list", Recipe.RecordOpenProfession)
    if not Recipe.AllLive() then
      KE.Safely("Without opening", Recipe.ProbeWithoutOpening)
    end
  end
  C_Timer.After(READ_DELAY, function()
    read(1)
  end)
end

---------------------------------------------------------------------------
-- the known recipes: without opening anything, if the client allows it
---------------------------------------------------------------------------

-- GetProfessionSpells is documented to list a profession's known recipes without its window
-- being open. What it takes for a profession is not said, and this add-on's first version got
-- nothing from it. So every way of calling it is tried for each profession, and a list is
-- trusted only when every recipe in it is one the character has learned in that profession.
-- live[skillLineID] = { how, ids } then holds it for the session.

local live = {}
local allLive = false
local reported = {} -- professions already logged as answering nothing

-- The learned recipes of a skill line in a list, or nil when the list cannot be trusted.
local function Trusted(skillLineID, list)
  local api = C_TradeSkillUI
  -- A list too long to be one profession's is not looked through at all: no hitch at login.
  if type(list) ~= "table" or #list == 0 or #list > 3000 or not api then
    return nil
  end
  local ids = {}
  for _, recipeID in ipairs(list) do
    if type(recipeID) == "number" then
      local okInfo, info = pcall(api.GetRecipeInfo, recipeID)
      local learned = okInfo and type(info) == "table" and info.learned and not info.isDummyRecipe and not info.isGatheringRecipe
      if learned then
        local okLine, inLine = pcall(api.IsRecipeInSkillLine, recipeID, skillLineID)
        if api.IsRecipeInSkillLine == nil or (okLine and inLine) then
          ids[#ids + 1] = recipeID
        end
      end
    end
  end
  if #ids == 0 then
    return nil
  end
  if api.IsRecipeInSkillLine == nil then
    -- With no way to check the skill line, only a list holding everything read from the
    -- profession's window will do.
    local stored = StoredProfessions()
    local remembered = stored and stored[skillLineID] or nil
    if type(remembered) ~= "table" then
      return nil
    end
    local seen = {}
    for _, recipeID in ipairs(ids) do
      seen[recipeID] = true
    end
    for _, recipeID in ipairs(remembered.ids or {}) do
      if not seen[recipeID] then
        return nil
      end
    end
  end
  return ids
end

-- Asks the documented call for one profession every way it might be meant. The first list that
-- can be trusted is kept for the session. Gives it, and what each way answered.
function Recipe.FindLive(profession)
  local api = C_TradeSkillUI
  if not api or type(api.GetProfessionSpells) ~= "function" then
    return nil, "no such call"
  end
  local id = profession.skillLineID
  local byName -- the profession's number in Enum.Profession, if it has one
  for name, value in pairs(Enum and Enum.Profession or {}) do
    if name == profession.name then
      byName = value
    end
  end
  local read, info = pcall(api.GetProfessionInfoBySkillLineID, id)
  local byInfo = read and type(info) == "table" and tonumber(info.profession) or nil

  local answers = {}
  local function ask(how, ...)
    local ok, list = pcall(api.GetProfessionSpells, ...)
    local count = ok and type(list) == "table" and #list or nil
    answers[#answers + 1] = string.format("%s=%s", how, count and tostring(count) or (ok and "no table" or "error"))
    if not live[id] then
      local ids = Trusted(id, list)
      if ids then
        live[id] = { how = how, ids = ids }
      end
    end
  end
  ask("id " .. id, id)
  ask("id+line", id, id)
  if byName then
    ask("enum " .. byName, byName)
    ask("enum+line", byName, id)
  end
  if byInfo then
    ask("info " .. byInfo, byInfo)
    ask("info+line", byInfo, id)
  end
  return live[id], table.concat(answers, ", ")
end

-- Asks for every profession in the spell book, so that what the call can give is known without
-- the player doing anything. The profession whose window is open is left out, so that a list
-- is only ever trusted with the window shut. Says whether every profession is had this way.
function Recipe.ProbeWithoutOpening()
  local professions = Recipe.CharacterProfessions()
  if #professions == 0 then
    return false
  end
  local open = Recipe.OpenProfession()
  local openID = open and open.skillLineID or nil
  local all = true
  for _, profession in ipairs(professions) do
    local id = profession.skillLineID
    if id == openID and not live[id] then
      all = false -- not asked while its own window is open
    else
      local before = live[id]
      local got, answers = Recipe.FindLive(profession)
      if got then
        if not before then
          KE.Log("without opening: %s (id %d) gives %d learned recipes, asked by %s", profession.name, id, #got.ids, got.how)
        end
      else
        all = false
        if not reported[id] then
          reported[id] = true
          KE.Log("without opening: %s (id %d) gives nothing; %s", profession.name, id, answers)
        end
      end
    end
  end
  allLive = all
  return all
end

-- Some seconds after login, once the character is in the world.
function Recipe.ProbeSoon()
  C_Timer.After(5, function()
    KE.Safely("Without opening", Recipe.ProbeWithoutOpening)
  end)
end

function Recipe.Live(skillLineID)
  return live[skillLineID]
end

function Recipe.AllLive()
  return allLive
end

-- Forgets what was trusted, so that it is asked again (the tests start each case cold).
function Recipe.ForgetLive()
  live, allLive, reported = {}, false, {}
end

-- "[4, 5, 3, nil, nil]": what GetProfessions answered, for the log.
local function ShowSlots(answers)
  local parts = {}
  for position = 1, 5 do
    parts[position] = tostring(answers[position])
  end
  return "[" .. table.concat(parts, ", ") .. "]"
end

-- The character's professions as Blizzard's own profession book reads them, from the spell
-- book: { { skillLineID, name } }, in the spell book's order. With trace, what it saw goes to
-- the log. Falls back to the documented trade skill calls.
function Recipe.CharacterProfessions(trace)
  local professions, seen = {}, {}
  if type(GetProfessions) == "function" and type(GetProfessionInfo) == "function" then
    -- GetProfessions answers five numbers, by position: the first primary profession, the
    -- second, First Aid, fishing, cooking. Each number is that profession's index in the
    -- spell book, which on this client is not its position among the five, and a profession
    -- the character lacks leaves a gap. The number is what GetProfessionInfo takes.
    local ok, answers = pcall(function()
      return { GetProfessions() }
    end)
    if ok and type(answers) == "table" then
      local positions = {}
      for position in pairs(answers) do
        positions[#positions + 1] = position
      end
      table.sort(positions)
      if trace then
        KE.Log("spell book: GetProfessions() = %s", ShowSlots(answers))
      end
      for _, position in ipairs(positions) do
        local index = answers[position]
        local read, values = pcall(function()
          return { GetProfessionInfo(index) }
        end)
        local name, skillLineID = read and values[1] or nil, read and values[7] or nil
        if trace then
          KE.Log("spell book: position %d is index %s: %s, skill line %s",
            position, tostring(index), tostring(name), tostring(skillLineID))
        end
        if name and name ~= "" and skillLineID and skillLineID ~= 0 and not seen[skillLineID] then
          seen[skillLineID] = true
          professions[#professions + 1] = { skillLineID = skillLineID, name = name }
        end
      end
    end
  end
  if #professions > 0 then
    return professions
  end

  local api = TradeSkill()
  if api and type(api.GetAllProfessionTradeSkillLines) == "function" then
    local ok, skillLines = pcall(api.GetAllProfessionTradeSkillLines)
    for _, skillLineID in ipairs(ok and type(skillLines) == "table" and skillLines or {}) do
      local read, info = pcall(api.GetProfessionInfoBySkillLineID, skillLineID)
      local name = read and type(info) == "table" and info.professionName or nil
      local learned = read and type(info) == "table" and (tonumber(info.skillLevel) or 0) > 0
      if name and learned and not seen[skillLineID] then
        seen[skillLineID] = true
        professions[#professions + 1] = { skillLineID = skillLineID, name = name }
      end
    end
  end
  return professions
end

-- Every recipe the character has learned that the add-on knows of, as
-- { { recipeID, profession } }: the open profession's, and those of the professions whose
-- windows it has read before.
function Recipe.Known()
  local known, seen = {}, {}
  local function add(recipeIDs, profession)
    for _, recipeID in ipairs(recipeIDs or {}) do
      if not seen[recipeID] then
        seen[recipeID] = true
        known[#known + 1] = { recipeID = recipeID, profession = profession }
      end
    end
  end

  for _, profession in ipairs(Recipe.CharacterProfessions()) do
    local got = live[profession.skillLineID]
    if got then
      add(got.ids, profession.name)
    end
  end

  local open = Recipe.OpenProfession()
  if open then
    add(open.recipeIDs, open.name)
  end
  local stored = StoredProfessions()
  if stored then
    local skillLineIDs = {}
    for skillLineID in pairs(stored) do
      skillLineIDs[#skillLineIDs + 1] = skillLineID
    end
    table.sort(skillLineIDs)
    for _, skillLineID in ipairs(skillLineIDs) do
      local entry = stored[skillLineID]
      if type(entry) == "table" and (not open or skillLineID ~= open.skillLineID) then
        add(entry.ids, entry.name or tostring(skillLineID))
      end
    end
  end
  return known
end

-- Which professions a report can draw on: { open, read = { { skillLineID, name, when } },
-- missing = { { skillLineID, name } } }, the last being professions never read.
function Recipe.Coverage()
  local coverage = { open = Recipe.OpenProfession(), read = {}, missing = {} }
  local seenID, seenName = {}, {}
  local function note(skillLineID, name, when)
    seenID[skillLineID] = true
    seenName[name] = true
    coverage.read[#coverage.read + 1] = { skillLineID = skillLineID, name = name, when = when }
  end
  local professions = Recipe.CharacterProfessions()
  for _, profession in ipairs(professions) do
    if live[profession.skillLineID] then
      note(profession.skillLineID, profession.name, "always")
    end
  end
  -- a profession already counted, as had without a window, is not counted again
  if coverage.open and not seenID[coverage.open.skillLineID] then
    note(coverage.open.skillLineID, coverage.open.name, "open now")
  end
  for skillLineID, entry in pairs(StoredProfessions() or {}) do
    if type(entry) == "table" and not seenID[skillLineID] then
      note(skillLineID, entry.name or tostring(skillLineID), KE.Since(entry.time))
    end
  end
  for _, profession in ipairs(Recipe.CharacterProfessions()) do
    if not seenID[profession.skillLineID] and not seenName[profession.name] then
      coverage.missing[#coverage.missing + 1] = profession
    end
  end
  table.sort(coverage.read, function(first, second)
    return tostring(first.name) < tostring(second.name)
  end)
  return coverage
end
