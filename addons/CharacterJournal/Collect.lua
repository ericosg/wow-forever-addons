local _, ns = ...

-- One collector per section of the record. Each returns the table to save, or nil to keep
-- what was saved before (used when the game will not tell right now, for example stats in
-- combat). They run inside pcall (see ns.Collect), so they read first and guard little.

local plain = ns.Plain
local collectors = ns.collectors

ns.sectionOrder = {
	"character",
	"stats",
	"equipment",
	"bags",
	"bank",
	"quests",
	"completed",
	"skills",
	"reputation",
	"spells",
	"talents",
	"pet",
	"currencies",
}

-- The nth of several return values, or nil when it is secret.
local function pick(n, ...)
	return plain((select(n, ...)))
end

local function round(value, decimals)
	if type(value) ~= "number" then
		return nil
	end
	local factor = 10 ^ (decimals or 2)
	return math.floor(value * factor + 0.5) / factor
end

-- Character -------------------------------------------------------------------------------

function collectors.character()
	local name, surname = UnitName("player")
	local className, classToken = UnitClass("player")
	local raceName = UnitRace("player")
	local faction = UnitFactionGroup("player")
	local guildName, guildRank = GetGuildInfo("player")
	local version, build = GetBuildInfo()
	local info = {
		name = plain(name),
		surname = plain(surname),
		class = plain(className),
		classToken = plain(classToken),
		race = plain(raceName),
		faction = plain(faction),
		level = plain(UnitLevel("player")),
		xp = plain(UnitXP("player")),
		xpMax = plain(UnitXPMax("player")),
		restedXP = GetXPExhaustion(),
		resting = IsResting() and true or false,
		money = GetMoney(),
		zone = GetRealZoneText(),
		subZone = GetSubZoneText(),
		hearth = GetBindLocation(),
		guild = plain(guildName),
		guildRank = plain(guildRank),
		spec = C_SpecializationInfo.GetSpecialization(),
		client = tostring(version) .. "." .. tostring(build),
		played = ns.played,
	}
	local mapID = C_Map.GetBestMapForUnit("player")
	if mapID then
		info.mapID = mapID
		local position = C_Map.GetPlayerMapPosition(mapID, "player")
		if position then
			local x, y = position:GetXY()
			info.x, info.y = round((x or 0) * 100, 1), round((y or 0) * 100, 1)
		end
	end
	return info
end

-- Stats -----------------------------------------------------------------------------------

local PRIMARY = { "strength", "agility", "stamina", "intellect", "spirit" }
local RESISTANCES = { [2] = "fire", [3] = "nature", [4] = "frost", [5] = "shadow", [6] = "arcane" }

function collectors.stats()
	local stats = {}
	for index, key in ipairs(PRIMARY) do
		stats[key] = pick(2, UnitStat("player", index))
	end
	-- In combat every unit stat is secret; keep the last readable set.
	if stats.agility == nil then
		return nil
	end
	stats.healthMax = plain(UnitHealthMax("player"))
	local powerType, powerToken = UnitPowerType("player")
	stats.powerType = plain(powerToken)
	stats.powerMax = plain(UnitPowerMax("player", plain(powerType)))
	stats.armor = pick(2, UnitArmor("player"))

	local attackPower, attackPlus, attackMinus = UnitAttackPower("player")
	if plain(attackPower) and plain(attackPlus) and plain(attackMinus) then
		stats.attackPower = attackPower + attackPlus + attackMinus
	end
	local rangedPower, rangedPlus, rangedMinus = UnitRangedAttackPower("player")
	if plain(rangedPower) and plain(rangedPlus) and plain(rangedMinus) then
		stats.rangedAttackPower = rangedPower + rangedPlus + rangedMinus
	end

	stats.meleeDamageMin = round(pick(1, UnitDamage("player")), 1)
	stats.meleeDamageMax = round(pick(2, UnitDamage("player")), 1)
	stats.meleeSpeed = round(pick(1, UnitAttackSpeed("player")), 2)
	stats.rangedSpeed = round(pick(1, UnitRangedDamage("player")), 2)
	stats.rangedDamageMin = round(pick(2, UnitRangedDamage("player")), 1)
	stats.rangedDamageMax = round(pick(3, UnitRangedDamage("player")), 1)

	stats.meleeCrit = round(plain(GetCritChance()), 2)
	stats.rangedCrit = round(plain(GetRangedCritChance()), 2)
	stats.dodge = round(plain(GetDodgeChance()), 2)
	stats.parry = round(plain(GetParryChance()), 2)
	stats.block = round(plain(GetBlockChance()), 2)
	stats.hitModifier = round(plain(GetHitModifier()), 2)
	stats.meleeHaste = round(plain(GetMeleeHaste()), 2)
	stats.rangedHaste = round(pick(1, GetRangedHaste()), 2)
	stats.manaRegen = round(pick(1, GetManaRegen()), 2)
	stats.manaRegenCasting = round(pick(2, GetManaRegen()), 2)

	stats.resistances = {}
	for school, key in pairs(RESISTANCES) do
		stats.resistances[key] = pick(2, UnitResistance("player", school))
	end
	return stats
