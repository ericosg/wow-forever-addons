local ADDON, ns = ...

-- Character Journal only reads the game and writes what it read to its SavedVariables, so
-- the record can be studied outside the game. It changes nothing in the client: no frames
-- of its own, no writes into Blizzard tables, hooks through hooksecurefunc only.
--
-- CharacterJournalDB.characters[guid] holds one record per character:
--   sections  character, stats, equipment, bags, bank, quests, completed, skills,
--             reputation, spells, talents, pet, currencies (each with the time it was read)
--   journal   what happened, oldest first: quests accepted / turned in / abandoned /
--             failed, level ups, deaths, zone changes, sessions, notes, auction activity
--   loot      the last lines of loot chat
--   professions  recipes of each profession, as last seen with its window open
--   auction   recent browse searches and the character's own auctions
--   errors    the last error of any collector, so a broken API call is visible on disk

local DB_VERSION = 1
local COLLECT_DELAY = 2 -- seconds; collapses bursts of bag, quest and stat events
local LOGIN_DELAY = 5 -- item and quest data is still arriving right after login

local defaults = {
	debug = false,
	characters = {},
}

-- Fills in missing keys only; never overwrites what the user has saved.
local function applyDefaults(target, source)
	for key, value in pairs(source) do
		if type(value) == "table" then
			if type(target[key]) ~= "table" then
				target[key] = {}
			end
			applyDefaults(target[key], value)
		elseif target[key] == nil then
			target[key] = value
		end
	end
	return target
end

function ns.Print(...)
	print("|cff33ff99Character Journal|r:", ...)
end

function ns.Debug(...)
	if ns.db and ns.db.debug then
		ns.Print("|cff888888debug|r", ...)
	end
end

function ns.Now()
	return date("%Y-%m-%d %H:%M:%S")
end

-- A value that addon code may not inspect is saved as nothing at all (see the KB, 2.2).
function ns.Plain(value)
	if issecretvalue(value) then
		return nil
	end
	return value
end

-- The record of the character being played, created on first use.
function ns.Character()
	if ns.char then
		return ns.char
	end
	local guid = UnitGUID("player")
	if not ns.db or type(guid) ~= "string" or issecretvalue(guid) then
		return nil
	end
	local char = ns.db.characters[guid]
	if type(char) ~= "table" then
		char = {}
		ns.db.characters[guid] = char
	end
	for _, key in ipairs({ "journal", "loot", "auction", "errors", "questTitles", "questFailed" }) do
		if type(char[key]) ~= "table" then
			char[key] = {}
		end
	end
	ns.char = char
	return char
end

-- Collecting ------------------------------------------------------------------------------

ns.collectors = {} -- section name -> function returning the table to save (nil: keep the old one)
ns.sectionOrder = {} -- filled by Collect.lua, in the order sections are read

local dirty = {}
local timerRunning = false

-- Reads one section now. A failing collector costs that section only, and says why on disk.
function ns.Collect(section)
	local char = ns.Character()
	local collector = ns.collectors[section]
	if not char or not collector then
		return false
	end
	local ok, result = pcall(collector, char)
	if not ok then
		char.errors[section] = ns.Now() .. " " .. tostring(result)
		ns.Debug(section, "failed:", tostring(result))
		return false
	end
	char.errors[section] = nil
	if type(result) == "table" then
		result.at = ns.Now()
		char[section] = result
		char.updated = result.at
	end
	return true
end

function ns.CollectAll()
	for _, section in ipairs(ns.sectionOrder) do
		-- The bank can only be read while its window is open.
		if section ~= "bank" or ns.bankOpen then
			ns.Collect(section)
		end
	end
	wipe(dirty)
end

-- Asks for sections to be read again shortly; many requests become one pass.
function ns.MarkDirty(...)
	for index = 1, select("#", ...) do
		dirty[select(index, ...)] = true
	end
	if timerRunning then
		return
	end
	timerRunning = true
	C_Timer.After(COLLECT_DELAY, function()
		timerRunning = false
		for _, section in ipairs(ns.sectionOrder) do
			if dirty[section] then
				dirty[section] = nil
				if section ~= "bank" or ns.bankOpen then
					ns.Collect(section)
				end
			end
		end
	end)
end

-- Events ------------------------------------------------------------------------------------

local frame = CreateFrame("Frame")
local events = {}
ns.events = events -- Journal.lua and Auction.lua add their own handlers before login

