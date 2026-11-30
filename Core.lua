-- KorwinEconomy: core.
-- Creates the namespace, loads the saved variables, keeps the log, routes events to the other
-- files and dispatches the slash commands. KorwinEconomy.toc loads this file first.
--
-- What the add-on does, in one place: for a recipe it prices the reagents at the cheapest of
-- Auctionator's last auction price and a vendor price, then shows what one craft earns when the
-- result is sold to a vendor, plus the most that can be paid for each auction-bought reagent
-- before that earning is gone. Prices.lua has the price sources, Recipe.lua the arithmetic and
-- the known recipes, Pane.lua the block in the profession window and Report.lua the command.

local ADDON_NAME = ...

local KE = {}
_G[ADDON_NAME] = KE

KE.ADDON_NAME = ADDON_NAME
-- Auctionator's external API takes the calling add-on's name as its first argument.
KE.CALLER_ID = ADDON_NAME
-- The auction house keeps this share of a sale.
KE.AH_CUT = 0.05
-- Stormwind. Its standing sets the vendor discount on estimated prices (see Prices.lua).
KE.DEFAULT_FACTION = 72
KE.DEFAULT_ROWS = 15
KE.LOG_SIZE = 200

do
  local version
  if C_AddOns and C_AddOns.GetAddOnMetadata then
    version = C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")
  elseif GetAddOnMetadata then
    version = GetAddOnMetadata(ADDON_NAME, "Version")
  end
  KE.VERSION = version or "?"
end

---------------------------------------------------------------------------
-- chat
---------------------------------------------------------------------------

local PREFIX = "|cff33ccffKorwinEconomy|r: "

function KE.Print(message)
  print(PREFIX .. tostring(message))
end

function KE.Printf(formatString, ...)
  local ok, text = pcall(string.format, formatString, ...)
  KE.Print(ok and text or formatString)
end

function KE.Debug(message)
  if KE.db and KE.db.opts.debug then
    KE.Print(message)
  end
end

-- Calls func(...). An error is reported to chat and the log instead of spreading to the
-- caller; the answers come back as they would from pcall. This itself cannot fail.
function KE.Safely(label, func, ...)
  local results = { pcall(func, ...) }
  if not results[1] then
    KE.Print(label .. " failed: " .. tostring(results[2]))
    pcall(KE.Log, "%s failed: %s", label, tostring(results[2]))
  end
  return unpack(results)
end

---------------------------------------------------------------------------
-- the log
---------------------------------------------------------------------------

-- "14:57:27    572.622": the wall-clock second, and the seconds since the client started. The
-- two clocks share no fraction, so they are shown side by side rather than merged: the first
-- to read by, the second to order and measure by.
function KE.Stamp()
  local profile = debugprofilestop and string.format("%9.3f", debugprofilestop() / 1000) or "        -"
  return string.format("%s %s", date("%H:%M:%S"), profile)
end

