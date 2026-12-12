local mod = get_mod("Many Mission Terminal")
local JWTTicketUtils = require("scripts/multiplayer/utilities/jwt_ticket_utils")
local MissionTemplates = require("scripts/settings/mission/mission_templates")
local PartyConstants = require("scripts/settings/network/party_constants")

local DECIDE_TIMEOUT = 4
local REQUEUE_DELAY = 1.5
local REQUEUE_LIMIT = 8
local ROTATE_CANCEL_WINDOW = 2
local ROTATE_REQUEUE_TIMEOUT = 5

local function log(...)
	if mod.debug_logging then
		mod:info(...)
	end
end

local Intercept = {}

local is_excluded_fn
local has_exclusions_fn
local skip_backfill_fn
local skip_solo_fn
local event_only_fn
local forever_fn
local squad_exempt_fn
local notify_skips_fn
local installed = false
local session_id
local decision
local deadline
local reject_reason
local reject_detail
local queue_code
local queue_private
local queue_reef
local requeue_at
local requeue_count = 0
local stop_after_leave = false
local unarmed_session
local rejected_sessions = {}
local rotation_fn
local reef_list = {}
local reef_index = 1
local reef_generation = 0
local search_started_at
local seen_matchmaking = false
local last_cancel_at
local own_requeue = false
local rotate_in_flight = false
local rotate_requeue_deadline
local last_rotate_at
local pending_cancel_notice
local pending_cancel_at
local show_region_fn
local reef_pings = {}
local display_reef
local holding = false
local restart_cycle = false
local display_code

local function now()
	return Managers.time and Managers.time:time("main") or 0
end

local function rotation_settings()
	if rotation_fn == nil then
		return false
	end

	return rotation_fn()
end

local function reef_label(reef)
	local mappings = require("scripts/settings/backend/region_localization")
	local key = mappings[reef]

	return key and Localize(key) or tostring(reef)
end

local function clear_rotation()
	table.clear(reef_list)

	reef_index = 1
	reef_generation = reef_generation + 1
	search_started_at = nil
	seen_matchmaking = false
	rotate_in_flight = false
	rotate_requeue_deadline = nil
	holding = false
	restart_cycle = false
end

local function load_reef_pings(on_loaded)
	local data_service = Managers.data_service
	local region_latency = data_service and data_service.region_latency

	if not region_latency then
		return
	end

	region_latency:get_region_latencies():next(function (region_latencies)
		if type(region_latencies) ~= "table" then
			return
		end

		local best = {}

		for i = 1, #region_latencies do
			local entry = region_latencies[i]
			local latency = entry.latency
			local reefs = entry.reefs

			if type(latency) == "number" and latency >= 0 and type(reefs) == "table" then
				for j = 1, #reefs do
					local name = reefs[j]

					if not best[name] or latency < best[name] then
						best[name] = latency
					end
				end
			end
		end

		reef_pings = best

		if on_loaded then
			on_loaded(best)
		end
	end):catch(function ()
		log("intercept:region latencies unavailable")
	end)
end

