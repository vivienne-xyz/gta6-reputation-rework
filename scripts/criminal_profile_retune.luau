--!strict
-- Criminal Profile Retune (GTA VI 1.0.2.1 / VISE Luau)
-- Reworks how kills and incapacitations affect Jason & Lucia's Criminal Profile:
--   * Gangs / Cartels / Hostile Criminals : +1 rep (regardless of kill method, including downed)
--   * Armed non-enemy / non-law NPCs      :  0 rep (neutral self-defense)
--   * Security Guards                     : -2 rep on kill (0 on incapacitation)
--   * Police / SWAT / Military / EMS      : -5 rep on kill (-7 on execution-style kill while downed)
--                                           Halved during active missions (-2.5 / -3.5)
--                                           0 rep on incapacitation (kneecapping, tazing, melee KO)
--   * Unarmed Civilians                   : Vanilla handling (kills and incapacitations)
--
-- HUD:
--   * Floating color-coded delta popup above the right-side Criminal Profile icon.
--   * Press F7 to toggle the optional top-left debug telemetry bar (off by default).

-- ---------------------------------------------------------------------------
-- Configuration
-- ---------------------------------------------------------------------------
local ENABLE_RETUNE = true
local SHOW_DELTA_POPUP = true          -- floating gain/loss number above right-side profile icon
local SHOW_DEBUG_HUD = false           -- optional top-left telemetry bar (toggle in-game with F7)
local LOG_EVENTS = true                -- log kill classifications & retunes to vise.log

-- Right-side floating delta popup position (normalized 0..1 screen coords)
local POPUP_X_NORM = 0.905
local POPUP_Y_NORM = 0.44
local POPUP_DURATION_S = 2.6

-- Direction of PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_VALUE (verified: higher = more Professional)
local HIGHER_IS_BETTER = true

-- Reputation deltas
local BAD_GUY_KILL_BONUS = 1.0         -- +1 for gangs/cartels/hostile criminals (any method)
local SECURITY_KILL_DELTA = -2.0       -- -2 for security guards (0 if incapacitated)
local LAW_KILL_PENALTY = 5.0           -- -5 base for police/SWAT/military/first responders
local LAW_EXECUTION_EXTRA = 2.0        -- +2 extra penalty (-7 total) for executing a downed law/EMS unit
local MISSION_LAW_MULTIPLIER = 0.5     -- halve law-unit kill penalty during missions (-2.5 / -3.5)

-- ---------------------------------------------------------------------------
-- Story Character & Faction Hash Tables
-- ---------------------------------------------------------------------------
local PERSCHAR_JASON = 0x072B3FF4
local PERSCHAR_LUCIA = 0xD058819F
local STORY_JASON = 0x257E5BAC         -- vise.joaat("JASON")
local STORY_LUCIA = 0x2FE5AF54         -- vise.joaat("LUCIA")

local BAD_GUY_NAMES: { string } = {
    "CARTEL",
    "AMBIENT_GANG_LOST",
    "AMBIENT_GANG_MEXICAN",
    "AMBIENT_GANG_FAMILY",
    "AMBIENT_GANG_BALLAS",
    "AMBIENT_GANG_MARABUNTE",
    "AMBIENT_GANG_CULT",
    "AMBIENT_GANG_SALVA",
    "AMBIENT_GANG_WEICHENG",
    "AMBIENT_GANG_HILLBILLY",
    "GANG_1",
    "GANG_2",
    "GANG_3",
    "GANG_4",
    "GANG_5",
    "GANG_6",
    "GANG_7",
    "GANG_8",
    "GANG_9",
    "GANG_10",
    "HATES_PLAYER",
    "CRIMINAL",
    "DRUG_DEALER",
    "MERCENARY",
    "MERRYWEATHER",
    "BIKER",
    "MAFIA",
    "MOB",
    "SYNDICATE",
    "SMUGGLER",
    "CULT",
    "PIRATE",
}

