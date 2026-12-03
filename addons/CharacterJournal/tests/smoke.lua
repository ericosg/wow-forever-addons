-- Offline scenario for tools/smoke.lua: a fake character, real addon code.
local t = ...
local env, ns = t.env, t.ns

local char = ns.Character()
t.check(char ~= nil and env.CharacterJournalDB.characters["Player-1-00000001"] == char, "the record is keyed by the character's GUID")
t.check(char.journal[1] and char.journal[1].kind == "session_start", "logging in opens the journal with a session entry")

-- Tooltips -----------------------------------------------------------------------------------
local function tooltip(...)
	local lines = {}
	for index, text in ipairs({ ... }) do
		lines[index] = { leftText = text }
	end
	return { lines = lines }
end
local glovesTooltip =
	tooltip("|cff1eff00Scout Gloves of the Falcon|r", "Hands", "61 Armor", "+9 Agility", "|cffffffff+9 Intellect|r", "Durability 30 / 30")
glovesTooltip.lines[2].rightText = "Leather"

local lines = ns.TooltipLines(glovesTooltip)
t.check(lines[1] == "Scout Gloves of the Falcon" and lines[2] == "Hands / Leather", "tooltip lines lose colour codes and join both columns")
t.check(
	ns.StatSummary(lines) == "61 Armor, +9 Agility, +9 Intellect",
	"stats are summarised from the tooltip (got " .. ns.StatSummary(lines) .. ")"
)
t.check(ns.TooltipLines(tooltip(env.RETRIEVING_ITEM_INFO)) == nil, "a tooltip that is still loading is not an item")

-- Items ----------------------------------------------------------------------------------------
local glovesLink = "|Hitem:9920::::::::33:::::|h[Scout Gloves of the Falcon]|h"
local oreLink = "|Hitem:2770::::::::33:::::|h[Copper Ore]|h"
t.fake(env.C_Item, "GetItemInfoInstant", function(link)
	if link == glovesLink or link == 9920 then
		return 9920, "Armor", "Leather", "INVTYPE_HAND"
	end
	return 2770, "Tradeskill", "Metal & Stone", ""
end)
t.fake(env.C_Item, "GetItemInfo", function(link)
	if link == glovesLink then
		return "Scout Gloves", link, 2, 44, 39, "Armor", "Leather", 1, "INVTYPE_HAND", 1, 1234
	end
	return "Copper Ore", link, 1, 10, 0, "Tradeskill", "Metal & Stone", 20, "", 1, 5
end)

