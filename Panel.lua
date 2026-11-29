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
    key = "recipes", label = "Recipes", width = 84,
    headings = { " ", "Recipe", "Sold to vendor", "Sold at auction", "Buy reagents below" },
  },
  {
    key = "auction", label = "Auction house", width = 128,
    headings = { " ", "Item", "Lowest price, each", "A vendor pays, each", "Profit" },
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
function Panel.Tab()
  local opts = KE.db and KE.db.opts
  return opts and opts.panelTab == "auction" and "auction" or "recipes"
end

-- What the list holds on the tab shown.
local function Listing()
  if Panel.Tab() == "auction" then
    return KE.Auction.Rows()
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
  local title = Text(frame, "GameFontHighlightLarge", 300, 18, "LEFT")
  title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 12, -14)
  title:SetText("KorwinEconomy")
  frame.title = title
  local version = Text(frame, "GameFontNormalSmall", 300, 14, "LEFT")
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

  -- under the tabs, on the recipes tab: whether the block is in the profession window
  frame.paneBox = CheckBox(frame)
  frame.paneBox:SetPoint("TOPRIGHT", -16, -(MARGIN + 36))
  frame.paneBox:SetScript("OnClick", function(box)
    KE.db.opts.pane = box:GetChecked() and true or false
    KE.Pane.RequestRefresh()
  end)
  frame.paneLabel = Text(frame, "GameFontNormalSmall", 200, 22, "RIGHT")
  frame.paneLabel:SetPoint("RIGHT", frame.paneBox, "LEFT", -4, 0)
  frame.paneLabel:SetText("Block in the profession window")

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

  frame.unpriced = CheckBox(frame)
  frame.unpriced:SetPoint("TOPLEFT", x + 104, -(BAND + 35))
  frame.unpriced:SetScript("OnClick", function(box)
    KE.db.opts.includeUnpriced = box:GetChecked() and true or false
    Panel.offset = 0
    Panel.Refresh()
  end)
  frame.unpricedLabel = Text(frame, "GameFontNormalSmall", 150, 22, "LEFT")
  frame.unpricedLabel:SetPoint("LEFT", frame.unpriced, "RIGHT", 4, 0)
  frame.unpricedLabel:SetText("Also those with no price")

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
  local recipes = tab ~= "auction"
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
  frame.unpriced:SetShown(recipes)
  frame.unpricedLabel:SetShown(recipes)
  frame.paneBox:SetShown(recipes)
  frame.paneLabel:SetShown(recipes)
  frame.reread:SetShown(not recipes)
  frame.auctionNote:SetShown(not recipes)
  local headings = TABS[recipes and 1 or 2].headings
  for index, heading in ipairs(frame.headings) do
    heading:SetText(headings[index])
  end
end

function Panel.ShowTab(key)
  KE.db.opts.panelTab = key == "auction" and "auction" or "recipes"
  Panel.offset = 0
  if Panel.frame then
    Panel.ApplyTab()
    Panel.Refresh()
  end
  if KE.db.opts.panelTab == "auction" then
    KE.Auction.ReadIfStale() -- Auctionator's prices, looked through when first wanted or changed
  end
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
  frame.unpriced:SetChecked(KE.db.opts.includeUnpriced == true)
  frame.paneBox:SetChecked(KE.db.opts.pane ~= false)

  local hint = {}
  if Panel.pending > 0 then
    hint[#hint + 1] = string.format("Waiting for the details of %d recipe%s...", Panel.pending, Panel.pending == 1 and "" or "s")
  end
  if #Panel.unpriced > 0 and not KE.db.opts.includeUnpriced then
    hint[#hint + 1] = string.format("%d recipe%s with no usable price.", #Panel.unpriced, #Panel.unpriced == 1 and "" or "s")
  end
  hint[#hint + 1] = "Click a recipe to open it in the profession window; hover for the breakdown. The wheel and the buttons scroll."
  frame.hint:SetText(table.concat(hint, " "))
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
      else
        row.kind = "recipe"
        row.name:SetText(string.format("%s x%d %s(%s)|r", entry.output.link or entry.name, entry.quantity, DIM, entry.profession or "?"))
        row.vendor:SetText(ProfitText(entry.vendorProfit))
        row.auction:SetText(ProfitText(entry.ahProfit))
        if entry.unpriced then
          row.buy:SetText(DIM .. entry.reason .. "|r")
        else
          row.buy:SetText(KE.Report.BuyBelowText(entry, Mode() == "ah" and "breakEvenAH" or "breakEvenVendor", 2))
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
  if Panel.Tab() == "auction" then
    Panel.Update()
    return
  end
  local field = KE.Report.Field(Mode())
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
      else
        result.unpriced = true
        result.reason = KE.Report.Unpriced(result)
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
  Panel.items, Panel.unpriced, Panel.pending = ranked, unpriced, pending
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

-- An item from the auction house on a tooltip: the item itself, then the figures.
function Panel.DealTooltip(entry, anchor)
  if not entry then
    return
  end
  local tooltip = GameTooltip
  tooltip:SetOwner(anchor, "ANCHOR_RIGHT")
  if entry.link then
    tooltip:SetHyperlink(entry.link)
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