local SECURITY_NAMES: { string } = {
    "SECURITY_GUARD",
    "PRIVATE_SECURITY",
    "BOUNCER",
    "ARMORED_CAR_GUARD",
    "GUARD",
}

local LAW_NAMES: { string } = {
    "COP",
    "SWAT",
    "ARMY",
    "MILITARY",
    "NATIONAL_GUARD",
    "NOOSE",
    "FIB",
    "IAA",
    "PRISON_GUARD",
    "CORRECTIONS",
    "COAST_GUARD",
    "LAW",
    "POLICE",
    "VCPD",
    "SHERIFF",
    "DEPUTY",
    "STATE_TROOPER",
    "HIGHWAY_PATROL",
    "US_MARSHALS",
    "PARK_RANGER",
    -- First responders
    "MEDIC",
    "PARAMEDIC",
    "EMS",
    "AMBULANCE",
    "FIREMAN",
    "FIREFIGHTER",
    "FIRST_RESPONDER",
}

local EXTRA_BAD_GUY_HASHES: { [number]: boolean } = {
    [0x35ABD691] = true, -- Observed Leonida gang members
}

local EXTRA_SECURITY_HASHES: { [number]: boolean } = {}
local EXTRA_LAW_HASHES: { [number]: boolean } = {
    [0xA49E591C] = true, -- COP
    [0xAD7B8C13] = true, -- SWAT
}

local BAD_GUY_HASHES: { [number]: boolean } = {}
local SECURITY_HASHES: { [number]: boolean } = {}
local LAW_HASHES: { [number]: boolean } = {}

for _, name in ipairs(BAD_GUY_NAMES) do BAD_GUY_HASHES[vise.joaat(name)] = true end
for h, v in pairs(EXTRA_BAD_GUY_HASHES) do if v then BAD_GUY_HASHES[h] = true end end

for _, name in ipairs(SECURITY_NAMES) do SECURITY_HASHES[vise.joaat(name)] = true end
for h, v in pairs(EXTRA_SECURITY_HASHES) do if v then SECURITY_HASHES[h] = true end end

for _, name in ipairs(LAW_NAMES) do LAW_HASHES[vise.joaat(name)] = true end
for h, v in pairs(EXTRA_LAW_HASHES) do if v then LAW_HASHES[h] = true end end

local WEAPON_UNARMED = vise.joaat("WEAPON_UNARMED")

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------
type PedCategory = "bad_guy" | "law" | "security" | "armed_neutral" | "civilian"

type TrackedPed = {
    rel_hash: number,
    law_faction: number,
    was_armed: boolean,
    was_incap: boolean,
    is_mission_ped: boolean,
    handled_death: boolean,
    last_seen_s: number,
}

type DeltaPopup = {
    text: string,
    subtext: string,
    r: number,
    g: number,
    b: number,
    created_s: number,
    combo: number,
    last_label: string,
}

type PendingKill = {
    category: PedCategory,
    rel_hash: number,
    good_delta: number,
    baseline_val: number,
    expires_s: number,
}

local tracked_peds: { [string]: TrackedPed } = {}
local pending_kills: { PendingKill } = {}
local elapsed_s = 0.0
local last_prune_s = 0.0

local active_char_hash = 0
local resolved_story_hash: number? = nil

local last_temp_val: number? = nil
local cur_temp_val: number? = nil
local cur_temp_level: number? = nil
local cur_temp_cond: number? = nil
local last_summary = "Ready"
local active_popup: DeltaPopup? = nil

-- Recent vanilla temperament shift buffer (absorbs pre-death / incapacitation drops
-- that the game applies a split-second before IS_ENTITY_DEAD flips true).
local recent_vanilla_delta = 0.0
local recent_vanilla_time_s = -999.0

local nearby_buf = buffer.create(16 + 32 * 16)

local function log_msg(msg: string)
    last_summary = msg
    if LOG_EVENTS then
        vise.log("[criminal_profile] " .. msg)
    end
end