local function build_reef_list(first_reef, max_ping)
	clear_rotation()

	reef_list[1] = first_reef

	local generation = reef_generation

	load_reef_pings(function (best)
		if generation ~= reef_generation then
			return
		end

		local names = {}

		for name, latency in pairs(best) do
			if name ~= first_reef and latency <= max_ping then
				names[#names + 1] = name
			end
		end

		table.sort(names, function (a, b)
			if best[a] ~= best[b] then
				return best[a] < best[b]
			end

			return a < b
		end)

		for i = 1, #names do
			reef_list[#reef_list + 1] = names[i]
		end
	end)
end

local function region_suffix()
	if not display_reef or display_reef == "" then
		return nil
	end

	local pi = Managers.party_immaterium
	local game_state = pi and pi:party_game_state()
	local params = game_state and game_state.params

	if not params or params.backend_mission_id ~= display_code then
		return nil
	end

	local ping = reef_pings[display_reef]

	if ping then
		return string.format(" - %s (%d ms)", reef_label(display_reef), ping)
	end

	return " - " .. reef_label(display_reef)
end

local function party()
	return Managers.party_immaterium
end

local function current_session_id()
	local pi = party()

	return pi and pi:current_game_session_id()
end

local function in_squad()
	local pi = party()

	return pi ~= nil and pi:num_other_members() > 0
end

local function is_quickplay()
	local pi = party()
	local game_state = pi and pi:party_game_state()
	local params = game_state and game_state.params
	local qp = params and params.qp

	if qp == true or qp == "true" then
		return true
	end

	local code = params and params.backend_mission_id

	return type(code) == "string" and string.sub(code, 1, 3) == "qp:"
end

local function clear_session()
	session_id = nil
	decision = nil
	deadline = nil
	reject_reason = nil
	reject_detail = nil
end

local function armed()
	if not queue_code then
		return false
	end

	if not is_quickplay() then
		return false
	end

	if squad_exempt_fn ~= nil and squad_exempt_fn() and in_squad() then
		return false
	end

	if skip_backfill_fn and skip_backfill_fn() then
		return true
	end

	if skip_solo_fn and skip_solo_fn() then
		return true
	end

	if event_only_fn and event_only_fn() then
		return true
	end

	if forever_fn and forever_fn() then
		return true
	end

	return is_excluded_fn ~= nil and has_exclusions_fn ~= nil and has_exclusions_fn()
end

local function mission_label(mission)
	local template = mission and mission.map and MissionTemplates[mission.map]

	if template and template.mission_name then
		return Localize(template.mission_name)
	end

	return mission and tostring(mission.map) or "?"
end

local function join_unchecked(why)
	decision = "join"

	log("intercept:%s, joining unchecked", why)

	if notify_skips_fn == nil or notify_skips_fn() then
		mod:notify(mod:localize("intercept_unchecked"))
	end
end

local function decide(sid)
	if rejected_sessions[sid] then
		decision = "reject"

		return
	end

	local backend = Managers.backend
	local interfaces = backend and backend.interfaces
	local gameplay_session = interfaces and interfaces.gameplay_session

	if not gameplay_session then
		decision = "join"

		return
	end

	gameplay_session:fetch_server_details(sid):next(function (body)
		if session_id ~= sid then
			return
		end

		local ticket = body and body.ticket

		if not ticket or ticket == "" then
			join_unchecked("empty ticket")

			return
		end

		local _, payload = JWTTicketUtils.decode_jwt_ticket(ticket)
		local settings = payload and payload.sessionSettings
		local mission = settings and settings.missionJson

		if not mission then
			join_unchecked("ticket carried no missionJson")

			return
		end

		local backfill_blocked = payload.backfill == true and skip_backfill_fn ~= nil and skip_backfill_fn()
		local event_blocked = event_only_fn ~= nil and event_only_fn() and mission.category ~= "event"
		local excluded, why, label = false, "no predicate", nil

		if is_excluded_fn then
			excluded, why, label = is_excluded_fn(mission)
		end

		local verdict = "JOIN"

		if backfill_blocked then
			verdict = "SKIP"
			why = "mission already in progress (backfill)"
			label = nil
		elseif event_blocked then
			verdict = "SKIP"
			why = "category " .. tostring(mission.category) .. " is not an event"
			label = nil
		elseif excluded then
			verdict = "SKIP"
		end

		local function finish(solo_blocked, others)
			if solo_blocked then
				verdict = "SKIP"
				why = "no other players in the session"
				label = nil
			elseif others then
				why = tostring(why) .. ", " .. tostring(others) .. " other players"
			end

			reject_detail = label

			log("intercept:%s %s [%s] backfill=%s - %s", verdict, tostring(mission.map),
				tostring(mission.circumstance), tostring(payload.backfill), tostring(why))

			if backfill_blocked or event_blocked or excluded or solo_blocked then
				rejected_sessions[sid] = mission_label(mission)
				reject_reason = backfill_blocked and "intercept_backfill"
					or event_blocked and "intercept_event_only"
					or excluded and "intercept_skipped"
					or "intercept_solo"
				decision = "reject"
			else
				decision = "join"
				requeue_count = 0
			end
		end

		local check_solo = verdict == "JOIN" and skip_solo_fn ~= nil and skip_solo_fn()

		if not check_solo then
			finish(false)

			return
		end

		gameplay_session:fetch(sid):next(function (data)
			if session_id ~= sid then
				return
			end

			local session = type(data) == "table" and data.session
			local participants = type(session) == "table" and session.participants

			if type(participants) ~= "table" then
				log("intercept:session record carried no participants, not checking for other players")
				finish(false)

				return
			end

			local count = 0

			for _ in pairs(participants) do
				count = count + 1
			end

			local pi = party()
			local own = 1 + (pi and pi:num_other_members() or 0)
			local others = count - own

			finish(others <= 0, others)
		end):catch(function ()
			if session_id ~= sid then
				return
			end

			log("intercept:session record fetch failed, not checking for other players")
			finish(false)
		end)
	end):catch(function (error_data)
		if session_id ~= sid then
			return
		end

		join_unchecked("fetch failed")

		if mod.debug_logging then
			mod:dump(error_data, "mmt_intercept_fetch_error", 2)
		end
	end)
end

local function cancel_quickest_auto_queue()
	local quickest = get_mod("quickest_play")

	if quickest and quickest:is_enabled() and type(quickest.cancel_auto_queue) == "function" then
		quickest.cancel_auto_queue()
	end
end

local function do_reject()
	local pi = party()

	if not pi then
		decision = "join"

		return false
	end

	if not queue_code then
		decision = "join"

		log("intercept:no captured queue code, joining rather than stranding")

		return false
	end

	local label = rejected_sessions[session_id] or "?"

	local search_forever = event_only_fn ~= nil and event_only_fn()
		or forever_fn ~= nil and forever_fn()

	if not search_forever and requeue_count >= REQUEUE_LIMIT and reject_reason == "intercept_solo" then
		cancel_quickest_auto_queue()
		mod:notify(mod:localize("intercept_solo_limit"))
		pi:leave_party()

		stop_after_leave = true
		requeue_at = now() + REQUEUE_DELAY

		clear_session()

		return true
	end

	if not search_forever and requeue_count >= REQUEUE_LIMIT then
		if notify_skips_fn == nil or notify_skips_fn() then
			mod:notify(mod:localize("intercept_limit"))
		end

		decision = "join"

		return false
	end

	cancel_quickest_auto_queue()

	requeue_count = requeue_count + 1

	if notify_skips_fn == nil or notify_skips_fn() then
		local text = string.gsub(mod:localize(reject_reason or "intercept_skipped"), "{mission}", label)

		mod:notify((string.gsub(text, "{why}", reject_detail or "?")))
	end
	pi:leave_party()

	requeue_at = now() + REQUEUE_DELAY

	clear_session()

	return true
end

local function update_rotation()
	if requeue_at then
		return
	end

	local pi = party()

	if not pi or not queue_code then
		return
	end

	local state = pi:current_state()

	if rotate_requeue_deadline then
		if state == PartyConstants.State.none then
			rotate_requeue_deadline = nil
			own_requeue = true

			pi:wanted_mission_selected(queue_code, queue_private, queue_reef)
		elseif now() > rotate_requeue_deadline then
			rotate_requeue_deadline = nil
		end

		return
	end

	if holding then
		if state == PartyConstants.State.matchmaking then
			local quickest = get_mod("quickest_play")

			if quickest and quickest._start_t then
				quickest._start_t = nil
			end
		end

		return
	end

	if not search_started_at or rotate_in_flight then
		return
	end

	if state ~= PartyConstants.State.matchmaking then
		if seen_matchmaking then
			search_started_at = nil
		end

		return
	end

	seen_matchmaking = true

	local enabled, _, dwell = rotation_settings()

	if not enabled or #reef_list < 2 or in_squad() or not is_quickplay() then
		return
	end

	if now() - search_started_at < dwell then
		return
	end

	local code = queue_code

	search_started_at = nil
	rotate_in_flight = true

	pi:cancel_matchmaking():next(function ()
		if not rotate_in_flight then
			return
		end

		rotate_in_flight = false

		if queue_code == code then
			rotate_requeue_deadline = now() + ROTATE_REQUEUE_TIMEOUT
		end
	end)
end

function Intercept.update()
	if pending_cancel_notice and now() >= pending_cancel_at then
		local notice = pending_cancel_notice

		pending_cancel_notice = nil

		notice()
	end

	update_rotation()

	if not requeue_at then
		return
	end

	if now() < requeue_at then
		return
	end

	local pi = party()
	local backend = Managers.backend

	if not pi or not backend or not backend:authenticated() then
		return
	end

	if pi:current_state() ~= PartyConstants.State.none then
		return
	end

	if stop_after_leave then
		Intercept.cancel()

		return
	end

	if not queue_code then
		requeue_at = nil

		return
	end

	requeue_at = nil
	own_requeue = true
	restart_cycle = true

	pi:wanted_mission_selected(queue_code, queue_private, queue_reef)
end

function Intercept.cancel()
	requeue_at = nil
	stop_after_leave = false
	queue_code = nil
	queue_private = nil
	queue_reef = nil
	requeue_count = 0
	unarmed_session = nil
	last_cancel_at = nil
	own_requeue = false
	last_rotate_at = nil
	pending_cancel_notice = nil
	display_reef = nil
	display_code = nil

	table.clear(rejected_sessions)
	clear_rotation()
	clear_session()
end

function Intercept.debug_state()
	return {
		armed = armed(),
		quickplay = is_quickplay(),
		queue_code = queue_code,
		queue_private = queue_private,
		queue_reef = queue_reef,
		session_id = session_id,
		decision = decision,
		reject_reason = reject_reason,
		reject_detail = reject_detail,
		deadline_in = deadline and deadline - now() or nil,
		requeue_in = requeue_at and requeue_at - now() or nil,
		requeue_count = requeue_count,
		rotation = rotation_settings(),
		reef_list = reef_list,
		reef_index = reef_index,
		rotate_in = search_started_at and select(3, rotation_settings())
			and select(3, rotation_settings()) - (now() - search_started_at) or nil,
		rotate_in_flight = rotate_in_flight,
		holding = holding,
		rejected_sessions = rejected_sessions,
		has_exclusions = has_exclusions_fn ~= nil and has_exclusions_fn(),
		skip_backfill = skip_backfill_fn ~= nil and skip_backfill_fn(),
		skip_solo = skip_solo_fn ~= nil and skip_solo_fn(),
		event_only = event_only_fn ~= nil and event_only_fn(),
		follow_filters = forever_fn ~= nil and forever_fn(),
		squad_exempt = squad_exempt_fn ~= nil and squad_exempt_fn(),
		in_squad = in_squad(),
		notify_skips = notify_skips_fn ~= nil and notify_skips_fn(),
		installed = installed,
	}
end

function Intercept.install(opts)
	is_excluded_fn = opts.predicate
	has_exclusions_fn = opts.has_exclusions
	skip_backfill_fn = opts.skip_backfill
	skip_solo_fn = opts.skip_solo
	event_only_fn = opts.event_only
	forever_fn = opts.search_forever
	squad_exempt_fn = opts.squad_exempt
	notify_skips_fn = opts.notify_skips
	rotation_fn = opts.rotation
	show_region_fn = opts.show_region

	if installed then
		return
	end

	installed = true

	mod:hook(CLASS.PartyImmateriumManager, "wanted_mission_selected", function (func, self, backend_mission_id, private_session, reef)
		local t = now()
		local is_requeue = own_requeue or (last_cancel_at ~= nil and t - last_cancel_at < ROTATE_CANCEL_WINDOW)

		own_requeue = false

		if type(backend_mission_id) == "string" and string.sub(backend_mission_id, 1, 3) == "qp:" then
			local enabled, max_ping = rotation_settings()

			is_requeue = is_requeue and queue_code == backend_mission_id

			if not enabled or in_squad() then
				clear_rotation()
			elseif not is_requeue then
				build_reef_list(reef, max_ping)
			elseif #reef_list > 1 then
				local was_holding = holding

				if restart_cycle then
					reef_index = 1
					holding = false
				elseif not holding then
					reef_index = reef_index % #reef_list + 1

					if reef_index == 1 and select(4, rotation_settings()) then
						holding = true
					end
				end

				reef = reef_list[reef_index]
				last_rotate_at = t
				pending_cancel_notice = nil

				if not was_holding and (notify_skips_fn == nil or notify_skips_fn()) then
					local key = holding and "intercept_region_hold" or "intercept_region"

					mod:notify((string.gsub(mod:localize(key), "{region}", reef_label(reef))))
				end
			end

			restart_cycle = false
			queue_code = backend_mission_id
			queue_private = private_session
			queue_reef = reef
			search_started_at = t
			seen_matchmaking = false
			rotate_in_flight = false
			rotate_requeue_deadline = nil
		else
			clear_rotation()
		end

		display_reef = reef
		display_code = backend_mission_id

		if next(reef_pings) == nil then
			load_reef_pings()
		end

		return func(self, backend_mission_id, private_session, reef)
	end)

	mod:hook_safe(CLASS.PartyImmateriumManager, "cancel_matchmaking", function ()
		last_cancel_at = now()
		search_started_at = nil
	end)

	mod:hook(CLASS.PartyImmateriumManager, "_mission_matchmaking_aborted", function (func, self, reason)
		if reason ~= "CANCELLED" or #reef_list < 2 or not rotation_settings() then
			return func(self, reason)
		end

		local t = now()

		if rotate_in_flight or rotate_requeue_deadline or (last_rotate_at ~= nil and t - last_rotate_at < ROTATE_CANCEL_WINDOW) then
			return
		end

		pending_cancel_at = t + ROTATE_CANCEL_WINDOW
		pending_cancel_notice = function ()
			func(self, reason)
		end
	end)

	mod:hook(CLASS.MatchmakingNotificationHandler, "_create_or_update_notification", function (func, self, texts)
		if type(texts) == "table" and type(texts[2]) == "string" and (show_region_fn == nil or show_region_fn()) then
			local suffix = region_suffix()

			if suffix then
				texts[2] = texts[2] .. suffix
			end
		end

		return func(self, texts)
	end)

	mod:hook(CLASS.MechanismHub, "_retry_join", function (func, self, ...)
		if requeue_at then
			return
		end

		if not armed() then
			local skipped_sid = current_session_id()

			if skipped_sid and skipped_sid ~= unarmed_session then
				unarmed_session = skipped_sid

				log("intercept:not armed for %s (qp=%s queue_code=%s exclusions=%s backfill_opt=%s)",
					tostring(skipped_sid), tostring(is_quickplay()), tostring(queue_code),
					tostring(has_exclusions_fn ~= nil and has_exclusions_fn()),
					tostring(skip_backfill_fn ~= nil and skip_backfill_fn()))
			end

			return func(self, ...)
		end

		local sid = current_session_id()

		if not sid then
			return func(self, ...)
		end

		if sid ~= session_id then
			clear_session()

			session_id = sid
			deadline = now() + DECIDE_TIMEOUT

			log("intercept:evaluating session %s", tostring(sid))
			decide(sid)

			return
		end

		if decision == "join" then
			queue_code = nil
			queue_private = nil
			queue_reef = nil

			return func(self, ...)
		end
	end)

	mod:hook(CLASS.StateMainMenu, "_show_reconnect_popup", function (func, self, ...)
		if requeue_at then
			return
		end

		if not armed() then
			return func(self, ...)
		end

		local sid = current_session_id()

		if not sid then
			return func(self, ...)
		end

		if sid ~= session_id then
			clear_session()

			session_id = sid
			deadline = now() + DECIDE_TIMEOUT

			log("intercept:evaluating session %s (character select)", tostring(sid))
			decide(sid)

			return
		end

		if decision == "reject" then
			if not do_reject() then
				return func(self, ...)
			end

			return
		end

		if decision == "join" or (deadline and now() > deadline) then
			decision = "join"
			queue_code = nil
			queue_private = nil
			queue_reef = nil

			if type(self._rejoin_game) == "function" then
				self._reconnect_popup_id = nil
				self._reconnect_pressed = true

				self:_rejoin_game()

				return
			end

			return func(self, ...)
		end
	end)

	mod:hook(CLASS.MechanismHub, "_show_retry_popup", function (func, self, ...)
		if requeue_at then
			return
		end

		if not armed() or session_id == nil then
			return func(self, ...)
		end

		if decision == "reject" then
			if not do_reject() then
				self:_retry_join()
			end

			return
		end

		if decision == "join" or (deadline and now() > deadline) then
			decision = "join"

			self:_retry_join()
		end
	end)
end

return Intercept
