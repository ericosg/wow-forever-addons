local _, ns = ...

-- The journal: things that happened, in order. The game keeps no history of abandoned or
-- failed quests, deaths or level-up times, so they can only be known from the moment this
-- addon was watching.

local JOURNAL_LIMIT = 1500
local LOOT_LIMIT = 300
local REMOVED_CHECK_DELAY = 1.5 -- the completed flag is set by the time this has passed

local events = ns.events
local turnedIn = {} -- questID -> true between QUEST_TURNED_IN and QUEST_REMOVED

local function trim(list, limit)
	while #list > limit do
		table.remove(list, 1)
	end
end

-- Appends one entry: { at = time, kind = kind, zone = where, ...fields }.
function ns.AddJournal(kind, fields)
	local char = ns.Character()
	if not char then
		return
	end
	local entry = fields or {}
	entry.at = ns.Now()
	entry.kind = kind
	if entry.zone == nil then
		entry.zone = GetRealZoneText()
	end
	char.journal[#char.journal + 1] = entry
	trim(char.journal, JOURNAL_LIMIT)
	ns.Debug("journal:", kind)
	return entry
end

local function questTitle(questID)
	local char = ns.Character()
	local title = (char and char.questTitles[questID]) or C_QuestLog.GetTitleForQuestID(questID)
	if char and title and title ~= "" then
		char.questTitles[questID] = title
	end
	return title
end

function ns.StartJournal()
	ns.AddJournal("session_start", { level = ns.Plain(UnitLevel("player")), money = GetMoney(), xp = ns.Plain(UnitXP("player")) })
end

function ns.EndJournal()
	local known = ns.char and ns.char.character
	if known and not ns.WorldReadable() then
		ns.AddJournal("session_end", { level = known.level, money = known.money, xp = known.xp, zone = known.zone })
		return
	end
	ns.AddJournal("session_end", { level = ns.Plain(UnitLevel("player")), money = GetMoney(), xp = ns.Plain(UnitXP("player")) })
end

-- Called for every quest in the log each time it is read: a quest is reported as failed
-- once, when it first shows as failed.
function ns.NoteQuestState(quest)
	local char = ns.Character()
	if not char then
		return
	end
	if quest.failed and not char.questFailed[quest.id] then
		char.questFailed[quest.id] = ns.Now()
		ns.AddJournal("quest_failed", { quest = quest.id, title = quest.title })
	elseif not quest.failed then
		char.questFailed[quest.id] = nil
	end
end

function events.QUEST_ACCEPTED(questID)
	ns.AddJournal("quest_accepted", { quest = questID, title = questTitle(questID) })
	ns.MarkDirty("quests")
end

function events.QUEST_TURNED_IN(questID, xpReward, moneyReward)
	turnedIn[questID] = true
	ns.AddJournal("quest_turned_in", { quest = questID, title = questTitle(questID), xp = xpReward, money = moneyReward })
	ns.MarkDirty("quests", "completed", "character")
end

-- A quest leaves the log when it is turned in and when it is abandoned; only the first
-- sets the completed flag.
function events.QUEST_REMOVED(questID)
	if turnedIn[questID] then
		turnedIn[questID] = nil
		return
	end
	local title = questTitle(questID)
	C_Timer.After(REMOVED_CHECK_DELAY, function()
		if turnedIn[questID] or C_QuestLog.IsQuestFlaggedCompleted(questID) then
			turnedIn[questID] = nil
			return
		end
		ns.AddJournal("quest_abandoned", { quest = questID, title = title })
		ns.MarkDirty("quests")
	end)
end

function events.QUEST_DATA_LOAD_RESULT(questID, success)
	if success then
		questTitle(questID)
	end
end

function events.PLAYER_LEVEL_UP(level)
	ns.AddJournal("level_up", { level = level })
	ns.MarkDirty("character", "stats", "spells", "talents")
end

local lastDeath

function events.PLAYER_DEAD()
	-- The event can fire twice for one death (seen in a battleground, 2026-12-03).
	local now = GetTime()
	if lastDeath and now - lastDeath < 5 then
		return
	end
	lastDeath = now
	ns.AddJournal("death", { subZone = GetSubZoneText(), level = ns.Plain(UnitLevel("player")) })
end

function events.ZONE_CHANGED_NEW_AREA()
	ns.AddJournal("zone", {})
end

function events.TIME_PLAYED_MSG(total, thisLevel)
	-- Only arrives when the player types /played; asking for it would print to chat.
	ns.played = { total = total, thisLevel = thisLevel, at = ns.Now() }
	ns.MarkDirty("character")
end

function events.CHAT_MSG_LOOT(text)
	local char = ns.Character()
	local line = ns.CleanText(text)
	if not char or not line then
		return
	end
	-- Item links read as "|Hitem:...|h[Name]|h"; the name is all that is worth keeping.
	line = line:gsub("|H.-|h(.-)|h", "%1")
	-- In a group the same channel reports everyone's loot; only the player's own is kept.
	if not line:find("^You ") then
		return
	end
	char.loot[#char.loot + 1] = ns.Now() .. " " .. line
	trim(char.loot, LOOT_LIMIT)
end