local function format_delta(v: number): string
    if math.abs(v) < 0.001 then
        return "0"
    end
    local is_int = math.abs(v - math.floor(v + 0.5)) < 0.01
    if is_int then
        local n = math.floor(v + 0.5)
        return if n > 0 then ("+" .. tostring(n)) else tostring(n)
    end
    return if v > 0 then string.format("+%.1f", v) else string.format("%.1f", v)
end

local function show_delta_popup(good_delta: number, label: string)
    if not SHOW_DELTA_POPUP then
        return
    end
    local text = format_delta(good_delta)
    local r, g, b = 0.78, 0.82, 0.88
    if good_delta > 0.001 then
        r, g, b = 0.35, 0.92, 0.45
    elseif good_delta < -0.001 then
        r, g, b = 0.96, 0.32, 0.32
    end
    local combo = 1
    if active_popup ~= nil and active_popup.last_label == label and (elapsed_s - active_popup.created_s) < 1.8 then
        combo = active_popup.combo + 1
    end
    active_popup = {
        text = text,
        subtext = if combo > 1 then (label .. " x" .. tostring(combo)) else label,
        r = r,
        g = g,
        b = b,
        created_s = elapsed_s,
        combo = combo,
        last_label = label,
    }
end

local function signed_delta(positive_good: number): number
    return if HIGHER_IS_BETTER then positive_good else -positive_good
end

local function resolve_story_char_hash(perschar_hash: number): number?
    if perschar_hash == PERSCHAR_JASON then
        return STORY_JASON
    elseif perschar_hash == PERSCHAR_LUCIA then
        return STORY_LUCIA
    end
    return nil
end

local function read_temperament(char_hash: number): (number?, number?, number?)
    local key = resolve_story_char_hash(char_hash)
    resolved_story_hash = key
    if key == nil then
        return nil, nil, nil
    end

    local val: number? = nil
    local lvl: number? = nil
    local cond: number? = nil

    local ok_v, v = pcall(vise.native.call, "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_VALUE", "u32->f32", key)
    if ok_v and type(v) == "number" then val = v end
    local ok_l, l = pcall(vise.native.call, "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_LEVEL", "u32->i32", key)
    if ok_l and type(l) == "number" then lvl = l end
    local ok_c, c = pcall(vise.native.call, "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_CONDITION", "u32->i32", key)
    if ok_c and type(c) == "number" then cond = c end

    return val, lvl, cond
end

local function write_temperament(new_val: number): (boolean, number)
    local clamped = math.clamp(new_val, -100.0, 100.0)
    if not ENABLE_RETUNE or resolved_story_hash == nil then
        return false, clamped
    end
    local ok = pcall(vise.native.call, "PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_VALUE", "u32,f32->", resolved_story_hash, clamped)
    return ok, clamped
end

local function is_mission_active(ped_is_mission: boolean): boolean
    if ped_is_mission then
        return true
    end
    local ok_mi, active = pcall(vise.native.call, "INVENTORY::_CHECK_MISSION_INVENTORY_ACTIVE", "->b")
    return ok_mi and active == true
end

local function is_ped_armed(ped: string): boolean
    local wbuf = buffer.create(8)
    local ok, has_w = pcall(vise.native.call, "WEAPON::GET_CURRENT_PED_WEAPON", "h,buf,b->b", ped, wbuf, true)
    if ok and has_w == true then
        local whash = buffer.readu32(wbuf, 0)
        return whash ~= 0 and whash ~= WEAPON_UNARMED
    end
    return false
end

local function is_ped_incapacitated(ped: string): boolean
    local ok1, inc1 = pcall(vise.native.call, "PED::IS_PED_INCAPACITATED", "h->b", ped)
    if ok1 and inc1 == true then return true end
    local ok2, inc2 = pcall(vise.native.call, "PED::_IS_INCAPACITATED", "h->b", ped)
    return ok2 and inc2 == true
end

local function read_law_faction(ped: string): number
    local ok, fac = pcall(vise.native.call, "LAW::_GET_LAW_FACTION_OF_PED", "h->u32", ped)
    if ok and type(fac) == "number" then
        return fac
    end
    return 0
end

