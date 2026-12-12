local mod = get_mod("Many Mission Terminal")
local MissionTemplates = require("scripts/settings/mission/mission_templates")
local CircumstanceTemplates = require("scripts/settings/circumstance/circumstance_templates")

local C = mod:io_dofile("Many Mission Terminal/scripts/mods/Many Mission Terminal/modules/constants")
local Missions = mod:io_dofile("Many Mission Terminal/scripts/mods/Many Mission Terminal/modules/missions/core")

local FILTER_CATEGORIES = C.FILTER_CATEGORIES
local FILTER_CONDITIONS = C.FILTER_CONDITIONS
local EXCLUDE_SIDES = C.EXCLUDE_SIDES
local map_display_name = Missions.map_display_name
local mission_is_live = Missions.mission_is_live
local side_display_name = Missions.side_display_name

local Filters = {}

local filter_state
local exclusion_state
local exclusion_total
local conditions_by_circumstance
local skip_backfill
local skip_solo
local event_only
local follow_filters
local squad_exempt
local event_pool
local event_notice

local function filters()
	if not filter_state then
		local stored = mod:get("_filters")

		filter_state = type(stored) == "table" and stored or {}
	end

	return filter_state
end

local function filter_default(group, key)
	if group == "match" then
		return false
	end

	if group == "category" then
		for i = 1, #FILTER_CATEGORIES do
			if FILTER_CATEGORIES[i].key == key then
				return not FILTER_CATEGORIES[i].off_by_default
			end
		end
	end

	return true
end

local function prune_exclusions(state)
	local known_condition = {}

	for i = 1, #FILTER_CONDITIONS do
		known_condition[FILTER_CONDITIONS[i].key] = true
	end

	local known_announcer = {}
	local announcers = Missions.announcers()

	for i = 1, #announcers do
		known_announcer[announcers[i].key] = true
	end

	local known_side = {}

	for i = 1, #EXCLUDE_SIDES do
		known_side[EXCLUDE_SIDES[i]] = true
	end

	local known_type = {}
	local types = Missions.mission_types()

	for i = 1, #types do
		known_type[types[i].key] = true
	end

	local dropped = 0

	for group, entries in pairs(state) do
		if group ~= "condition" and group ~= "map" and group ~= "announcer" and group ~= "side" and group ~= "type" then
			state[group] = nil
			dropped = dropped + 1
		else
			for key in pairs(entries) do
				local valid = group == "condition" and known_condition[key]
					or group == "map" and MissionTemplates[key]
					or group == "announcer" and known_announcer[key]
					or group == "side" and known_side[key]
					or group == "type" and known_type[key]

				if not valid then
					entries[key] = nil
					dropped = dropped + 1
				end
			end
		end
	end

	if dropped > 0 then
		mod:set("_exclusions", state, false)
	end

	return state
end

local function exclusions()
	if not exclusion_state then
		local stored = mod:get("_exclusions")

		exclusion_state = prune_exclusions(type(stored) == "table" and stored or {})
	end

	return exclusion_state
end

local function condition_label(key)
	for i = 1, #FILTER_CONDITIONS do
		if FILTER_CONDITIONS[i].key == key then
			return mod:localize(FILTER_CONDITIONS[i].mod_loc)
		end
	end

	return key
end

function Filters.enabled(group, key)
	local group_state = filters()[group]
	local value = group_state and group_state[key]

	if value == nil then
		return filter_default(group, key)
	end

	return value == true
end

function Filters.set(group, key, value)
	local state = filters()

	state[group] = state[group] or {}
	state[group][key] = value

	mod:set("_filters", state, false)
end

function Filters.exclusion_enabled(group, key)
	if key == nil then
		return false
	end

	local group_state = exclusions()[group]

	return group_state ~= nil and group_state[key] == true
end

function Filters.set_exclusion(group, key, value)
	local state = exclusions()

	state[group] = state[group] or {}

	if value == true then
		state[group][key] = true
	else
		state[group][key] = nil
	end

	mod:set("_exclusions", state, false)

	exclusion_total = nil
end

function Filters.exclusion_count()
	if not exclusion_total then
		local n = 0

		for _, group_state in pairs(exclusions()) do
			for _, value in pairs(group_state) do
				if value == true then
					n = n + 1
				end
			end
		end

		exclusion_total = n
	end

	return exclusion_total
end

function Filters.row_enabled(row)
	if row.exclusion then
		return Filters.exclusion_enabled(row.group, row.key)
	end

	return Filters.enabled(row.group, row.key)
end

function Filters.conditions_for_circumstance(circumstance)
	if not conditions_by_circumstance then
		conditions_by_circumstance = {}

		local key_by_mutator = {}

		for i = 1, #FILTER_CONDITIONS do
			local condition = FILTER_CONDITIONS[i]

			for j = 1, #condition.mutators do
				key_by_mutator[condition.mutators[j]] = condition.key
			end
		end

		for name, template in pairs(CircumstanceTemplates) do
			local mutators = template.mutators

			if mutators then
				local found

				for j = 1, #mutators do
					local key = key_by_mutator[mutators[j]]

					if key then
						found = found or {}
						found[key] = true
					end
				end

				conditions_by_circumstance[name] = found
			end
		end
	end

	return circumstance and conditions_by_circumstance[circumstance]
end

