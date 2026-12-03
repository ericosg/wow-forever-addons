-- Prints one part of what the CharacterJournal addon saved, as compact text: for reading
-- your character outside the game, or for handing to an AI assistant to talk it over.
--
--   $env:JOURNAL_SV = "<game>\_forever_\WTF\Account\<ACCOUNT>\SavedVariables\CharacterJournal.lua"
--   tools\bin\lua5.1.exe tools\journal.lua <command> [argument]
--
-- Commands:
--   summary              who, where, money, and how much of each section is recorded
--   gear | bags | bank   items, with stats for equipment
--   items <text>         every worn, carried or banked item whose line contains <text>
--   quests | completed   the quest log with objectives; completed quests with titles
--   stats | skills | rep | spells | talents | pet | currencies
--   recipes [text]       professions seen; with <text>, the recipe rows containing it
--                        (a profession's name lists all of it, "| known" the known ones)
--   journal [n] | loot [n]   the last n entries (default 40)
--   ah [list|n]          auction searches: list them, or show the nth newest (default 1)
--   listings [text]      individual auctions of items opened in the browse list (buyout,
--                        time left, seller); with <text>, only items whose name contains it
--   owned                the character's own auctions
--   errors               sections the addon could not read
--   dump <dotted.path>   any part of the record, raw
--
-- The most recently updated character in the file is used. The game writes the file on
-- /reload and on logout. A wrapper script may set the global JOURNAL_SV_PATH and dofile this.
local path = os.getenv("JOURNAL_SV") or rawget(_G, "JOURNAL_SV_PATH")
if not path then
	print("set JOURNAL_SV to the path of SavedVariables\\CharacterJournal.lua (see the top of this file)")
	os.exit(1)
end
local command, arg1 = arg[1] or "summary", arg[2]

local env = {}
local chunk, problem = loadfile(path)
if not chunk then
	print("cannot read " .. path .. ": " .. tostring(problem))
	print("(the addon writes it on /reload or logout; a new addon needs a game restart first)")
	os.exit(1)
end
setfenv(chunk, env)
chunk()
local db = env.CharacterJournalDB or {}

local char, guid
for id, record in pairs(db.characters or {}) do
	if not char or tostring(record.updated or "") > tostring(char.updated or "") then
		char, guid = record, id
	end
end
if not char then
	print("no character recorded yet")
	os.exit(1)
end

local function money(copper)
	copper = tonumber(copper)
	if not copper then
		return "?"
	end
	return string.format("%dg %02ds %02dc", math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100)
end

local function dump(value, indent, depth)
	indent = indent or ""
	if type(value) ~= "table" then
		print(indent .. tostring(value))
		return
	end
	local keys = {}
	for key in pairs(value) do
		keys[#keys + 1] = key
	end
	table.sort(keys, function(a, b)
		if type(a) == type(b) then
			return a < b
		end
		return type(a) == "number"
	end)
	for _, key in ipairs(keys) do
		local item = value[key]
		if type(item) == "table" then
			if (depth or 0) >= 6 then
				print(indent .. tostring(key) .. ": {...}")
			else
				print(indent .. tostring(key) .. ":")
				dump(item, indent .. "  ", (depth or 0) + 1)
			end
		else
			print(indent .. tostring(key) .. ": " .. tostring(item))
		end
	end
end

local function itemLine(item)
	local parts = { item.name or ("item " .. tostring(item.id)) }
	if item.count then
		parts[#parts + 1] = "x" .. item.count
	end
	if item.slot then
		parts[#parts + 1] = "[" .. item.slot .. " " .. tostring(item.subType or "") .. "]"
	end
	if item.requiredLevel then
		parts[#parts + 1] = "req " .. item.requiredLevel
	end
	if item.itemLevel and item.slot then
		parts[#parts + 1] = "ilvl " .. item.itemLevel
	end
	if item.stats and item.stats ~= "" then
		parts[#parts + 1] = "{" .. item.stats .. "}"
	end
	if item.durability then
		parts[#parts + 1] = "dur " .. item.durability
	end
	return table.concat(parts, " ")
end

local function containers(section, filter)
	local data = char[section]
	if not data then
		print(section .. ": not recorded" .. (section == "bank" and " (the bank window must be opened once)" or ""))
		return
	end
	print(section .. " as of " .. tostring(data.at))
	for _, container in ipairs(data.containers or {}) do
		if not filter then
			print(string.format(" bag %d: %d slots, %s free", container.bag, container.slots, tostring(container.free)))
		end
		for _, item in ipairs(container.items or {}) do
			local line = itemLine(item)
			if not filter or line:lower():find(filter, 1, true) then
				print((filter and (" " .. section .. " bag " .. container.bag .. ": ") or "   ") .. line)
			end
		end
	end
end

local function tail(list, count)
	list = list or {}
	return math.max(1, #list - (tonumber(count) or 40) + 1), #list
end

local commands = {}

function commands.summary()
	local c = char.character or {}
	print(
		string.format(
			"%s %s - level %s %s %s (%s)",
			tostring(c.name),
			tostring(c.surname or ""),
			tostring(c.level),
			tostring(c.race),
			tostring(c.class),
			guid
		)
	)
	print("updated " .. tostring(char.updated) .. ", client " .. tostring(c.client))
	print(string.format("zone %s / %s, hearth %s, money %s", tostring(c.zone), tostring(c.subZone), tostring(c.hearth), money(c.money)))
	print(string.format("xp %s/%s, rested %s, guild %s", tostring(c.xp), tostring(c.xpMax), tostring(c.restedXP), tostring(c.guild)))
	local function count(section, key)
		local data = char[section]
		local list = data and (key and data[key] or data)
		return type(list) == "table" and #list or 0
	end
	print(
		string.format(
			"equipped %d, bags %d, bank %s, active quests %d, completed %d, journal %d, loot %d, searches %d",
			count("equipment", "items"),
			count("bags", "containers"),
			char.bank and tostring(char.bank.at) or "not seen",
			count("quests", "active"),
			count("completed", "ids"),
			count("journal"),
			count("loot"),
			count("auction", "searches")
		)
	)
	for section, message in pairs(char.errors or {}) do
		print("ERROR " .. section .. ": " .. tostring(message))
	end
end

function commands.gear()
	local data = char.equipment or {}
	print("equipment as of " .. tostring(data.at))
	for _, item in ipairs(data.items or {}) do
		print(string.format(" %-9s %s", tostring(item.equipped), itemLine(item)))
	end
	print(" empty: " .. table.concat(data.empty or {}, ", "))
end

function commands.bags()
	containers("bags")
end

function commands.bank()
	containers("bank")
end

function commands.items()
	local filter = (arg1 or ""):lower()
	for _, item in ipairs((char.equipment or {}).items or {}) do
		if itemLine(item):lower():find(filter, 1, true) then
			print(" equipped " .. tostring(item.equipped) .. ": " .. itemLine(item))
		end
	end
	containers("bags", filter)
	containers("bank", filter)
end

function commands.quests()
	local data = char.quests or {}
	print("quest log as of " .. tostring(data.at))
	for _, quest in ipairs(data.active or {}) do
		local flags = (quest.complete and " COMPLETE" or "")
			.. (quest.failed and " FAILED" or "")
			.. (quest.group and (" group " .. quest.group) or "")
		print(
			string.format(" [%s] %s (%d) - %s%s", tostring(quest.level), tostring(quest.title), quest.id, tostring(quest.category), flags)
		)
		for _, objective in ipairs(quest.objectives or {}) do
			print("      " .. objective)
		end
	end
end

function commands.completed()
	local data = char.completed or {}
	print(string.format("%d completed as of %s (%s without a title yet)", #(data.ids or {}), tostring(data.at), tostring(data.untitled)))
	print(table.concat(data.titles or {}, "; "))
end

local function section(name)
	return function()
		dump(char[name] or (name .. ": not recorded"))
	end
end
commands.stats = section("stats")
commands.pet = section("pet")
commands.talents = section("talents")
commands.errors = section("errors")

function commands.skills()
	for _, skill in ipairs((char.skills or {}).skills or {}) do
		print(
			string.format(
				" %-28s %s/%s  (%s)",
				tostring(skill.name),
				tostring(skill.rank),
				tostring(skill.maxRank),
				tostring(skill.category)
			)
		)
	end
end

function commands.rep()
	for _, faction in ipairs((char.reputation or {}).factions or {}) do
		print(
			string.format(
				" %-30s %-10s %s (%s..%s)%s",
				tostring(faction.name),
				tostring(faction.standing),
				tostring(faction.value),
				tostring(faction.from),
				tostring(faction.to),
				faction.atWar and " AT WAR" or ""
			)
		)
	end
end

function commands.spells()
	for _, line in ipairs((char.spells or {}).lines or {}) do
		print(" " .. tostring(line.name) .. ": " .. table.concat(line.spells or {}, "; "))
	end
end

function commands.currencies()
	for _, currency in ipairs((char.currencies or {}).currencies or {}) do
		print(" " .. tostring(currency.name) .. ": " .. tostring(currency.quantity))
	end
end

function commands.journal()
	local first, last = tail(char.journal, arg1)
	for index = first, last do
		local entry = char.journal[index]
		local extra = {}
		for key, value in pairs(entry) do
			if key ~= "at" and key ~= "kind" and key ~= "zone" then
				extra[#extra + 1] = key .. "=" .. tostring(value)
			end
		end
		table.sort(extra)
		print(
			string.format(" %s %-16s %s  [%s]", tostring(entry.at), tostring(entry.kind), table.concat(extra, ", "), tostring(entry.zone))
		)
	end
end

function commands.loot()
	local first, last = tail(char.loot, arg1)
	for index = first, last do
		print(" " .. char.loot[index])
	end
end

function commands.ah()
	local searches = (char.auction or {}).searches or {}
	if arg1 == "list" or #searches == 0 then
		print(#searches .. " searches kept")
		for index, search in ipairs(searches) do
			local q = search.query or {}
			print(
				string.format(
					" %d: %s text='%s' level %s-%s category='%s' filters='%s' stat minimums='%s' shown %s of %s",
					index,
					tostring(search.at or search.started),
					tostring(q.text),
					tostring(q.minLevel),
					tostring(q.maxLevel),
					tostring(q.category),
					tostring(q.filters),
					tostring(q.statMinimums),
					tostring(search.shown),
					tostring(search.total)
				)
			)
		end
		return
	end
	-- Default: the newest search. A number counts back from it (1 = newest).
	local search = searches[#searches - ((tonumber(arg1) or 1) - 1)]
	if not search then
		print("no such search")
		return
	end
	local q = search.query or {}
	if not search.query then
		print("(no query: the favourites list, not a search)")
	end
	print(
		string.format(
			"search at %s: text='%s' level %s-%s category='%s' filters='%s' stat minimums='%s'",
			tostring(search.at or search.started),
			tostring(q.text),
			tostring(q.minLevel),
			tostring(q.maxLevel),
			tostring(q.category),
			tostring(q.filters),
			tostring(q.statMinimums)
		)
	)
	print(
		string.format(
			"shown %s of %s, complete %s, rows without stats %s",
			tostring(search.shown),
			tostring(search.total),
			tostring(search.complete),
			tostring(search.pending)
		)
	)
	for _, row in ipairs(search.rows or {}) do
		print(" " .. row)
	end
end

function commands.listings()
	local listings = (char.auction or {}).listings
	if not listings or #listings == 0 then
		print("no item opened in the browse list yet (click a row to see its auctions)")
		return
	end
	local want = arg1 and arg1:lower()
	for _, item in ipairs(listings) do
		if not want or tostring(item.name):lower():find(want, 1, true) then
			print(string.format("%s (%s) at %s: %s auctions", tostring(item.name), tostring(item.key), tostring(item.at), tostring(item.total)))
			for _, row in ipairs(item.rows or {}) do
				print(" " .. row)
			end
		end
	end
end

function commands.owned()
	local data = (char.auction or {}).owned
	if not data then
		print("own auctions not seen yet (open the Auctions tab)")
		return
	end
	print("own auctions as of " .. tostring(data.at))
	for _, auction in ipairs(data.auctions or {}) do
		print(
			string.format(
				" %s x%s buyout %s%s, %s s left",
				tostring(auction.name),
				tostring(auction.quantity),
				money(auction.buyout),
				auction.sold and " SOLD" or "",
				tostring(auction.secondsLeft)
			)
		)
	end
end

-- Row: name | known or unknown | difficulty | reagents | made item ID | recipe ID
function commands.recipes()
	local professions = char.professions
	if not professions or not next(professions) then
		print("no profession seen yet (each profession window must be opened once)")
		return
	end
	local filter = arg1 and arg1:lower()
	for name, data in pairs(professions) do
		print(
			string.format(
				"%s %s/%s: %d recipes, %s known, as of %s, %s reagent names missing",
				name,
				tostring(data.skill),
				tostring(data.maxSkill),
				#(data.recipes or {}),
				tostring(data.known),
				tostring(data.at),
				tostring(data.unnamedReagents)
			)
		)
		if filter then
			for _, row in ipairs(data.recipes or {}) do
				if name:lower() == filter or (" " .. row:lower()):find(filter, 1, true) then
					print("  " .. row)
				end
			end
		end
	end
end

function commands.dump()
	local value = char
	for key in (arg1 or ""):gmatch("[^%.]+") do
		value = type(value) == "table" and (value[key] or value[tonumber(key)]) or nil
	end
	dump(value)
end

local run = commands[command]
if not run then
	print("unknown command '" .. command .. "'; the commands are listed at the top of this file")
	os.exit(1)
end
run()