local function classify_ped(rel_hash: number, law_faction: number, was_armed: boolean, hostile_to_player: boolean): PedCategory
    if law_faction ~= 0 or LAW_HASHES[rel_hash] then
        return "law"
    end
    if BAD_GUY_HASHES[rel_hash] or hostile_to_player then
        return "bad_guy"
    end
    if SECURITY_HASHES[rel_hash] then
        return "security"
    end
    if was_armed then
        return "armed_neutral"
    end
    return "civilian"
end

local function observe_ped(h: string, player_ped: string)
    if h == player_ped or not vise.native.handle_valid(h) then
        return
    end
    local ok_ex, exists = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", h)
    if not ok_ex or exists ~= true then
        return
    end
    local ok_hum, is_hum = pcall(vise.native.call, "PED::IS_PED_HUMAN", "h->b", h)
    if not ok_hum or is_hum ~= true then
        return
    end

    local entry = tracked_peds[h]
    if entry == nil then
        local ok_rel, rel = pcall(vise.native.call, "PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", h)
        local ok_m, is_m = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", h)
        entry = {
            rel_hash = if ok_rel and type(rel) == "number" then rel else 0,
            law_faction = read_law_faction(h),
            was_armed = is_ped_armed(h),
            was_incap = is_ped_incapacitated(h),
            is_mission_ped = (ok_m and is_m == true),
            handled_death = false,
            last_seen_s = elapsed_s,
        }
        tracked_peds[h] = entry
    else
        entry.last_seen_s = elapsed_s
        if not entry.handled_death then
            local ok_d, dead = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", h)
            if not (ok_d and dead == true) then
                if is_ped_armed(h) then entry.was_armed = true end
                if is_ped_incapacitated(h) then entry.was_incap = true end
            end
        end
    end
end

local function collect_candidate_peds(player_ped: string)
    local ok_pid, pid = pcall(vise.native.call, "PLAYER::PLAYER_ID", "->u64")
    if ok_pid and pid ~= nil then
        local aim_buf = buffer.create(16)
        local ok_aim, is_aim = pcall(vise.native.call, "PLAYER::GET_ENTITY_PLAYER_IS_FREE_AIMING_AT", "u64,buf->b", pid, aim_buf)
        if ok_aim and is_aim == true then
            observe_ped(buffer.readstring(aim_buf, 0, 16), player_ped)
        end
        local tgt_buf = buffer.create(16)
        local ok_tgt, has_tgt = pcall(vise.native.call, "PLAYER::GET_PLAYER_TARGET_ENTITY", "u64,buf->b", pid, tgt_buf)
        if ok_tgt and has_tgt == true then
            observe_ped(buffer.readstring(tgt_buf, 0, 16), player_ped)
        end
    end

    buffer.writei32(nearby_buf, 0, 32)
    local ok_nb, count = pcall(vise.native.call, "PED::GET_PED_NEARBY_PEDS", "h,buf,i32->i32", player_ped, nearby_buf, -1)
    if ok_nb and type(count) == "number" and count > 0 then
        local n = math.min(count, 32)
        for i = 0, n - 1 do
            local h = buffer.readstring(nearby_buf, 16 + i * 16, 16)
            if vise.native.handle_valid(h) then
                observe_ped(h, player_ped)
            end
        end
    end
end

