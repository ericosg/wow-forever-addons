local _, ns = ...

-- Auction house: what was searched for and what the Buy tab then showed, the individual
-- auctions of any item that was opened, plus the character's own auctions. Everything here observes. Blizzard's frames are hooked with
-- hooksecurefunc and only read, so it works next to any addon that filters the list
-- (AuctionStatFilter): what is saved is the list as shown, after such filtering.

local SEARCH_LIMIT = 15 -- searches kept
local ROW_LIMIT = 400 -- rows kept per search
local CAPTURE_DELAY = 1 -- seconds; pages and item data arrive in bursts
local LISTING_LIMIT = 40 -- items whose individual auctions are kept
local LISTING_ROW_LIMIT = 50 -- auctions kept per item

local events = ns.events
local browseFrame
local current -- the search being recorded; a new search starts a new one
local startedAt -- GetTime() when the current search began
local captureQueued = false
local statCache = {} -- "id:level:suffix" -> stat text, once the item data was complete

-- The search as set up in Blizzard's search bar. Read-only.
local function describeQuery(searchString, minLevel, maxLevel, filtersArray)
	local query = { text = searchString or "", minLevel = minLevel or 0, maxLevel = maxLevel or 0 }

	local names = {}
	local level = AuctionCategories
	for _, index in ipairs({ AuctionHouseFrame.CategoriesList:GetSelectedCategory() }) do
		local category = level and level[index]
		if not category then
			break
		end
		names[#names + 1] = tostring(category.name)
		level = category.subCategories
	end
	query.category = table.concat(names, " > ")

	local filterNames = {}
	for name, value in pairs(Enum.AuctionHouseFilter) do
		filterNames[value] = name
	end
	local filters = {}
	for _, value in ipairs(filtersArray or {}) do
		filters[#filters + 1] = filterNames[value] or tostring(value)
	end
	table.sort(filters)
	query.filters = table.concat(filters, ", ")

	-- AuctionStatFilter, when installed, narrows the list by stat minimums; without them the
	-- saved rows could not be told apart from an unfiltered search.
	local statFilter = AuctionStatFilterDB
	if type(statFilter) == "table" and type(statFilter.minimums) == "table" then
		local minimums = {}
		for key, value in pairs(statFilter.minimums) do
			minimums[#minimums + 1] = tostring(_G[key] or key) .. " " .. tostring(value)
		end
		table.sort(minimums)
		query.statMinimums = table.concat(minimums, ", ")
	end
	return query
end

-- Stat text for a browse row, or nil while its item data has not arrived.
local function rowStats(key, requiredLevel)
	local cacheKey = key.itemID .. ":" .. (key.itemLevel or 0) .. ":" .. (key.itemSuffix or 0)
	if statCache[cacheKey] then
		return statCache[cacheKey]
	end
	if not C_Item.IsItemDataCachedByID(key.itemID) then
		C_Item.RequestLoadItemDataByID(key.itemID)
		return nil
	end
	local lines = ns.TooltipLines(C_TooltipInfo.GetItemKey(key.itemID, key.itemLevel or 0, key.itemSuffix or 0, requiredLevel))
	if not lines then
		return nil
	end
	local summary = ns.StatSummary(lines)
	-- The key tooltip of a suffixed weapon lists its damage but not its suffix stats
	-- (seen in game 2026-12-03); a link to one real auction of the key has them.
	if (key.itemSuffix or 0) ~= 0 and not summary:find("%+%d") then
		local link = C_AuctionHouse.GetItemKeySampleLink(key)
		local all = link and C_Item.GetItemStats(link)
		local extra = {}
		for statKey, amount in pairs(type(all) == "table" and all or {}) do
			local label = _G[statKey]
			-- Damage per second is already in the tooltip summary.
			if type(label) == "string" and type(amount) == "number" and amount > 0 and not statKey:find("DAMAGE_PER_SECOND") then
				extra[#extra + 1] = "+" .. amount .. " " .. label
			end
		end
		table.sort(extra)
		if #extra > 0 then
			summary = (summary ~= "" and (summary .. ", ") or "") .. table.concat(extra, ", ")
		end
	end
	statCache[cacheKey] = summary
	return summary
end

local function rowName(key)
	local link = C_AuctionHouse.GetItemKeySampleLink(key)
	local name = type(link) == "string" and link:match("%[(.-)%]") or nil
	if not name or name == "" then
		local info = C_AuctionHouse.GetItemKeyInfo(key)
		name = info and info.itemName
	end
	if not name or name == "" then
		name = C_Item.GetItemNameByID(key.itemID)
	end
	return (name and name ~= "") and name or ("item " .. key.itemID)
end

-- "name | slot type | required level | stats | cheapest price in copper | quantity | id:level:suffix"
local function describeRow(result)
	local key = result.itemKey
	local requiredLevel = C_AuctionHouse.GetItemKeyRequiredLevel(key)
	local _, _, subType, equipLoc = C_Item.GetItemInfoInstant(key.itemID)
	local stats = rowStats(key, requiredLevel)
	return table.concat({
		rowName(key),
		strtrim(tostring(equipLoc or ""):gsub("^INVTYPE_", "") .. " " .. tostring(subType or "")),
		tostring(requiredLevel or "?"),
		stats or "?",
		tostring(result.minPrice or "?"),
		tostring(result.totalQuantity or "?"),
		key.itemID .. ":" .. (key.itemLevel or 0) .. ":" .. (key.itemSuffix or 0),
	}, " | "),
		stats == nil
end

-- Saves the list as the Buy tab shows it right now into the current search.
local function capture()
	local char = ns.Character()
	if not char or not browseFrame or not current then
		return
	end
	local shown = browseFrame.browseResults
	if type(shown) ~= "table" then
		return
	end
	-- Leaving the Buy tab empties the list without starting a search; that must not wipe
	-- the rows already saved for this one (seen in game 2026-12-03).
	if #shown == 0 and #current.rows > 0 then
		return
	end
	local rows, pending = {}, 0
	for index = 1, math.min(#shown, ROW_LIMIT) do
		local row, incomplete = describeRow(shown[index])
		rows[index] = row
		if incomplete then
			pending = pending + 1
		end
	end
	current.at = ns.Now()
	current.shown = #shown
	current.total = #(C_AuctionHouse.GetBrowseResults() or {})
	current.complete = C_AuctionHouse.HasFullBrowseResults() and true or false
	current.pending = pending -- rows whose stats were not known yet
	current.rows = rows
end

local function queueCapture()
	if captureQueued then
		return
	end
	captureQueued = true
	C_Timer.After(CAPTURE_DELAY, function()
		captureQueued = false
		local ok, problem = pcall(capture)
		local char = ns.Character()
		if char then
			char.errors.auction = (not ok) and (ns.Now() .. " " .. tostring(problem)) or nil
		end
	end)
end

local function startSearch()
	local char = ns.Character()
	if not char then
		return
	end
	if type(char.auction.searches) ~= "table" then
		char.auction.searches = {}
	end
	local searches = char.auction.searches
	-- No query yet: a search that never gets one is Blizzard's favourites list.
	current = { started = ns.Now(), rows = {} }
	startedAt = GetTime()
	searches[#searches + 1] = current
	while #searches > SEARCH_LIMIT do
		table.remove(searches, 1)
	end
end

local function readOwned()
	local char = ns.Character()
	if not char then
		return
	end
	local owned = {}
	for index = 1, C_AuctionHouse.GetNumOwnedAuctions() or 0 do
		local info = C_AuctionHouse.GetOwnedAuctionInfo(index)
		if info then
			local link = info.itemLink
			owned[#owned + 1] = {
				id = info.auctionID,
				name = (type(link) == "string" and link:match("%[(.-)%]")) or (info.itemKey and rowName(info.itemKey)),
				quantity = info.quantity,
				buyout = info.buyoutAmount,
				bid = info.bidAmount,
				sold = (info.status == Enum.AuctionStatus.Sold) or nil,
				secondsLeft = info.timeLeftSeconds,
			}
		end
	end
	char.auction.owned = { at = ns.Now(), auctions = owned }
end

-- The individual auctions of one item, which Blizzard loads when a row of the browse list
-- is opened. Only these carry the time left and the seller; the browse list does not.
-- Rows: "buyout in copper | quantity | time left | sellers".
local function readListings(itemKey)
	local char = ns.Character()
	if not char or type(itemKey) ~= "table" or not itemKey.itemID then
		return
	end
	local bands = {}
	for name, value in pairs(Enum.AuctionHouseTimeLeftBand) do
		bands[value] = name
	end
	local rows = {}
	local count = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
	for index = 1, math.min(count, LISTING_ROW_LIMIT) do
		local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, index)
		if info then
			rows[#rows + 1] = table.concat({
				tostring(info.buyoutAmount or info.bidAmount or info.minBid or "?"),
				tostring(info.quantity or 1),
				tostring(bands[info.timeLeft] or info.timeLeft or "?"),
				type(info.owners) == "table" and table.concat(info.owners, ", ") or "",
			}, " | ")
		end
	end
	if type(char.auction.listings) ~= "table" then
		char.auction.listings = {}
	end
	local listings = char.auction.listings
	local key = itemKey.itemID .. ":" .. (itemKey.itemLevel or 0) .. ":" .. (itemKey.itemSuffix or 0)
	-- One entry per item: looking at it again replaces what was seen before.
	for index = #listings, 1, -1 do
		if listings[index].key == key then
			table.remove(listings, index)
		end
	end
	listings[#listings + 1] = { at = ns.Now(), key = key, name = rowName(itemKey), total = count, rows = rows }
	while #listings > LISTING_LIMIT do
		table.remove(listings, 1)
	end
end

function events.ITEM_SEARCH_RESULTS_UPDATED(itemKey)
	local ok, problem = pcall(readListings, itemKey)
	local char = ns.Character()
	if char and not ok then
		char.errors.auctionListings = ns.Now() .. " " .. tostring(problem)
	end
end

function events.OWNED_AUCTIONS_UPDATED()
	local ok, problem = pcall(readOwned)
	local char = ns.Character()
	if char and not ok then
		char.errors.ownedAuctions = ns.Now() .. " " .. tostring(problem)
	end
end

function events.AUCTION_HOUSE_PURCHASE_COMPLETED(auctionID)
	ns.AddJournal("auction_bought", { auction = auctionID, moneyAfter = GetMoney() })
end

function events.AUCTION_HOUSE_AUCTION_CREATED(auctionID)
	ns.AddJournal("auction_posted", { auction = auctionID })
end

-- Item data arriving fills in stats here, and lets a filtering addon add rows to the list
-- without Blizzard updating it, so the list is read again.
local function onItemData()
	if current and browseFrame and browseFrame:IsShown() then
		queueCapture()
	end
end
events.ITEM_DATA_LOAD_RESULT = onItemData
events.GET_ITEM_INFO_RECEIVED = onItemData

function ns.AttachAuction()
	if browseFrame or not AuctionHouseFrame then
		return
	end
	browseFrame = AuctionHouseFrame.BrowseResultsFrame

	-- Each hook is optional: a client without the method loses that detail, nothing else.
	pcall(hooksecurefunc, AuctionHouseFrame, "SendBrowseQuery", function(_, ...)
		local ok, query = pcall(describeQuery, ...)
		query = ok and query or { failed = tostring(query) }
		-- Blizzard announces the search from inside SendBrowseQuery, so the search this
		-- query belongs to has just been started. If it was not (the Buy tab was hidden and
		-- heard nothing; seen in game 2026-12-03, where a query landed on an older
		-- favourites list), the query starts its own.
		if not (current and current.query == nil and startedAt and GetTime() - startedAt < 0.5) then
			startSearch()
		end
		if current then
			current.query = query
		end
	end)
	pcall(hooksecurefunc, browseFrame, "OnBrowseSearchStarted", function()
		pcall(startSearch)
	end)
	pcall(hooksecurefunc, browseFrame, "UpdateBrowseResults", function()
		if not current then
			pcall(startSearch)
		end
		queueCapture()
	end)
end

ns.RegisterEvents()
