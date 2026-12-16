-- SecretGateTest v5.0.1
-- Firestorm WoW Midnight / Interface 120007
-- Manual battleground research recorder.
--
-- Main changes from v4.1:
--   * GUID-level aura cache shared by all unit-token aliases.
--   * Cast and aura callback deduplication, including aliases.
--   * Compact aura/cast rows to reduce SavedVariables size.
--   * Larger but bounded queues; drops are counted, never silently ignored.
--   * DR tracking from aura applications/removals, with optional CLEU corroboration.
--   * Embedded Retail DRList-1.0 spell-ID baseline (see attribution below).
--   * Per-GUID cast history and conservative estimated cooldown records.
--   * Periodic reconciliation detects missed aura removals without inventing applications.
--   * PLAYER_LOGOUT finalizes the capture; /sgt stop remains available.
--
-- Important limitations:
--   * This can only record units/events exposed to the addon. It cannot see every
--     enemy cast from across the map if the client exposes no unit/event for them.
--   * Estimated cooldowns use a small, editable reference table. Talents, PvP tuning,
--     resets, charges and Firestorm-specific changes can make an estimate inaccurate.
--   * DR stage tracking is only as complete as observed UNIT_AURA/CLEU events. If the
--     recorder starts while a CC is already active, its prior DR stage is unknown.
--   * SavedVariables are serialized by WoW on logout or /reload. Addons cannot force
--     the client to flush SavedVariables to disk during a live match. A hard crash can
--     therefore still lose the current unsaved run.
--
-- DR spell database attribution:
--   Retail spell categorization is based on wardz/DRList-1.0, Spells.lua (spellList v82),
--   MIT License, https://github.com/wardz/DRList-1.0
--   This is a current upstream Retail baseline, NOT a Firestorm-verified 12.0.7 list.
--   The upstream maintainer flags some values for Midnight review. See accompanying
--   explanation in chat before treating every ID/category as authoritative.

SecretGateTestDB = SecretGateTestDB or {}

local ADDON_NAME = "SecretGateTest"
local VERSION = "5.0.1"
local INTERFACE = 120007

local LIMITS = {
    casts = 60000,
    auraEvents = 120000,
    auraSnapshots = 1200,
    drEvents = 20000,
    cooldownEvents = 12000,
    combatLog = 30000,
    nameplates = 16000,
    unitEvents = 12000,
    scoreboards = 250,
    matchEvents = 2000,
    diagnostics = 2000,
}

local CONFIG_DEFAULTS = {
    drResetSeconds = 16.5,       -- Conservative Retail baseline; 12.0 rules note 16s, DRList uses 16.5s slack.
    knockbackResetSeconds = 10.5,
    auraSnapshotSeconds = 18.0,
    unitDiscoverySeconds = 1.0,
    dedupeWindow = 0.35,
    keepCombatLog = true,
}

-- Retail DR progression from DRList-1.0 v82:
-- ordinary categories: first application 100%, second 50%, third immune.
-- taunt: 100%, 65%, 42%, 27%, then immune (not normally relevant to player DR).
-- knockback: immediately immune; separate 10s reset window in that upstream dataset.
local DR_PROGRESSION = {
    default = { 0.50 },
    taunt = { 0.65, 0.42, 0.27 },
    knockback = {},
}

-- Retail PvP DR debuff spell IDs from DRList-1.0 v82, grouped by category.
-- Values are debuff spell IDs (not necessarily the cast spell ID).
local DR_SPELLS = {
    -- Disorient (fear, blind, cyclone, etc.)
    [207167] = "disorient", [207685] = "disorient", [33786] = "disorient",
    [360806] = "disorient", [1513] = "disorient", [31661] = "disorient",
    [353084] = "disorient", [202274] = "disorient", [105421] = "disorient",
    [10326] = "disorient", [205364] = "disorient", [605] = "disorient",
    [8122] = "disorient", [2094] = "disorient", [118699] = "disorient",
    [130616] = "disorient", [5484] = "disorient", [261589] = "disorient",
    [6358] = "disorient", [5246] = "disorient", [316593] = "disorient",
    [316595] = "disorient", [331866] = "disorient", [324263] = "disorient",

    -- Incapacitate
    [217832] = "incapacitate", [221527] = "incapacitate", [198909] = "incapacitate",
    [2637] = "incapacitate", [99] = "incapacitate", [378441] = "incapacitate",
    [3355] = "incapacitate", [203337] = "incapacitate", [213691] = "incapacitate",
    [383121] = "incapacitate", [118] = "incapacitate", [28271] = "incapacitate",
    [28272] = "incapacitate", [61025] = "incapacitate", [61305] = "incapacitate",
    [61780] = "incapacitate", [61721] = "incapacitate", [126819] = "incapacitate",
    [161353] = "incapacitate", [161354] = "incapacitate", [161355] = "incapacitate",
    [161372] = "incapacitate", [277787] = "incapacitate", [277792] = "incapacitate",
    [321395] = "incapacitate", [391622] = "incapacitate", [460396] = "incapacitate",
    [461489] = "incapacitate", [82691] = "incapacitate", [115078] = "incapacitate",
    [357768] = "incapacitate", [20066] = "incapacitate", [9484] = "incapacitate",
    [200196] = "incapacitate", [1776] = "incapacitate", [6770] = "incapacitate",
    [51514] = "incapacitate", [196942] = "incapacitate", [210873] = "incapacitate",
    [211004] = "incapacitate", [211010] = "incapacitate", [211015] = "incapacitate",
    [269352] = "incapacitate", [309328] = "incapacitate", [277778] = "incapacitate",
    [277784] = "incapacitate", [197214] = "incapacitate", [710] = "incapacitate",
    [6789] = "incapacitate", [107079] = "incapacitate",

    -- Controlled stun
    [210141] = "stun", [377048] = "stun", [108194] = "stun",
    [221562] = "stun", [91800] = "stun", [91797] = "stun",
    [287254] = "stun", [179057] = "stun", [1234195] = "stun",
    [205630] = "stun", [208618] = "stun", [211881] = "stun",
    [200166] = "stun", [203123] = "stun", [163505] = "stun",
    [5211] = "stun", [202244] = "stun", [325321] = "stun",
    [372245] = "stun", [408544] = "stun", [117526] = "stun",
    [357021] = "stun", [24394] = "stun", [389831] = "stun",
    [119381] = "stun", [458605] = "stun", [202346] = "stun",
    [853] = "stun", [255941] = "stun", [64044] = "stun",
    [200200] = "stun", [1833] = "stun", [408] = "stun",
    [118905] = "stun", [118345] = "stun", [305485] = "stun",
    [89766] = "stun", [171017] = "stun", [171018] = "stun",
    [30283] = "stun", [385954] = "stun", [46968] = "stun",
    [132168] = "stun", [145047] = "stun", [132169] = "stun",
    [199085] = "stun", [20549] = "stun", [255723] = "stun",
    [287712] = { "stun", "knockback" }, [332423] = "stun",

    -- Controlled roots
    [204085] = "root", [233395] = "root", [454787] = "root",
    [339] = "root", [235963] = "root", [170855] = "root",
    [102359] = "root", [355689] = "root", [393456] = "root",
    [162480] = "root", [212638] = "root", [201158] = "root",
    [122] = "root", [33395] = "root", [386770] = "root",
    [378760] = "root", [114404] = "root", [342375] = "root",
    [116706] = "root", [324382] = "root", [64695] = "root",
    [199042] = "root", [39965] = "root", [75148] = "root",
    [55536] = "root", [268966] = "root",

    -- Silence
    [47476] = "silence", [374776] = "silence", [204490] = "silence",
    [410065] = "silence", [202933] = "silence", [356727] = "silence",
    [354831] = "silence", [355596] = "silence", [217824] = "silence",
    [15487] = "silence", [1330] = "silence", [196364] = "silence",

    -- Disarm
    [209749] = "disarm", [407032] = "disarm", [407031] = "disarm",
    [207777] = "disarm", [233759] = "disarm", [236077] = "disarm",

    -- Taunts (kept for completeness; normally exclude these from player-facing DR display)
    [56222] = "taunt", [51399] = "taunt", [185245] = "taunt",
    [6795] = "taunt", [2649] = "taunt", [20736] = "taunt",
    [116189] = "taunt", [118635] = "taunt", [196727] = "taunt",
    [204079] = "taunt", [62124] = "taunt", [17735] = "taunt",
    [1161] = "taunt", [355] = "taunt",

    -- Controlled knockbacks (not every knockback has a debuff aura)
    [108199] = "knockback", [202249] = "knockback", [61391] = "knockback",
    [102793] = "knockback", [431620] = "knockback", [186387] = "knockback",
    [236776] = "knockback", [236777] = "knockback", [462031] = "knockback",
    [157981] = "knockback", [51490] = "knockback", [368970] = "knockback",
    [357214] = "knockback",
}

