-- KorwinEconomy: disenchanting.
-- What an item is worth broken down by Enchanting: the average of what it disenchants into,
-- sold to a vendor and sold at auction. Shown only for items that can be disenchanted: green,
-- blue and purple weapons and armour (and not the few the game will not break down).
--
-- The game does not tell an add-on what an item disenchants into, so the table is built in. It
-- is this add-on's own encoding of the Classic rates as players have published them (Warcraft
-- Wiki, "Disenchanting tables"): the item's quality, its item level, and whether it is a weapon
-- or armour decide the result. One Forever difference is taken in, as seen in game by others:
-- green weapons of item level 21 to 30 give Greater Magic Essence, not an astral essence. If
-- Forever turns out to differ elsewhere, this table is the one place to change.
--
-- A value is an average: chance x the mean count x the material's price, summed. The vendor
-- price of each material is the client's own; the auction price is Auctionator's, through its
-- published API, with the auction house's cut taken off as for every other auction figure.

local KE = KorwinEconomy

local Disenchant = {}
KE.Disenchant = Disenchant

-- materials
local STRANGE_DUST, SOUL_DUST, VISION_DUST, DREAM_DUST, ILLUSION_DUST = 10940, 11083, 11137, 11176, 16204
local LESSER_MAGIC, GREATER_MAGIC = 10938, 10939
local LESSER_ASTRAL, GREATER_ASTRAL = 10998, 11082
local LESSER_MYSTIC, GREATER_MYSTIC = 11134, 11135
local LESSER_NETHER, GREATER_NETHER = 11174, 11175
local LESSER_ETERNAL, GREATER_ETERNAL = 16202, 16203
local SMALL_GLIMMERING, LARGE_GLIMMERING = 10978, 11084
local SMALL_GLOWING, LARGE_GLOWING = 11138, 11139
local SMALL_RADIANT, LARGE_RADIANT = 11177, 11178
local SMALL_BRILLIANT, LARGE_BRILLIANT = 14343, 14344
local NEXUS_CRYSTAL = 20725

local WEAPON, ARMOUR = 2, 4 -- item classes
local UNCOMMON, RARE, EPIC = 2, 3, 4 -- qualities
local TOP = 99 -- the last band of each quality holds for anything above it too: Forever has no later materials

-- Uncommon (green): bands by the highest item level they cover. A dust, an essence and maybe a
-- shard, each { item, fewest, most }; the chances of the three for armour and for weapons.
local GREEN = {
  { upTo = 15, dust = { STRANGE_DUST, 1, 2 }, essence = { LESSER_MAGIC, 1, 2 }, armour = { 0.80, 0.20 }, weapon = { 0.20, 0.80 } },
  { upTo = 20, dust = { STRANGE_DUST, 2, 3 }, essence = { GREATER_MAGIC, 1, 2 }, shard = { SMALL_GLIMMERING, 1, 1 },
    armour = { 0.75, 0.20, 0.05 }, weapon = { 0.20, 0.75, 0.05 } },
  { upTo = 25, dust = { STRANGE_DUST, 4, 6 }, essence = { LESSER_ASTRAL, 1, 2 }, weaponEssence = { GREATER_MAGIC, 1, 2 },
    shard = { SMALL_GLIMMERING, 1, 1 }, armour = { 0.75, 0.15, 0.10 }, weapon = { 0.15, 0.75, 0.10 } },
  { upTo = 30, dust = { SOUL_DUST, 1, 2 }, essence = { GREATER_ASTRAL, 1, 2 }, weaponEssence = { GREATER_MAGIC, 1, 2 },
    shard = { LARGE_GLIMMERING, 1, 1 }, armour = { 0.75, 0.20, 0.05 }, weapon = { 0.20, 0.75, 0.05 } },
  { upTo = 35, dust = { SOUL_DUST, 2, 5 }, essence = { LESSER_MYSTIC, 1, 2 }, shard = { SMALL_GLOWING, 1, 1 },
    armour = { 0.75, 0.20, 0.05 }, weapon = { 0.20, 0.75, 0.05 } },
  { upTo = 40, dust = { VISION_DUST, 1, 2 }, essence = { GREATER_MYSTIC, 1, 2 }, shard = { LARGE_GLOWING, 1, 1 },
    armour = { 0.75, 0.20, 0.05 }, weapon = { 0.20, 0.75, 0.05 } },
  { upTo = 45, dust = { VISION_DUST, 2, 5 }, essence = { LESSER_NETHER, 1, 2 }, shard = { SMALL_RADIANT, 1, 1 },
    armour = { 0.75, 0.20, 0.05 }, weapon = { 0.20, 0.75, 0.05 } },
  { upTo = 50, dust = { DREAM_DUST, 1, 2 }, essence = { GREATER_NETHER, 1, 2 }, shard = { LARGE_RADIANT, 1, 1 },
    armour = { 0.75, 0.20, 0.05 }, weapon = { 0.20, 0.75, 0.05 } },
  { upTo = 55, dust = { DREAM_DUST, 2, 5 }, essence = { LESSER_ETERNAL, 1, 2 }, shard = { SMALL_BRILLIANT, 1, 1 },
    armour = { 0.75, 0.20, 0.05 }, weapon = { 0.22, 0.75, 0.03 } },
  { upTo = 60, dust = { ILLUSION_DUST, 1, 2 }, essence = { GREATER_ETERNAL, 1, 2 }, shard = { LARGE_BRILLIANT, 1, 1 },
    armour = { 0.75, 0.20, 0.05 }, weapon = { 0.22, 0.75, 0.03 } },
  { upTo = TOP, dust = { ILLUSION_DUST, 2, 5 }, essence = { GREATER_ETERNAL, 2, 3 }, shard = { LARGE_BRILLIANT, 1, 1 },
    armour = { 0.75, 0.20, 0.05 }, weapon = { 0.22, 0.75, 0.03 } },
}