local function check_tracked_deaths(player_ped: string)
    for h, entry in pairs(tracked_peds) do
        if not entry.handled_death then
            local ok_ex, exists = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", h)
            if not ok_ex or exists ~= true then
                tracked_peds[h] = nil
            else
                local ok_d, is_dead = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", h)
                local incap = is_ped_incapacitated(h)
                if ok_d and is_dead == true and not incap then
                    entry.handled_death = true

                    local ok_ld, last_dmg = pcall(vise.native.call, "ENTITY::_IS_ENTITY_LAST_DAMAGED_BY_ENTITY", "h,h->b", h, player_ped)
                    if ok_ld and last_dmg == true then
                        local ok_rb, rel_between = pcall(vise.native.call, "PED::GET_RELATIONSHIP_BETWEEN_PEDS", "h,h->i32", h, player_ped)
                        local hostile = (ok_rb and rel_between == 5)
                        local category = classify_ped(entry.rel_hash, entry.law_faction, entry.was_armed, hostile)
                        local in_mission = is_mission_active(entry.is_mission_ped)

                        local good_delta = 0.0
                        local popup_label = "NEUTRAL"
                        if category == "bad_guy" then
                            good_delta = BAD_GUY_KILL_BONUS
                            popup_label = "GANG"
                        elseif category == "security" then
                            good_delta = SECURITY_KILL_DELTA
                            popup_label = "SECURITY"
                        elseif category == "armed_neutral" then
                            good_delta = 0.0
                            popup_label = "ARMED"
                        elseif category == "law" then
                            local pen = LAW_KILL_PENALTY
                            if entry.was_incap then
                                pen += LAW_EXECUTION_EXTRA
                                popup_label = "LAW (EXEC)"
                            else
                                popup_label = "LAW"
                            end
                            if in_mission then
                                pen *= MISSION_LAW_MULTIPLIER
                                popup_label = popup_label .. " [M]"
                            end
                            good_delta = -pen
                        end

                        log_msg(string.format(
                            "KILL [%s] rel=0x%08X armed=%s downed=%s mission=%s -> delta=%s",
                            category, entry.rel_hash, tostring(entry.was_armed), tostring(entry.was_incap), tostring(in_mission), format_delta(good_delta)
                        ))

                        if category ~= "civilian" then
                            show_delta_popup(good_delta, popup_label)
                            if last_temp_val ~= nil then
                                -- If vanilla already subtracted a drop in the last 0.6s for this
                                -- exact death blow, restore the pre-drop baseline so we never
                                -- double-penalize (e.g. -2 vanilla + -5 mod = -7).
                                local base = last_temp_val
                                if (elapsed_s - recent_vanilla_time_s) <= 0.6 and math.abs(recent_vanilla_delta) > 0.001 then
                                    base = last_temp_val - recent_vanilla_delta
                                    recent_vanilla_delta = 0.0
                                    recent_vanilla_time_s = -999.0
                                end
                                table.insert(pending_kills, {
                                    category = category,
                                    rel_hash = entry.rel_hash,
                                    good_delta = good_delta,
                                    baseline_val = base,
                                    expires_s = elapsed_s + 0.75,
                                })
                            end
                        end
                    end
                end
            end
        end
    end
end

local function process_pending_kills(current_val: number)
    if #pending_kills == 0 then
        return
    end
    local pk = pending_kills[1]
    local vanilla_delta = current_val - pk.baseline_val
    local vanilla_changed = math.abs(vanilla_delta) > 0.0001
    if not vanilla_changed and elapsed_s < pk.expires_s then
        return
    end

    table.remove(pending_kills, 1)

    local target_delta = signed_delta(pk.good_delta)
    local target_val = pk.baseline_val + target_delta
    local wrote, final_val = write_temperament(target_val)
    if wrote then
        last_temp_val = final_val
        cur_temp_val = final_val
        for _, next_pk in ipairs(pending_kills) do
            next_pk.baseline_val = final_val
        end
    end

    log_msg(string.format(
        "RETUNE [%s] rel=0x%08X | vanilla=%.2f -> applied=%.2f (val=%.2f, wrote=%s)",
        pk.category, pk.rel_hash, vanilla_delta, target_delta, final_val, tostring(wrote)
    ))
end

vise.log("[criminal_profile] loaded (F7=debug HUD, retune=" .. tostring(ENABLE_RETUNE) .. ")")