-- Equipment
t.fake(env, "GetInventoryItemLink", function(_, slot)
	return slot == 10 and glovesLink or nil
end)
t.fake(env, "GetInventoryItemDurability", function()
	return 28, 30
end)
t.fake(env.C_TooltipInfo, "GetInventoryItem", function()
	return glovesTooltip
end)
t.check(ns.Collect("equipment"), "equipment is read without error")
local worn = char.equipment.items[1]
t.check(
	worn and worn.equipped == "hands" and worn.slot == "HAND" and worn.subType == "Leather",
	"an equipped item records its slot and armor type"
)
t.check(worn and worn.stats == "61 Armor, +9 Agility, +9 Intellect" and worn.durability == "28/30", "and its stats and durability")
t.check(worn and worn.name == "Scout Gloves of the Falcon", "the name comes from the link, suffix included")
t.check(#char.equipment.empty == 16, "the other 16 gear slots are listed as empty (got " .. #char.equipment.empty .. ")")

-- Bags and bank
local bankOpenSlots = { [0] = 2, [6] = 1 }
t.fake(env.C_Container, "GetContainerNumSlots", function(bag)
	return bankOpenSlots[bag] or 0
end)
t.fake(env.C_Container, "GetContainerNumFreeSlots", function()
	return 1
end)
t.fake(env.C_Container, "GetContainerItemInfo", function(bag, slot)
	if bag == 0 and slot == 1 then
		return { hyperlink = oreLink, stackCount = 14, itemID = 2770, itemName = "Copper Ore" }
	elseif bag == 6 and slot == 1 then
		return { hyperlink = glovesLink, stackCount = 1, itemID = 9920, isBound = true }
	end
end)
t.fake(env.C_TooltipInfo, "GetBagItem", function(bag)
	return bag == 6 and glovesTooltip or nil
end)
t.check(ns.Collect("bags"), "bags are read without error")
local carried = char.bags.containers[1]
t.check(
	#char.bags.containers == 1 and carried.slots == 2 and carried.items[1].name == "Copper Ore",
	"only bags that exist are saved, with their items"
)
t.check(carried.items[1].count == 14 and carried.items[1].tooltip == nil, "a stack records its size; non-equipment keeps no tooltip")

t.fire("PLAYER_LOGOUT")
t.check(char.bank == nil, "the bank is not read while its window is closed")
t.fire("BANKFRAME_OPENED")
t.check(char.bank and char.bank.containers[1].bag == 6, "opening the bank records its tabs")
t.check(char.bank.containers[1].items[1].stats == "61 Armor, +9 Agility, +9 Intellect", "banked equipment records its stats")
t.fire("BANKFRAME_CLOSED")
local seen = char.bank.at
bankOpenSlots[6] = nil
t.fire("BAG_UPDATE_DELAYED")
t.check(char.bank.at == seen and #char.bank.containers == 1, "what the bank held is kept after the window closes")

-- Stats: unreadable in combat must not erase the last readable set ------------------------------
local secret = false
t.fake(env, "UnitStat", function(_, index)
	if secret then
		return nil
	end
	return index * 10, index * 10 + 1
end)
t.check(ns.Collect("stats") and char.stats.agility == 21 and char.stats.intellect == 41, "primary stats use the effective value")
secret = true
ns.Collect("stats")
t.check(char.stats.agility == 21, "stats that cannot be read right now keep the previous record")

-- Quests ---------------------------------------------------------------------------------------
local log = {
	{ title = "Stranglethorn Vale", isHeader = true },
	{ title = "Tiger Mastery", questID = 185, level = 31, suggestedGroup = 0 },
	{ title = "Escort Duty", questID = 200, level = 33, suggestedGroup = 0 },
}
local failed, flaggedComplete = {}, {}
t.fake(env.C_QuestLog, "GetNumQuestLogEntries", function()
	return #log, #log - 1
end)
t.fake(env.C_QuestLog, "GetInfo", function(index)
	return log[index]
end)
t.fake(env.C_QuestLog, "IsFailed", function(questID)
	return failed[questID] or false
end)
t.fake(env.C_QuestLog, "IsComplete", function()
	return false
end)
t.fake(env.C_QuestLog, "IsQuestFlaggedCompleted", function(questID)
	return flaggedComplete[questID] or false
end)
t.fake(env.C_QuestLog, "GetQuestObjectives", function(questID)
	if questID == 185 then
		return { { text = "Young Stranglethorn Tiger slain: 10/10", finished = true }, { text = "Return to Ajeck", finished = false } }
	end
end)
t.fake(env.C_QuestLog, "GetAllCompletedQuestIDs", function()
	return { 185, 9999 }
end)

local function kinds(kind)
	local found = {}
	for _, entry in ipairs(char.journal) do
		if entry.kind == kind then
			found[#found + 1] = entry
		end
	end
	return found
end

t.check(ns.Collect("quests"), "the quest log is read without error")
local first = char.quests.active[1]
t.check(
	#char.quests.active == 2 and first.category == "Stranglethorn Vale" and first.title == "Tiger Mastery",
	"quests are saved under their log header"
)
t.check(first.objectives[1] == "[done] Young Stranglethorn Tiger slain: 10/10", "objectives say which are done")

failed[200] = true
ns.Collect("quests")
ns.Collect("quests")
t.check(#kinds("quest_failed") == 1 and kinds("quest_failed")[1].title == "Escort Duty", "a quest that fails is journalled once")

t.fire("QUEST_ACCEPTED", 185)
t.check(kinds("quest_accepted")[1].title == "Tiger Mastery", "accepting a quest is journalled with its title")

t.fire("QUEST_REMOVED", 200)
t.check(
	#kinds("quest_abandoned") == 1 and kinds("quest_abandoned")[1].title == "Escort Duty",
	"a quest removed without being turned in is journalled as abandoned"
)

flaggedComplete[185] = true
t.fire("QUEST_TURNED_IN", 185, 2100, 500)
t.fire("QUEST_REMOVED", 185)
t.check(#kinds("quest_turned_in") == 1 and #kinds("quest_abandoned") == 1, "turning a quest in is not mistaken for abandoning it")
t.check(
	char.completed and char.completed.titles[1] == "185 Tiger Mastery" and char.completed.untitled == 1,
	"completed quests are listed, with the titles known so far"
)

t.fire("PLAYER_LEVEL_UP", 34)
t.fire("PLAYER_DEAD")
t.fire("PLAYER_DEAD")
t.check(kinds("level_up")[1].level == 34 and #kinds("death") == 1, "level ups and deaths are journalled, a death reported twice only once")

env.SlashCmdList.CHARACTERJOURNAL("note buy the Falcon neck when it is under 2g")
t.check(kinds("note")[1].text == "buy the Falcon neck when it is under 2g", "/cj note adds a note in the player's words")

t.fire("CHAT_MSG_LOOT", "You receive loot: |cff1eff00|Hitem:2770::::|h[Copper Ore]|h|rx2.")
t.check(char.loot[#char.loot]:find("You receive loot: [Copper Ore]x2.", 1, true) ~= nil, "loot lines are kept as plain text")
local lootCount = #char.loot
t.fire("CHAT_MSG_LOOT", "Someone Else receives loot: |Hitem:2770::::|h[Copper Ore]|h.")
t.check(#char.loot == lootCount, "other players' loot is not recorded")

-- Auction house ----------------------------------------------------------------------------------
local browse = env.AuctionHouseFrame.BrowseResultsFrame
t.fake(browse, "IsShown", function()
	return true
end)
t.fake(env.AuctionHouseFrame.CategoriesList, "GetSelectedCategory", function() end)
t.fake(env.C_AuctionHouse, "GetItemKeySampleLink", function()
	return glovesLink
end)
t.fake(env.C_AuctionHouse, "GetItemKeyRequiredLevel", function()
	return 39
end)
t.fake(env.C_AuctionHouse, "HasFullBrowseResults", function()
	return true
end)
local cached = false
t.fake(env.C_Item, "IsItemDataCachedByID", function()
	return cached
end)
t.fake(env.C_TooltipInfo, "GetItemKey", function()
	return glovesTooltip
end)
local all = {
	{ itemKey = { itemID = 9920, itemLevel = 44, itemSuffix = 1500 }, minPrice = 10000, totalQuantity = 2 },
	{ itemKey = { itemID = 9920, itemLevel = 44, itemSuffix = 1501 }, minPrice = 20000, totalQuantity = 1 },
}
t.fake(env.C_AuctionHouse, "GetBrowseResults", function()
	return all
end)

local clock = 100
t.fake(env, "GetTime", function()
	return clock
end)
-- As in the client: the search is announced from inside SendBrowseQuery, before its hooks run.
local function search(text)
	clock = clock + 10
	browse:OnBrowseSearchStarted()
	env.AuctionHouseFrame:SendBrowseQuery(text, 35, 39, {})
	browse.browseResults = { all[1] } -- as a filtering addon would leave it
	browse:UpdateBrowseResults()
	t.flushTimers("scenario")
end

search("falcon")
local saved = char.auction.searches[1]
t.check(saved and saved.query.text == "falcon" and saved.query.maxLevel == 39, "a search records its text and level range")
t.check(saved.shown == 1 and saved.total == 2 and saved.pending == 1, "it records the list as shown, and counts rows still loading")
cached = true
t.fire("ITEM_DATA_LOAD_RESULT", 9920, true)
t.check(
	saved.rows[1] == "Scout Gloves of the Falcon | HAND Leather | 39 | 61 Armor, +9 Agility, +9 Intellect | 10000 | 2 | 9920:44:1500",
	"a row holds name, slot, level, stats, price and quantity (got " .. tostring(saved.rows[1]) .. ")"
)
t.check(saved.pending == 0, "stats arriving later complete the saved rows")

browse.browseResults = {}
browse:UpdateBrowseResults()
t.flushTimers("scenario")
t.check(#saved.rows == 1 and saved.shown == 1, "the list emptying afterwards does not wipe the rows saved for the search")

search("tracker")
t.check(#char.auction.searches == 2 and char.auction.searches[2].query.text == "tracker", "each search is kept separately, newest last")
for _ = 1, 20 do
	search("again")
end
t.check(#char.auction.searches == 15, "only the most recent searches are kept (got " .. #char.auction.searches .. ")")

-- A suffixed weapon: the key tooltip has no suffix stats, the sample link does.
t.fake(env.C_TooltipInfo, "GetItemKey", function()
	local bowTooltip = tooltip("Trueshot Bow of the Falcon", "36 - 68 Damage", "(18.2 damage per second)")
	bowTooltip.lines[2].rightText = "Speed 2.90"
	return bowTooltip
end)
t.fake(env.C_Item, "GetItemStats", function()
	return { ITEM_MOD_AGILITY_SHORT = 3, ITEM_MOD_INTELLECT_SHORT = 3 }
end)
all[1] = { itemKey = { itemID = 4087, itemLevel = 41, itemSuffix = 14304 }, minPrice = 10100, totalQuantity = 3 }
search("bow")
local bow = char.auction.searches[#char.auction.searches].rows[1]
t.check(
	bow:find("36 - 68 Damage / Speed 2.90, (18.2 damage per second), +3 Agility, +3 Intellect", 1, true) ~= nil,
	"a weapon row has its damage range and speed, and suffix stats from the sample link (got " .. bow .. ")"
)

-- Opening a row loads the item's individual auctions, which carry time left and seller.
local bowKey = { itemID = 4087, itemLevel = 41, itemSuffix = 14304 }
t.fake(env.Enum, "AuctionHouseTimeLeftBand", { Short = 0, Medium = 1, Long = 2, VeryLong = 3 })
t.fake(env.C_AuctionHouse, "GetNumItemSearchResults", function()
	return 2
end)
t.fake(env.C_AuctionHouse, "GetItemSearchResultInfo", function(_, index)
	return { buyoutAmount = 10000 + index, quantity = 1, timeLeft = 2, owners = { "Seller Name" } }
end)
t.fire("ITEM_SEARCH_RESULTS_UPDATED", bowKey)
t.fire("ITEM_SEARCH_RESULTS_UPDATED", bowKey)
local listings = char.auction.listings
t.check(
	#listings == 1
		and listings[1].key == "4087:41:14304"
		and listings[1].total == 2
		and listings[1].rows[2] == "10002 | 1 | Long | Seller Name",
	"an opened item saves its auctions once, with buyout, time left and seller (got "
		.. tostring(listings[1] and listings[1].rows[2])
		.. ")"
)

t.check(ns.DescribeItem(oreLink, glovesTooltip).slot == nil, "an item that cannot be worn has no slot")
t.fake(env.C_SkillInfo, "GetNumSkillLines", function()
	return 3
end)
t.fake(env.C_SkillInfo, "GetSkillLineInfo", function(index)
	return index == 1 and { name = "Professions", isHeader = true } or { name = "Mining", rank = 168, maxRank = 225, skillID = 186 }
end)
ns.Collect("skills")
t.check(#char.skills.skills == 1 and char.skills.skills[1].category == "Professions", "a profession listed twice is saved once")

-- The favourites list is announced without a query; a query sent later is a search of its own.
clock = clock + 10
browse:OnBrowseSearchStarted()
browse:UpdateBrowseResults()
t.flushTimers("scenario")
local favourites = char.auction.searches[#char.auction.searches]
t.check(favourites.query == nil and favourites.shown == 1, "a list shown without a query (favourites) is saved without one")
clock = clock + 10
env.AuctionHouseFrame:SendBrowseQuery("late", 0, 0, {})
local late = char.auction.searches[#char.auction.searches]
t.check(
	favourites.query == nil and late ~= favourites and late.query.text == "late",
	"a query that arrives later does not relabel the favourites list"
)

t.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 777)
t.check(kinds("auction_bought")[1].auction == 777, "a purchase is journalled")

-- Professions -------------------------------------------------------------------------------------
local ready = false
t.fake(env.C_TradeSkillUI, "IsTradeSkillReady", function()
	return ready
end)
t.fake(env.C_TradeSkillUI, "GetBaseProfessionInfo", function()
	return { professionName = "Engineering", skillLevel = 186, maxSkillLevel = 225 }
end)
t.fake(env.C_TradeSkillUI, "GetChildProfessionInfo", function()
	return { professionName = "Engineering", skillLevel = 186, maxSkillLevel = 225 }
end)
t.fake(env.C_TradeSkillUI, "GetAllRecipeIDs", function()
	return { 3949, 12595 }
end)
t.fake(env.C_TradeSkillUI, "GetRecipeInfo", function(recipeID)
	if recipeID == 3949 then
		return { name = "Silver-plated Shotgun", learned = true, relativeDifficulty = 3 }
	end
	return { name = "Mithril Blunderbuss", learned = false }
end)
t.fake(env.C_TradeSkillUI, "GetRecipeSchematic", function(recipeID)
	return {
		outputItemID = recipeID == 3949 and 4379 or 10508,
		reagentSlotSchematics = {
			{ reagents = { { itemID = 3860 } }, quantityRequired = 4, required = true },
			{ reagents = { { itemID = 1 } }, quantityRequired = 1, required = false },
		},
	}
end)
t.fake(env.C_Item, "GetItemNameByID", function(itemID)
	return itemID == 3860 and "Mithril Bar" or nil
end)
t.fire("TRADE_SKILL_SHOW")
t.check(char.professions == nil, "a recipe list that is not ready yet is not saved")
ready = true
t.fire("TRADE_SKILL_LIST_UPDATE")
local engineering = char.professions and char.professions.Engineering
t.check(
	engineering and engineering.skill == 186 and engineering.known == 1 and #engineering.recipes == 2,
	"opening a profession records its recipes and how many are known"
)
t.check(
	engineering.recipes[1] == "Mithril Blunderbuss | unknown |  | 4x Mithril Bar | 10508 | 12595",
	"a recipe row has name, known or not, reagents and the item made (got " .. tostring(engineering.recipes[1]) .. ")"
)
t.check(engineering.recipes[2]:find("| known |", 1, true) ~= nil, "known recipes are marked")
t.fake(env.C_TradeSkillUI, "IsTradeSkillLinked", function()
	return true
end)
engineering.at = "kept"
t.fire("TRADE_SKILL_LIST_UPDATE")
t.check(char.professions.Engineering.at == "kept", "someone else's linked profession does not overwrite the record")

-- Quitting the game: the character is gone before the file is written ------------------------------
local worldMoney, worldXP = 41168, 7568
t.fake(env, "GetMoney", function()
	return worldMoney
end)
t.fake(env, "UnitXP", function()
	return worldXP
end)
ns.Collect("character")
ns.Collect("bags")
t.check(char.character.money == 41168, "money is recorded while in the world")
worldMoney, worldXP = 0, 0
t.fake(env.C_Container, "GetContainerNumSlots", function()
	return 0
end)
t.fire("PLAYER_LOGOUT")
t.check(
	char.character.money == 41168 and #char.bags.containers == 1,
	"a logout after the character has left the world keeps the last good record"
)
t.check(
	char.journal[#char.journal].kind == "session_end" and char.journal[#char.journal].money == 41168,
	"and the session ends with the last known money"
)
worldMoney, worldXP = 41168, 7568
t.fake(env.C_Container, "GetContainerNumSlots", function(bag)
	return bankOpenSlots[bag] or 0
end)

-- A collector that breaks says so on disk and costs nothing else -----------------------------------
t.fake(env.C_SkillInfo, "GetNumSkillLines", function()
	error("boom")
end)
ns.CollectAll()
t.check(char.errors.skills and char.errors.skills:find("boom", 1, true) ~= nil, "a failing section records its error")
t.check(char.equipment.items[1] ~= nil and char.errors.equipment == nil, "and the other sections are still read")