end

-- Equipment -------------------------------------------------------------------------------

local SLOTS = {
	[0] = "ammo",
	"head",
	"neck",
	"shoulder",
	"shirt",
	"chest",
	"waist",
	"legs",
	"feet",
	"wrist",
	"hands",
	"finger1",
	"finger2",
	"trinket1",
	"trinket2",
	"back",
	"mainHand",
	"offHand",
	"ranged",
	"tabard",
}

function collectors.equipment()
	local items, empty = {}, {}
	for slot = 0, 19 do
		local link = GetInventoryItemLink("player", slot)
		if link then
			local item = ns.DescribeItem(link, C_TooltipInfo.GetInventoryItem("player", slot), GetInventoryItemCount("player", slot))
			if item then
				item.equipped = SLOTS[slot]
				local durability, durabilityMax = GetInventoryItemDurability(slot)
				if durability and durabilityMax then
					item.durability = durability .. "/" .. durabilityMax
				end
				items[#items + 1] = item
			end
		elseif slot >= 1 and slot <= 18 and slot ~= 4 then
			empty[#empty + 1] = SLOTS[slot]
		end
	end
	return { items = items, empty = empty }
end

-- Bags and bank ---------------------------------------------------------------------------

local function readContainer(bag)
	local slots = C_Container.GetContainerNumSlots(bag) or 0
	if slots <= 0 then
		return nil
	end
	local container = { bag = bag, slots = slots, free = C_Container.GetContainerNumFreeSlots(bag), items = {} }
	for slot = 1, slots do
		local info = C_Container.GetContainerItemInfo(bag, slot)
		if info and info.hyperlink then
			local item = ns.DescribeItem(info.hyperlink, C_TooltipInfo.GetBagItem(bag, slot), info.stackCount)
			if item then
				item.name = item.name or info.itemName
				item.id = item.id or info.itemID
				item.bound = info.isBound or nil
				container.items[#container.items + 1] = item
			end
		end
	end
	return container
end

local function readContainers(bags)
	local containers = {}
	for _, bag in ipairs(bags) do
		-- An index this client does not have must not cost the other bags.
		local ok, container = pcall(readContainer, bag)
		if ok and container then
			containers[#containers + 1] = container
		end
	end
	return containers
end

-- Backpack, four bags, reagent bag, keyring.
local CARRIED = { 0, 1, 2, 3, 4, 5, -1 }
-- Character and account bank, whichever of the two layouts this client uses.
local BANK = { -2, -3, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23 }

function collectors.bags()
	return { containers = readContainers(CARRIED) }
end

function collectors.bank()
	local containers = readContainers(BANK)
	-- Empty means the bank was not readable, not that it holds nothing worth keeping.
	if #containers == 0 then
		return nil
	end
	return { containers = containers }
end

-- Quests ----------------------------------------------------------------------------------

function collectors.quests(char)
	local active = {}
	local header
	for index = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
		local info = C_QuestLog.GetInfo(index)
		if info and info.isHeader then
			header = info.title
		elseif info and info.questID then
			local quest = {
				id = info.questID,
				title = info.title,
				level = info.level,
				group = (info.suggestedGroup and info.suggestedGroup > 0) and info.suggestedGroup or nil,
				category = header,
				hidden = info.isHidden or nil,
				complete = C_QuestLog.IsComplete(info.questID) or nil,
				failed = C_QuestLog.IsFailed(info.questID) or nil,
				objectives = {},
			}
			for _, objective in ipairs(C_QuestLog.GetQuestObjectives(info.questID) or {}) do
				quest.objectives[#quest.objectives + 1] = (objective.finished and "[done] " or "") .. tostring(objective.text)
			end
			active[#active + 1] = quest
			if info.title then
				char.questTitles[info.questID] = info.title
			end
			ns.NoteQuestState(quest)
		end
	end
	return { active = active }
end

local TITLE_REQUESTS_PER_PASS = 25

-- Every quest the server has flagged complete. Titles arrive from the server on request and
-- are remembered, a few per pass so the request rate stays trivial.
function collectors.completed(char)
	local ids = C_QuestLog.GetAllCompletedQuestIDs()
	if type(ids) ~= "table" then
		return nil
	end
	local titles, missing, requested = {}, 0, 0
	for _, questID in ipairs(ids) do
		local title = char.questTitles[questID] or C_QuestLog.GetTitleForQuestID(questID)
		if title and title ~= "" then
			char.questTitles[questID] = title
			titles[#titles + 1] = questID .. " " .. title
		else
			missing = missing + 1
			titles[#titles + 1] = tostring(questID)
			if requested < TITLE_REQUESTS_PER_PASS then
				requested = requested + 1
				C_QuestLog.RequestLoadQuestByID(questID)
			end
		end
	end
	return { ids = ids, titles = titles, untitled = missing }
end

-- Skills, reputation, spells, talents, pet, currencies ---------------------------------------

function collectors.skills()
	local skills, seen = {}, {}
	local header
	for index = 1, C_SkillInfo.GetNumSkillLines() or 0 do
		local info = C_SkillInfo.GetSkillLineInfo(index)
		if info and info.isHeader then
			header = info.name
		-- Professions come twice on this client (the skill line and its current tier).
		elseif info and not seen[tostring(info.name) .. ":" .. tostring(info.rank)] then
			seen[tostring(info.name) .. ":" .. tostring(info.rank)] = true
			skills[#skills + 1] = {
				id = info.skillID,
				name = info.name,
				category = header,
				rank = info.rank,
				maxRank = info.maxRank,
				modifier = (info.modifier and info.modifier ~= 0) and info.modifier or nil,
			}
		end
	end
	return { skills = skills }
end

function collectors.reputation()
	local factions = {}
	local header
	for index = 1, C_Reputation.GetNumFactions() or 0 do
		local info = C_Reputation.GetFactionDataByIndex(index)
		if info and info.isHeader and not info.isHeaderWithRep then
			header = info.name
		elseif info then
			factions[#factions + 1] = {
				id = info.factionID,
				name = info.name,
				category = header,
				standing = _G["FACTION_STANDING_LABEL" .. tostring(info.reaction)] or info.reaction,
				value = info.currentStanding,
				from = info.currentReactionThreshold,
				to = info.nextReactionThreshold,
				atWar = info.atWarWith or nil,
			}
		end
	end
	return { factions = factions }
end

function collectors.spells()
	local lines = {}
	for lineIndex = 1, C_SpellBook.GetNumSpellBookSkillLines() or 0 do
		local line = C_SpellBook.GetSpellBookSkillLineInfo(lineIndex)
		if line and not line.shouldHide then
			local spells = {}
			for slot = line.itemIndexOffset + 1, line.itemIndexOffset + line.numSpellBookItems do
				local info = C_SpellBook.GetSpellBookItemInfo(slot, Enum.SpellBookSpellBank.Player)
				if info and info.name and not info.isOffSpec then
					local text = info.name
					if info.subName and info.subName ~= "" then
						text = text .. " (" .. info.subName .. ")"
					end
					if info.isPassive then
						text = text .. " [passive]"
					end
					spells[#spells + 1] = text
				end
			end
			lines[#lines + 1] = { name = line.name, spells = spells }
		end
	end
	return { lines = lines }
end

function collectors.talents()
	local configID = C_ClassTalents.GetActiveConfigID()
	local config = configID and C_Traits.GetConfigInfo(configID)
	if not config then
		return nil
	end
	local chosen = {}
	for _, treeID in ipairs(config.treeIDs or {}) do
		for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
			local node = C_Traits.GetNodeInfo(configID, nodeID)
			local entryID = node and node.activeEntry and node.activeEntry.entryID
			if entryID and (node.activeRank or 0) > 0 then
				local entry = C_Traits.GetEntryInfo(configID, entryID)
				local definition = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
				local name = definition and (definition.overrideName or (definition.spellID and C_Spell.GetSpellName(definition.spellID)))
				chosen[#chosen + 1] = {
					name = name or ("node " .. nodeID),
					rank = node.activeRank,
					maxRank = node.maxRanks,
					tree = treeID,
					spellID = definition and definition.spellID,
				}
			end
		end
	end
	return { config = config.name, chosen = chosen }
end

function collectors.pet()
	if not UnitExists("pet") then
		return { none = true }
	end
	local family = UnitCreatureFamily("pet")
	local xp, xpMax = GetPetExperience()
	return {
		name = plain((UnitName("pet"))),
		level = plain(UnitLevel("pet")),
		family = plain(family),
		xp = xp,
		xpMax = xpMax,
		healthMax = plain(UnitHealthMax("pet")),
	}
end

function collectors.currencies()
	local currencies = {}
	for index = 1, C_CurrencyInfo.GetCurrencyListSize() or 0 do
		local info = C_CurrencyInfo.GetCurrencyListInfo(index)
		if info and not info.isHeader then
			currencies[#currencies + 1] = { id = info.currencyID, name = info.name, quantity = info.quantity }
		end
	end
	return { currencies = currencies }
end
