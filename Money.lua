-- KorwinEconomy: money.
-- Copper amounts become short text such as "12g 34s 56c", leaving out the units that are
-- zero ("2g", "1g 5s", "3s", "2s 04c"). An amount may be a fraction of a copper (a 5-pack
-- bought for 170c is 34c a vial), so text is rounded to whole copper.

local KE = KorwinEconomy

local Money = {}
KE.Money = Money

local COPPER_PER_SILVER = 100
local COPPER_PER_GOLD = 10000

function Money.Format(copper)
  if copper == nil then
    return "?"
  end
  local whole = math.floor(math.abs(copper) + 0.5)
  if whole == 0 then
    return "0c"
  end
  local gold = math.floor(whole / COPPER_PER_GOLD)
  whole = whole - gold * COPPER_PER_GOLD
  local silver = math.floor(whole / COPPER_PER_SILVER)
  local coins = whole - silver * COPPER_PER_SILVER
  local parts = {}
  local function add(value, unit, padded)
    if value > 0 then
      parts[#parts + 1] = padded and string.format("%02d%s", value, unit) or (value .. unit)
    end
  end
  add(gold, "g", false)
  add(silver, "s", false)
  add(coins, "c", gold > 0 or silver > 0)
  return (copper < 0 and "-" or "") .. table.concat(parts, " ")
end

-- "+56c" when positive; the plain format otherwise.
function Money.Signed(copper)
  if copper and copper > 0 then
    return "+" .. Money.Format(copper)
  end
  return Money.Format(copper)
end

-- The signed text in green, red or white.
function Money.SignedColored(copper)
  local text = Money.Signed(copper)
  if not copper or copper == 0 then
    return text
  elseif copper > 0 then
    return "|cff1eff10" .. text .. "|r"
  end
  return "|cffff1919" .. text .. "|r"
end