-- Which sections go stale on which event.
local triggers = {
	BAG_UPDATE_DELAYED = { "bags", "bank" },
	PLAYERBANKSLOTS_CHANGED = { "bank" },
	PLAYER_EQUIPMENT_CHANGED = { "equipment", "stats" },
	PLAYER_REGEN_ENABLED = { "stats" },
	QUEST_LOG_UPDATE = { "quests" },
	PLAYER_XP_UPDATE = { "character" },
	PLAYER_MONEY = { "character" },
	ZONE_CHANGED_NEW_AREA = { "character" },
	SKILL_LINES_CHANGED = { "skills" },
	UPDATE_FACTION = { "reputation" },
	SPELLS_CHANGED = { "spells" },
	TRAIT_CONFIG_UPDATED = { "talents" },
	UNIT_PET = { "pet" },
	CURRENCY_DISPLAY_UPDATE = { "currencies" },
}

function events.ADDON_LOADED(name)
	if name ~= ADDON then
		return
	end
	frame:UnregisterEvent("ADDON_LOADED")
	if type(CharacterJournalDB) ~= "table" then
		CharacterJournalDB = {}
	end
	ns.db = applyDefaults(CharacterJournalDB, defaults)
	ns.db.version = DB_VERSION

	-- Blizzard's auction house UI loads the first time an auctioneer is opened.
	EventUtil.ContinueOnAddOnLoaded("Blizzard_AuctionHouseUI", function()
		ns.AttachAuction()
	end)
end

function events.PLAYER_LOGIN()
	if not ns.Character() then
		return
	end
	ns.StartJournal()
	C_Timer.After(LOGIN_DELAY, ns.CollectAll)
end

function events.BANKFRAME_OPENED()
	ns.bankOpen = true
	ns.MarkDirty("bank")
end

function events.BANKFRAME_CLOSED()
	ns.bankOpen = false
end

-- When the game is quit (not on /reload) the character is already gone by PLAYER_LOGOUT:
-- money and experience both read 0 (seen in game 2026-12-03). Reading then would replace
-- a good record with an empty one.
function ns.WorldReadable()
	local previous = ns.char and ns.char.character
	local money, xp = GetMoney() or 0, ns.Plain(UnitXP("player")) or 0
	return not (previous and (previous.money or 0) > 0 and money == 0 and xp == 0)
end

function events.PLAYER_LOGOUT()
	-- Last chance before the file is written; the record on disk is then current.
	if ns.WorldReadable() then
		ns.CollectAll()
	end
	ns.EndJournal()
end

frame:SetScript("OnEvent", function(_, event, ...)
	local sections = triggers[event]
	if sections then
		ns.MarkDirty(unpack(sections))
	end
	local handler = events[event]
	if handler then
		handler(...)
	end
end)

-- Registered after every file has loaded, so handlers added by the other files are included.
function ns.RegisterEvents()
	for event in pairs(events) do
		frame:RegisterEvent(event)
	end
	for event in pairs(triggers) do
		frame:RegisterEvent(event)
	end
end

-- Slash command -----------------------------------------------------------------------------

local function status()
	local char = ns.Character()
	if not char then
		ns.Print("nothing recorded yet.")
		return
	end
	local function count(section, key)
		local data = char[section]
		local list = data and (key and data[key] or data)
		return type(list) == "table" and #list or 0
	end
	ns.Print(
		string.format(
			"%d equipped, %d bags, %d active quests, %d completed, %d journal entries, %d auction searches.",
			count("equipment", "items"),
			count("bags", "containers"),
			count("quests", "active"),
			count("completed", "ids"),
			count("journal"),
			count("auction", "searches")
		)
	)
	ns.Print(char.bank and ("bank last seen " .. tostring(char.bank.at) .. ".") or "bank not seen yet: open it once at a banker.")
	for section, message in pairs(char.errors) do
		ns.Print("|cffff5555" .. section .. "|r could not be read: " .. tostring(message))
	end
end

SLASH_CHARACTERJOURNAL1 = "/cj"
SLASH_CHARACTERJOURNAL2 = "/characterjournal"
SlashCmdList.CHARACTERJOURNAL = function(input)
	local text = strtrim(input or "")
	local command, rest = text:match("^(%S*)%s*(.-)$")
	command = (command or ""):lower()
	if command == "debug" then
		ns.db.debug = not ns.db.debug
		ns.Print("debug", ns.db.debug and "on" or "off")
	elseif command == "save" then
		ns.CollectAll()
		ns.Print("everything read again. It reaches the disk on /reload or logout.")
	elseif command == "status" then
		status()
	elseif command == "note" and rest ~= "" then
		ns.AddJournal("note", { text = rest })
		ns.Print("noted.")
	else
		ns.Print("records your character to disk on every /reload and logout.")
		ns.Print("/cj status - what has been recorded")
		ns.Print("/cj save - read everything again now")
		ns.Print("/cj note <text> - add a note to the journal")
		ns.Print("/cj debug - toggle debug output")
	end
end