function Filters.mission_excluded(mission)
	if Filters.follow_filters() and not Filters.passes_board(mission, true) then
		return true, "fails the board filters", mod:localize("intercept_why_filters")
	end

	if Filters.exclusion_count() == 0 then
		return false, "no exclusions set"
	end

	if Filters.exclusion_enabled("map", mission.map) then
		return true, "map " .. tostring(mission.map), map_display_name(mission.map)
	end

	local mission_type = Missions.mission_type(mission.map)

	if mission_type and Filters.exclusion_enabled("type", mission_type) then
		return true, "type " .. tostring(mission_type), Missions.mission_type_name(mission_type)
	end

	local side = mission.side_mission or mission.sideMission

	if side and Filters.exclusion_enabled("side", side) then
		return true, "side " .. tostring(side), side_display_name(side)
	end

	local voices, giver = Missions.mission_voice_keys(mission)

	if giver and Filters.exclusion_enabled("announcer", giver) then
		return true, "announcer " .. tostring(Missions.mission_giver(mission)), Localize(giver)
	end

	local supporting = {}

	for key in pairs(voices) do
		if key ~= giver and Filters.exclusion_enabled("announcer", key) then
			supporting[#supporting + 1] = key
		end
	end

	if #supporting > 0 then
		table.sort(supporting)

		return true, "supporting voice " .. supporting[1], Localize(supporting[1])
	end

	local conditions = Filters.conditions_for_circumstance(mission.circumstance)

	if not conditions then
		return false, "circumstance " .. tostring(mission.circumstance) .. " maps to no tracked condition"
	end

	local candidates = {}

	for key in pairs(conditions) do
		if Filters.exclusion_enabled("condition", key) then
			return true, "condition " .. key, condition_label(key)
		end

		candidates[#candidates + 1] = key
	end

	table.sort(candidates)

	return false, "none of [" .. table.concat(candidates, ",") .. "] are excluded"
end

function Filters.skip_backfill()
	if skip_backfill == nil then
		skip_backfill = mod:get("_skip_backfill") == true
	end

	return skip_backfill
end

function Filters.event_only()
	if event_only == nil then
		event_only = mod:get("_event_only") == true
	end

	return event_only
end

function Filters.set_event_only(value)
	event_only = value == true
	event_notice = false

	mod:set("_event_only", event_only, false)
end

function Filters.event_pool()
	return event_pool
end

function Filters.scan_event_pool(logic)
	local mission_data = logic and logic._mission_data
	local page = logic and logic:get_current_page()
	local page_filter = page and page.filter and {
		page.filter,
	}

	if not mission_data or not page_filter then
		return
	end

	local count = 0

	for i = 1, #mission_data do
		local mission = mission_data[i]

		if mission.category == "event" and logic:_mission_passes_all_filters(mission, page_filter) then
			count = count + 1
		end
	end

	if count ~= event_pool then
		event_pool = count
		event_notice = false
	end
end

function Filters.event_only_active()
	return Filters.event_only() and (event_pool == nil or event_pool > 0)
end

function Filters.event_notice_due()
	if not Filters.event_only() or event_notice or event_pool == nil or event_pool > 0 then
		return false
	end

	event_notice = true

	return true
end

function Filters.follow_filters()
	if follow_filters == nil then
		follow_filters = mod:get("_follow_filters") == true
	end

	return follow_filters
end

function Filters.set_follow_filters(value)
	follow_filters = value == true

	mod:set("_follow_filters", follow_filters, false)
end

function Filters.squad_exempt()
	if squad_exempt == nil then
		squad_exempt = mod:get("_squad_exempt") ~= false
	end

	return squad_exempt
end

function Filters.set_squad_exempt(value)
	squad_exempt = value == true

	mod:set("_squad_exempt", squad_exempt, false)
end

function Filters.skip_solo()
	if skip_solo == nil then
		skip_solo = mod:get("_skip_solo") == true
	end

	return skip_solo
end

function Filters.set_skip_backfill(value)
	skip_backfill = value == true

	mod:set("_skip_backfill", skip_backfill, false)
end

function Filters.set_skip_solo(value)
	skip_solo = value == true

	mod:set("_skip_solo", skip_solo, false)
end

function Filters.passes(mission)
	if Filters.mission_excluded(mission) then
		return false
	end

	return Filters.passes_board(mission)
end

function Filters.passes_board(mission, ignore_state)
	if not Filters.enabled("category", mission.category) then
		return false
	end

	local mission_type = Missions.mission_type(mission.map)

	if mission_type and not Filters.enabled("type", mission_type) then
		return false
	end

	local conditions = Filters.conditions_for_circumstance(mission.circumstance)

	if Filters.enabled("match", "any") then
		local any_ticked = false

		for i = 1, #FILTER_CONDITIONS do
			if Filters.enabled("condition", FILTER_CONDITIONS[i].key) then
				any_ticked = true
				break
			end
		end

		local matched = not any_ticked

		if conditions and not matched then
			for key in pairs(conditions) do
				if Filters.enabled("condition", key) then
					matched = true
					break
				end
			end
		end

		if not matched then
			return false
		end
	elseif conditions then
		for key in pairs(conditions) do
			if not Filters.enabled("condition", key) then
				return false
			end
		end
	end

	local side = mission.side_mission or mission.sideMission

	if side and not Filters.enabled("side", side) then
		return false
	end

	if not ignore_state and not Filters.enabled("state", "expired") and not mission_is_live(mission) then
		return false
	end

	return true
end

return Filters
