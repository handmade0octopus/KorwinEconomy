-- KorwinEconomy: the profession window.
-- Under the reagent list of the selected recipe sits a block with two lines, directly below
-- Auctionator's "To Craft" / "Profit" lines when those are shown:
--   Profit if sold to vendor: 56c
--   Buy below: Stonescale Eel 2s 16c
-- Hovering the block shows how the figures are built.

local KE = KorwinEconomy

local Pane = {}
KE.Pane = Pane

local LINE_HEIGHT = 14
local WIDTH = 330
local MAX_LINES = 3
local GAP = 4
local VENDOR_LABEL = "Profit if sold to vendor: "
local BUY_LABEL = "Buy below: "
local DISENCHANT_LABEL = "Disenchant: "
-- The frame Auctionator puts its To Craft / Profit text in.
local AUCTIONATOR_BLOCK = "AuctionatorCraftingInfoProfessionsFrame"

local WHITE = { 1, 1, 1 }
local GREEN = { 0.2, 1, 0.2 }
local RED = { 1, 0.2, 0.2 }
local GREY = { 0.65, 0.65, 0.65 }
local YELLOW = { 1, 0.82, 0 }

Pane.form = nil -- the selected recipe's pane, ProfessionsFrame.CraftingPage.SchematicForm
Pane.block = nil -- our frame inside it
Pane.result = nil -- the analysis on show, for the tooltip and /korwineconomy debug

local function CreateBlock(form)
  local block = CreateFrame("Frame", "KorwinEconomyPane", form)
  block:EnableMouse(true)
  block:SetWidth(WIDTH)
  block:SetHeight(LINE_HEIGHT)
  block.lines = {}
  for index = 1, MAX_LINES do
    local line = block:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    line:SetPoint("TOPLEFT", block, "TOPLEFT", 0, -(index - 1) * LINE_HEIGHT)
    line:SetSize(WIDTH, LINE_HEIGHT)
    line:SetJustifyH("LEFT")
    line:SetJustifyV("MIDDLE")
    line:Hide()
    block.lines[index] = line
  end
  block:SetScript("OnEnter", function()
    Pane.ShowTooltip()
  end)
  block:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  block:Hide()
  Pane.block = block
end

---------------------------------------------------------------------------
-- refreshing
---------------------------------------------------------------------------

local refreshing = false

-- Recomputes the block a moment from now. More happens around a rebuild of the pane than
-- its own Init (hooks and events), so a single timer serves them all.
function Pane.RequestRefresh()
  if refreshing or not Pane.form then
    return
  end
  refreshing = true
  local function Refresh()
    refreshing = false
    KE.Safely("Profession window update", Pane.Update)
  end
  if C_Timer and C_Timer.NewTimer then
    C_Timer.NewTimer(0.05, Refresh)
  else
    Refresh()
  end
end

function Pane.ItemInfoReceived()
  local result = Pane.result
  if result and (result.pending or result.disenchant and result.disenchant.pending) then
    Pane.RequestRefresh()
  end
end

-- Hooks the profession window's pane the first time it is seen.
function Pane.Ensure()
  local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
  local form = page and page.SchematicForm
  if not form or Pane.form == form then
    return
  end
  Pane.form = form
  CreateBlock(form)
  -- Blizzard rebuilds the pane for every recipe it shows, and moves things once more after
  -- the recipe's items have loaded; refresh after both.
  for _, method in ipairs({ "Init", "UpdateOutputItem" }) do
    if type(form[method]) == "function" then
      hooksecurefunc(form, method, Pane.RequestRefresh)
    end
  end
end

-- The frame to hang the block under: Auctionator's block while that is on screen, else the
-- lowest of the reagent containers.
local function BlockAbove(form)
  local auctionator = _G[AUCTIONATOR_BLOCK]
  if auctionator and auctionator:GetParent() == form and auctionator:IsVisible() then
    return auctionator
  end

  local lowest
  local function consider(frame)
    if frame and frame:IsShown() then
      local bottom = frame:GetBottom()
      if bottom and (not lowest or bottom < lowest:GetBottom()) then
        lowest = frame
      end
    end
  end
  consider(form.Reagents)
  consider(form.OptionalReagents)
  for _, frame in ipairs(form.extraSlotFrames or {}) do
    consider(frame)
  end
  return lowest or form
