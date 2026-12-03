local _, ns = ...

-- Recipes. The client only knows a profession's recipe list while that profession's window
-- is open, so each profession is recorded when the player opens it and kept afterwards
-- (the same arrangement as the bank).

local READ_DELAY = 1.5 -- the list arrives in pieces after the window opens
local events = ns.events
local readQueued = false

local difficultyNames = {}
for name, value in pairs(Enum.TradeskillRelativeDifficulty or {}) do
	difficultyNames[value] = name
end

local function positive(value)
	return (type(value) == "number" and value > 0) and value or nil
end

local function reagentText(schematic)
	local parts, unnamed = {}, 0
	for _, slot in ipairs(schematic and schematic.reagentSlotSchematics or {}) do
		local reagent = slot.reagents and slot.reagents[1]
		-- Optional and finishing slots are not needed to make the item.
		if reagent and reagent.itemID and slot.required ~= false and (slot.quantityRequired or 0) > 0 then
			local name = C_Item.GetItemNameByID(reagent.itemID)
			if not name or name == "" then
				unnamed = unnamed + 1
				C_Item.RequestLoadItemDataByID(reagent.itemID)
				name = "item " .. reagent.itemID
			end
			parts[#parts + 1] = slot.quantityRequired .. "x " .. name
		end
	end
	return table.concat(parts, ", "), unnamed
end

-- "name | known or unknown | difficulty | reagents | made item ID | recipe ID"
local function describeRecipe(recipeID)
	local info = C_TradeSkillUI.GetRecipeInfo(recipeID)
	if not info or not info.name or info.isDummyRecipe then
		return nil
	end
	local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
	local reagents, unnamed = reagentText(schematic)
	return table.concat({
		info.name,
		info.learned and "known" or "unknown",
		info.learned and (difficultyNames[info.relativeDifficulty] or "") or "",
		reagents,
		tostring(schematic and schematic.outputItemID or ""),
		tostring(recipeID),
	}, " | "),
		info.learned,
		unnamed
end

-- Reads the profession whose window is open. Returns its name, or nil when there is none
-- to read (window closed, list not ready, or someone else's linked profession).
function ns.ReadProfession()
	local char = ns.Character()
	if not char or not C_TradeSkillUI.IsTradeSkillReady() then
		return nil
	end
	if C_TradeSkillUI.IsTradeSkillLinked() or C_TradeSkillUI.IsTradeSkillGuild() or C_TradeSkillUI.IsNPCCrafting() then
		return nil
	end
	local base = C_TradeSkillUI.GetBaseProfessionInfo()
	local child = C_TradeSkillUI.GetChildProfessionInfo()
	local name = (base and base.professionName ~= "" and base.professionName)
		or (child and child.parentProfessionName)
		or (child and child.professionName)
	if not name or name == "" then
		return nil
	end
	local recipes, known, unnamed = {}, 0, 0
	for _, recipeID in ipairs(C_TradeSkillUI.GetAllRecipeIDs() or {}) do
		local row, learned, missing = describeRecipe(recipeID)
		if row then
			recipes[#recipes + 1] = row
			known = known + (learned and 1 or 0)
			unnamed = unnamed + (missing or 0)
		end
	end
	if #recipes == 0 then
		return nil
	end
	table.sort(recipes)
	if type(char.professions) ~= "table" then
		char.professions = {}
	end
	char.professions[name] = {
		at = ns.Now(),
		-- Both report 0 on this client (seen 2026-12-03); the skills section has the real level.
		skill = positive(child and child.skillLevel) or positive(base and base.skillLevel),
		maxSkill = positive(child and child.maxSkillLevel) or positive(base and base.maxSkillLevel),
		known = known,
		unnamedReagents = unnamed, -- reagent names not loaded yet; reopening the window fills them in
		recipes = recipes,
	}
	return name
end

local function queueRead()
	if readQueued then
		return
	end
	readQueued = true
	C_Timer.After(READ_DELAY, function()
		readQueued = false
		local ok, result = pcall(ns.ReadProfession)
		local char = ns.Character()
		if char then
			char.errors.professions = (not ok) and (ns.Now() .. " " .. tostring(result)) or nil
		end
		if ok and result then
			ns.Debug("recipes read:", result)
		end
	end)
end

events.TRADE_SKILL_SHOW = queueRead
events.TRADE_SKILL_LIST_UPDATE = queueRead
events.TRADE_SKILL_DATA_SOURCE_CHANGED = queueRead

function events.NEW_RECIPE_LEARNED(recipeID)
	local info = C_TradeSkillUI.GetRecipeInfo(recipeID)
	ns.AddJournal("recipe_learned", { recipe = recipeID, name = info and info.name })
	queueRead()
end
