local _, ns = ...

-- Turning items into plain text. An item's real properties on this client (random suffix
-- stats included) are only visible in its tooltip, so the tooltip lines are what is saved.

-- Colour codes, textures and atlases mean nothing outside the game.
function ns.CleanText(text)
	if type(text) ~= "string" or issecretvalue(text) then
		return nil
	end
	text = text:gsub("|c%x%x%x%x%x%x%x%x", "")
		:gsub("|cn[^:]*:", "")
		:gsub("|r", "")
		:gsub("|T.-|t", "")
		:gsub("|A.-|a", "")
		:gsub("|n", " ")
		:gsub("%s+", " ")
	text = strtrim(text)
	if text == "" then
		return nil
	end
	return text
end

-- Every non-empty line of a tooltip, left and right columns joined.
function ns.TooltipLines(data)
	if type(data) ~= "table" or type(data.lines) ~= "table" then
		return nil
	end
	local lines = {}
	for _, line in ipairs(data.lines) do
		local left, right = ns.CleanText(line.leftText), ns.CleanText(line.rightText)
		if left and right then
			lines[#lines + 1] = left .. " / " .. right
		elseif left or right then
			lines[#lines + 1] = left or right
		end
	end
	-- A tooltip that only says the item is still loading is not the item.
	if #lines == 0 or lines[1] == RETRIEVING_ITEM_INFO then
		return nil
	end
	return lines
end

-- "+9 Agility, +9 Intellect, 120 Armor" from tooltip lines; "" when it has none. A weapon also
-- keeps its damage range and speed ("24 - 46 Damage / Speed 2.80"), which decide how hard one
-- hit lands when two weapons have the same damage per second.
function ns.StatSummary(lines)
	local found = {}
	for _, line in ipairs(lines or {}) do
		if
			line:match("^[%+%-]%d+ %a")
			or line:match("^%d+ Armor$")
			or line:match("^%(?[%d%.]+ damage per second%)?$")
			or line:match("^[%d%.]+ %- [%d%.]+ .*Damage / ")
		then
			found[#found + 1] = line
		end
	end
	return table.concat(found, ", ")
end

local function nameFromLink(link)
	return type(link) == "string" and link:match("%[(.-)%]") or nil
end

-- One item as a small table. `tooltip` is the tooltip data for exactly this item, when the
-- caller can get it (equipped slot, bag slot); equipment keeps all its lines.
function ns.DescribeItem(link, tooltip, count)
	if type(link) ~= "string" then
		return nil
	end
	local itemID, itemType, subType, equipLoc = C_Item.GetItemInfoInstant(link)
	local name, _, quality, itemLevel, requiredLevel, _, _, _, _, _, sellPrice = C_Item.GetItemInfo(link)
	local item = {
		id = itemID,
		name = nameFromLink(link) or name,
		count = (count and count > 1) and count or nil,
		quality = quality,
		itemLevel = itemLevel,
		requiredLevel = (requiredLevel and requiredLevel > 0) and requiredLevel or nil,
		type = itemType,
		subType = subType,
		-- Recipes, food and the like report "non-equip" rather than no slot at all.
		slot = (equipLoc and equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE") and equipLoc:gsub("^INVTYPE_", "") or nil,
		sellPrice = (sellPrice and sellPrice > 0) and sellPrice or nil,
	}
	if item.slot then
		local lines = ns.TooltipLines(tooltip)
		if lines then
			item.stats = ns.StatSummary(lines)
			item.tooltip = lines
		end
	end
	return item
end