end

---------------------------------------------------------------------------
-- the lines
---------------------------------------------------------------------------

local function BreakEvenText(reagent)
  if reagent.breakEvenVendor < 0 then
    return reagent.name .. " never"
  end
  return reagent.name .. " " .. KE.Money.Format(reagent.breakEvenVendor)
end

-- The block's lines, each { text, red, green, blue }.
function Pane.BuildLines(result)
  local output = result.output
  local color, value
  if result.pending then
    color, value = GREY, "..."
  elseif not output.sellPrice or output.sellPrice <= 0 then
    color, value = GREY, "vendors do not buy this"
  elseif not result.complete then
    color, value = GREY, "no price for " .. result.missing[1].name
  elseif result.vendorProfit > 0 then
    color, value = GREEN, KE.Money.Format(result.vendorProfit)
  elseif result.vendorProfit < 0 then
    color, value = RED, KE.Money.Format(result.vendorProfit)
  else
    color, value = WHITE, "0c"
  end
  local lines = {
    { VENDOR_LABEL .. value, color[1], color[2], color[3] },
  }

  if result.complete then
    local limits = {}
    for _, reagent in ipairs(result.reagents) do
      if reagent.source == "auction" and reagent.breakEvenVendor then
        if #limits == 2 then
          limits[#limits + 1] = "..."
          break
        end
        limits[#limits + 1] = BreakEvenText(reagent)
      end
    end
    if #limits > 0 then
      lines[#lines + 1] = { BUY_LABEL .. table.concat(limits, ", "), WHITE[1], WHITE[2], WHITE[3] }
    end
  end
  -- only for what can be disenchanted: its materials sold to a vendor / at auction, one craft's worth
  if result.disenchant then
    lines[#lines + 1] = { DISENCHANT_LABEL .. KE.Disenchant.Text(result.disenchant, result.quantity), GREY[1], GREY[2], GREY[3] }
  end
  return lines
end

-- Shows the analysis of the pane's selected recipe.
function Pane.Update()
  local form, block = Pane.form, Pane.block
  if not form or not block then
    return
  end

  local info = form.GetRecipeInfo and form:GetRecipeInfo()
  local recipeID = type(info) == "table" and info.recipeID or nil
  local result = recipeID and KE.Recipe.Analyze(recipeID, form.recipeSchematic) or nil
  Pane.result = result

  if not (result and result.output and KE.db and KE.db.opts.pane and form:IsVisible()) then
    block:Hide()
    return
  end

  local lines = Pane.BuildLines(result)
  block:ClearAllPoints()
  block:SetPoint("LEFT", form.Reagents or form, "LEFT", 0, 0)
  block:SetPoint("TOP", BlockAbove(form), "BOTTOM", 0, -GAP)
  for index, line in ipairs(block.lines) do
    local data = lines[index]
    if data then
      line:SetText(data[1])
      line:SetTextColor(data[2], data[3], data[4])
      line:Show()
    else
      line:Hide()
    end
  end
  block:SetHeight(LINE_HEIGHT * #lines)
  block:Show()
end

---------------------------------------------------------------------------
-- the tooltip
---------------------------------------------------------------------------

local function UsedText(reagent)
  if reagent.source == "auction" then
    return "the auction price is used"
  elseif reagent.source == "estimate" then
    return "the estimated vendor price is used"
  end
  return "the vendor price is used"
end

-- The breakdown of one craft on a tooltip, for whatever asks for it: the pane's block or the
-- panel's row. anchor is the frame the tooltip is shown beside.
function Pane.ShowTooltipFor(result, anchor)
  if not result then
    return
  end
  local tooltip = GameTooltip
  local output = result.output
  tooltip:SetOwner(anchor, "ANCHOR_RIGHT")
  tooltip:AddLine(output.link or result.name, 1, 1, 1)
  if not result.pending then
    local text
    if output.sellPrice and output.sellPrice > 0 then
      text = string.format("One craft makes %d. A vendor pays %s each.", result.quantity, KE.Money.Format(output.sellPrice))
    else
      text = string.format("One craft makes %d. Vendors do not buy it.", result.quantity)
    end
    tooltip:AddLine(text, GREY[1], GREY[2], GREY[3])
  end

  tooltip:AddLine(" ")
  tooltip:AddLine("Reagents, at the cheaper of auction and vendor", YELLOW[1], YELLOW[2], YELLOW[3])
  for _, reagent in ipairs(result.reagents) do
    tooltip:AddDoubleLine(string.format("%s x%d", reagent.link or reagent.name, reagent.qty),
      reagent.price and KE.Money.Format(reagent.price) or "no price", 1, 1, 1, 1, 1, 1)
    local seen = {}
    if reagent.auction then
      seen[#seen + 1] = "auction " .. KE.Money.Format(reagent.auction)
    end
    if reagent.vendor then
      local estimate = reagent.vendorSource == "estimate" and " (estimated)" or ""
      seen[#seen + 1] = "vendor " .. KE.Money.Format(reagent.vendor) .. estimate
    end
    if #seen > 0 then
      local detail = "    " .. table.concat(seen, ", ")
      if #seen == 2 then
        detail = detail .. " - " .. UsedText(reagent)
      end
      if reagent.price and reagent.breakEvenVendor then
        detail = detail .. string.format("; buy below %s", KE.Money.Format(reagent.breakEvenVendor))
        if reagent.breakEvenAH then
          detail = detail .. string.format(" (%s to sell the result at auction)", KE.Money.Format(reagent.breakEvenAH))
        end
      end
      tooltip:AddLine(detail, GREY[1], GREY[2], GREY[3])
    end
  end

  tooltip:AddLine(" ")
  tooltip:AddDoubleLine("Cost to craft", result.cost and KE.Money.Format(result.cost) or "incomplete", 1, 1, 1, 1, 1, 1)
  if not result.complete then
    tooltip:AddLine("No auction or vendor price for " .. result.missing[1].name, RED[1], RED[2], RED[3])
  end
  if result.vendorRevenue then
    tooltip:AddDoubleLine("Sold to a vendor", KE.Money.Format(result.vendorRevenue), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine("Profit if sold to vendor", KE.Money.SignedColored(result.vendorProfit), 1, 1, 1, 1, 1, 1)
  end
  if result.ahRevenue then
    tooltip:AddDoubleLine(string.format("Sold at auction, after the %d%% cut", math.floor(KE.AH_CUT * 100 + 0.5)),
      KE.Money.Format(result.ahRevenue), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine("Profit if sold at auction", KE.Money.SignedColored(result.ahProfit), 1, 1, 1, 1, 1, 1)
  end
  if result.disenchant then
    KE.Disenchant.AddToTooltip(tooltip, result.disenchant, result.quantity,
      result.quantity > 1 and string.format("Disenchanted, all %d of a craft", result.quantity) or "Disenchanted")
  end
  if result.complete and #result.reagents > 0 then
    tooltip:AddLine(" ")
    tooltip:AddLine("A buy-below price holds while the other reagents keep theirs.", GREY[1], GREY[2], GREY[3])
  end
  tooltip:Show()
end

function Pane.ShowTooltip()
  Pane.ShowTooltipFor(Pane.result, Pane.block)
end

---------------------------------------------------------------------------
-- the option
---------------------------------------------------------------------------

function Pane.SetEnabled(argument)
  local option = KE.db.opts
  if argument == "on" then
    option.pane = true
  elseif argument == "off" then
    option.pane = false
  else
    option.pane = not option.pane
  end
  KE.Print("The block in the profession window is " .. (option.pane and "on" or "off") .. ".")
  Pane.RequestRefresh()
  KE.Panel.Refresh() -- the panel has a box for this too
end