vise.on_tick(function(dt: number)
    local step = if dt > 0.0 and dt < 0.25 then dt else (1.0 / 60.0)
    elapsed_s += step

    if vise.input.just_pressed("F7") then
        SHOW_DEBUG_HUD = not SHOW_DEBUG_HUD
    end

    if not vise.native.available() then
        return
    end

    local ok_p, player_ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not ok_p or not vise.native.handle_valid(player_ped) then
        return
    end

    local ok_ch, ch = pcall(vise.native.call, "PLAYER::_GET_PLAYER_CHARACTER_HASH", "->u32")
    local char_hash = if ok_ch and type(ch) == "number" then ch else 0
    if char_hash ~= active_char_hash then
        active_char_hash = char_hash
        last_temp_val = nil
        table.clear(pending_kills)
    end

    local tval, tlvl, tcond = read_temperament(char_hash)
    cur_temp_val = tval
    cur_temp_level = tlvl
    cur_temp_cond = tcond

    if tval ~= nil then
        if last_temp_val == nil then
            last_temp_val = tval
            log_msg(string.format("INIT char=0x%08X val=%.2f lvl=%s cond=%s", char_hash, tval, tostring(tlvl), tostring(tcond)))
        elseif #pending_kills > 0 then
            process_pending_kills(tval)
        elseif math.abs(tval - last_temp_val) > 0.0001 then
            local delta = tval - last_temp_val
            -- Ignore huge jumps (> 20) from save loads, respawns, or trainer edits
            if math.abs(delta) <= 20.0 then
                recent_vanilla_delta = delta
                recent_vanilla_time_s = elapsed_s
                local good_delta = if HIGHER_IS_BETTER then delta else -delta
                show_delta_popup(good_delta, "PROFILE")
            end
            log_msg(string.format("VANILLA_DELTA=%.2f -> val=%.2f lvl=%s cond=%s", delta, tval, tostring(tlvl), tostring(tcond)))
            last_temp_val = tval
        end
    end

    collect_candidate_peds(player_ped)
    check_tracked_deaths(player_ped)

    if elapsed_s - last_prune_s > 5.0 then
        last_prune_s = elapsed_s
        for h, entry in pairs(tracked_peds) do
            if elapsed_s - entry.last_seen_s > 15.0 then
                tracked_peds[h] = nil
            end
        end
    end
end)

if vise.ui and vise.ui.available() then
    vise.ui.on_hud(function()
        -- 1) Floating delta popup above right-side Criminal Profile icon
        local popup = active_popup
        if SHOW_DELTA_POPUP and popup ~= nil then
            local age = elapsed_s - popup.created_s
            if age >= POPUP_DURATION_S then
                active_popup = nil
            else
                local vw, vh = vise.ui.viewport_size()
                if vw > 0 and vh > 0 then
                    local t = age / POPUP_DURATION_S
                    local alpha = if t < 0.7 then 1.0 else math.max(0.0, 1.0 - (t - 0.7) / 0.3)
                    local px = math.floor(vw * POPUP_X_NORM)
                    local py = math.floor(vh * POPUP_Y_NORM - t * 24.0)
                    local full_text = popup.text .. " " .. popup.subtext
                    local tw, _ = vise.ui.measure_text(full_text)
                    local pill_w = math.max(76, math.floor(tw) + 20)
                    local pill_h = 30
                    vise.ui.draw_rect(px - 8, py - 4, pill_w, pill_h, 0.05, 0.06, 0.08, 0.72 * alpha, 6)
                    vise.ui.draw_text(px + 2, py, full_text, popup.r, popup.g, popup.b, alpha)
                end
            end
        end

        -- 2) Optional compact top-left debug telemetry bar (F7)
        if not SHOW_DEBUG_HUD then
            return
        end
        vise.ui.draw_rect(16, 16, 540, 56, 0.06, 0.05, 0.08, 0.78, 6)
        vise.ui.draw_text(
            26, 24,
            string.format(
                "Criminal Profile Retune (F7 hide) | val=%s  lvl=%s  cond=%s",
                if cur_temp_val ~= nil then string.format("%.2f", cur_temp_val) else "n/a",
                tostring(cur_temp_level),
                tostring(cur_temp_cond)
            ),
            0.95, 0.78, 0.32, 1.0
        )
        vise.ui.draw_text(26, 46, last_summary, 0.85, 0.90, 0.96, 0.95)
    end)
end
