-- KorwinEconomy: the minimap button and the report panel.
-- A button pinned to the minimap opens a panel with two tabs. "Recipes" ranks the recipes by
-- what one craft earns, with a button that reads the next profession not read yet; a click is
-- a key press, the one thing the client will open a profession for, so that button works where
-- a timer could not. "Auction house" looks through Auctionator's prices for what it saw listed
-- under what a vendor pays (Auction.lua); it asks nothing of the auction house.
-- No library is used. The only templates are ones this client loads (BackdropTemplate,
-- UIPanelButtonTemplate, UIPanelCloseButton), and the list scrolls with the wheel and two
-- buttons because this client has no FauxScrollFrame. The buttons carry the client's own page
-- arrows as textures: its button font has no arrow characters and draws a box for them.

local KE = KorwinEconomy

local Panel = {}
KE.Panel = Panel

local ROWS = 14 -- rows on a page
local ROW_HEIGHT = 20
local WIDTH, HEIGHT = 760, 490
local DEFAULT_ANGLE = 215 -- round the minimap in degrees: 0 is right, 90 is up
local DIM = "|cff808080"
local NONE = DIM .. "none|r"
local LOGO = "Interface\\AddOns\\KorwinEconomy\\Media\\Logo.tga"
local LOGO_SIZE = 64 -- the logo at the top of the panel; the .toc shows the same picture in the add-on list
local MARGIN = 10 -- between the panel's top edge and the logo
local BAND = MARGIN + LOGO_SIZE + 4 -- what the top band takes: the logo, the name beside it. The rest follows it.

local MODES = {
  { key = "vendor", label = "Vendor" },
  { key = "ah", label = "Auction" },
  { key = "best", label = "Best" },
}

-- The tabs: their buttons, and how each list is headed. A heading sits where its column does.
local TABS = {
  {
    key = "recipes", label = "Recipes", width = 76,
    headings = { " ", "Recipe", "Sold to vendor", "Sold at auction", "Buy reagents below" },
  },
  {
    key = "auction", label = "Auction house", width = 116,
    headings = { " ", "Item", "Lowest price, each", "A vendor pays, each", "Profit" },
  },
  { key = "disenchant", label = "Disenchant", width = 92 },
  { key = "options", label = "Options", width = 76 },
}

-- The Disenchant tab's two lists, and how each is headed.
local DE_SUBS = {
  { key = "auction", label = "From the auction house", width = 170,
    headings = { " ", "Item", "Lowest price, each", "Disenchanted, each", "Profit" } },
  { key = "professions", label = "From your professions", width = 170,
    headings = { " ", "Recipe", "Materials, at auction", "Profit", "Buy reagents below" } },
}

-- The Options tab: a box each, what it is and what it does. get and set read and keep the
-- setting; set also makes it so at once.
local OPTIONS = {
  {
    key = "pane", label = "Block in the profession window",
    note = "The profit lines under Auctionator's, for the selected recipe. Off: only this window shows them.",
    get = function() return KE.db.opts.pane ~= false end,
    set = function(on) KE.db.opts.pane = on; KE.Pane.RequestRefresh() end,
  },
  {
    key = "deTooltip", label = "Disenchant value on item tooltips",
    note = "Adds what an item's disenchanted materials fetch, from a vendor / at auction, to the game's item tooltips.",
    get = function() return KE.db.opts.deTooltip == true end,
    set = function(on) KE.db.opts.deTooltip = on end,
  },
  {
    key = "unpriced", label = "List recipes with no price",
    note = "Recipes nothing could be priced for, at the end of the Recipes list, with the reason.",
    get = function() return KE.db.opts.includeUnpriced == true end,
    set = function(on) KE.db.opts.includeUnpriced = on; Panel.offset = 0 end,
  },
  {
    key = "minimap", label = "Minimap button",
    note = "The coin button on the minimap. Without it, /korwineconomy opens this window.",
    get = function() return KE.db.opts.minimap ~= false end,
    set = function(on) KE.db.opts.minimap = on; if Panel.minimap then Panel.minimap:SetShown(on) end end,
  },
  {
    key = "estimates", label = "Estimated vendor prices",
    note = "Where no merchant price is known, ItemTree's list price with your reputation discount, marked as an estimate.",
    get = function() return KE.db.opts.estimates ~= false end,
    set = function(on) KE.db.opts.estimates = on end,
  },
}
local COLUMNS = {
  { 16, 24, "LEFT" },
  { 42, 262, "LEFT" },
  { 308, 94, "RIGHT" },
  { 406, 94, "RIGHT" },
  { 506, 226, "LEFT" },
}

Panel.frame = nil -- the report panel
Panel.minimap = nil -- the button on the minimap
Panel.items = {} -- the analyses shown, best first
Panel.deItems = {} -- the recipes whose output can be disenchanted, best first
Panel.deNone = 0 -- the recipes whose output cannot
Panel.unpriced = {} -- those with no usable price
Panel.pending = 0 -- those still waiting for item details
Panel.offset = 0 -- the first row shown
Panel.notice = nil -- what became of the last read, shown until the panel is opened again

local function Mode()
  local key = KE.db.opts.panelMode
  for _, mode in ipairs(MODES) do
    if mode.key == key then
      return key
    end
  end
  return "vendor"
end

local function ProfitText(profit)
  if profit == nil then
    return NONE
  end
  return KE.Money.SignedColored(profit)
end

