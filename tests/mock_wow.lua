-- A stand-in for the parts of the WoW client that KorwinEconomy touches.
-- A test sets a situation up in the M tables, drives the add-on, and reads M.printed or the
-- frames back. Only what the add-on uses is here, so a new client call needs a new stand-in.
--
-- The trade skill part follows the client as Blizzard's own Camelot profession code uses it:
-- it holds one profession's recipes at a time, those of the open window, read with
-- GetAllRecipeIDs; the character's professions are in the spell book; a window's list arrives
-- a moment after it is opened.

local M = {}
_G.MOCK = M

---------------------------------------------------------------------------
-- chat
---------------------------------------------------------------------------

M.printed = {} -- every chat line as the add-on gave it
function print(...)
  local parts = {}
  for index = 1, select("#", ...) do
    parts[#parts + 1] = tostring(select(index, ...))
  end
  M.printed[#M.printed + 1] = table.concat(parts, " ")
end

-- A line without its colour codes, each item link reduced to the name in brackets.
local function Plain(text)
  text = text:gsub("|c%x%x%x%x%x%x%x%x", "")
  text = text:gsub("|H[%a:]+[%d:%a%-]-|h", "")
  text = text:gsub("|h", "")
  return (text:gsub("|r", ""))
end

function M.Clear()
  M.printed = {}
end

-- the chat so far, plain
function M.Text()
  local lines = {}
  for index, line in ipairs(M.printed) do
    lines[index] = Plain(line)
  end
  return table.concat(lines, "\n")
end

-- the chat so far, exactly as the add-on gave it
function M.Raw()
  return table.concat(M.printed, "\n")
end

-- true when some chat line contains the text as it is
function M.Contains(text)
  for _, line in ipairs(M.printed) do
    if Plain(line):find(text, 1, true) then
      return true
    end
  end
  return false
end

---------------------------------------------------------------------------
-- the clock
---------------------------------------------------------------------------

M.now = 1700000000 -- what time() answers; it moves forward with every timer that runs
function time()
  return M.now
end

M.profileMs = 636 -- what debugprofilestop() answers, in milliseconds
function debugprofilestop()
  return M.profileMs
end
date = os.date

---------------------------------------------------------------------------
-- items
---------------------------------------------------------------------------

M.items = {} -- [itemID] = { name, link, sellPrice, lazy, quality, itemLevel, classID }

local function Link(itemID, name)
  return "|cffffffff|Hitem:" .. itemID .. "::::::::5:::::|h[" .. name .. "]|h|r"
end

-- details: { quality, itemLevel, classID }; a common trade good of level 1 when not given
function M.DefineItem(itemID, name, sellPrice, lazy, details)
  details = details or {}
  M.items[itemID] = { name = name, sellPrice = sellPrice, lazy = lazy == true, link = Link(itemID, name),
    quality = details.quality or 1, itemLevel = details.itemLevel or 1, classID = details.classID or 7 }
end

C_Item = {}
function C_Item.GetItemInfo(itemID)
  local item = M.items[itemID]
  if not item or item.lazy then
    return nil
  end
  -- as the client: name, link, quality, item level, required level, type, subtype, stack, equip
  -- slot, icon, sale price, class id, subclass id
  return item.name, item.link, item.quality, item.itemLevel, 1, "Trade Goods", "Other", 20, "", 134865, item.sellPrice, item.classID, 0
end

-- the answer to every request the client had in flight
function M.LoadLazyItems()
  for _, item in pairs(M.items) do
    item.lazy = false
  end
end

---------------------------------------------------------------------------
-- the player
---------------------------------------------------------------------------

M.playerName, M.realm = "Korwin", "Stormrage"
M.playerGuid = "Player-1-000002CD" -- the realm's number is the first field
M.normalizedRealm = nil -- GetNormalizedRealmName's answer; "" on this client since patch 1.60.1.71037
function UnitName()
  return M.playerName
end
function GetRealmName()
  return M.realm
end
function GetNormalizedRealmName()
  return M.normalizedRealm or ""
end
function UnitGUID(unit)
  if unit == "player" then
    return M.playerGuid
  end
  return nil
end

-- The spell book as the client reports it. GetProfessions() answers up to five numbers, by
-- position the first primary profession, the second, First Aid, fishing and cooking. Each is
-- that profession's index in the spell book, and on this client (patch 1.60.1) an index is not
-- the position among the five: the first two professions sit at 4 and 5, First Aid at 3. A
-- profession the character lacks leaves a gap in the answers.
M.POSITION_TO_INDEX = { 4, 5, 3, 2, 1 }
M.professionSlots = {} -- [index] = { name, skillLine, rank }

function GetProfessions()
  local answers = {}
  for position = 1, 5 do
    local index = M.POSITION_TO_INDEX[position]
    answers[position] = M.professionSlots[index] and index or nil
  end
  return answers[1], answers[2], answers[3], answers[4], answers[5]
end

function GetProfessionInfo(index)
  local entry = M.professionSlots[index]
  if not entry then
    return nil
  end
  return entry.name, 134865, entry.rank or 150, 300, 1, 0, entry.skillLine, 0, 0, 0
end

---------------------------------------------------------------------------
-- trade skills
---------------------------------------------------------------------------

M.recipes = {} -- [recipeID] = { name, schematic, learned, isDummyRecipe, isGatheringRecipe }

M.professionLists = {} -- [skillLineID] = the ids in that profession's window, learned or not
M.professionNames = {} -- [skillLineID] = the profession's name
M.visibleLists = {} -- [skillLineID] = true once the window's list has arrived
M.baseProfession = nil -- GetBaseProfessionInfo's answer, or nil when nothing is open
M.childProfession = nil -- GetChildProfessionInfo's answer
M.dataSourceChanging = false
M.npcCrafting, M.tradeSkillGuild, M.tradeSkillLinked = false, false, false
M.silentOpen = {} -- [skillLineID] = true: OpenTradeSkill claims success, but nothing happens
M.opened = {} -- every OpenTradeSkill argument made in a key press, in order
M.blocked = {} -- every protected call made outside a key press
M.closed = 0 -- how often CloseTradeSkill was called

-- what the documented calls answer; on the real client they answered nothing
M.documentedSkillLines, M.documentedProfessions, M.documentedSpells = {}, nil, nil
M.spellCalls = {} -- every GetProfessionSpells call, as { professionID, skillLineID }

C_TradeSkillUI = {}
function C_TradeSkillUI.GetRecipeInfo(recipeID)
  local recipe = M.recipes[recipeID]
  if recipe then
    return {
      recipeID = recipeID,
      name = recipe.name,
      learned = recipe.learned ~= false,
      isDummyRecipe = recipe.isDummyRecipe == true,
      isGatheringRecipe = recipe.isGatheringRecipe == true,
    }
  end
end

function C_TradeSkillUI.GetRecipeSchematic(recipeID)
  local recipe = M.recipes[recipeID]
  return recipe and recipe.schematic
end

function C_TradeSkillUI.GetRecipeOutputItemData(recipeID)
  local recipe = M.recipes[recipeID]
  local itemID = recipe and recipe.schematic.outputItemID or nil
  return { itemID = itemID, hyperlink = itemID and M.items[itemID] and M.items[itemID].link or nil }
end

-- the calls the client serves the list through, none of them in its API dump
local function AllRecipeIDs()
  local skillLineID = M.baseProfession and M.baseProfession.professionID
  if not skillLineID or not M.visibleLists[skillLineID] then
    return {}
  end
  return M.professionLists[skillLineID] or {}
end

C_TradeSkillUI.GetAllRecipeIDs = AllRecipeIDs
-- the window's own list; the stand-in has no search box, so it is the same list
C_TradeSkillUI.GetFilteredRecipeIDs = AllRecipeIDs

function C_TradeSkillUI.IsDataSourceChanging()
  return M.dataSourceChanging
end

function C_TradeSkillUI.IsNPCCrafting()
  return M.npcCrafting
end

function C_TradeSkillUI.IsTradeSkillGuild()
  return M.tradeSkillGuild
end

function C_TradeSkillUI.IsTradeSkillLinked()
  return M.tradeSkillLinked
end

function C_TradeSkillUI.GetBaseProfessionInfo()
  return M.baseProfession
end

function C_TradeSkillUI.GetChildProfessionInfo()
  return M.childProfession
end

-- The client lets OpenTradeSkill run only in answer to a key press or a click. Elsewhere (a
-- timer, an event) it answers true, opens nothing, and the client reports a blocked action
-- in chat and with an ADDON_ACTION_BLOCKED event (seen in game, 2026-11-28: nine in a row).
-- M.Command runs a slash command the way the chat box does, in that key press.
M.hardwareEvent = false
M.blocked = {} -- every protected call made outside a key press, as "function: reason"
M.inCombat = false
M.openedRecipes = {} -- every OpenRecipe made in a key press
M.shiftDown = false

local function InKeyPress(callback)
  M.hardwareEvent = true
  local ok, err = pcall(callback)
  M.hardwareEvent = false
  if not ok then
    error(err, 0)
  end
end

-- A slash command as the chat box runs it: in the key press that sent it.
function M.Command(message)
  InKeyPress(function()
    SlashCmdList.KORWINECONOMY(message)
  end)
end

-- A click on a button, likewise. A check box is toggled before its handler runs, as the client does it.
function M.Click(button, mouseButton)
  InKeyPress(function()
    if button.frameType == "CheckButton" then
      button.checked = not button.checked
    end
    button.scripts.OnClick(button, mouseButton or "LeftButton")
  end)
end

-- The client's refusal of a protected call made outside a key press.
local function Refused(what)
  M.blocked[#M.blocked + 1] = what
  print("AddOn 'KorwinEconomy' tried to call the protected function '" .. what .. "'.")
  M.FireEvent("ADDON_ACTION_BLOCKED", "KorwinEconomy", what)
  return true
end

function InCombatLockdown()
  return M.inCombat
end

function C_TradeSkillUI.OpenTradeSkill(skillLineID)
  if not M.hardwareEvent then
    return Refused("C_TradeSkillUI:OpenTradeSkill")
  end
  M.opened[#M.opened + 1] = skillLineID
  if not M.professionNames[skillLineID] or M.silentOpen[skillLineID] then
    return M.silentOpen[skillLineID] == true
  end
  M.baseProfession = {
    professionID = skillLineID,
    professionName = M.professionNames[skillLineID],
    skillLevel = 150,
    maxSkillLevel = 300,
  }
  -- the list arrives a moment later, as in the client
  C_Timer.After(0.3, function()
    M.visibleLists[skillLineID] = true
    M.FireEvent("TRADE_SKILL_SHOW")
    M.FireEvent("TRADE_SKILL_LIST_UPDATE")
  end)
  return true
end

function C_TradeSkillUI.CloseTradeSkill()
  if not M.baseProfession then
    return
  end
  M.closed = M.closed + 1
  M.baseProfession = nil
  -- as in the client: a close is announced three times over, before the call returns
  M.FireEvent("TRADE_SKILL_CLOSE")
  M.FireEvent("TRADE_SKILL_CLOSE")
  M.FireEvent("TRADE_SKILL_CLOSE")
end

-- the documented calls
function C_TradeSkillUI.GetAllProfessionTradeSkillLines()
  return M.documentedSkillLines
end

function C_TradeSkillUI.GetProfessionInfoBySkillLineID(skillLineID)
  return M.documentedProfessions and M.documentedProfessions[skillLineID] or nil
end

-- It answers for the first argument alone, whichever way it is meant; M.documentedSpells says what
function C_TradeSkillUI.GetProfessionSpells(professionID, skillLineID)
  M.spellCalls[#M.spellCalls + 1] = { professionID, skillLineID }
  return M.documentedSpells and M.documentedSpells[professionID] or {}
end

-- whether a recipe belongs to a skill line, learned or not
function C_TradeSkillUI.IsRecipeInSkillLine(recipeID, skillLineID)
  for _, id in ipairs(M.professionLists[skillLineID] or {}) do
    if id == recipeID then
      return true
    end
  end
  return false
end

-- opens a recipe in the profession window; protected, as opening a profession is
function C_TradeSkillUI.OpenRecipe(recipeID)
  if not M.hardwareEvent then
    return Refused("C_TradeSkillUI:OpenRecipe")
  end
  M.openedRecipes[#M.openedRecipes + 1] = recipeID
end

-- The character's professions, each with the list its window holds, and the window open on
-- the first of them. They are given in the spell book's positional order (first primary,
-- second primary, First Aid, fishing, cooking), so nil fills a profession she lacks:
--   M.Professions({ "Alchemy", 171, { 3471, 70005 } }, { "Cooking", 185, { 70021 } })
--   M.Professions(nil, nil, { "First Aid", 129, { 7453 } })
-- A definition with no list ({ "Fishing", 356 }) is a profession the client will not open.
function M.Professions(...)
  M.professionSlots, M.professionLists, M.professionNames = {}, {}, {}
  M.visibleLists, M.silentOpen, M.opened, M.openedRecipes = {}, {}, {}, {}
  M.blocked, M.inCombat, M.shiftDown = {}, false, false
  M.closed, M.dataSourceChanging = 0, false
  M.npcCrafting, M.tradeSkillGuild, M.tradeSkillLinked = false, false, false
  M.baseProfession, M.childProfession = nil, nil
  for position = 1, select("#", ...) do -- nil fills a profession she lacks, so not ipairs
    local definition = select(position, ...)
    if definition then
      local name, skillLineID, recipeIDs = definition[1], definition[2], definition[3]
      M.professionSlots[M.POSITION_TO_INDEX[position]] = { name = name, skillLine = skillLineID }
      if recipeIDs then
        M.professionLists[skillLineID], M.professionNames[skillLineID] = recipeIDs, name
      end
    end
  end
  local first = M.professionSlots[M.POSITION_TO_INDEX[1]]
  if first and M.professionNames[first.skillLine] then
    M.baseProfession = {
      professionID = first.skillLine,
      professionName = first.name,
      skillLevel = 150,
      maxSkillLevel = 300,
    }
    M.visibleLists[first.skillLine] = true
  end
end

-- A schematic with one alternative per slot:
--   M.Schematic(3471, "Stonescale Oil", 13423, 2, 13422, 1, 3372, 1)  -- output, quantity, then item, qty pairs
function M.Schematic(recipeID, name, outputItemID, quantity, ...)
  local slots = {}
  for index = 1, select("#", ...), 2 do
    slots[#slots + 1] = {
      reagentType = 0,
      quantityRequired = select(index + 1, ...),
      reagents = { { itemID = select(index, ...) } },
    }
  end
  return {
    recipeID = recipeID,
    name = name,
    quantityMin = quantity,
    quantityMax = quantity,
    outputItemID = outputItemID,
    reagentSlotSchematics = slots,
  }
end

---------------------------------------------------------------------------
-- Auctionator: the external API, v1
---------------------------------------------------------------------------

M.auction = {} -- [itemID] = last scanned price in copper
M.auctionAge = {} -- [itemID] = days since seen
M.auctionatorVendor = {} -- its merchant cache, [itemID] = copper per unit as charged
M.dbUpdateHandlers = {}

M.auctionatorAPI = {}
local api = M.auctionatorAPI
function api.GetAuctionPriceByItemID(callerID, itemID)
  assert(type(callerID) == "string" and callerID ~= "", "Auctionator wants the caller's add-on name")
  return M.auction[itemID]
end
function api.GetAuctionAgeByItemID(callerID, itemID)
  return M.auctionAge[itemID]
end
function api.GetVendorPriceByItemID(callerID, itemID)
  return M.auctionatorVendor[itemID]
end
function api.RegisterForDBUpdate(callerID, callback)
  M.dbUpdateHandlers[#M.dbUpdateHandlers + 1] = callback
end
-- Searches for exact terms and shows the results in Auctionator's own tab. The auction house
-- must be open (its API says so, and refuses otherwise).
function api.MultiSearchExact(callerID, terms)
  assert(AuctionHouseFrame:IsShown(), "Auction house is not open")
  M.searched[#M.searched + 1] = terms
end

-- what the client does when a scan has replaced Auctionator's prices
function M.AuctionatorScan()
  for _, callback in ipairs(M.dbUpdateHandlers) do
    callback()
  end
end

---------------------------------------------------------------------------
-- ItemTree: its public API
---------------------------------------------------------------------------

M.itemTree = {} -- [itemID] = { count, everywhere, buyPrice }
ItemTreeAPI = {}
function ItemTreeAPI.IsReady()
  return M.itemTreeReady ~= false
end
function ItemTreeAPI.RequestData()
  M.itemTreeRequests = (M.itemTreeRequests or 0) + 1
end
function ItemTreeAPI.GetItemFacts(itemID)
  local vendors = M.itemTree[itemID]
  if vendors then
    return { vendors = vendors }
  end
end

---------------------------------------------------------------------------
-- reputation
---------------------------------------------------------------------------

M.reaction = nil -- Stormwind's reaction index for C_Reputation; nil leaves it unreadable
C_Reputation = {}
function C_Reputation.GetFactionDataByID()
  if M.reaction then
    return { reaction = M.reaction }
  end
end

---------------------------------------------------------------------------
-- merchants
---------------------------------------------------------------------------

M.merchant = {} -- list of MerchantItemInfo tables, plus their itemID
function GetMerchantNumItems()
  return #M.merchant
end
function GetMerchantItemID(index)
  local slot = M.merchant[index]
  return slot and slot.itemID or nil
end
function GetMerchantItemLink(index)
  local itemID = GetMerchantItemID(index)
  local item = itemID and M.items[itemID]
  return item and item.link or nil
end
C_MerchantFrame = {}
function C_MerchantFrame.GetItemInfo(index)
  return M.merchant[index]
end

Enum = {
  CraftingReagentType = { Basic = 0, Modifying = 1, Finishing = 2 },
  -- the numbers the client's Enum.Profession gives some professions (ForeverFishing tries 5
  -- for Cooking); which kind of number GetProfessionSpells wants is what the probe asks
  Profession = { FirstAid = 1, Alchemy = 3, Cooking = 5, Tailoring = 7, Fishing = 8, Herbalism = 9 },
}

---------------------------------------------------------------------------
-- frames: one class for frames and font strings, with a small layout model
---------------------------------------------------------------------------

local Region = {}
Region.__index = Region

local function NewRegion(owner, name)
  local region = setmetatable({
    owner = owner,
    shown = true,
    points = {},
    scripts = {},
    events = {},
    text = "",
    left = 0,
    top = 0,
    width = 0,
    height = 0,
  }, Region)
  if owner then
    owner.children = owner.children or {}
    owner.children[#owner.children + 1] = region
  end
  if name then
    _G[name] = region
  end
  return region
end
M.NewRegion = NewRegion

-- Where the region is. A root sits at its left/top; anything else follows its anchors,
-- the side of the relative frame it is anchored to included.
function Region:Position()
  local left, top
  for _, point in ipairs(self.points) do
    local relative = point.relative
    local relativeLeft, relativeTop = 0, 0
    if relative then
      relativeLeft, relativeTop = relative:Position()
      local reference = point.relativePoint or point.point
      local width, height = relative.width or 0, relative.height or 0
      if reference:find("RIGHT", 1, true) then
        relativeLeft = relativeLeft + width
      elseif not reference:find("LEFT", 1, true) then
        relativeLeft = relativeLeft + width / 2
      end
      if reference:find("BOTTOM", 1, true) then
        relativeTop = relativeTop - height
      elseif not reference:find("TOP", 1, true) then
        relativeTop = relativeTop - height / 2
      end
    end
    local x, y = relativeLeft + (point.x or 0), relativeTop + (point.y or 0)
    local side = point.point
    if side:find("LEFT", 1, true) then
      left = x
    elseif side:find("RIGHT", 1, true) then
      left = x - (self.width or 0)
    else
      left = x - (self.width or 0) / 2
    end
    if side:find("TOP", 1, true) then
      top = y
    elseif side:find("BOTTOM", 1, true) then
      top = y + (self.height or 0)
    else
      top = y - (self.height or 0) / 2
    end
  end
  return left or self.left, top or self.top
end

-- As the client does it: with no frame named, the anchor is to the parent and the same point.
-- SetPoint("TOPLEFT", x, y) is that, written short: the second argument is a number then.
-- The client refuses what it cannot use, with an error; so does this. (0.9.3 handed SetSize the
-- word "LEFT" for a width: the client stopped building the panel there, the stand-in let it by.)
local POINTS = { TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true,
  BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true }
local function Number(value, what)
  if type(value) ~= "number" then
    error(what .. ": a number is wanted, got " .. type(value) .. " " .. tostring(value), 3)
  end
end
function Region:SetPoint(point, relative, relativePoint, offsetX, offsetY)
  if not POINTS[point] then
    error("SetPoint: no such point " .. tostring(point), 2)
  end
  if type(relative) == "number" then
    offsetX, offsetY, relative, relativePoint = relative, relativePoint, nil, nil
  elseif type(relative) == "string" then
    relative = _G[relative]
  end
  if relativePoint ~= nil and not POINTS[relativePoint] then
    error("SetPoint: no such relative point " .. tostring(relativePoint), 2)
  end
  if offsetX ~= nil then Number(offsetX, "SetPoint x") end
  if offsetY ~= nil then Number(offsetY, "SetPoint y") end
  relative = relative or self.owner
  relativePoint = relativePoint or point
  self.points[#self.points + 1] = {
    point = point,
    relative = relative,
    relativePoint = relativePoint,
    x = offsetX or 0,
    y = offsetY or 0,
  }
end
function Region:ClearAllPoints()
  self.points = {}
end
function Region:SetWidth(width)
  Number(width, "SetWidth")
  self.width = width
end
function Region:SetHeight(height)
  Number(height, "SetHeight")
  self.height = height
end
function Region:GetHeight()
  return self.height
end
function Region:SetSize(width, height)
  Number(width, "SetSize width")
  Number(height, "SetSize height")
  self.width, self.height = width, height
end
function Region:Show()
  self.shown = true
end
function Region:Hide()
  self.shown = false
end
function Region:IsShown()
  return self.shown
end
function Region:IsVisible()
  return self.shown and (not self.owner or self.owner:IsVisible())
end
function Region:GetTop()
  local _, top = self:Position()
  return top
end
function Region:GetBottom()
  local _, top = self:Position()
  return top - (self.height or 0)
end
function Region:GetParent()
  return self.owner
end
function Region:EnableMouse(enabled)
  self.mouseEnabled = enabled
end
function Region:SetText(text)
  self.text = text
end
function Region:GetText()
  return self.text
end
function Region:SetTextColor(red, green, blue)
  self.color = { red, green, blue }
end
function Region:SetJustifyH(justify)
  if justify ~= "LEFT" and justify ~= "CENTER" and justify ~= "RIGHT" then
    error("SetJustifyH: no such justification " .. tostring(justify), 2)
  end
  self.justifyH = justify
end
function Region:SetJustifyV(justify)
  if justify ~= "TOP" and justify ~= "MIDDLE" and justify ~= "BOTTOM" then
    error("SetJustifyV: no such justification " .. tostring(justify), 2)
  end
  self.justifyV = justify
end
-- As the client does: an event it does not have is refused with an error. M.unknownEvents says
-- which those are ([event] = true).
M.unknownEvents = {}
function Region:RegisterEvent(event)
  if M.unknownEvents[event] then
    error("Attempt to register unknown event " .. event)
  end
  self.events[event] = true
  M.eventFrames[self] = true
end
function Region:SetScript(script, handler)
  self.scripts[script] = handler
end
function Region:GetScript(script)
  return self.scripts[script]
end
function Region:CreateFontString(name)
  return NewRegion(self, name)
end

-- textures, buttons and frames as the panel and the minimap button use them
function Region:CreateTexture(name, layer)
  local texture = NewRegion(self, name)
  texture.layer = layer
  return texture
end
function Region:SetTexture(texture) self.texture = texture end
function Region:GetTexture() return self.texture end
function Region:SetTexCoord(...) self.texcoord = { ... } end
function Region:SetColorTexture(red, green, blue, alpha) self.colorTexture = { red, green, blue, alpha } end
function Region:SetAllPoints() self.allPoints = true end
function Region:SetNormalTexture(texture) self.normalTexture = texture end
function Region:SetPushedTexture(texture) self.pushedTexture = texture end
function Region:SetHighlightTexture(texture) self.highlightTexture = texture end
function Region:SetDisabledTexture(texture) self.disabledTexture = texture end
function Region:SetCheckedTexture(texture) self.checkedTexture = texture end
function Region:SetChecked(checked) self.checked = checked and true or false end
function Region:GetChecked() return self.checked == true end
function Region:LockHighlight() self.locked = true end
function Region:UnlockHighlight() self.locked = false end
function Region:Enable() self.disabled = false end
function Region:Disable() self.disabled = true end
function Region:IsEnabled() return not self.disabled end
function Region:SetFrameStrata(strata) self.strata = strata end
function Region:SetMovable(movable) self.movable = movable end
function Region:SetUserPlaced(placed) self.userPlaced = placed end
function Region:RegisterForDrag(...) self.dragButtons = { ... } end
function Region:StartMoving() self.moving = true end
function Region:StopMovingOrSizing() self.moving = false end
function Region:SetClampedToScreen(clamped) self.clamped = clamped end
function Region:EnableMouseWheel(enabled) self.mouseWheel = enabled end
function Region:RegisterForClicks(...) self.clickButtons = { ... } end
function Region:SetFrameLevel(level) self.level = level end
function Region:GetFrameLevel() return self.level or 1 end
function Region:SetBackdrop(backdrop) self.backdrop = backdrop end
function Region:SetBackdropColor(...) self.backdropColor = { ... } end
function Region:SetShown(shown) if shown then self:Show() else self:Hide() end end
function Region:GetWidth() return self.width end
function Region:GetCenter()
  local left, top = self:Position()
  return left + (self.width or 0) / 2, top - (self.height or 0) / 2
end
function Region:GetPoint(index)
  local point = self.points[index or 1]
  if not point then return nil end
  return point.point, point.relative, point.relativePoint, point.x, point.y
end

function CreateFrame(frameType, name, parent, template)
  local frame = NewRegion(parent, name)
  frame.frameType = frameType
  frame.template = template
  return frame
end

-- the roots that panels and the minimap live in
UIParent = NewRegion(nil)
UIParent.left, UIParent.top, UIParent.width, UIParent.height = 0, 800, 1280, 800
Minimap = NewRegion(nil)
Minimap.left, Minimap.top, Minimap.width, Minimap.height = 1100, 700, 140, 140
UISpecialFrames = {}
function IsShiftKeyDown()
  return M.shiftDown == true
end

---------------------------------------------------------------------------
-- the auction house
---------------------------------------------------------------------------

-- The auction house window, there only at an auctioneer. The add-on asks nothing of the auction
-- house itself; the window being open is what lets Auctionator search for an item.
AuctionHouseFrame = NewRegion(nil)
AuctionHouseFrame:Hide()
M.searched = {} -- every search Auctionator was asked for, as its terms

-- C_AuctionHouse: the getters of listings the client already holds, as its documentation on the
-- forever branch has them. Anything else (every query, every request for more) raises and is
-- counted: the add-on must never call one.
M.auctionHouseCalls = 0
M.commodities = {} -- [itemID] = { full = bool, { quantity, unitPrice, numOwnerItems }, ... } cheapest first
M.itemListings = {} -- [itemID] = { full = bool, { quantity, buyoutAmount, containsOwnerItem }, ... }
local getters = {}
function getters.GetNumCommoditySearchResults(itemID)
  return #(M.commodities[itemID] or {})
end
function getters.GetCommoditySearchResultInfo(itemID, index)
  local row = (M.commodities[itemID] or {})[index]
  if not row then return nil end
  return { itemID = itemID, quantity = row.quantity, unitPrice = row.unitPrice, auctionID = index, owners = {},
    totalNumberOfOwners = 1, numOwnerItems = row.numOwnerItems or 0, containsOwnerItem = (row.numOwnerItems or 0) > 0,
    containsAccountItem = false }
end
function getters.HasFullCommoditySearchResults(itemID)
  return (M.commodities[itemID] or {}).full ~= false
end
function getters.GetNumItemSearchResults(itemKey)
  return #(M.itemListings[itemKey.itemID] or {})
end
function getters.GetItemSearchResultInfo(itemKey, index)
  local row = (M.itemListings[itemKey.itemID] or {})[index]
  if not row then return nil end
  return { itemKey = itemKey, owners = {}, totalNumberOfOwners = 1, timeLeft = 2, auctionID = index,
    quantity = row.quantity, buyoutAmount = row.buyoutAmount, containsOwnerItem = row.containsOwnerItem == true,
    containsAccountItem = false, containsSocketedItem = false }
end
function getters.HasFullItemSearchResults(itemKey)
  return (M.itemListings[itemKey.itemID] or {}).full ~= false
end
C_AuctionHouse = setmetatable({}, { __index = function(_, name)
  if getters[name] then
    return getters[name]
  end
  return function()
    M.auctionHouseCalls = M.auctionHouseCalls + 1
    error("C_AuctionHouse." .. name .. " was called", 2)
  end
end })

-- Someone searched: the listings arrive, and the client says so.
function M.CommoditySearched(itemID, rows)
  M.commodities[itemID] = rows
  M.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", itemID)
end
function M.ItemSearched(itemID, rows)
  M.itemListings[itemID] = rows
  M.FireEvent("ITEM_SEARCH_RESULTS_UPDATED", { itemID = itemID, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 })
end

function M.OpenAuctionHouse()
  AuctionHouseFrame:Show()
  M.FireEvent("AUCTION_HOUSE_SHOW")
end
function M.CloseAuctionHouse()
  AuctionHouseFrame:Hide()
  M.FireEvent("AUCTION_HOUSE_CLOSED")
end

-- Auctionator's price database as it holds it while it runs (Source\Variables\Main.lua,
-- Source\Database\Mixin.lua): AUCTIONATOR_PRICE_DATABASE[realm] is a table for the realm it is
-- on, the others packed into strings; an entry's key is the item id as a string ("g:...",
-- "gr:...", "p:..." for gear by level, random suffixes and pets), its value { m = the last
-- lowest price, h, l, a = { [day] = the most seen on sale that day } }. The price an add-on
-- may ask for is the published API's (M.auction here), the same "m".
M.REALM = "Realm-Forever"
function M.AuctionatorDatabase()
  local prices = {}
  for itemID, price in pairs(M.auction) do
    prices[tostring(itemID)] = { m = price, h = {}, l = {}, a = M.auctionAvailable[itemID] and { ["1000"] = 1, ["1001"] = M.auctionAvailable[itemID] } or nil }
  end
  prices["g:13423:20"] = { m = 1, h = {}, l = {} } -- gear by level: not a plain item key
  prices["p:39"] = { m = 1, h = {}, l = {} } -- a pet
  AUCTIONATOR_PRICE_DATABASE = { __dbversion = 7, [M.REALM] = prices, ["Other-Realm"] = "packed" }
  return prices
end
M.auctionAvailable = {}

-- An item's details arrive: GET_ITEM_INFO_RECEIVED for it.
function M.ItemArrives(itemID)
  local item = M.items[itemID]
  if item then
    item.lazy = false
  end
  M.FireEvent("GET_ITEM_INFO_RECEIVED", itemID, item and item.link)
end

M.eventFrames = {} -- [frame] = true
-- What the client does: every frame registered for the event gets it, once.
function M.FireEvent(event, ...)
  for frame in pairs(M.eventFrames) do
    if frame.events[event] and frame.scripts.OnEvent then
      frame.scripts.OnEvent(frame, event, ...)
    end
  end
end

function hooksecurefunc(object, method, hook)
  assert(type(object[method]) == "function", "hooksecurefunc: " .. tostring(method) .. " is not a method here")
  object.hooks = object.hooks or {}
  object.hooks[method] = object.hooks[method] or {}
  local hooks = object.hooks[method]
  hooks[#hooks + 1] = hook
end

-- Calls object[method](object, ...) the way the client does: the method, then its hooks.
function M.Call(object, method, ...)
  object[method](object, ...)
  for _, hook in ipairs(object.hooks and object.hooks[method] or {}) do
    hook(object, ...)
  end
end

---------------------------------------------------------------------------
-- tooltip and timers
---------------------------------------------------------------------------

GameTooltip = NewRegion(nil)
GameTooltip.lines = {}
function GameTooltip:SetOwner(frame, anchor)
  self.owner, self.anchor, self.lines = frame, anchor, {}
end
function GameTooltip:AddLine(text)
  self.lines[#self.lines + 1] = text
end
function GameTooltip:AddDoubleLine(left, right)
  self.lines[#self.lines + 1] = left .. "  |  " .. right
end
function GameTooltip:SetText(text)
  self.lines = { text }
end
-- An item's tooltip: its first line is the item's name; then, as the client does, every item
-- post-call add-ons have registered with TooltipDataProcessor runs, given { type, id }.
function GameTooltip:SetHyperlink(link)
  self.lines = { link }
  M.RunItemPostCalls(self, tonumber(tostring(link):match("item:(%d+)")))
end
ItemRefTooltip = NewRegion(nil)
ItemRefTooltip.lines = {}
ItemRefTooltip.SetOwner, ItemRefTooltip.AddLine, ItemRefTooltip.Text = GameTooltip.SetOwner, GameTooltip.AddLine, GameTooltip.Text
ItemRefTooltip.AddDoubleLine, ItemRefTooltip.SetText, ItemRefTooltip.SetHyperlink = GameTooltip.AddDoubleLine, GameTooltip.SetText, GameTooltip.SetHyperlink
function ItemRefTooltip:Text()
  return table.concat(self.lines, "\n")
end

-- The client's way for add-ons to add to tooltips (Blizzard_SharedXMLGame, TooltipDataHandler.lua).
Enum.TooltipDataType = { Item = 0 }
M.itemPostCalls = {}
TooltipDataProcessor = { AllTypes = "ALL" }
function TooltipDataProcessor.AddTooltipPostCall(tooltipType, func)
  if tooltipType == Enum.TooltipDataType.Item then
    M.itemPostCalls[#M.itemPostCalls + 1] = func
  end
end
function M.RunItemPostCalls(tooltip, itemID)
  for _, func in ipairs(M.itemPostCalls) do
    func(tooltip, { type = Enum.TooltipDataType.Item, id = itemID })
  end
end
-- The game's Options window and its AddOns list (Blizzard_Settings_Shared, Blizzard_Settings.lua).
SettingsPanel = NewRegion(nil)
SettingsPanel:Hide()
M.settingsCategories = {} -- { frame, name, addon }
Settings = {}
function Settings.RegisterCanvasLayoutCategory(frame, name)
  local category = { frame = frame, name = name, id = #M.settingsCategories + 1 }
  M.settingsCategories[#M.settingsCategories + 1] = category
  return category
end
function Settings.RegisterAddOnCategory(category)
  category.addon = true
end
function HideUIPanel(frame)
  frame:Hide()
end

-- The mouse over an item in the bags: the game's own item tooltip for it.
function M.HoverItem(itemID, tooltip)
  tooltip = tooltip or GameTooltip
  tooltip:SetOwner(UIParent, "ANCHOR_NONE")
  tooltip:SetHyperlink(M.items[itemID] and M.items[itemID].link or ("item:" .. itemID))
  return tooltip:Text()
end
function GameTooltip:Show()
  self.shown = true
end
function GameTooltip:Hide()
  self.shown = false
end
function GameTooltip:Text()
  return table.concat(self.lines, "\n")
end

M.timers = {}
C_Timer = {}
function C_Timer.NewTimer(delay, callback)
  local timer = { delay = delay, callback = callback }
  M.timers[#M.timers + 1] = timer
  return timer
end
function C_Timer.After(delay, callback)
  C_Timer.NewTimer(delay, callback)
end

-- Runs the timers that are due now, moving the clock on by each one's delay.
function M.RunTimers()
  local due = M.timers
  M.timers = {}
  for _, timer in ipairs(due) do
    M.now = M.now + (timer.delay or 0)
    timer.callback()
  end
end

-- Runs timers until none is left, as the client would over time; says how many rounds it took.
function M.RunAllTimers(limit)
  local rounds = 0
  while #M.timers > 0 and rounds < (limit or 100) do
    M.RunTimers()
    rounds = rounds + 1
  end
  return rounds
end

SlashCmdList = {}
function GetAddOnMetadata()
  return "0.9.0-test"
end

M.shownErrors = 0 -- how many Lua errors the client's own error handler was given
local function ClientErrorHandler()
  M.shownErrors = M.shownErrors + 1
end
function geterrorhandler()
  return ClientErrorHandler
end
function seterrorhandler(handler)
  M.errorHandler = handler
end
function debugstack()
  return "stack line 1\nstack line 2"
end

---------------------------------------------------------------------------
-- the profession window
---------------------------------------------------------------------------

-- ProfessionsFrame.CraftingPage.SchematicForm, with its reagent containers.
function M.OpenProfessions()
  local window = NewRegion(nil)
  window.left, window.top, window.width, window.height = 300, 500, 400, 500

  local form = NewRegion(window)
  form:SetPoint("TOPLEFT", window, "TOPLEFT", 0, 0)
  form.width, form.height = 400, 500
  form.Reagents = NewRegion(form)
  form.Reagents:SetPoint("TOPLEFT", form, "TOPLEFT", 28, -200)
  form.Reagents:SetSize(300, 40) -- top 300, bottom 260
  form.OptionalReagents = NewRegion(form)
  form.OptionalReagents:SetPoint("TOPLEFT", form, "TOPLEFT", 28, -260)
  form.OptionalReagents:SetSize(300, 20) -- top 240, bottom 220
  form.OptionalReagents:Hide()
  form.extraSlotFrames = {}
  form.currentRecipeInfo = nil
  function form:GetRecipeInfo()
    return self.currentRecipeInfo
  end
  function form:Init(recipeInfo)
    self.currentRecipeInfo = recipeInfo
    local recipe = recipeInfo and M.recipes[recipeInfo.recipeID]
    self.recipeSchematic = recipe and recipe.schematic
  end
  function form:UpdateOutputItem()
  end

  window.CraftingPage = { SchematicForm = form }
  ProfessionsFrame = window
  return window, form
end

function M.CloseProfessions()
  ProfessionsFrame = nil
  _G.AuctionatorCraftingInfoProfessionsFrame = nil
  local pane = KorwinEconomy.Pane
  pane.form, pane.block, pane.result = nil, nil, nil
end

-- Auctionator's own block under the reagents, placed as the real add-on places it.
function M.ShowAuctionatorBlock(form, height)
  local block = _G.AuctionatorCraftingInfoProfessionsFrame
    or CreateFrame("Frame", "AuctionatorCraftingInfoProfessionsFrame", form)
  block:SetPoint("TOPLEFT", form.Reagents, "BOTTOMLEFT", 0, -5)
  block:SetSize(300, height or 32)
  block:Show()
  return block
end