-- Best-effort cooldown defaults. These are not authoritative Firestorm 12.0.7 values.
-- They are deliberately limited to widely-recognized utility/major cooldowns.
-- Add/update entries in-game with /sgt cd SPELLID SECONDS.
local COOLDOWN_DB = {
    [1766] = 15,       -- Kick
    [2139] = 24,       -- Counterspell
    [6552] = 15,       -- Pummel
    [57994] = 12,      -- Wind Shear
    [47528] = 15,      -- Mind Freeze
    [183752] = 15,     -- Disrupt
    [116705] = 15,     -- Spear Hand Strike
    [351338] = 40,     -- Quell
    [96231] = 15,      -- Rebuke
    [15487] = 45,      -- Silence
    [642] = 300,       -- Divine Shield
    [1022] = 300,      -- Blessing of Protection
    [33206] = 180,     -- Pain Suppression
    [47788] = 180,     -- Guardian Spirit
    [48792] = 180,     -- Icebound Fortitude
    [48707] = 60,      -- Anti-Magic Shell
    [31224] = 120,     -- Cloak of Shadows
    [5277] = 120,      -- Evasion
    [45438] = 240,     -- Ice Block
    [186265] = 180,    -- Aspect of the Turtle
    [22812] = 60,      -- Barkskin
    [61336] = 180,     -- Survival Instincts
    [108271] = 90,     -- Astral Shift
    [104773] = 180,    -- Unending Resolve
    [115203] = 180,    -- Fortifying Brew
    [198589] = 60,     -- Blur
    [196718] = 180,    -- Darkness
    [363916] = 90,     -- Obsidian Scales
    [97462] = 180,     -- Rallying Cry
    [23920] = 25,      -- Spell Reflection
    [31884] = 120,     -- Avenging Wrath
    [853] = 60,        -- Hammer of Justice
    [8122] = 60,       -- Psychic Scream
    [2094] = 120,      -- Blind
    [119381] = 60,     -- Leg Sweep
    [179057] = 60,     -- Chaos Nova
    [5211] = 60,       -- Mighty Bash
    [30283] = 60,      -- Shadowfury
    [82691] = 45,      -- Ring of Frost
    [51514] = 30,      -- Hex
}

local active = false
local capture
local frame = CreateFrame("Frame")
local tokenToGUID = {}
local auraCache = {}              -- keyed by GUID, never by nameplate token
local castDedup = {}
local auraDedup = {}
local drApplyDedup = {}
local drRemoveDedup = {}
local cooldownOverrides = SecretGateTestDB.cooldownOverrides or {}
SecretGateTestDB.cooldownOverrides = cooldownOverrides
local sequence = 0
local discoveryElapsed = 0
local auraSnapshotElapsed = 0
local cleanupElapsed = 0
local eventRegistration = {}
local InitializeDRTracking
local InvalidateDRTracking
local LogDREvent
local CountKeys

local function Pack(...)
    return { n = select("#", ...), ... }
end

local function IsSecretValue(value)
    if type(issecretvalue) == "function" then
        local ok, result = pcall(issecretvalue, value)
        return ok and result == true
    end
    return false
end

local function SafeType(value)
    if IsSecretValue(value) then return "secret" end
    local ok, result = pcall(type, value)
    return ok and result or "unreadable"
end

local function SafeValue(value)
    if IsSecretValue(value) then return "<SECRET_VALUE>" end
    local valueType = SafeType(value)
    if valueType == "nil" then return nil end
    if valueType == "string" then
        local ok, result = pcall(string.sub, value, 1, 512)
        return ok and result or "<SECRET_STRING>"
    elseif valueType == "number" then
        local ok, result = pcall(tostring, value)
        if not ok then return "<SECRET_NUMBER>" end
        return tonumber(result) or "<UNPARSEABLE_NUMBER>"
    elseif valueType == "boolean" then
        local ok, result = pcall(tostring, value)
        if ok then return result == "true" end
        return "<SECRET_BOOLEAN>"
    end
    return "<" .. string.upper(valueType) .. ">"
end

local function Clip(value, length)
    if IsSecretValue(value) then value = "<SECRET_VALUE>"
    elseif SafeType(value) ~= "string" then value = tostring(SafeValue(value)) end
    length = length or 256
    if #value > length then return string.sub(value, 1, length) .. "..." end
    return value
end

local function SafeCall(fn, ...)
    if SafeType(fn) ~= "function" then return false, "<FUNCTION_UNAVAILABLE>" end
    local result = Pack(pcall(fn, ...))
    if not result[1] then return false, result[2] end
    local values = { n = result.n - 1 }
    for i = 2, result.n do values[i - 1] = result[i] end
    return true, values
end

local function FirstCall(fn, ...)
    local ok, values = SafeCall(fn, ...)
    if ok then return values[1], true end
    return nil, false
end

local function SafeField(object, field)
    if object == nil then return nil end
    if IsSecretValue(object) then return "<SECRET_TABLE>" end
    local ok, value = pcall(function() return object[field] end)
    if not ok then return "<FIELD_READ_ERROR>" end
    return SafeValue(value)
end

local function CloneSafe(value, depth, seen, budget)
    if IsSecretValue(value) then return "<SECRET_VALUE>" end
    depth = depth or 0
    seen = seen or {}
    budget = budget or { left = 100 }
    local valueType = SafeType(value)
    if valueType ~= "table" then return SafeValue(value) end
    if depth >= 3 then return "<MAX_DEPTH>" end
    if seen[value] then return "<CYCLE>" end
    seen[value] = true
    local result = {}
    local ok = pcall(function()
        for key, item in pairs(value) do
            budget.left = budget.left - 1
            if budget.left < 0 then result.__truncated = true; break end
            local safeKey = SafeValue(key)
            if safeKey ~= nil then result[safeKey] = CloneSafe(item, depth + 1, seen, budget) end
        end
    end)
    seen[value] = nil
    if not ok then result.__readError = true end
    return result
end

local function Now()
    local value, ok = FirstCall(GetTime)
    if ok and SafeType(value) == "number" then return value end
    return 0
end

local function Elapsed()
    if not capture then return 0 end
    return Now() - (capture.startClock or Now())
end

local function IsUnitToken(unit)
    return SafeType(unit) == "string" and unit ~= ""
end

local function UnitExistsSafe(unit)
    if not IsUnitToken(unit) then return false end
    local value, ok = FirstCall(UnitExists, unit)
    if not ok then return false end
    if IsSecretValue(value) then return nil end -- unknown, not false
    local good, result = pcall(function() return value == true end)
    if not good then return nil end
    return result == true
end

local function SafeUnitGUID(unit)
    -- Do not rely on UnitExists when the client marks that result secret. Query the
    -- GUID directly, then discard it if the returned value is still secret.
    local value, ok = FirstCall(UnitGUID, unit)
    if not ok or IsSecretValue(value) or SafeType(value) ~= "string" then return nil end
    local good, clipped = pcall(string.sub, value, 1, 128)
    if good then return clipped end
    return nil
end

local function IsPlayerGUID(guid)
    if IsSecretValue(guid) or SafeType(guid) ~= "string" then return false end
    local ok, result = pcall(string.sub, guid, 1, 7)
    return ok and result == "Player-"
end