-- Keeps a line in the add-on's own log. The client saves it with the other variables, so
-- after a /reload it is the one record of what happened that can be read from disk.
function KE.Log(formatString, ...)
  local log = KE.db and KE.db.log
  if type(log) ~= "table" then
    return
  end
  local ok, text = pcall(string.format, formatString, ...)
  log[#log + 1] = KE.Stamp() .. " " .. (ok and text or tostring(formatString))
  while #log > KE.LOG_SIZE do
    table.remove(log, 1)
  end
end

-- Says it in chat, and keeps it in the log.
function KE.Say(text)
  KE.Print(text)
  KE.Log("%s", text)
end

---------------------------------------------------------------------------
-- Lua errors
---------------------------------------------------------------------------

-- The client shows a Lua error and keeps no record of it. Keep one: every error, from this
-- add-on or from any other, goes to the log before the client's own handler shows it exactly
-- as it would have anyway. Errors before the saved variables are loaded are not kept.
local loggingAnError = false

do
  local clientHandler = geterrorhandler and geterrorhandler()
  if clientHandler and seterrorhandler then
    seterrorhandler(function(message)
      if not loggingAnError then
        loggingAnError = true
        KE.Safely("Log", KE.Log, "LUA ERROR: %s", tostring(message))
        if debugstack then
          KE.Safely("Log", KE.Log, "LUA ERROR, stack: %s", (debugstack():sub(1, 1500):gsub("\n", " | ")))
        end
        loggingAnError = false
      end
      return clientHandler(message)
    end)
  end
end

---------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------

-- "just now", "5 minutes ago", "3 hours ago" or "2 days ago", for a time().
function KE.Since(when)
  if not when then
    return "at an unknown time"
  end
  local seconds = time() - when
  local function ago(amount, unit)
    return string.format("%d %s ago", amount, amount == 1 and unit or (unit .. "s"))
  end
  if seconds < 60 then
    return "just now"
  elseif seconds < 3600 then
    return ago(math.floor(seconds / 60 + 0.5), "minute")
  elseif seconds < 86400 then
    return ago(math.floor(seconds / 3600 + 0.5), "hour")
  end
  return ago(math.floor(seconds / 86400 + 0.5), "day")
end

---------------------------------------------------------------------------
-- saved variables
---------------------------------------------------------------------------

-- The saved variables with every option filled in. Safe to call again and again.
function KE.LoadDatabase()
  if KE.db then
    return KE.db
  end
  local saved = _G.KORWIN_ECONOMY_DB
  if type(saved) ~= "table" then
    saved = {} -- the first time, or rebuilt from something unreadable
  end
  if type(saved.vendor) ~= "table" then
    saved.vendor = {} -- [itemID] = { price = copper per unit as charged, time = when recorded }
  end
  if type(saved.recipes) ~= "table" then
    saved.recipes = {} -- [character] = { [skillLineID] = { name, ids = recipe ids, time } }
  end
  if type(saved.log) ~= "table" then
    saved.log = {} -- the newest lines last, at most KE.LOG_SIZE of them
  end
  if type(saved.opts) ~= "table" then
    saved.opts = {}
  end

  local opts = saved.opts
  opts.rows = math.min(50, math.max(1, tonumber(opts.rows) or KE.DEFAULT_ROWS))
  opts.estimates = opts.estimates ~= false -- ItemTree's list prices when a vendor price is unknown
  opts.pane = opts.pane ~= false -- the block in the profession window
  opts.debug = opts.debug == true
  opts.minimap = opts.minimap ~= false -- the button on the minimap
  opts.minimapAngle = tonumber(opts.minimapAngle) -- its angle round the minimap in degrees; nil is the default
  opts.panelMode = opts.panelMode -- what the panel ranks by: vendor, ah or best
  opts.panelPoint = type(opts.panelPoint) == "table" and opts.panelPoint or nil -- where the panel was left
  opts.includeUnpriced = opts.includeUnpriced == true -- the panel also lists recipes with no usable price
  local tabs = { recipes = true, auction = true, disenchant = true, options = true }
  opts.panelTab = tabs[opts.panelTab] and opts.panelTab or "recipes" -- the panel's tab
  opts.deTooltip = opts.deTooltip == true -- disenchant value on the game's item tooltips (off unless chosen)
  opts.deSub = opts.deSub == "professions" and "professions" or "auction" -- the Disenchant tab's list
  saved.version = 1

  -- The client saves the global, not this reference: a fresh table has to go back into it,
  -- or everything recorded is thrown away at the next /reload.
  _G.KORWIN_ECONOMY_DB = saved
  KE.db = saved
  return saved
end

---------------------------------------------------------------------------
-- events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("TRADE_SKILL_SHOW")
events:RegisterEvent("TRADE_SKILL_LIST_UPDATE")
events:RegisterEvent("TRADE_SKILL_DATA_SOURCE_CHANGED")
events:RegisterEvent("NEW_RECIPE_LEARNED")
events:RegisterEvent("ADDON_ACTION_BLOCKED")
events:RegisterEvent("ADDON_ACTION_FORBIDDEN")
events:RegisterEvent("MERCHANT_SHOW")
events:RegisterEvent("MERCHANT_UPDATE")
events:RegisterEvent("GET_ITEM_INFO_RECEIVED")

-- An item's listings, arrived because someone searched for it (Auctionator, the auction house's
-- own search). Read, never asked for (Auction.lua). One by one: a name the client refused would
-- otherwise cost every event the add-on hears.
local SEARCH_EVENTS = {
  "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_ADDED",
  "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED",
}
local SEARCH = {}
for _, event in ipairs(SEARCH_EVENTS) do
  if pcall(events.RegisterEvent, events, event) then
    SEARCH[event] = true
  end
end

-- Every trade skill event means the same two things: the block may be out of date, and the
-- open profession's list may have something new to remember.
local function TradeSkillEvent()
  KE.Safely("Profession window", KE.Pane.Ensure)
  KE.Pane.RequestRefresh()
  KE.Safely("Profession list", KE.Recipe.ReadOpenProfessionSoon)
end