-- Rare (blue): always one shard, now and then a Nexus Crystal instead. { upTo, { item, chance }... }
local BLUE = {
  { upTo = 25, { SMALL_GLIMMERING, 1 } },
  { upTo = 30, { LARGE_GLIMMERING, 1 } },
  { upTo = 35, { SMALL_GLOWING, 1 } },
  { upTo = 40, { LARGE_GLOWING, 1 } },
  { upTo = 45, { SMALL_RADIANT, 1 } },
  { upTo = 50, { LARGE_RADIANT, 1 } },
  { upTo = 55, { SMALL_BRILLIANT, 1 } },
  { upTo = TOP, { LARGE_BRILLIANT, 0.995 }, { NEXUS_CRYSTAL, 0.005 } },
}

-- Epic (purple): one material, its count by item level. { from, upTo, item, fewest, most }
local PURPLE = {
  { 40, 45, SMALL_RADIANT, 2, 4 },
  { 46, 50, LARGE_RADIANT, 2, 4 },
  { 51, 55, SMALL_BRILLIANT, 2, 4 },
  { 56, 60, NEXUS_CRYSTAL, 1, 1 },
  { 61, TOP, NEXUS_CRYSTAL, 1, 2 },
}

local function Band(bands, itemLevel)
  for _, band in ipairs(bands) do
    if itemLevel <= band.upTo then
      return band
    end
  end
end