local function Push(bucket, record)
    if not active or not capture then return false end
    local list = capture[bucket]
    if not list then return false end
    local limit = LIMITS[bucket] or 1000
    if #list >= limit then
        capture.dropped[bucket] = (capture.dropped[bucket] or 0) + 1
        capture.stats.totalDropped = (capture.stats.totalDropped or 0) + 1
        if not capture.stats.capacityWarning then
            capture.stats.capacityWarning = true
            capture.stats.capacityExceededAt = Elapsed()
        end
        return false
    end
    sequence = sequence + 1
    record.seq = sequence
    record.t = Elapsed()
    list[#list + 1] = record
    capture.recordCounts[bucket] = (capture.recordCounts[bucket] or 0) + 1
    return true
end

local function Diagnostic(code, detail)
    if not capture then return end
    if #capture.diagnostics >= LIMITS.diagnostics then
        capture.dropped.diagnostics = (capture.dropped.diagnostics or 0) + 1
        return
    end
    Push("diagnostics", { code = Clip(code, 100), detail = Clip(detail, 500) })
end

local function RecordError(where, err)
    if not capture then return end
    capture.apiErrorCount = (capture.apiErrorCount or 0) + 1
    capture.stats.lastErrorAt = Elapsed()
    capture.stats.lastError = Clip(tostring(err), 400)
    Diagnostic("ERROR", tostring(where) .. ": " .. tostring(err))
end

local function ResolveGUID(unit)
    local guid = SafeUnitGUID(unit)
    if guid then
        tokenToGUID[unit] = guid
        if capture then capture.tokenToGUID[unit] = guid end
        return guid
    end
    return tokenToGUID[unit] or (capture and capture.tokenToGUID[unit])
end

local function ReadUnitInfo(unit)
    local name = FirstCall(UnitName, unit)
    local classValues = {}
    local classOK, cvals = SafeCall(UnitClass, unit)
    if classOK then classValues = cvals end
    local raceValues = {}
    local raceOK, rvals = SafeCall(UnitRace, unit)
    if raceOK then raceValues = rvals end
    local faction = FirstCall(UnitFactionGroup, unit)
    local level = FirstCall(UnitLevel, unit)
    local isPlayer = FirstCall(UnitIsPlayer, unit)
    local playerControlled = FirstCall(UnitPlayerControlled, unit)
    local isEnemy = FirstCall(function(u) return UnitIsEnemy("player", u) end, unit)
    local isFriend = FirstCall(function(u) return UnitIsFriend("player", u) end, unit)
    local canAttack = FirstCall(function(u) return UnitCanAttack("player", u) end, unit)
    local role = FirstCall(UnitGroupRolesAssigned, unit)
    local connected = FirstCall(UnitIsConnected, unit)
    local dead = FirstCall(UnitIsDeadOrGhost, unit)
    local visible = FirstCall(UnitIsVisible, unit)
    local pvp = FirstCall(UnitIsPVP, unit)
    return {
        name = SafeValue(name),
        class = SafeValue(classValues[1]),
        classFile = SafeValue(classValues[2]),
        classID = SafeValue(classValues[3]),
        race = SafeValue(raceValues[1]),
        raceFile = SafeValue(raceValues[2]),
        raceID = SafeValue(raceValues[3]),
        factionGroup = SafeValue(faction),
        level = SafeValue(level),
        isPlayer = SafeValue(isPlayer),
        playerControlled = SafeValue(playerControlled),
        isEnemy = SafeValue(isEnemy),
        isFriend = SafeValue(isFriend),
        canAttack = SafeValue(canAttack),
        role = SafeValue(role),
        connected = SafeValue(connected),
        dead = SafeValue(dead),
        visible = SafeValue(visible),
        pvp = SafeValue(pvp),
    }
end

local function ObserveUnit(unit, reason)
    local exists = UnitExistsSafe(unit)
    if exists == false then return nil end
    local guid = SafeUnitGUID(unit)
    if not guid then
        -- UnitExists can itself be secret on patched builds; keep an existing mapping
        -- only in that unknown case. A definite false never reuses a recycled token.
        if exists == nil then return ResolveGUID(unit) end
        return nil
    end
    local oldGUID = tokenToGUID[unit]
    local isNameplateToken = string.match(unit, "^nameplate%d+$") ~= nil
    if oldGUID and oldGUID ~= guid then
        local oldEntry = capture.units[oldGUID]
        if isNameplateToken then
            if oldEntry and oldEntry.nameplateTokens then
                oldEntry.nameplateTokens[unit] = nil
                oldEntry.visibleNameplateCount = CountKeys and CountKeys(oldEntry.nameplateTokens) or 0
                if oldEntry.visibleNameplateCount == 0 and oldEntry.isEnemy == true and InvalidateDRTracking then
                    InvalidateDRTracking(oldGUID, "NAMEPLATE_TOKEN_REASSIGNED")
                end
            elseif oldEntry and oldEntry.isEnemy == true and InvalidateDRTracking then
                InvalidateDRTracking(oldGUID, "NAMEPLATE_TOKEN_REASSIGNED")
            end
        elseif oldEntry and oldEntry.isEnemy == true and (oldEntry.visibleNameplateCount or 0) == 0 and InvalidateDRTracking then
            -- Target/focus/mouseover/soft-unit tokens can also be recycled. If
            -- the old enemy has no visible nameplate, its unseen DR history is stale.
            InvalidateDRTracking(oldGUID, "UNIT_TOKEN_REASSIGNED")
        end
    end
    tokenToGUID[unit] = guid
    capture.tokenToGUID[unit] = guid

    if oldGUID ~= guid then
        Push("unitEvents", { event = "TOKEN_MAP", unit = unit, oldGUID = oldGUID, guid = guid, reason = reason })
    end

    local info = ReadUnitInfo(unit)
    local entry = capture.units[guid]
    local isNew = entry == nil
    if isNew then
        entry = { guid = guid, firstSeen = Elapsed(), lastSeen = Elapsed(), tokens = {} }
        capture.units[guid] = entry
    else
        entry.lastSeen = Elapsed()
    end
    local newToken = not entry.tokens[unit]
    entry.tokens[unit] = true
    if isNameplateToken then
        entry.nameplateTokens = entry.nameplateTokens or {}
        entry.nameplateTokens[unit] = true
        entry.visibleNameplateCount = CountKeys and CountKeys(entry.nameplateTokens) or 1
        entry.everNameplate = true
    end
    local changed = {}
    for key, value in pairs(info) do
        if entry[key] ~= value then
            entry[key] = value
            changed[key] = value
        end
    end
    if isNew then
        Push("unitEvents", { event = "UNIT_DISCOVERED", guid = guid, unit = unit, reason = reason, info = info })
    elseif newToken then
        Push("unitEvents", { event = "TOKEN_ALIAS", guid = guid, unit = unit, reason = reason })
    elseif next(changed) then
        Push("unitEvents", { event = "UNIT_INFO_CHANGED", guid = guid, unit = unit, reason = reason, changed = changed })
    end
    -- First observation and every return from a nameplate-visibility gap begin
    -- with an UNKNOWN DR baseline. Never assume an unseen player is at full DR.
    if info.isEnemy == true and InitializeDRTracking then InitializeDRTracking(guid, reason) end
    return guid
end

local function BuildUnits()
    local units, seen = {}, {}
    local function Add(unit)
        if not seen[unit] then seen[unit] = true; units[#units + 1] = unit end
    end
    for i = 1, 40 do Add("nameplate" .. i) end
    for i = 1, 5 do Add("arena" .. i); Add("arenapet" .. i) end
    local basics = { "player", "target", "focus", "mouseover", "targettarget", "focustarget", "pet", "vehicle", "npc", "softenemy", "softfriend" }
    for _, unit in ipairs(basics) do Add(unit) end
    for i = 1, 4 do Add("party" .. i); Add("partypet" .. i) end
    for i = 1, 40 do Add("raid" .. i); Add("raidpet" .. i) end
    return units
end

local function AddUniqueToken(list, token)
    if not token then return end
    for i = 1, #list do if list[i] == token then return end end
    list[#list + 1] = token
end

local function GetSpellInfoSafe(spellID)
    local name, icon
    if C_Spell and SafeType(C_Spell.GetSpellInfo) == "function" then
        local ok, values = SafeCall(C_Spell.GetSpellInfo, spellID)
        if ok and SafeType(values[1]) == "table" then
            name = SafeField(values[1], "name")
            icon = SafeField(values[1], "iconID") or SafeField(values[1], "icon")
        end
    end
    if not name and SafeType(GetSpellInfo) == "function" then
        local values = Pack(GetSpellInfo(spellID))
        name, _, icon = values[1], values[2], values[3]
    end
    return SafeValue(name), SafeValue(icon)
end

local function ScanSpellMetadata(spellID, origin)
    if not capture or SafeType(spellID) ~= "number" then return end
    local key = tostring(spellID)
    if capture.spells[key] then return end
    local name, icon = GetSpellInfoSafe(spellID)
    local isCrowdControl
    if C_Spell and SafeType(C_Spell.IsSpellCrowdControl) == "function" then
        local value, ok = FirstCall(C_Spell.IsSpellCrowdControl, spellID)
        if ok then isCrowdControl = SafeValue(value) end
    end
    capture.spells[key] = {
        spellID = spellID,
        name = name,
        icon = icon,
        isCrowdControl = isCrowdControl,
        firstSeen = Elapsed(),
        origin = origin,
    }
end

local function GetConfiguredCooldown(spellID)
    local override = cooldownOverrides[tostring(spellID)]
    if override == false then return nil end
    if SafeType(override) == "number" then return override end
    return COOLDOWN_DB[spellID]
end

local function RecordCooldownUse(guid, spellID, unit)
    if not IsPlayerGUID(guid) or SafeType(spellID) ~= "number" then return end
    local seconds = GetConfiguredCooldown(spellID)
    capture.castStats[guid] = capture.castStats[guid] or {}
    local stat = capture.castStats[guid][spellID]
    if not stat then stat = { count = 0 }; capture.castStats[guid][spellID] = stat end
    stat.count = stat.count + 1
    stat.lastUsed = Elapsed()
    stat.lastUnit = unit
    if not seconds or seconds <= 0 then return end

    capture.cooldownStates[guid] = capture.cooldownStates[guid] or {}
    local old = capture.cooldownStates[guid][spellID]
    local now = Elapsed()
    local earlyRepeat = old and old.readyAt and now < old.readyAt
    local name = capture.spells[tostring(spellID)] and capture.spells[tostring(spellID)].name
    local state = {
        spellID = spellID,
        spellName = name,
        baseCooldown = seconds,
        lastUsed = now,
        readyAt = now + seconds,
        confidence = "ESTIMATED_BASE_CD",
        earlyRepeat = earlyRepeat or false,
        observations = old and ((old.observations or 0) + 1) or 1,
        unit = unit,
    }
    capture.cooldownStates[guid][spellID] = state
    Push("cooldownEvents", {
        guid = guid,
        spellID = spellID,
        spellName = name,
        baseCooldown = seconds,
        readyAt = state.readyAt,
        confidence = state.confidence,
        earlyRepeat = state.earlyRepeat,
        unit = unit,
    })
end

local function ParseCast(event, args)
    local unit = IsUnitToken(args[1]) and args[1] or nil
    local castGUID, spellID, castBarID, target, interruptedBy, complete
    if event == "UNIT_SPELLCAST_SENT" then
        target = SafeValue(args[2])
        castGUID = SafeValue(args[3])
        spellID = SafeValue(args[4])
    else
        castGUID = SafeValue(args[2])
        spellID = SafeValue(args[3])
        if event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
            interruptedBy = SafeValue(args[4])
            castBarID = SafeValue(args[5])
        elseif event == "UNIT_SPELLCAST_EMPOWER_STOP" then
            complete = SafeValue(args[4])
            interruptedBy = SafeValue(args[5])
            castBarID = SafeValue(args[6])
        else
            castBarID = SafeValue(args[4])
        end
    end
    return unit, castGUID, spellID, castBarID, target, interruptedBy, complete
end

local function CaptureCast(event, args)
    local unit, castGUID, spellID, castBarID, target, interruptedBy, complete = ParseCast(event, args)
    local guid = unit and (ObserveUnit(unit, event) or ResolveGUID(unit)) or nil
    if SafeType(spellID) == "number" then ScanSpellMetadata(spellID, event) end

    local now = Elapsed()
    local key
    if SafeType(castGUID) == "string" and castGUID ~= "" and guid then
        key = event .. "|" .. guid .. "|" .. castGUID
    elseif guid and SafeType(spellID) == "number" then
        key = event .. "|" .. guid .. "|" .. spellID .. "|" .. math.floor(now / CONFIG_DEFAULTS.dedupeWindow)
    end

    if key and castDedup[key] then
        AddUniqueToken(castDedup[key].units, unit)
        capture.stats.duplicateCastCallbacks = (capture.stats.duplicateCastCallbacks or 0) + 1
        return
    end

    local row = {
        event = event,
        guid = guid,
        unit = unit,
        castGUID = castGUID,
        spellID = spellID,
        castBarID = castBarID,
        target = target,
        interruptedBy = interruptedBy,
        complete = complete,
        observedUnits = {},
    }
    AddUniqueToken(row.observedUnits, unit)
    local ok = Push("casts", row)
    -- Cache even when the raw bucket is full. Otherwise each alias callback for
    -- one failed-to-store cast would be counted as a separate cast/cooldown use.
    if key then castDedup[key] = { units = row.observedUnits, t = now, stored = ok } end

    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        RecordCooldownUse(guid, spellID, unit)
    end
end

local function IsNameplateUnit(unit)
    return string.match(unit or "", "^nameplate%d+$") ~= nil
end

local function AuraSourceGUID(aura)
    local sourceUnit = SafeField(aura, "sourceUnit")
    if IsUnitToken(sourceUnit) then return ResolveGUID(sourceUnit), sourceUnit end
    return nil, sourceUnit
end

local function NormalizeAura(unit, aura)
    if SafeType(aura) ~= "table" then return nil end
    local guid = ResolveGUID(unit)
    local sourceGUID, sourceUnit = AuraSourceGUID(aura)
    local spellID = SafeField(aura, "spellId")
    if SafeType(spellID) ~= "number" then spellID = SafeField(aura, "spellID") end
    local row = {
        auraInstanceID = SafeField(aura, "auraInstanceID"),
        spellID = spellID,
        name = SafeField(aura, "name"),
        sourceGUID = sourceGUID,
        sourceUnit = sourceUnit,
        duration = SafeField(aura, "duration"),
        expirationTime = SafeField(aura, "expirationTime"),
        applications = SafeField(aura, "applications"),
        isHarmful = SafeField(aura, "isHarmful"),
        isHelpful = SafeField(aura, "isHelpful"),
        unit = unit,
        targetGUID = guid,
    }
    return row
end

local function GetDRCategories(spellID)
    local value = DR_SPELLS[spellID]
    if not value then return nil end
    if SafeType(value) == "table" then return value end
    return { value }
end

local function GetDRResetSeconds(category)
    local setting = SecretGateTestDB.settings and SecretGateTestDB.settings.drResetSeconds
    local knockback = SecretGateTestDB.settings and SecretGateTestDB.settings.knockbackResetSeconds
    if category == "knockback" then return tonumber(knockback) or CONFIG_DEFAULTS.knockbackResetSeconds end
    return tonumber(setting) or CONFIG_DEFAULTS.drResetSeconds
end

local function NextDRFraction(current, category)
    local steps = DR_PROGRESSION[category] or DR_PROGRESSION.default
    if category ~= "knockback" and not DR_PROGRESSION[category] then steps = DR_PROGRESSION.default end
    for i = 1, #steps do
        if current > steps[i] then return steps[i] end
    end
    return 0
end

local function GetDRState(guid, category)
    capture.drStates[guid] = capture.drStates[guid] or {}
    local state = capture.drStates[guid][category]
    if not state then
        state = {
            category = category,
            applies = nil,
            fraction = nil,
            stageKnown = false,
            active = {},
            activeCount = 0,
            resetAt = Elapsed() + GetDRResetSeconds(category),
            baseline = "UNKNOWN_FIRST_OBSERVATION",
        }
        capture.drStates[guid][category] = state
    end
    return state
end

local DR_CATEGORY_SET = {}
for _, categoryValue in pairs(DR_SPELLS) do
    if SafeType(categoryValue) == "table" then
        for _, category in ipairs(categoryValue) do DR_CATEGORY_SET[category] = true end
    else
        DR_CATEGORY_SET[categoryValue] = true
    end
end

InitializeDRTracking = function(guid, reason)
    if not IsPlayerGUID(guid) then return end
    local elapsed = Elapsed()
    for category in pairs(DR_CATEGORY_SET) do
        local perGUID = capture.drStates[guid]
        local state = perGUID and perGUID[category]
        if not state then
            state = GetDRState(guid, category)
            state.baseline = "UNKNOWN_FIRST_OBSERVATION"
        elseif state.stale then
            state.applies = nil
            state.fraction = nil
            state.stageKnown = false
            state.active = {}
            state.activeCount = 0
            state.resetAt = elapsed + GetDRResetSeconds(category)
            state.stale = false
            state.baseline = "UNKNOWN_AFTER_VISIBILITY_GAP"
            LogDREvent("BASELINE_UNKNOWN", guid, nil, category, state, reason or "REACQUIRED", nil)
        end
    end
end

InvalidateDRTracking = function(guid, reason)
    if not IsPlayerGUID(guid) then return end
    local perGUID = capture.drStates[guid]
    if perGUID then
        for category, state in pairs(perGUID) do
            state.applies = nil
            state.fraction = nil
            state.stageKnown = false
            state.active = {}
            state.activeCount = 0
            state.resetAt = nil
            state.stale = true
            state.baseline = "UNKNOWN_AFTER_VISIBILITY_GAP"
            LogDREvent("BASELINE_INVALIDATED", guid, nil, category, state, reason or "UNIT_UNOBSERVED", nil)
        end
    end
    -- The next full nameplate snapshot must treat currently present auras as
    -- unknown-active, rather than comparing with a cache from before the gap.
    auraCache[guid] = nil
end

local function CountActive(active)
    local count = 0
    for _ in pairs(active or {}) do count = count + 1 end
    return count
end

LogDREvent = function(action, guid, spellID, category, state, source, auraKey)
    Push("drEvents", {
        action = action,
        guid = guid,
        spellID = spellID,
        category = category,
        applies = state and state.applies or nil,
        fraction = state and state.fraction or nil,
        stageKnown = state and state.stageKnown or false,
        activeCount = state and state.activeCount or 0,
        resetAt = state and state.resetAt or nil,
        source = source,
        auraKey = auraKey,
    })
end

local function MarkDRUnknownActive(guid, spellID, auraKey, source)
    if not IsPlayerGUID(guid) then return end
    local categories = GetDRCategories(spellID)
    if not categories then return end
    for _, category in ipairs(categories) do
        local state = GetDRState(guid, category)
        if not state.active[auraKey] then
            -- A snapshot tells us the CC is active, not when it was applied or
            -- what DR stage preceded it. It must therefore invalidate confidence.
            state.applies = nil
            state.fraction = nil
            state.stageKnown = false
            state.active[auraKey] = { spellID = spellID, source = source }
            state.activeCount = CountActive(state.active)
            state.resetAt = nil
            LogDREvent("UNKNOWN_ACTIVE", guid, spellID, category, state, source, auraKey)
        end
    end
end

local function ApplyDR(guid, spellID, auraKey, source)
    if not IsPlayerGUID(guid) or SafeType(spellID) ~= "number" then return end
    local categories = GetDRCategories(spellID)
    if not categories then return end
    local absoluteNow = Now()
    local elapsedNow = Elapsed()
    local dedupeKey = guid .. "|" .. tostring(spellID)
    local last = drApplyDedup[dedupeKey]

    -- Exact aura instance already active: duplicate alias or duplicate event.
    for _, category in ipairs(categories) do
        local existing = capture.drStates[guid] and capture.drStates[guid][category]
        if existing and existing.active and existing.active[auraKey] then return end
    end
    -- Suppress only cross-source duplicates (for example CLEU plus UNIT_AURA).
    -- Distinct aura-instance applications from the same source remain countable.
    if last and last.source ~= source and (absoluteNow - (last.t or 0)) < CONFIG_DEFAULTS.dedupeWindow then
        capture.stats.duplicateDRApplies = (capture.stats.duplicateDRApplies or 0) + 1
        return
    end
    drApplyDedup[dedupeKey] = { t = absoluteNow, source = source }

    for _, category in ipairs(categories) do
        local state = GetDRState(guid, category)
        if state.resetAt and elapsedNow >= state.resetAt and state.activeCount == 0 then
            state.applies = 0
            state.fraction = 1.0
            state.stageKnown = true
            state.resetAt = nil
        end

        if state.stageKnown then
            if not state.applies or state.applies <= 0 then
                state.applies = 1
                if category == "knockback" then state.fraction = 0 else state.fraction = 1.0 end
            else
                state.applies = state.applies + 1
                state.fraction = NextDRFraction(state.fraction or 1.0, category)
            end
        end
        state.active[auraKey] = { spellID = spellID, source = source }
        state.activeCount = CountActive(state.active)
        state.resetAt = nil
        state.lastApplyAt = elapsedNow
        state.lastSpellID = spellID
        LogDREvent("APPLIED", guid, spellID, category, state, source, auraKey)
    end
end

local function RemoveDR(guid, spellID, auraKey, source)
    if not IsPlayerGUID(guid) or SafeType(spellID) ~= "number" then return end
    local categories = GetDRCategories(spellID)
    if not categories then return end
    local elapsedNow = Elapsed()

    for _, category in ipairs(categories) do
        local state = capture.drStates[guid] and capture.drStates[guid][category]
        if state then
            local removedKey = nil
            if auraKey and state.active[auraKey] then
                removedKey = auraKey
            else
                for key, info in pairs(state.active) do
                    if info and info.spellID == spellID then removedKey = key; break end
                end
            end
            if removedKey then state.active[removedKey] = nil end
            state.activeCount = CountActive(state.active)
            if state.activeCount == 0 then
                -- Start the reset window even when the pre-capture DR stage was unknown.
                -- Once this window expires, the next application can be counted from a clean state.
                state.resetAt = elapsedNow + GetDRResetSeconds(category)
            end
            LogDREvent("REMOVED", guid, spellID, category, state, source, removedKey or auraKey)
        end
    end
end

local function AuraCacheKey(aura)
    local id = aura and aura.auraInstanceID
    if id ~= nil and id ~= "<FIELD_READ_ERROR>" then return tostring(id) end
    return tostring(aura and aura.spellID or "?") .. "|" .. tostring(aura and aura.sourceGUID or "?")
end

local function ProcessAuraAdded(guid, aura, source)
    if not aura or SafeType(aura.spellID) ~= "number" then return end
    local key = AuraCacheKey(aura)
    auraCache[guid] = auraCache[guid] or {}
    if auraCache[guid][key] then return end
    auraCache[guid][key] = aura
    if GetDRCategories(aura.spellID) then ApplyDR(guid, aura.spellID, "AURA:" .. key, source or "UNIT_AURA") end
end

local function ProcessAuraRemoved(guid, previousAura, fallbackID, source)
    if not IsPlayerGUID(guid) then return end
    local aura = previousAura
    if not aura and fallbackID then
        local cache = auraCache[guid]
        aura = cache and cache[tostring(fallbackID)]
    end
    local key = AuraCacheKey(aura or { auraInstanceID = fallbackID })
    local spellID = aura and aura.spellID
    if not spellID and aura and aura.spellID == nil then return end
    if SafeType(spellID) == "number" and GetDRCategories(spellID) then
        RemoveDR(guid, spellID, "AURA:" .. key, source or "UNIT_AURA")
    end
    if auraCache[guid] then auraCache[guid][key] = nil end
end

local function ArrayValues(value, maxCount)
    local result = {}
    if SafeType(value) ~= "table" then return result end
    local ok = pcall(function()
        for i = 1, maxCount or 100 do
            local v = value[i]
            if v == nil then break end
            result[#result + 1] = SafeValue(v)
        end
    end)
    if not ok then result.readError = true end
    return result
end

local function AuraDeltaSignature(guid, added, updated, removed, isFull)
    local parts = { tostring(guid), isFull and "F" or "D" }
    local function addIDs(tag, list, field)
        if SafeType(list) ~= "table" then return end
        for _, item in ipairs(list) do
            local id = item
            if field and SafeType(item) == "table" then id = SafeField(item, field) end
            parts[#parts + 1] = tag .. tostring(id)
        end
    end
    addIDs("A", added, "auraInstanceID")
    addIDs("U", updated)
    addIDs("R", removed)
    table.sort(parts)
    return table.concat(parts, ":")
end

local function CaptureAuraDelta(unit, guid, updateInfo)
    if not unit or not guid or SafeType(updateInfo) ~= "table" then return end
    local okAdded, addedRaw = pcall(function() return updateInfo.addedAuras end)
    local okUpdated, updatedRaw = pcall(function() return updateInfo.updatedAuraInstanceIDs end)
    local okRemoved, removedRaw = pcall(function() return updateInfo.removedAuraInstanceIDs end)
    local isFull = SafeField(updateInfo, "isFullUpdate") == true
    if not okAdded then addedRaw = nil end
    if not okUpdated then updatedRaw = nil end
    if not okRemoved then removedRaw = nil end

    local now = Now()
    local signature = AuraDeltaSignature(guid, addedRaw, updatedRaw, removedRaw, isFull)
    local last = auraDedup[signature]
    if last and (now - last) < CONFIG_DEFAULTS.dedupeWindow then
        capture.stats.duplicateAuraCallbacks = (capture.stats.duplicateAuraCallbacks or 0) + 1
        return
    end
    auraDedup[signature] = now

    local added, updated, removed = {}, {}, {}
    if SafeType(addedRaw) == "table" then
        for _, raw in ipairs(addedRaw) do
            local row = NormalizeAura(unit, raw)
            if row then
                added[#added + 1] = row
                ProcessAuraAdded(guid, row, "UNIT_AURA_ADDED")
                if SafeType(row.spellID) == "number" then ScanSpellMetadata(row.spellID, "AURA_ADDED") end
            end
        end
    end

    if SafeType(updatedRaw) == "table" then
        for _, auraID in ipairs(updatedRaw) do
            local auraData, lookupError
            if C_UnitAuras and SafeType(C_UnitAuras.GetAuraDataByAuraInstanceID) == "function" then
                local ok, values = SafeCall(C_UnitAuras.GetAuraDataByAuraInstanceID, unit, auraID)
                if ok then auraData = values[1] else lookupError = Clip(values, 200) end
            else
                lookupError = "GetAuraDataByAuraInstanceID unavailable"
            end
            local normalized = auraData and NormalizeAura(unit, auraData) or nil
            updated[#updated + 1] = { auraInstanceID = SafeValue(auraID), data = normalized, lookupError = lookupError }
            if normalized then
                -- An update is not automatically a fresh DR application. It may be a stack
                -- or duration update; only a genuinely new aura instance increments DR.
                auraCache[guid] = auraCache[guid] or {}
                auraCache[guid][AuraCacheKey(normalized)] = normalized
                if SafeType(normalized.spellID) == "number" then ScanSpellMetadata(normalized.spellID, "AURA_UPDATED") end
            elseif not (auraCache[guid] and auraCache[guid][tostring(auraID)]) then
                capture.stats.unresolvedAuraUpdates = (capture.stats.unresolvedAuraUpdates or 0) + 1
            end
        end
    end

    if SafeType(removedRaw) == "table" then
        for _, auraID in ipairs(removedRaw) do
            local key = tostring(auraID)
            local previous = auraCache[guid] and auraCache[guid][key]
            removed[#removed + 1] = { auraInstanceID = SafeValue(auraID), previousAura = previous }
            ProcessAuraRemoved(guid, previous, auraID, "UNIT_AURA_REMOVED")
        end
    end

    if #added > 0 or #updated > 0 or #removed > 0 or isFull or (not okAdded) or (not okUpdated) or (not okRemoved) then
        Push("auraEvents", {
            event = "UNIT_AURA",
            guid = guid,
            unit = unit,
            full = isFull,
            added = added,
            updated = updated,
            removed = removed,
            addedCount = SafeType(addedRaw) == "table" and #addedRaw or 0,
            updatedIDs = ArrayValues(updatedRaw, 100),
            removedIDs = ArrayValues(removedRaw, 100),
            payloadReadError = (not okAdded) or (not okUpdated) or (not okRemoved),
        })
    end
end

local function ReadAuraList(unit, filter)
    local list = {}
    if not C_UnitAuras or SafeType(C_UnitAuras.GetAuraDataByIndex) ~= "function" then
        return list, "GetAuraDataByIndex unavailable"
    end
    local ended = false
    for index = 1, 80 do
        local ok, values = SafeCall(C_UnitAuras.GetAuraDataByIndex, unit, index, filter)
        if not ok then return list, "index " .. index .. ": " .. Clip(values, 200) end
        local aura = values[1]
        if aura == nil then ended = true; break end
        local row = NormalizeAura(unit, aura)
        if row then list[#list + 1] = row end
    end
    if not ended then return list, "AURA_INDEX_LIMIT_80" end
    return list, nil
end

local function SnapshotAuras(unit, reason)
    if UnitExistsSafe(unit) == false then return end
    local guid = ObserveUnit(unit, reason) or ResolveGUID(unit)
    if not guid then return end

    local helpful, helpfulError = ReadAuraList(unit, "HELPFUL")
    local harmful, harmfulError = ReadAuraList(unit, "HARMFUL")
    if helpfulError or harmfulError then
        Push("auraSnapshots", { guid = guid, unit = unit, reason = reason, readError = helpfulError or harmfulError })
        return
    end

    local newCache, drRows = {}, {}
    local function collect(list)
        for _, aura in ipairs(list) do
            local key = AuraCacheKey(aura)
            newCache[key] = aura
            if SafeType(aura.spellID) == "number" and GetDRCategories(aura.spellID) then
                drRows[#drRows + 1] = { auraInstanceID = aura.auraInstanceID, spellID = aura.spellID, name = aura.name }
            end
        end
    end
    collect(helpful)
    collect(harmful)

    local oldCache = auraCache[guid] or {}
    -- On first observation, current DR auras are recorded as UNKNOWN_ACTIVE: their
    -- previous applications may have happened before the capture or while unobserved.
    for key, aura in pairs(newCache) do
        if not oldCache[key] then
            if GetDRCategories(aura.spellID) then
                MarkDRUnknownActive(guid, aura.spellID, "AURA:" .. key, "SNAPSHOT_UNKNOWN_ACTIVE")
            end
        end
    end
    -- Only infer a removal when both full scans succeeded. This may be delayed by the
    -- snapshot interval, so the log marks it as a snapshot-derived removal.
    for key, oldAura in pairs(oldCache) do
        if not newCache[key] and GetDRCategories(oldAura.spellID) then
            RemoveDR(guid, oldAura.spellID, "AURA:" .. key, "SNAPSHOT_DIFF")
        end
    end
    auraCache[guid] = newCache

    Push("auraSnapshots", {
        guid = guid,
        unit = unit,
        reason = reason,
        drAuras = drRows,
        helpfulReadCount = #helpful,
        harmfulReadCount = #harmful,
    })
end

local function SnapshotAll(reason, includeAuras)
    local units = BuildUnits()
    local seenGUID = {}
    for _, unit in ipairs(units) do
        if UnitExistsSafe(unit) ~= false then
            local guid = ObserveUnit(unit, reason)
            if includeAuras and guid and not seenGUID[guid] then
                seenGUID[guid] = true
                SnapshotAuras(unit, reason)
            end
        end
    end
end

local function CaptureCombatLog()
    capture.stats.combatLogCallbacks = (capture.stats.combatLogCallbacks or 0) + 1
    if SafeType(CombatLogGetCurrentEventInfo) ~= "function" then
        capture.stats.combatLogUnavailable = true
        return
    end
    local ok, values = SafeCall(CombatLogGetCurrentEventInfo)
    if not ok then
        capture.stats.combatLogErrors = (capture.stats.combatLogErrors or 0) + 1
        return
    end
    local subevent = SafeValue(values[2])
    local sourceGUID = SafeValue(values[4])
    local destGUID = SafeValue(values[8])
    local spellID = SafeValue(values[12])
    local spellName = SafeValue(values[13])
    local auraType = SafeValue(values[15])
    local missType = SafeValue(values[15])

    if IsPlayerGUID(destGUID) and SafeType(spellID) == "number" then
        if subevent == "SPELL_AURA_APPLIED" then
            if auraType == "DEBUFF" and GetDRCategories(spellID) then
                ApplyDR(destGUID, spellID, "CLEU:" .. tostring(spellID) .. ":" .. tostring(values[1]), "COMBAT_LOG_APPLIED")
            end
        elseif subevent == "SPELL_AURA_REMOVED" then
            if auraType == "DEBUFF" and GetDRCategories(spellID) then
                RemoveDR(destGUID, spellID, nil, "COMBAT_LOG_REMOVED")
            end
        elseif subevent == "SPELL_MISSED" and missType == "IMMUNE" then
            Push("combatLog", {
                subevent = subevent,
                sourceGUID = sourceGUID,
                destGUID = destGUID,
                spellID = spellID,
                spellName = spellName,
                missType = missType,
                note = "IMMUNE_RESULT; does not prove the exact DR stage",
            })
            return
        end
    end

    if not CONFIG_DEFAULTS.keepCombatLog then return end
    local interesting = {
        SPELL_CAST_START = true, SPELL_CAST_SUCCESS = true, SPELL_CAST_FAILED = true,
        SPELL_INTERRUPT = true, SPELL_AURA_APPLIED = true, SPELL_AURA_REFRESH = true,
        SPELL_AURA_REMOVED = true, SPELL_AURA_APPLIED_DOSE = true,
        SPELL_AURA_REMOVED_DOSE = true, SPELL_DISPEL = true, SPELL_STOLEN = true,
        SPELL_MISSED = true, SPELL_SUMMON = true, SPELL_RESURRECT = true,
    }
    if not interesting[subevent] then return end
    if not IsPlayerGUID(sourceGUID) and not IsPlayerGUID(destGUID) then return end
    Push("combatLog", {
        combatTimestamp = SafeValue(values[1]),
        subevent = subevent,
        sourceGUID = sourceGUID,
        sourceName = SafeValue(values[5]),
        sourceFlags = SafeValue(values[6]),
        destGUID = destGUID,
        destName = SafeValue(values[9]),
        destFlags = SafeValue(values[10]),
        spellID = spellID,
        spellName = spellName,
        auraType = auraType,
        missType = missType,
    })
    if SafeType(spellID) == "number" then ScanSpellMetadata(spellID, "COMBAT_LOG") end
end

local function CaptureNameplate(unit, event)
    local guid = ObserveUnit(unit, event) or ResolveGUID(unit)
    Push("nameplates", { event = event, unit = unit, guid = guid, unitExists = UnitExistsSafe(unit) })
    local entry = guid and capture.units[guid] or nil
    if event == "NAME_PLATE_UNIT_ADDED" and guid then
        if entry then
            entry.nameplateTokens = entry.nameplateTokens or {}
            entry.nameplateTokens[unit] = true
            entry.visibleNameplateCount = CountKeys(entry.nameplateTokens)
            entry.everNameplate = true
        end
        if entry and entry.isEnemy == true and InitializeDRTracking then
            InitializeDRTracking(guid, "NAME_PLATE_UNIT_ADDED")
        end
        SnapshotAuras(unit, "NAME_PLATE_UNIT_ADDED")
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        -- Unit tokens are recycled. Retain identity history, but invalidate DR
        -- confidence when the last visible nameplate for this GUID disappears.
        if entry and entry.nameplateTokens then
            entry.nameplateTokens[unit] = nil
            entry.visibleNameplateCount = CountKeys(entry.nameplateTokens)
            if entry.visibleNameplateCount == 0 and entry.isEnemy == true and InvalidateDRTracking then
                InvalidateDRTracking(guid, "NAME_PLATE_UNIT_REMOVED")
            end
        elseif InvalidateDRTracking then
            InvalidateDRTracking(guid, "NAME_PLATE_UNIT_REMOVED")
        end
        if tokenToGUID[unit] == guid then tokenToGUID[unit] = nil end
        if capture.tokenToGUID[unit] == guid then capture.tokenToGUID[unit] = nil end
    end
end

local function CaptureMatchContext(reason)
    local instanceValues = {}
    local ivOK, iv = SafeCall(GetInstanceInfo)
    if ivOK then
        for i = 1, math.min(iv.n or #iv, 10) do instanceValues[i] = SafeValue(iv[i]) end
    end
    local inInstance, instanceType
    local iiOK, ii = SafeCall(IsInInstance)
    if iiOK then inInstance, instanceType = SafeValue(ii[1]), SafeValue(ii[2]) end
    local pvp = {}
    if C_PvP then
        for _, name in ipairs({ "GetActiveMatchState", "GetActiveMatchDuration", "GetActiveMatchWinner", "IsArena", "IsBattleground", "IsActiveBattlefield", "IsRatedArena", "IsRatedBattleground", "IsSoloShuffle", "IsRatedSoloShuffle", "IsSoloRBG", "IsRatedSoloRBG" }) do
            if SafeType(C_PvP[name]) == "function" then
                local ok, values = SafeCall(C_PvP[name])
                pvp[name] = ok and SafeValue(values[1]) or ("ERROR: " .. Clip(values, 200))
            end
        end
    end
    local row = { reason = reason, inInstance = inInstance, instanceType = instanceType, instanceInfo = instanceValues, pvp = pvp }
    capture.matchContext = capture.matchContext or {}
    capture.matchContext[#capture.matchContext + 1] = { t = Elapsed(), data = row }
    Push("matchEvents", { event = "PVP_CONTEXT", reason = reason, context = row })
end

local function CaptureScoreboard(reason)
    if not C_PvP or SafeType(C_PvP.GetScoreInfo) ~= "function" then
        Diagnostic("SCOREBOARD_UNAVAILABLE", "C_PvP.GetScoreInfo unavailable")
        return
    end
    local rows = {}
    local nilCount = 0
    for index = 1, 80 do
        local ok, values = SafeCall(C_PvP.GetScoreInfo, index)
        if not ok then
            Diagnostic("SCORE_API_ERROR", "GetScoreInfo index " .. index .. ": " .. Clip(values, 200))
            break
        end
        local info = values[1]
        if info == nil then
            nilCount = nilCount + 1
            if nilCount >= 2 then break end
        else
            nilCount = 0
            rows[#rows + 1] = { index = index, info = CloneSafe(info) }
        end
    end
    Push("scoreboards", { reason = reason, rows = rows })
end

local function CaptureLocalMetadata()
    local build = {}
    local buildOK, bvals = SafeCall(GetBuildInfo)
    if buildOK then for i = 1, math.min(bvals.n or #bvals, 5) do build[i] = SafeValue(bvals[i]) end end
    local class = {}
    local classOK, cvals = SafeCall(UnitClass, "player")
    if classOK then for i = 1, math.min(cvals.n or #cvals, 3) do class[i] = SafeValue(cvals[i]) end end
    local race = {}
    local raceOK, rvals = SafeCall(UnitRace, "player")
    if raceOK then for i = 1, math.min(rvals.n or #rvals, 3) do race[i] = SafeValue(rvals[i]) end end
    local specIndex = FirstCall(GetSpecialization)
    local specInfo
    if SafeType(specIndex) == "number" then
        local specOK, svals = SafeCall(GetSpecializationInfo, specIndex)
        if specOK then for i = 1, math.min(svals.n or #svals, 8) do specInfo = specInfo or {}; specInfo[i] = SafeValue(svals[i]) end end
    end
    capture.header = {
        addonVersion = VERSION,
        interface = INTERFACE,
        startDate = date("%Y-%m-%d %H:%M:%S"),
        build = build,
        playerGUID = SafeUnitGUID("player"),
        playerName = SafeValue(FirstCall(UnitName, "player")),
        playerClass = class,
        playerRace = race,
        specializationIndex = SafeValue(specIndex),
        specializationInfo = specInfo,
        drDatabase = "DRList-1.0 Retail spellList v82 baseline; Firestorm 12.0.7 not independently verified",
        drResetSeconds = tonumber(SecretGateTestDB.settings and SecretGateTestDB.settings.drResetSeconds) or CONFIG_DEFAULTS.drResetSeconds,
    }
end

CountKeys = function(tbl)
    local n = 0
    for _ in pairs(tbl or {}) do n = n + 1 end
    return n
end

local function CleanupDedupe()
    local now = Now()
    for key, item in pairs(castDedup) do
        if now - (item.t or 0) > 90 then castDedup[key] = nil end
    end
    for key, t in pairs(auraDedup) do
        if now - t > 2 then auraDedup[key] = nil end
    end
    for key, item in pairs(drApplyDedup) do
        if now - (item.t or 0) > 2 then drApplyDedup[key] = nil end
    end
    for key, t in pairs(drRemoveDedup) do
        if now - t > 2 then drRemoveDedup[key] = nil end
    end
    -- Expired DR states are retained for the run's final analysis but reset to the
    -- known first-use state so the next application is counted as a fresh DR chain.
    if capture then
        local elapsed = now - (capture.startClock or now)
        for guid, categories in pairs(capture.drStates or {}) do
            for category, state in pairs(categories) do
                if state.resetAt and elapsed >= state.resetAt and (state.activeCount or 0) == 0 then
                    state.applies = 0
                    state.fraction = 1.0
                    state.stageKnown = true
                    state.resetAt = nil
                    Push("drEvents", { action = "RESET_EXPIRED", guid = guid, category = category, applies = 0, fraction = 1.0, stageKnown = true })
                end
            end
        end
        -- Keep cooldown state records but mark expired ones as ready in the live summary.
        for guid, spells in pairs(capture.cooldownStates or {}) do
            for _, state in pairs(spells) do
                if state.readyAt and elapsed >= state.readyAt then state.ready = true end
            end
        end
    end
end

local function StartCapture()
    if active then print(ADDON_NAME .. ": recording is already running."); return end
    tokenToGUID, auraCache, castDedup, auraDedup, drApplyDedup, drRemoveDedup = {}, {}, {}, {}, {}, {}
    discoveryElapsed, auraSnapshotElapsed, cleanupElapsed = 0, 0, 0
    sequence = 0
    SecretGateTestDB.settings = SecretGateTestDB.settings or {}
    for key, value in pairs(CONFIG_DEFAULTS) do
        if SecretGateTestDB.settings[key] == nil then SecretGateTestDB.settings[key] = value end
    end

    capture = {
        version = VERSION,
        interface = INTERFACE,
        startClock = Now(),
        startDate = date("%Y-%m-%d %H:%M:%S"),
        manualControl = true,
        mode = "MANUAL",
        casts = {},
        auraEvents = {},
        auraSnapshots = {},
        drEvents = {},
        combatLog = {},
        nameplates = {},
        unitEvents = {},
        scoreboards = {},
        matchEvents = {},
        diagnostics = {},
        cooldownEvents = {},
        units = {},
        spells = {},
        castStats = {},
        cooldownStates = {},
        drStates = {},
        tokenToGUID = {},
        recordCounts = {},
        dropped = {},
        eventCounts = {},
        stats = {
            duplicateCastCallbacks = 0,
            duplicateAuraCallbacks = 0,
            duplicateDRApplies = 0,
            unresolvedAuraUpdates = 0,
            combatLogCallbacks = 0,
            combatLogErrors = 0,
            totalDropped = 0,
        },
        apiErrorCount = 0,
        cooldownDatabase = "small baseline estimates + configurable overrides; verify against Firestorm 12.0.7",
    }
    for bucket in pairs(LIMITS) do
        capture[bucket] = capture[bucket] or {}
        capture.dropped[bucket] = 0
        capture.recordCounts[bucket] = 0
    end

    active = true
    SecretGateTestDB.capture = capture
    capture.eventRegistration = CloneSafe(eventRegistration)
    CaptureLocalMetadata()
    CaptureMatchContext("START")
    SnapshotAll("START", true)
    CaptureScoreboard("START")
    Push("matchEvents", { event = "CAPTURE_START", manualControl = true, mode = "MANUAL" })
    print("|cff00ff00SecretGateTest v" .. VERSION .. ":|r recording started.")
    print("Use /sgt status while recording; /sgt stop at the end, then /reload or logout to save.")
end

local function FinalizeCapture(reason, doFinalSnapshot)
    if not active or not capture then return end
    if doFinalSnapshot then
        SnapshotAll("STOP", true)
        CaptureMatchContext("STOP")
        CaptureScoreboard("STOP")
    end
    Push("matchEvents", { event = "CAPTURE_STOP", reason = reason })
    active = false
    capture.endDate = date("%Y-%m-%d %H:%M:%S")
    capture.duration = Now() - capture.startClock
    capture.complete = true
    capture.stopReason = reason
    capture.eventCount = sequence
    capture.unitCount = CountKeys(capture.units)
    capture.spellCount = CountKeys(capture.spells)
    capture.totalDropped = capture.stats.totalDropped or 0
    capture.stats.castDedupEntriesAtStop = CountKeys(castDedup)
    capture.stats.auraDedupEntriesAtStop = CountKeys(auraDedup)
    capture.stats.cooldownGUIDs = CountKeys(capture.cooldownStates)
    capture.stats.drGUIDs = CountKeys(capture.drStates)
    SecretGateTestDB.capture = capture
    SecretGateTestDB.lastRun = capture.endDate
    SecretGateTestDB.version = VERSION
    print("|cff00ff00SecretGateTest:|r recording stopped (" .. tostring(reason) .. ").")
    print("Duration " .. string.format("%.1f", capture.duration) .. "s | units " .. tostring(capture.unitCount) .. " | spells " .. tostring(capture.spellCount))
    print("Casts " .. tostring(#capture.casts) .. " | aura events " .. tostring(#capture.auraEvents) .. " | DR events " .. tostring(#capture.drEvents))
    print("Dropped " .. tostring(capture.totalDropped) .. " | API errors " .. tostring(capture.apiErrorCount))
    print("WoW writes SavedVariables on logout or /reload; it cannot be flushed to disk mid-match by addon code.")
end

local function StopCapture()
    if not active then print(ADDON_NAME .. ": no active recording."); return end
    FinalizeCapture("MANUAL", true)
end

local function Status()
    if not capture then
        print(ADDON_NAME .. ": ready. Nothing recorded. Use /sgt start.")
        return
    end
    local duration = active and Elapsed() or (capture.duration or 0)
    print("|cffffd000SecretGateTest v" .. VERSION .. "|r " .. (active and "|cffff2020RECORDING|r" or "stopped"))
    print("Duration " .. string.format("%.1f", duration) .. "s | active " .. tostring(active) .. " | complete " .. tostring(capture.complete == true))
    for _, bucket in ipairs({ "casts", "auraEvents", "auraSnapshots", "drEvents", "combatLog", "nameplates", "unitEvents", "scoreboards", "matchEvents", "cooldownEvents", "diagnostics" }) do
        print(bucket .. ": " .. tostring(#(capture[bucket] or {})) .. " (dropped " .. tostring((capture.dropped and capture.dropped[bucket]) or 0) .. ")")
    end
    print("Duplicate casts merged " .. tostring(capture.stats.duplicateCastCallbacks or 0) .. " | duplicate auras merged " .. tostring(capture.stats.duplicateAuraCallbacks or 0))
    print("DR applications deduped " .. tostring(capture.stats.duplicateDRApplies or 0) .. " | CLEU callbacks " .. tostring(capture.stats.combatLogCallbacks or 0))
    print("API errors " .. tostring(capture.apiErrorCount or 0) .. " | total dropped " .. tostring(capture.stats.totalDropped or 0))
    if capture.stats.lastError then print("Last error: " .. tostring(capture.stats.lastError)) end
end

local function SnapshotCommand()
    if not active then print(ADDON_NAME .. ": not recording."); return end
    SnapshotAll("MANUAL", true)
    CaptureMatchContext("MANUAL")
    print(ADDON_NAME .. ": manual unit/aura reconciliation saved.")
end

local function ScoreCommand()
    if not active then print(ADDON_NAME .. ": not recording."); return end
    CaptureScoreboard("MANUAL")
    print(ADDON_NAME .. ": scoreboard snapshot attempted.")
end

local function AddManualMark(message)
    if not active then print(ADDON_NAME .. ": start recording first."); return end
    Push("matchEvents", {
        event = "MANUAL_MARK",
        text = Clip(message or "manual", 300),
        targetGUID = SafeUnitGUID("target"),
    })
    print(ADDON_NAME .. ": marker recorded.")
end

local function SetCooldownOverride(spellText, secondsText)
    local spellID = tonumber(spellText)
    if not spellID then print("Usage: /sgt cd SPELLID SECONDS  (use 0 to disable estimate)"); return end
    if string.lower(secondsText or "") == "off" or tonumber(secondsText) == 0 then
        cooldownOverrides[tostring(spellID)] = false
        SecretGateTestDB.cooldownOverrides = cooldownOverrides
        print("SecretGateTest: cooldown estimate disabled for spell " .. spellID)
        return
    end
    local seconds = tonumber(secondsText)
    if not seconds or seconds < 1 or seconds > 3600 then
        print("Cooldown must be between 1 and 3600 seconds.")
        return
    end
    cooldownOverrides[tostring(spellID)] = seconds
    SecretGateTestDB.cooldownOverrides = cooldownOverrides
    print("SecretGateTest: spell " .. spellID .. " cooldown estimate set to " .. seconds .. "s.")
end

local function SetDRReset(secondsText)
    local seconds = tonumber(secondsText)
    if not seconds or seconds < 5 or seconds > 40 then
        print("Usage: /sgt drreset SECONDS  (valid range 5-40; upstream Retail baseline 16.5)")
        return
    end
    SecretGateTestDB.settings = SecretGateTestDB.settings or {}
    SecretGateTestDB.settings.drResetSeconds = seconds
    if capture and active then
        capture.header = capture.header or {}
        capture.header.drResetSeconds = seconds
        Diagnostic("DR_RESET_CHANGED", "Default DR reset set to " .. seconds .. " seconds")
    end
    print("SecretGateTest: default DR reset set to " .. seconds .. "s for future/current tracking.")
end

local function ClearCapture()
    if active then print("Stop the recording before clearing it."); return end
    SecretGateTestDB.capture = nil
    print("SecretGateTest: saved capture reference cleared. This does not delete exported copies.")
end

local function HandleEvent(event, args)
    if not active or not capture then return end
    capture.eventCounts[event] = (capture.eventCounts[event] or 0) + 1

    if event == "COMBAT_LOG_EVENT_UNFILTERED" then
        CaptureCombatLog()
        return
    end
    if string.find(event, "^UNIT_SPELLCAST_") then
        CaptureCast(event, args)
        return
    end
    if event == "UNIT_AURA" then
        local unit = IsUnitToken(args[1]) and args[1] or nil
        if unit then
            local guid = ObserveUnit(unit, event) or ResolveGUID(unit)
            if guid then CaptureAuraDelta(unit, guid, args[2]) end
        end
        return
    end
    if event == "NAME_PLATE_UNIT_ADDED" or event == "NAME_PLATE_UNIT_REMOVED" then
        if IsUnitToken(args[1]) then CaptureNameplate(args[1], event) end
        return
    end
    if event == "PLAYER_TARGET_CHANGED" then
        local guid = ObserveUnit("target", event)
        Push("unitEvents", { event = event, unit = "target", guid = guid })
        if guid then SnapshotAuras("target", event) end
        return
    end
    if event == "PLAYER_FOCUS_CHANGED" then
        local guid = ObserveUnit("focus", event)
        Push("unitEvents", { event = event, unit = "focus", guid = guid })
        if guid then SnapshotAuras("focus", event) end
        return
    end
    if event == "UPDATE_MOUSEOVER_UNIT" then
        local guid = ObserveUnit("mouseover", event)
        Push("unitEvents", { event = event, unit = "mouseover", guid = guid })
        if guid then SnapshotAuras("mouseover", event) end
        return
    end
    if event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_SPECIALIZATION_CHANGED"
        or event == "PLAYER_TALENT_UPDATE" or event == "PLAYER_PVP_TALENT_UPDATE"
        or event == "TRAIT_CONFIG_UPDATED" or event == "TRAIT_CONFIG_LIST_UPDATED"
        or event == "SPELLS_CHANGED" then
        SnapshotAll(event, false)
        Push("matchEvents", { event = event })
        return
    end
    if event == "PVP_SCOREBOARD_UPDATE" or event == "UPDATE_BATTLEFIELD_SCORE" or event == "PVP_MATCH_COMPLETE" then
        CaptureMatchContext(event)
        CaptureScoreboard(event)
        Push("matchEvents", { event = event, args = CloneSafe(args) })
        return
    end
    if event == "PLAYER_LOGOUT" then
        FinalizeCapture("PLAYER_LOGOUT", false)
        return
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_DEAD" or event == "PLAYER_ALIVE"
        or event == "PLAYER_UNGHOST" or event == "DUEL_REQUESTED" or event == "DUEL_INBOUNDS"
        or event == "DUEL_OUTOFBOUNDS" or event == "DUEL_FINISHED" or event == "PVP_MATCH_ACTIVE"
        or event == "PVP_MATCH_INACTIVE" or event == "PVP_MATCH_STATE_CHANGED"
        or event == "PLAYER_ENTERING_BATTLEGROUND" or event == "PLAYER_JOINED_PVP_MATCH"
        or event == "UPDATE_BATTLEFIELD_STATUS" then
        Push("matchEvents", { event = event, args = CloneSafe(args) })
        if event == "PLAYER_DEAD" or event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" then
            Push("unitEvents", { event = event, guid = SafeUnitGUID("player") })
        end
        CaptureMatchContext(event)
        return
    end
end

local watchedEvents = {
    "UNIT_AURA",
    "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_FAILED_QUIET",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_DELAYED",
    "UNIT_SPELLCAST_INTERRUPTIBLE", "UNIT_SPELLCAST_NOT_INTERRUPTIBLE",
    "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_CHANNEL_UPDATE",
    "UNIT_SPELLCAST_EMPOWER_START", "UNIT_SPELLCAST_EMPOWER_UPDATE", "UNIT_SPELLCAST_EMPOWER_STOP",
    "UNIT_SPELLCAST_RETICLE_CLEAR", "UNIT_SPELLCAST_RETICLE_TARGET",
    "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "NAME_PLATE_UNIT_BEHIND_CAMERA_CHANGED",
    "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "UPDATE_MOUSEOVER_UNIT",
    "GROUP_ROSTER_UPDATE", "UNIT_NAME_UPDATE", "UNIT_FACTION", "UNIT_CONNECTION",
    "UNIT_FLAGS", "UNIT_MODEL_CHANGED", "UNIT_LEVEL",
    "COMBAT_LOG_EVENT_UNFILTERED",
    "PLAYER_ENTERING_WORLD", "PLAYER_ENTERING_BATTLEGROUND", "PLAYER_JOINED_PVP_MATCH",
    "PVP_MATCH_ACTIVE", "PVP_MATCH_INACTIVE", "PVP_MATCH_COMPLETE", "PVP_MATCH_STATE_CHANGED",
    "PVP_SCOREBOARD_UPDATE", "UPDATE_BATTLEFIELD_SCORE", "UPDATE_BATTLEFIELD_STATUS",
    "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "PLAYER_LOGOUT",
    "PLAYER_SPECIALIZATION_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_TALENT_UPDATE",
    "PLAYER_PVP_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED", "TRAIT_CONFIG_LIST_UPDATED", "SPELLS_CHANGED",
    "DUEL_REQUESTED", "DUEL_INBOUNDS", "DUEL_OUTOFBOUNDS", "DUEL_FINISHED",
}

for _, event in ipairs(watchedEvents) do
    local ok, err = pcall(function() frame:RegisterEvent(event) end)
    eventRegistration[event] = ok and "registered" or ("failed: " .. Clip(err, 200))
end

frame:SetScript("OnEvent", function(_, event, ...)
    if not active or not capture then return end
    local args = Pack(...)
    local ok, err = pcall(function() HandleEvent(event, args) end)
    if not ok then RecordError("OnEvent:" .. tostring(event), err) end
end)

frame:SetScript("OnUpdate", function(_, delta)
    if not active or not capture then return end
    local ok, err = pcall(function()
        discoveryElapsed = discoveryElapsed + delta
        auraSnapshotElapsed = auraSnapshotElapsed + delta
        cleanupElapsed = cleanupElapsed + delta

        local discoveryPeriod = tonumber(SecretGateTestDB.settings and SecretGateTestDB.settings.unitDiscoverySeconds) or CONFIG_DEFAULTS.unitDiscoverySeconds
        if discoveryElapsed >= discoveryPeriod then
            discoveryElapsed = discoveryElapsed - discoveryPeriod
            for _, unit in ipairs(BuildUnits()) do
                if UnitExistsSafe(unit) ~= false then ObserveUnit(unit, "PERIODIC_DISCOVERY") end
            end
        end

        local snapshotPeriod = tonumber(SecretGateTestDB.settings and SecretGateTestDB.settings.auraSnapshotSeconds) or CONFIG_DEFAULTS.auraSnapshotSeconds
        if auraSnapshotElapsed >= snapshotPeriod then
            auraSnapshotElapsed = auraSnapshotElapsed - snapshotPeriod
            local seen = {}
            for i = 1, 40 do
                local unit = "nameplate" .. i
                if UnitExistsSafe(unit) ~= false then
                    local guid = ResolveGUID(unit) or ObserveUnit(unit, "PERIODIC_AURA_SNAPSHOT")
                    if guid and not seen[guid] then
                        seen[guid] = true
                        SnapshotAuras(unit, "PERIODIC_NAMEPLATE_RECONCILE")
                    end
                end
            end
        end

        if cleanupElapsed >= 5.0 then
            cleanupElapsed = cleanupElapsed - 5.0
            CleanupDedupe()
        end
    end)
    if not ok then RecordError("OnUpdate", err) end
end)

local function ShowHelp()
    print("SecretGateTest v" .. VERSION .. " commands:")
    print("/sgt start                 - start a manual recording")
    print("/sgt stop                  - stop, take final snapshots and finalize")
    print("/sgt status                - show event counts, duplicate merges, drops and errors")
    print("/sgt snapshot              - reconcile visible units and DR auras now")
    print("/sgt score                 - capture scoreboard now")
    print("/sgt mark TEXT             - add a timestamped marker")
    print("/sgt cd SPELLID SECONDS    - override estimated cooldown; use OFF to disable")
    print("/sgt drreset SECONDS       - change default DR reset window (upstream Retail baseline 16.5)")
    print("/sgt clear                 - clear the current saved capture (only when stopped)")
    print("Recording is manual. PLAYER_LOGOUT finalizes automatically; /reload/logout saves SavedVariables.")
end

SLASH_SECRETGATETEST1 = "/sgt"
SLASH_SECRETGATETEST2 = "/secretgate"
SlashCmdList["SECRETGATETEST"] = function(message)
    local slashOK, slashError = pcall(function()
    local command, rest = string.match(string.lower(message or ""), "^(%S*)%s*(.-)$")
    if command == "start" then
        StartCapture()
    elseif command == "stop" then
        StopCapture()
    elseif command == "status" then
        Status()
    elseif command == "snapshot" then
        SnapshotCommand()
    elseif command == "score" then
        ScoreCommand()
    elseif command == "mark" then
        AddManualMark(rest)
    elseif command == "cd" then
        local spellText, secondsText = string.match(rest, "^(%S+)%s*(%S*)$")
        SetCooldownOverride(spellText, secondsText)
    elseif command == "drreset" then
        SetDRReset(rest)
    elseif command == "clear" then
        ClearCapture()
    else
        ShowHelp()
    end
    end)
    if not slashOK then RecordError("SlashCommand", slashError) end
end

print("|cff00ff00SecretGateTest v" .. VERSION .. " loaded.|r MANUAL ONLY. Use /sgt help.")
print("The addon does not auto-start or auto-stop on battleground transitions.")