events:SetScript("OnEvent", function(_, event, arg1, arg2)
  if event == "ADDON_LOADED" then
    if arg1 == ADDON_NAME then
      KE.LoadDatabase()
    elseif arg1 == "Blizzard_Professions" then
      KE.Safely("Profession window", KE.Pane.Ensure)
    end
  elseif event == "PLAYER_LOGIN" then
    KE.LoadDatabase()
    KE.Log("logged in, version %s", KE.VERSION)
    KE.Safely("Auctionator link", KE.Prices.OnLogin)
    KE.Safely("Profession window", KE.Pane.Ensure)
    KE.Safely("Minimap button", KE.Panel.EnsureMinimapButton)
    KE.Safely("Options list", KE.Panel.RegisterSettings)
    if KE.Disenchant then
      KE.Safely("Item tooltips", KE.Disenchant.InstallTooltip)
    end
    KE.Safely("Without opening", KE.Recipe.ProbeSoon)
  elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE"
      or event == "TRADE_SKILL_DATA_SOURCE_CHANGED" or event == "NEW_RECIPE_LEARNED" then
    TradeSkillEvent()
  elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
    -- The client's own report of an add-on calling something it may not, out of a key press.
    -- Shown by the client, but kept nowhere: keep it.
    KE.Log("%s: %s tried to call %s", event, tostring(arg1), tostring(arg2))
  elseif event == "MERCHANT_SHOW" or event == "MERCHANT_UPDATE" then
    KE.Safely("Merchant prices", KE.Prices.ScanMerchant, event)
  elseif event == "GET_ITEM_INFO_RECEIVED" then
    KE.Pane.ItemInfoReceived()
  elseif SEARCH[event] then
    KE.Safely("Auction listings", KE.Auction.SearchResults, event, arg1)
  end
end)

---------------------------------------------------------------------------
-- slash commands
---------------------------------------------------------------------------

SLASH_KORWINECONOMY1 = "/korwineconomy"
SLASH_KORWINECONOMY2 = "/keconomy"
SlashCmdList.KORWINECONOMY = function(message)
  KE.Safely("Command", KE.Slash, message)
end

local HELP = {
  "|cff33ccff/korwineconomy|r - open the recipe report (the minimap button does the same)",
  "|cff33ccff/korwineconomy chat|r - the report in chat, by profit if sold to a vendor",
  "|cff33ccff/korwineconomy ah|best|de|all|r - the other rankings, in chat (de: disenchanted)",
  "|cff33ccff/korwineconomy scan|r - read what is open, and open the next profession not read yet",
  "|cff33ccff/korwineconomy deals|r - what Auctionator last saw listed under what a vendor pays",
  "|cff33ccff/korwineconomy options|r - the settings (also in the game's Options > AddOns)",
  "|cff33ccff/korwineconomy minimap|r - hide the minimap button, or show it again",
  "|cff33ccff/korwineconomy 30|r - show 30 rows in chat (the default is " .. KE.DEFAULT_ROWS .. ")",
  "|cff33ccff/korwineconomy debug|r - price sources, and the selected recipe's breakdown",
  "|cff33ccff/korwineconomy debug api|r - what the client answers when asked for recipes",
  "|cff33ccff/korwineconomy debug log|r - what the add-on did of late (saved, so it can be read from disk)",
  "|cff33ccff/korwineconomy estimates on|off|r - guess unknown vendor prices from ItemTree",
  "|cff33ccff/korwineconomy forget <item>|all|r - drop recorded vendor prices",
  "|cff33ccff/korwineconomy pane on|off|r - the block in the profession window",
}

function KE.Slash(message)
  local command, argument = (message or ""):match("^%s*(%S*)%s*(.-)%s*$")
  KE.LoadDatabase()

  if command == "" then
    KE.Panel.Toggle()
  elseif command == "chat" then
    KE.Report.Run("vendor")
  elseif command == "ah" then
    KE.Report.Run("ah")
  elseif command == "best" then
    KE.Report.Run("best")
  elseif command == "de" then
    KE.Report.Run("de")
  elseif command == "all" then
    KE.Report.Run("best", true)
  elseif command == "scan" then
    KE.Report.Scan()
  elseif command == "deals" then
    -- the auction house tab, read afresh from Auctionator's prices
    KE.Panel.Open()
    KE.Panel.ShowTab("auction")
    KE.Auction.Read()
  elseif command == "debug" then
    if argument == "api" then
      KE.Report.DescribeClient()
    elseif argument == "log" or argument == "log clear" then
      KE.Report.ShowLog(argument == "log clear")
    else
      KE.Report.Debug(argument)
    end
  elseif command == "estimates" then
    KE.Prices.SetEstimates(argument)
  elseif command == "forget" then
    KE.Prices.Forget(argument)
  elseif command == "pane" then
    KE.Pane.SetEnabled(argument)
  elseif command == "options" or command == "config" or command == "settings" then
    KE.Panel.OpenOptions()
  elseif command == "minimap" then
    KE.Panel.ToggleMinimapButton()
  elseif tonumber(command) then
    KE.db.opts.rows = math.min(50, math.max(1, tonumber(command)))
    KE.Report.Run("vendor")
  else
    for _, line in ipairs(HELP) do
      KE.Print(line)
    end
  end
end