-- What an item of this class, quality and item level disenchants into, on average:
-- { { itemID, chance, count }... } with count the mean of the fewest and the most; or nil.
function Disenchant.Outcomes(classID, quality, itemLevel)
  if (classID ~= WEAPON and classID ~= ARMOUR) or type(quality) ~= "number" or type(itemLevel) ~= "number" then
    return nil
  end
  local outcomes = {}
  local function add(material, chance)
    if material and chance and chance > 0 then
      outcomes[#outcomes + 1] = { itemID = material[1], chance = chance, count = (material[2] + material[3]) / 2 }
    end
  end
  if quality == UNCOMMON and itemLevel >= 5 then
    local band = Band(GREEN, itemLevel)
    local weapon = classID == WEAPON
    local chances = weapon and band.weapon or band.armour
    add(band.dust, chances[1])
    add(weapon and band.weaponEssence or band.essence, chances[2])
    add(band.shard, chances[3])
  elseif quality == RARE and itemLevel >= 1 then
    for _, result in ipairs(Band(BLUE, itemLevel)) do
      add({ result[1], 1, 1 }, result[2])
    end
  elseif quality == EPIC then
    for _, row in ipairs(PURPLE) do
      if itemLevel >= row[1] and itemLevel <= row[2] then
        add({ row[3], row[4], row[5] }, 1)
      end
    end
  end
  if #outcomes == 0 then
    return nil
  end
  return outcomes
end

-- Whether the game breaks the item down: by its kind, quality and level, and not one of those it
-- refuses (ItemTree, when loaded, knows those through its public API).
local function Refused(itemID)
  local api = rawget(_G, "ItemTreeAPI")
  if type(api) == "table" and type(api.NoDisenchant) == "function" then
    local ok, refused = pcall(api.NoDisenchant, itemID)
    return ok and refused == true
  end
  return false
end

-- One item disenchanted, on average; nil when it cannot be disenchanted or its details have
-- not come yet (pending answers true then):
--   vendor        the materials sold to a vendor; nil while one of their details is on its way
--   auction       the materials sold at auction after the cut; nil if no material has a price
--   unpriced      how many of the materials have no auction price (their share counts as 0)
--   outcomes      { itemID, chance, count, name, sellPrice, auctionPrice }...
function Disenchant.Value(itemID)
  local item = KE.Recipe.ItemInfo(itemID)
  if not item then
    return nil, true
  end
  local outcomes = Disenchant.Outcomes(item.classID, item.quality, item.itemLevel)
  if not outcomes or Refused(itemID) then
    return nil
  end
  local vendor, auction, unpriced, pending = 0, nil, 0, false
  for _, outcome in ipairs(outcomes) do
    local material = KE.Recipe.ItemInfo(outcome.itemID)
    if material then
      outcome.name, outcome.sellPrice = material.name, material.sellPrice or 0
      vendor = vendor + outcome.chance * outcome.count * outcome.sellPrice
    else
      pending = true
    end
    local price = KE.Prices.Auction(outcome.itemID)
    outcome.auctionPrice = price
    if price then
      auction = (auction or 0) + outcome.chance * outcome.count * price * (1 - KE.AH_CUT)
    else
      unpriced = unpriced + 1
    end
  end
  return {
    vendor = not pending and vendor or nil,
    auction = auction,
    unpriced = unpriced,
    pending = pending,
    outcomes = outcomes,
  }
end

-- "3c / 2s 28c": the vendor value and the auction value of a disenchant, times count.
function Disenchant.Text(value, count)
  count = count or 1
  local vendor = value.vendor and KE.Money.Format(value.vendor * count) or "?"
  local auction = value.auction and KE.Money.Format(value.auction * count) or "?"
  if value.auction and value.unpriced > 0 then
    auction = "at least " .. auction
  end
  return vendor .. " / " .. auction
end

-- The breakdown on a tooltip: count items disenchanted.
function Disenchant.AddToTooltip(tooltip, value, count, heading)
  local grey = 0.65
  count = count or 1
  tooltip:AddLine(" ")
  tooltip:AddLine(heading or "Disenchanted", 1, 0.82, 0)
  tooltip:AddDoubleLine("Materials sold to a vendor", value.vendor and KE.Money.Format(value.vendor * count) or "?", 1, 1, 1, 1, 1, 1)
  tooltip:AddDoubleLine(string.format("Materials sold at auction, after the %d%% cut", math.floor(KE.AH_CUT * 100 + 0.5)),
    value.auction and KE.Money.Format(value.auction * count) or "no prices", 1, 1, 1, 1, 1, 1)
  for _, outcome in ipairs(value.outcomes) do
    tooltip:AddLine(string.format("    %s%% %s x%s", tostring(math.floor(outcome.chance * 1000 + 0.5) / 10),
      outcome.name or ("item " .. outcome.itemID), tostring(outcome.count)), grey, grey, grey)
  end
  if value.unpriced > 0 then
    tooltip:AddLine("Auctionator has no price for some of the materials; they count as nothing.", grey, grey, grey)
  end
  tooltip:AddLine("An average over many disenchants, from the published Classic rates.", grey, grey, grey)
end

---------------------------------------------------------------------------
-- the game's item tooltips (the option, off unless chosen)
---------------------------------------------------------------------------

Disenchant.quiet = false -- set while this add-on shows an item tooltip of its own with the breakdown
local installed = false

-- The line added to an item's tooltip: "Disenchant: 2c / 91c", only for what can be disenchanted.
function Disenchant.OnItemTooltip(tooltip, data)
  if not (KE.db and KE.db.opts.deTooltip) or Disenchant.quiet then
    return
  end
  if tooltip ~= rawget(_G, "GameTooltip") and tooltip ~= rawget(_G, "ItemRefTooltip") then
    return
  end
  if tooltip.IsForbidden and tooltip:IsForbidden() then
    return
  end
  local itemID = type(data) == "table" and tonumber(data.id) or nil
  if not itemID then
    return
  end
  local value = Disenchant.Value(itemID)
  if value then
    tooltip:AddLine("Disenchant: " .. Disenchant.Text(value), 0.65, 0.65, 0.65)
  end
end

-- Hooks the game's item tooltips once, the way this client lets add-ons add to them
-- (TooltipDataProcessor, as Auctionator does it here). Whether a line is added is the option's,
-- asked each time, so turning it on or off needs no reload.
function Disenchant.InstallTooltip()
  local processor = rawget(_G, "TooltipDataProcessor")
  local itemType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
  if installed or type(processor) ~= "table" or type(processor.AddTooltipPostCall) ~= "function" or itemType == nil then
    return false
  end
  processor.AddTooltipPostCall(itemType, function(tooltip, data)
    KE.Safely("Item tooltip", Disenchant.OnItemTooltip, tooltip, data)
  end)
  installed = true
  return true
end