-- A line of text inside parent, of a given size.
local function Text(parent, font, width, height, justifyH)
  local text = parent:CreateFontString(nil, "OVERLAY", font)
  text:SetSize(width, height)
  text:SetJustifyH(justifyH)
  text:SetJustifyV("MIDDLE")
  return text
end

local function Names(list)
  local names = {}
  for index, entry in ipairs(list) do
    names[index] = entry.name
  end
  return table.concat(names, ", ")
end

-- Which tab is shown: the recipes, or the auction house.
local TAB_KEYS = { recipes = true, auction = true, disenchant = true, options = true }
function Panel.Tab()
  local tab = KE.db and KE.db.opts.panelTab
  return TAB_KEYS[tab] and tab or "recipes"
end

-- Which of its two lists the Disenchant tab shows: from the auction house, or your professions.
function Panel.DeSub()
  return KE.db and KE.db.opts.deSub == "professions" and "professions" or "auction"
end

-- What the list holds on the tab shown; the Options tab has none.
local function Listing()
  local tab = Panel.Tab()
  if tab == "auction" then
    return KE.Auction.Rows()
  elseif tab == "disenchant" then
    if Panel.DeSub() == "professions" then
      return Panel.deItems
    end
    return KE.Auction.DeRows()
  elseif tab == "options" then
    return {}
  end
  return Panel.items
end

---------------------------------------------------------------------------
-- the minimap button
---------------------------------------------------------------------------

-- On the edge of the minimap, at the angle kept (the default to begin with).
local function PlaceMinimapButton()
  local button = Panel.minimap
  local angle = math.rad(tonumber(KE.db.opts.minimapAngle) or DEFAULT_ANGLE)
  local radius = ((Minimap.GetWidth and Minimap:GetWidth()) or 140) / 2 + 14
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

-- The button on the minimap, once. It is made even when turned off, so that it can be turned
-- back on without a reload.
function Panel.EnsureMinimapButton()
  if Panel.minimap or not Minimap then
    return
  end
  local button = CreateFrame("Button", "KorwinEconomyMinimapButton", Minimap)
  Panel.minimap = button
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(8)
  button:SetSize(32, 32)
  button:RegisterForClicks("LeftButtonUp")
  button:RegisterForDrag("LeftButton")
  button:SetMovable(true)
  button:SetUserPlaced(true)

  local border = button:CreateTexture(nil, "OVERLAY")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  local background = button:CreateTexture(nil, "BACKGROUND")
  background:SetSize(20, 20)
  background:SetPoint("TOPLEFT", 5, -5)
  background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  local icon = button:CreateTexture(nil, "ARTWORK")
  icon:SetSize(18, 18)
  icon:SetPoint("TOPLEFT", 7, -7)
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  button:SetScript("OnClick", function(_, mouseButton)
    if mouseButton == "LeftButton" then
      KE.Safely("Panel", Panel.Toggle)
    end
  end)
  button:SetScript("OnEnter", function(button)
    GameTooltip:SetOwner(button, "ANCHOR_BOTTOMLEFT")
    GameTooltip:SetText("KorwinEconomy")
    GameTooltip:AddLine("Left-click: the recipe report", 1, 1, 1)
    GameTooltip:AddLine("Shift and drag: move this button", 0.8, 0.8, 0.8)
    local unread = KE.Recipe.Coverage().missing
    if #unread > 0 then
      GameTooltip:AddLine("Not read yet: " .. Names(unread) .. ". The report's button reads them.", 1, 0.82, 0)
    end
    GameTooltip:Show()
  end)
  button:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  button:SetScript("OnDragStart", function(button)
    if IsShiftKeyDown and IsShiftKeyDown() then
      button:StartMoving()
    end
  end)
  button:SetScript("OnDragStop", function(button)
    button:StopMovingOrSizing()
    -- What is kept is the angle round the minimap, so the button keeps to its edge.
    local minimapX, minimapY = Minimap:GetCenter()
    local buttonX, buttonY = button:GetCenter()
    if minimapX and minimapY and buttonX and buttonY then
      KE.db.opts.minimapAngle = math.deg(math.atan2(buttonY - minimapY, buttonX - minimapX))
    end
    PlaceMinimapButton()
  end)

  PlaceMinimapButton()
  button:SetShown(KE.db.opts.minimap ~= false)
end

-- /korwineconomy minimap: hide the button, or show it again.
function Panel.ToggleMinimapButton()
  Panel.EnsureMinimapButton()
  if not Panel.minimap then
    KE.Print("There is no minimap to pin a button to.")
    return
  end
  local shown = KE.db.opts.minimap ~= false
  KE.db.opts.minimap = not shown
  Panel.minimap:SetShown(not shown)
  KE.Print("The minimap button is " .. (shown and "hidden. /korwineconomy minimap shows it again." or "shown."))
  Panel.Refresh() -- the Options tab has a box for this
end

---------------------------------------------------------------------------
-- the panel
---------------------------------------------------------------------------

-- A check box with the client's own art.
local function CheckBox(parent)
  local box = CreateFrame("CheckButton", nil, parent)
  box:SetSize(22, 22)
  box:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
  box:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
  box:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight")
  box:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
  return box
end

local Build

local function tContains_(list, value)
  for _, entry in ipairs(list) do
    if entry == value then
      return true
    end
  end
  return false
end

-- The panel, once, where it was last left. It is built whole or not at all: should anything in
-- the building fail, what was made is hidden and forgotten, and the error goes on to the caller
-- (KE.Safely says it in chat and the log). In 0.9.3 a failure halfway left a window on screen
-- with half its parts, the rest of them never laid out.
function Panel.Ensure()
  if Panel.frame then
    return
  end
  local made
  local ok, err = pcall(function()
    made = Build()
  end)
  if not ok then
    local partial = rawget(_G, "KorwinEconomyPanel")
    if partial and partial.Hide then
      partial:Hide()
    end
    error(err, 0)
  end
  Panel.frame = made
  Panel.ApplyTab()
end

Build = function()
  local frame = CreateFrame("Frame", "KorwinEconomyPanel", UIParent, "BackdropTemplate")
  frame:Hide()

  frame:SetSize(WIDTH, HEIGHT)
  frame:SetFrameStrata("DIALOG")
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:EnableMouseWheel(true)
  frame:SetClampedToScreen(true)
  frame:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true,
    tileSize = 16,
    edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
  })
  frame:SetBackdropColor(0, 0, 0, 0.9)
  local left = KE.db.opts.panelPoint
  if type(left) == "table" and #left == 4 then
    frame:SetPoint(left[1], UIParent, left[2], left[3], left[4])
  else
    frame:SetPoint("CENTER")
  end
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(frame)
    frame:StartMoving()
  end)
  frame:SetScript("OnDragStop", function(frame)
    frame:StopMovingOrSizing()
    local point, _, relativePoint, x, y = frame:GetPoint(1)
    KE.db.opts.panelPoint = { point, relativePoint, x, y }
  end)
  frame:SetScript("OnMouseWheel", function(_, delta)
    Panel.Scroll(-delta * 3)
  end)
  frame:SetScript("OnHide", function()
    GameTooltip:Hide()
  end)
  if type(UISpecialFrames) == "table" and not tContains_(UISpecialFrames, "KorwinEconomyPanel") then
    table.insert(UISpecialFrames, "KorwinEconomyPanel") -- Escape closes it
  end

  -- the top band: the logo, the add-on's name beside it and the version under the name
  local logo = frame:CreateTexture(nil, "ARTWORK")
  logo:SetSize(LOGO_SIZE, LOGO_SIZE)
  logo:SetPoint("TOPLEFT", 16, -MARGIN)
  logo:SetTexture(LOGO)
  frame.logo = logo
  local title = Text(frame, "GameFontHighlightLarge", 220, 18, "LEFT")
  title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 12, -14)
  title:SetText("KorwinEconomy")
  frame.title = title
  local version = Text(frame, "GameFontNormalSmall", 220, 14, "LEFT")
  version:SetPoint("TOPLEFT", logo, "TOPRIGHT", 12, -34)
  version:SetText("v" .. KE.VERSION)
  version:SetTextColor(0.8, 0.8, 0.8, 1)
  frame.version = version
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -4, -4)

  -- the tabs, to the left of the close button; the last of them sits furthest to the right
  frame.tabs = {}
  local right = -44
  for index = #TABS, 1, -1 do
    local definition = TABS[index]
    local tab = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    tab:SetSize(definition.width, 24)
    tab:SetPoint("TOPRIGHT", right, -14)
    tab:SetText(definition.label)
    tab:SetScript("OnClick", function()
      Panel.ShowTab(definition.key)
    end)
    frame.tabs[definition.key] = tab
    right = right - definition.width - 6
  end


  -- what the list draws on, and what became of the last read or scan
  frame.status = Text(frame, "GameFontNormalSmall", WIDTH - 40, 26, "LEFT")
  frame.status:SetPoint("TOPLEFT", 16, -(BAND + 4))
  frame.status:SetJustifyV("TOP")
  frame.status:SetTextColor(1, 1, 1, 1)

  -- the row of buttons
  frame.read = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.read:SetSize(180, 24)
  frame.read:SetPoint("TOPLEFT", 16, -(BAND + 34))
  frame.read:SetScript("OnClick", function()
    Panel.ReadNext()
  end)

  frame.modes = {}
  local x = 206
  for _, mode in ipairs(MODES) do
    local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    button:SetSize(76, 24)
    button:SetPoint("TOPLEFT", x, -(BAND + 34))
    button:SetText(mode.label)
    button.mode = mode.key
    button:SetScript("OnClick", function(button)
      KE.db.opts.panelMode = button.mode
      Panel.Refresh()
    end)
    frame.modes[mode.key] = button
    x = x + 82
  end

  frame.refresh = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.refresh:SetSize(76, 24)
  frame.refresh:SetPoint("TOPLEFT", x + 8, -(BAND + 34))
  frame.refresh:SetText("Refresh")
  frame.refresh:SetScript("OnClick", function()
    Panel.Refresh()
  end)

  -- the Disenchant tab's row: a button for each of its two lists, then the look at prices again
  frame.subtabs = {}
  local subX = 16
  for _, sub in ipairs(DE_SUBS) do
    local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    button:SetSize(sub.width, 24)
    button:SetPoint("TOPLEFT", subX, -(BAND + 34))
    button:SetText(sub.label)
    button:SetScript("OnClick", function()
      Panel.ShowDisenchant(sub.key)
    end)
    frame.subtabs[sub.key] = button
    subX = subX + sub.width + 6
  end
  frame.deReread = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.deReread:SetSize(180, 24)
  frame.deReread:SetPoint("TOPLEFT", subX + 10, -(BAND + 34))
  frame.deReread:SetText("Look through prices again")
  frame.deReread:SetScript("OnClick", function()
    KE.Auction.Read()
  end)

  -- the Options tab: a box, its name, and a line on what it does, for each setting
  frame.options = {}
  for index, option in ipairs(OPTIONS) do
    local top = -(BAND + 8 + (index - 1) * 46)
    local box = CheckBox(frame)
    box:SetPoint("TOPLEFT", 20, top)
    box:SetScript("OnClick", function(box)
      option.set(box:GetChecked() and true or false)
      Panel.Refresh()
    end)
    local label = Text(frame, "GameFontNormal", 600, 22, "LEFT")
    label:SetPoint("LEFT", box, "RIGHT", 6, 0)
    label:SetText(option.label)
    local note = Text(frame, "GameFontNormalSmall", WIDTH - 90, 16, "LEFT")
    note:SetPoint("TOPLEFT", 48, top - 22)
    note:SetText(option.note)
    note:SetTextColor(0.75, 0.75, 0.75, 1)
    frame.options[option.key] = { box = box, label = label, note = note, option = option }
  end
  -- the old names of two of them, which other code and the tests know them by
  frame.paneBox, frame.unpriced = frame.options.pane.box, frame.options.unpriced.box

  -- the auction house tab's row: read Auctionator's prices again, and where they come from
  frame.reread = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.reread:SetSize(200, 24)
  frame.reread:SetPoint("TOPLEFT", 16, -(BAND + 34))
  frame.reread:SetText("Look through prices again")
  frame.reread:SetScript("OnClick", function()
    KE.Auction.Read()
  end)
  frame.auctionNote = Text(frame, "GameFontNormalSmall", WIDTH - 250, 24, "LEFT")
  frame.auctionNote:SetPoint("TOPLEFT", 226, -(BAND + 34))
  frame.auctionNote:SetText("From Auctionator's database, as its own scans left it. Nothing is asked of the auction house: scan in Auctionator for fresher prices.")
  frame.auctionNote:SetTextColor(0.8, 0.8, 0.8, 1)

  -- the headings, and the rows under them
  frame.headings = {}
  for index, column in ipairs(COLUMNS) do
    -- a column is { x, width, justification }
    local text = Text(frame, "GameFontNormalSmall", column[2], 14, column[3])
    text:SetPoint("TOPLEFT", column[1], -(BAND + 66))
    text:SetTextColor(1, 0.82, 0, 1)
    frame.headings[index] = text
  end

  frame.rows = {}
  for index = 1, ROWS do
    local row = CreateFrame("Button", nil, frame)
    row:SetSize(WIDTH - 32, ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 8, -(BAND + 80 + (index - 1) * ROW_HEIGHT))
    row:RegisterForClicks("LeftButtonUp")
    local shade = row:CreateTexture(nil, "BACKGROUND")
    shade:SetAllPoints()
    shade:SetColorTexture(1, 1, 1, 0.12)
    shade:Hide()
    row.shade = shade
    row.rank = Text(row, "GameFontNormal", 24, ROW_HEIGHT, "LEFT")
    row.rank:SetPoint("TOPLEFT", 8, 0)
    row.name = Text(row, "GameFontNormal", 262, ROW_HEIGHT, "LEFT")
    row.name:SetPoint("TOPLEFT", 34, 0)
    row.vendor = Text(row, "GameFontNormal", 94, ROW_HEIGHT, "RIGHT")
    row.vendor:SetPoint("TOPLEFT", 300, 0)
    row.auction = Text(row, "GameFontNormal", 94, ROW_HEIGHT, "RIGHT")
    row.auction:SetPoint("TOPLEFT", 398, 0)
    row.buy = Text(row, "GameFontNormal", 226, ROW_HEIGHT, "LEFT")
    row.buy:SetPoint("TOPLEFT", 498, 0)
    row:SetScript("OnEnter", function(row)
      row.shade:Show()
      if row.kind == "deal" then
        Panel.DealTooltip(row.result, row)
      else
        KE.Pane.ShowTooltipFor(row.result, row)
      end
    end)
    row:SetScript("OnLeave", function(row)
      row.shade:Hide()
      GameTooltip:Hide()
    end)
    row:SetScript("OnClick", function(row)
      if row.kind == "deal" then
        KE.Auction.Search(row.result)
      else
        Panel.OpenRecipe(row.result)
      end
    end)
    row:Hide()
    frame.rows[index] = row
  end

  -- the foot: how much is shown, and the scroll buttons with the client's own page arrows
  frame.hint = Text(frame, "GameFontNormalSmall", WIDTH - 230, 26, "LEFT")
  frame.hint:SetPoint("BOTTOMLEFT", 16, 12)
  frame.hint:SetJustifyV("BOTTOM")
  frame.hint:SetTextColor(0.8, 0.8, 0.8, 1)

  -- The four textures the client's page buttons use (Blizzard_SharedXML,
  -- SharedUIPanelTemplates.xml), so these look like the rest of its scroll buttons.
  local function ArrowButton(art, tooltip)
    local button = CreateFrame("Button", nil, frame)
    button:SetSize(32, 32)
    button:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-" .. art .. "-Up")
    button:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-" .. art .. "-Down")
    button:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-" .. art .. "-Disabled")
    button:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    button:SetScript("OnEnter", function(button)
      GameTooltip:SetOwner(button, "ANCHOR_TOPLEFT")
      GameTooltip:SetText(tooltip, 1, 1, 1)
      GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    return button
  end
  frame.down = ArrowButton("NextPage", "Scroll down: a page at a time. The wheel moves three rows.")
  frame.down:SetPoint("BOTTOMRIGHT", -12, 8)
  frame.down:SetScript("OnClick", function()
    Panel.Scroll(ROWS)
  end)
  frame.page = Text(frame, "GameFontNormal", 110, 22, "RIGHT")
  frame.page:SetPoint("RIGHT", frame.down, "LEFT", -8, 0)
  frame.up = ArrowButton("PrevPage", "Scroll up: a page at a time. The wheel moves three rows.")
  frame.up:SetPoint("RIGHT", frame.page, "LEFT", -8, 0)
  frame.up:SetScript("OnClick", function()
    Panel.Scroll(-ROWS)
  end)

  return frame
end

-- Shows the tab's own controls and headings, and marks the tab.
function Panel.ApplyTab()
  local frame = Panel.frame
  if not frame then
    return
  end
  local tab = Panel.Tab()
  local recipes, auction, options = tab == "recipes", tab == "auction", tab == "options"
  local disenchant, sub = tab == "disenchant", Panel.DeSub()
  for index, definition in ipairs(TABS) do
    local button = frame.tabs[definition.key]
    if definition.key == tab then
      button:LockHighlight()
    else
      button:UnlockHighlight()
    end
  end
  frame.read:SetShown(recipes)
  for _, button in pairs(frame.modes) do
    button:SetShown(recipes)
  end
  frame.refresh:SetShown(recipes)
  frame.reread:SetShown(auction)
  frame.auctionNote:SetShown(auction)
  for key, button in pairs(frame.subtabs) do
    button:SetShown(disenchant)
    if key == sub then
      button:LockHighlight()
    else
      button:UnlockHighlight()
    end
  end
  frame.deReread:SetShown(disenchant and sub == "auction")
  for _, widgets in pairs(frame.options) do
    widgets.box:SetShown(options)
    widgets.label:SetShown(options)
    widgets.note:SetShown(options)
  end
  -- the list and its foot are for the two lists, not the options
  frame.page:SetShown(not options)
  frame.up:SetShown(not options)
  frame.down:SetShown(not options)
  local headings = TABS[auction and 2 or 1].headings
  if disenchant then
    headings = DE_SUBS[sub == "professions" and 2 or 1].headings
  end
  for index, heading in ipairs(frame.headings) do
    heading:SetText(headings[index])
    heading:SetShown(not options)
  end
end

function Panel.ShowTab(key)
  KE.db.opts.panelTab = TAB_KEYS[key] and key or "recipes"
  Panel.offset = 0
  if Panel.frame then
    Panel.ApplyTab()
    Panel.Refresh()
  end
  local tab = KE.db.opts.panelTab
  if tab == "auction" or tab == "disenchant" and Panel.DeSub() == "auction" then
    KE.Auction.ReadIfStale() -- Auctionator's prices, looked through when first wanted or changed
  end
end

-- The Disenchant tab, on one of its two lists.
function Panel.ShowDisenchant(sub)
  KE.db.opts.deSub = sub == "professions" and "professions" or "auction"
  Panel.ShowTab("disenchant")
end

---------------------------------------------------------------------------
-- showing
---------------------------------------------------------------------------

-- Moves the list by some rows.
function Panel.Scroll(by)
  local last = math.max(0, #Listing() - ROWS)
  Panel.offset = math.min(math.max(0, Panel.offset + by), last)
  Panel.Update()
end

-- The auction house tab: what became of the reading of Auctionator's prices.
local function UpdateAuction(frame)
  frame.status:SetText(KE.Auction.Status())
  if KE.Auction.Busy() then
    frame.reread:Disable()
  else
    frame.reread:Enable()
  end
  frame.hint:SetText("With the auction house open, click an item: Auctionator lists it, and every listing under a vendor's price is counted and totalled.")
end

-- The recipes tab: the sort buttons, the read button and the boxes, as things are.
local function UpdateRecipes(frame)
  local mode = Mode()
  for key, button in pairs(frame.modes) do
    if key == mode then
      button:LockHighlight()
    else
      button:UnlockHighlight()
    end
  end

  local coverage = KE.Recipe.Coverage()
  local status = KE.Report.CoverageText(coverage, "") or "No profession has been read yet."
  if not KE.Prices.HasAuctionator() then
    status = status .. " Auctionator is not loaded, so there are no auction prices."
  end
  if Panel.notice then
    status = Panel.notice .. " " .. status
  end
  frame.status:SetText(status)

  local unread = coverage.missing
  if #unread > 0 then
    frame.read:SetText(string.format("Read next: %s (%d to go)", unread[1].name, #unread))
    frame.read:Enable()
  else
    frame.read:SetText("All professions read")
    frame.read:Disable()
  end
  local hint = {}
  if Panel.pending > 0 then
    hint[#hint + 1] = string.format("Waiting for the details of %d recipe%s...", Panel.pending, Panel.pending == 1 and "" or "s")
  end
  if #Panel.unpriced > 0 and not KE.db.opts.includeUnpriced then
    hint[#hint + 1] = string.format("%d recipe%s with no usable price (Options lists them).", #Panel.unpriced, #Panel.unpriced == 1 and "" or "s")
  end
  hint[#hint + 1] = "Click a recipe to open it in the profession window; hover for the breakdown. The wheel and the buttons scroll."
  frame.hint:SetText(table.concat(hint, " "))
end

-- The Disenchant tab: on its auction house list, what became of the reading; on its professions
-- list, how many recipes make something that can be disenchanted.
local function UpdateDisenchant(frame)
  if Panel.DeSub() == "auction" then
    frame.status:SetText(KE.Auction.DeStatus())
    if KE.Auction.Busy() then
      frame.deReread:Disable()
    else
      frame.deReread:Enable()
    end
    frame.hint:SetText("Disenchanted is what an item's materials fetch at auction after the cut, on average. With the auction house open, click an item to count its listings.")
    return
  end
  local count = #Panel.deItems
  if count == 0 and Panel.pending == 0 then
    frame.status:SetText("None of your known recipes makes anything that can be disenchanted. Tailors, blacksmiths, leatherworkers and engineers make green and blue gear that can.")
  else
    frame.status:SetText(string.format("%d recipe%s make%s something that can be disenchanted; %d make%s nothing that can.",
      count, count == 1 and "" or "s", count == 1 and "s" or "", Panel.deNone, Panel.deNone == 1 and "s" or ""))
  end
  local hint = {}
  if Panel.pending > 0 then
    hint[#hint + 1] = string.format("Waiting for the details of %d recipe%s...", Panel.pending, Panel.pending == 1 and "" or "s")
  end
  hint[#hint + 1] = "Profit is the materials of one craft, disenchanted and sold at auction, less what the craft costs."
  frame.hint:SetText(table.concat(hint, " "))
end

-- The Options tab: each box as its setting is.
local function UpdateOptions(frame)
  for _, widgets in pairs(frame.options) do
    widgets.box:SetChecked(widgets.option.get())
  end
  frame.status:SetText("Settings, kept for every character on this account.")
  frame.hint:SetText("")
end

-- Puts the tab's list on the rows and the state on the buttons.
function Panel.Update()
  local frame = Panel.frame
  if not frame or not frame:IsShown() then
    return
  end
  local tab = Panel.Tab()
  local list = Listing()
  local last = math.max(0, #list - ROWS)
  Panel.offset = math.min(math.max(0, Panel.offset), last)

  for index, row in ipairs(frame.rows) do
    local entry = list[Panel.offset + index]
    if entry then
      row.result = entry
      row.rank:SetText(string.format("%d.", Panel.offset + index))
      if tab == "auction" then
        -- an item listed: what it costs, what a vendor pays, what the difference is
        row.kind = "deal"
        row.name:SetText(entry.link or entry.name)
        row.vendor:SetText(KE.Money.Format(entry.price))
        row.auction:SetText(KE.Money.Format(entry.vendor))
        row.buy:SetText(Panel.DealText(entry))
      elseif tab == "disenchant" and Panel.DeSub() == "auction" then
        -- an item listed: what it costs, what its materials fetch disenchanted, the difference
        row.kind = "deal"
        row.name:SetText(entry.link or entry.name)
        row.vendor:SetText(KE.Money.Format(entry.price))
        row.auction:SetText(KE.Money.Format(entry.deValue))
        row.buy:SetText(Panel.DeDealText(entry))
      elseif tab == "disenchant" then
        -- a recipe: what one craft's materials fetch disenchanted, the profit, what to pay below
        row.kind = "recipe"
        row.name:SetText(string.format("%s x%d %s(%s)|r", entry.output.link or entry.name, entry.quantity, DIM, entry.profession or "?"))
        row.vendor:SetText(entry.deRevenue and KE.Money.Format(entry.deRevenue) or NONE)
        row.auction:SetText(ProfitText(entry.deProfit))
        if entry.unpriced then
          row.buy:SetText(DIM .. entry.reason .. "|r")
        else
          row.buy:SetText(KE.Report.BuyBelowText(entry, "breakEvenDE", 2))
        end
      else
        row.kind = "recipe"
        row.name:SetText(string.format("%s x%d %s(%s)|r", entry.output.link or entry.name, entry.quantity, DIM, entry.profession or "?"))
        row.vendor:SetText(ProfitText(entry.vendorProfit))
        row.auction:SetText(ProfitText(entry.ahProfit))
        if entry.unpriced then
          row.buy:SetText(DIM .. entry.reason .. "|r")
        else
          row.buy:SetText(KE.Report.BuyBelowText(entry, KE.Report.BreakEvenField(KE.Report.Field(Mode())), 2))
        end
      end
      row:Show()
    else
      row.result, row.kind = nil, nil
      row:Hide()
    end
  end

  if tab == "auction" then
    UpdateAuction(frame)
  elseif tab == "disenchant" then
    UpdateDisenchant(frame)
  elseif tab == "options" then
    UpdateOptions(frame)
  else
    UpdateRecipes(frame)
  end

  frame.page:SetText(string.format("%d-%d of %d",
    #list == 0 and 0 or Panel.offset + 1, math.min(#list, Panel.offset + ROWS), #list))
  if Panel.offset <= 0 then
    frame.up:Disable()
  else
    frame.up:Enable()
  end
  if Panel.offset >= last then
    frame.down:Disable()
  else
    frame.down:Enable()
  end
end

-- Works the recipes out again, and shows them; on the other tab, shows what the scan has.
function Panel.Refresh(attempt)
  local frame = Panel.frame
  if not frame or not frame:IsShown() then
    return
  end
  local tab = Panel.Tab()
  local forDisenchant = tab == "disenchant" and Panel.DeSub() == "professions"
  if tab ~= "recipes" and not forDisenchant then
    Panel.Update()
    return
  end
  local field = forDisenchant and "deProfit" or KE.Report.Field(Mode())
  local none = 0 -- for disenchanting: the recipes whose output cannot be
  local ranked, unpriced, pending = {}, {}, 0
  for _, entry in ipairs(KE.Recipe.Known()) do
    local result = KE.Recipe.Analyze(entry.recipeID)
    if result and result.output then
      result.profession = entry.profession
      result.unpriced = nil
      if result.pending then
        pending = pending + 1
      elseif KE.Report.Figure(result, field) then
        ranked[#ranked + 1] = result
      elseif forDisenchant and not result.disenchant then
        none = none + 1
      else
        result.unpriced = true
        result.reason = KE.Report.Unpriced(result, field)
        unpriced[#unpriced + 1] = result
      end
    end
  end
  table.sort(ranked, function(first, second)
    local a, b = KE.Report.Figure(first, field) or 0, KE.Report.Figure(second, field) or 0
    if a ~= b then
      return a > b
    end
    return first.name < second.name
  end)
  if KE.db.opts.includeUnpriced then
    for _, result in ipairs(unpriced) do
      ranked[#ranked + 1] = result
    end
  end
  if forDisenchant then
    Panel.deItems, Panel.deNone, Panel.unpriced, Panel.pending = ranked, none, unpriced, pending
  else
    Panel.items, Panel.unpriced, Panel.pending = ranked, unpriced, pending
  end
  Panel.Update()

  -- Details of items the client has not seen this session arrive a moment later.
  if pending > 0 and (attempt or 0) < 3 then
    C_Timer.After(1, function()
      KE.Safely("Panel", Panel.Refresh, (attempt or 0) + 1)
    end)
  end
end

-- What became of a read: shown at the top of the panel.
function Panel.ShowNotice(text)
  Panel.notice = text
  Panel.Refresh()
end

-- The panel's button. It runs in the click, the one place the client will open a profession.
function Panel.ReadNext()
  Panel.notice = nil
  KE.Report.ReadNext(true)
end

function Panel.OpenRecipe(result)
  if not result then
    return
  end
  -- Asked in the click, which the client honours.
  local ok = pcall(C_TradeSkillUI.OpenRecipe, result.recipeID)
  if not ok then
    KE.Print("The client would not open " .. result.name .. ".")
  end
end

-- The profit column of an item: all of it once its listings were counted; one at Auctionator's
-- lowest price until then, said to be no more than that.
function Panel.DealText(entry)
  local check = entry.check
  if check then
    if check.units > 0 then
      return string.format("%s for %d%s  %scounted %s|r", KE.Money.SignedColored(check.profit), check.units,
        check.partial and "+" or "", DIM, date("%H:%M", check.time))
    elseif check.lowest then
      return string.format("%snone under now (counted %s)|r", DIM, date("%H:%M", check.time))
    end
    return DIM .. "nothing listed now|r"
  end
  return string.format("%s each  %slowest only, %s|r", KE.Money.SignedColored(entry.gain), DIM, KE.Auction.AgeText(entry.age))
end

-- The profit column of the Disenchant tab's auction list: all of them once counted against what
-- the materials fetch; one at Auctionator's lowest price until then.
function Panel.DeDealText(entry)
  local check = KE.Auction.checked[entry.itemID]
  if check and check.deUnits then
    if check.deUnits > 0 then
      return string.format("%s for %d%s  %scounted %s|r", KE.Money.SignedColored(check.deProfit), check.deUnits,
        check.dePartial and "+" or "", DIM, date("%H:%M", check.time))
    end
    return string.format("%snone under now (counted %s)|r", DIM, date("%H:%M", check.time))
  end
  return string.format("%s each  %slowest only, %s|r", KE.Money.SignedColored(entry.deGain), DIM, KE.Auction.AgeText(entry.age))
end

-- An item from the auction house on a tooltip: the item itself, then the figures.
function Panel.DealTooltip(entry, anchor)
  if not entry then
    return
  end
  local tooltip = GameTooltip
  tooltip:SetOwner(anchor, "ANCHOR_RIGHT")
  if entry.link then
    -- the item tooltip option adds its own disenchant line; this tooltip has the whole breakdown
    if KE.Disenchant then
      KE.Disenchant.quiet = true
    end
    pcall(tooltip.SetHyperlink, tooltip, entry.link)
    if KE.Disenchant then
      KE.Disenchant.quiet = false
    end
  else
    tooltip:SetText(entry.name, 1, 1, 1)
  end
  tooltip:AddLine(" ")
  local grey = 0.65
  tooltip:AddDoubleLine("A vendor pays", KE.Money.Format(entry.vendor) .. " each")
  local check = entry.check
  if check then
    tooltip:AddDoubleLine("Lowest listed", check.lowest and (KE.Money.Format(check.lowest) .. " each") or "nothing")
    tooltip:AddDoubleLine("Listed under a vendor's price", (check.partial and "at least " or "") .. check.units)
    tooltip:AddDoubleLine("All of them bought and sold to a vendor", KE.Money.SignedColored(check.profit))
    tooltip:AddLine(string.format("Counted from %d listing%s at %s.", check.listings, check.listings == 1 and "" or "s",
      date("%H:%M", check.time)), grey, grey, grey)
    if check.partial then
      tooltip:AddLine("The client had not all the listings yet: scroll Auctionator's list to the end for the rest.", grey, grey, grey)
    end
  else
    tooltip:AddDoubleLine("Auctionator's lowest price", KE.Money.Format(entry.seenPrice) .. " each")
    tooltip:AddDoubleLine("One bought at that price", KE.Money.SignedColored(entry.gain))
    tooltip:AddLine("Auctionator keeps only the lowest price, " .. KE.Auction.AgeText(entry.age) .. ".", grey, grey, grey)
    tooltip:AddLine("How many are under a vendor's price is counted once the listings are seen:", grey, grey, grey)
    tooltip:AddLine("with the auction house open, click to have Auctionator list them.", grey, grey, grey)
  end
  local disenchant = KE.Disenchant and KE.Disenchant.Value(entry.itemID)
  if disenchant then
    KE.Disenchant.AddToTooltip(tooltip, disenchant, 1, "Disenchanted, one")
  end
  if entry.profit <= 0 and not (check and check.units > 0) then
    tooltip:AddLine("Not under a vendor's price: one of the closest.", grey, grey, grey)
  end
  tooltip:Show()
end

function Panel.Open()
  Panel.Ensure()
  Panel.notice = nil
  Panel.frame:Show()
  Panel.Refresh()
  -- the lists from Auctionator's prices are read again when out of date (in 1.0.x they were not:
  -- reopening the window showed the last reading, however old)
  local tab = Panel.Tab()
  if tab == "auction" or tab == "disenchant" and Panel.DeSub() == "auction" then
    KE.Auction.ReadIfStale()
  end
end

function Panel.Close()
  if Panel.frame then
    Panel.frame:Hide()
  end
end

function Panel.Toggle()
  if Panel.frame and Panel.frame:IsShown() then
    Panel.Close()
  else
    Panel.Open()
  end
end

---------------------------------------------------------------------------
-- other ways in: the game's Options > AddOns list, and the add-on compartment
---------------------------------------------------------------------------

-- Opens the window on its Options tab.
function Panel.OpenOptions()
  Panel.Open()
  Panel.ShowTab("options")
end

-- A page of the game's own Options > AddOns list (Blizzard_Settings_Shared): the logo, a line on
-- what the add-on is, and a button to its window's Options tab. So the settings can be found
-- with the minimap button hidden. Registered once, at login; answers whether it was.
function Panel.RegisterSettings()
  local settings = rawget(_G, "Settings")
  if Panel.settingsCategory or type(settings) ~= "table"
    or type(settings.RegisterCanvasLayoutCategory) ~= "function" or type(settings.RegisterAddOnCategory) ~= "function" then
    return false
  end
  local page = CreateFrame("Frame", "KorwinEconomySettingsPage")
  page:Hide()
  local logo = page:CreateTexture(nil, "ARTWORK")
  logo:SetSize(LOGO_SIZE, LOGO_SIZE)
  logo:SetPoint("TOPLEFT", 16, -16)
  logo:SetTexture(LOGO)
  local title = Text(page, "GameFontHighlightLarge", 400, 18, "LEFT")
  title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 12, -14)
  title:SetText("KorwinEconomy")
  local version = Text(page, "GameFontNormalSmall", 400, 14, "LEFT")
  version:SetPoint("TOPLEFT", logo, "TOPRIGHT", 12, -34)
  version:SetText("v" .. KE.VERSION)
  version:SetTextColor(0.8, 0.8, 0.8, 1)
  local about = Text(page, "GameFontHighlight", 520, 60, "LEFT")
  about:SetPoint("TOPLEFT", logo, "BOTTOMLEFT", 0, -16)
  about:SetJustifyV("TOP")
  about:SetText("Crafting, auction house and disenchanting profit, beside Auctionator. Its settings, and everything else, are in its own window.")
  local open = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
  open:SetSize(240, 26)
  open:SetPoint("TOPLEFT", about, "BOTTOMLEFT", 0, -8)
  open:SetText("Open KorwinEconomy's options")
  open:SetScript("OnClick", function()
    -- the game's options window gives way to the add-on's
    local panel = rawget(_G, "SettingsPanel")
    if panel and panel.IsShown and panel:IsShown() then
      if not pcall(HideUIPanel, panel) then
        pcall(panel.Hide, panel)
      end
    end
    Panel.OpenOptions()
  end)
  local other = Text(page, "GameFontNormalSmall", 520, 40, "LEFT")
  other:SetPoint("TOPLEFT", open, "BOTTOMLEFT", 0, -10)
  other:SetJustifyV("TOP")
  other:SetText("Also: /korwineconomy, the coin button on the minimap, or KorwinEconomy in the minimap's add-on list.")
  other:SetTextColor(0.8, 0.8, 0.8, 1)
  page.open = open
  Panel.settingsPage = page
  local category = settings.RegisterCanvasLayoutCategory(page, "KorwinEconomy")
  settings.RegisterAddOnCategory(category)
  Panel.settingsCategory = category
  return true
end

-- The add-on compartment (the minimap's list of add-ons) calls these by the names in the .toc.
function KorwinEconomy_OnAddonCompartmentClick()
  KE.Safely("Panel", Panel.Toggle)
end

function KorwinEconomy_OnAddonCompartmentEnter(_, menuButton)
  local tooltip = GameTooltip
  tooltip:SetOwner(menuButton or UIParent, "ANCHOR_LEFT")
  tooltip:SetText("KorwinEconomy")
  tooltip:AddLine("Click: the KorwinEconomy window", 1, 1, 1)
  tooltip:Show()
end

function KorwinEconomy_OnAddonCompartmentLeave()
  GameTooltip:Hide()
end