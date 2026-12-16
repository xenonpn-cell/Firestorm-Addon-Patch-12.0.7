-- SavedVariables bootstrap.
-- The TOC must declare LoadSavedVariablesFirst: 1 and SavedVariables: FirestormWaittnbleed.
-- The two legacy globals are also declared in the supplied migration TOC so their
-- previous values can be merged into the new root table on the first upgraded load.
local FirestormRoot = type(_G.FirestormWaittnbleed) == "table" and _G.FirestormWaittnbleed or {}
_G.FirestormWaittnbleed = FirestormRoot

-- Runtime-only diagnostics: intentionally not SavedVariables. It survives module
-- scopes during this UI session, but is naturally cleared by /reload/loading screen.
local FWRuntimeErrors = type(_G.FirestormWaittnbleedRuntimeErrors) == "table"
    and _G.FirestormWaittnbleedRuntimeErrors or {}
_G.FirestormWaittnbleedRuntimeErrors = FWRuntimeErrors

local function MergeMissing(dst, src)
    if type(dst) ~= "table" or type(src) ~= "table" then return end
    for key, value in pairs(src) do
        if dst[key] == nil then
            if type(value) == "table" then
                local copy = {}
                MergeMissing(copy, value)
                dst[key] = copy
            else
                dst[key] = value
            end
        elseif type(dst[key]) == "table" and type(value) == "table" then
            MergeMissing(dst[key], value)
        end
    end
end

FirestormRoot.ui = type(FirestormRoot.ui) == "table" and FirestormRoot.ui or {}
FirestormRoot.tracker = type(FirestormRoot.tracker) == "table" and FirestormRoot.tracker or {}
-- One saved category-to-texture map is shared by presentation only. The three DR
-- trackers keep their own event ledgers, timers, counters and stage calculations.
FirestormRoot.ui.drCategoryIcons = type(FirestormRoot.ui.drCategoryIcons) == "table"
    and FirestormRoot.ui.drCategoryIcons or {}
FirestormRoot.ui.drCategoryIconVersion = tonumber(FirestormRoot.ui.drCategoryIconVersion) or 0
MergeMissing(FirestormRoot.ui, _G.FirestormWaittnbleedPlatesAndFramesDB)
MergeMissing(FirestormRoot.tracker, _G.FirestormWaittnbleedDB)
-- Normalize shared icon settings after legacy tables are merged. These tables are
-- presentation settings only; no DR state or event data is copied between modules.
FirestormRoot.ui.drCategoryIcons = type(FirestormRoot.ui.drCategoryIcons) == "table"
    and FirestormRoot.ui.drCategoryIcons or {}
FirestormRoot.ui.drCategoryIconVersion = tonumber(FirestormRoot.ui.drCategoryIconVersion) or 0

do -- UI / nameplate module scope
-- FirestormWaittnbleed
-- Integrated custom frames, nameplates and PvP cooldown / diminishing-return tracker.
-- 1.53.0: MY DR panel now follows the shared map-open visibility state; it hides with all other addon UI and returns on map close.
--         DR tracking, reset timers and state continue updating independently while hidden.
-- 1.52.0: Added independent horizontally centered player important-buff bar with 30px
--         icons, duration counters, edit-only drag preview, saved position and MY BUFFS config.
--         Custom spell-ID selection and default important offensive/defensive buffs share
--         the same exact active-aura snapshot used by the config's live duration list.
-- 1.51.0: Rogue combo display reads charged slot indices for distinct black/blue square art;
--         original black/red orb rendering is unchanged for ordinary combo points.
-- 1.50.0: Fixed category icon persistence/lookup through one canonical save/reset path;
--            DR tab now edits and previews each shared category icon directly.
-- 1.49.0: One canonical configurable DR category icon map now feeds MY DR,
--            nameplate/unit DR rows and arena DR cards. Config shows each effective
--            category texture. All three DR state engines remain independent.
-- 1.48.0: Added a separate third Arena Partner frame for 3v3 and large, faction-
--            styled stun-trinket cooldown displays on both teammate frames.
-- 1.47.0: Independent MY DR tracker enforces the PvP two-application cap: first is yellow,
--            second is red/immune; further same-category applications are ignored until reset.
-- 1.46.0: Independent draggable player castbar with cast/channel timing, icon and spell-name
--            overlay above the progress fill. Replaces the attached player-frame castbar display.
-- 1.45.0: GUID/castGUID-aware nameplate cast lifecycle, start-event grace, transient API-gap
--            reconciliation, delayed/channel/empower updates and cast-specific interrupt feedback.
-- 1.22.0: GUID/category/application-ledger DR tracking, removal identity precedence, baseline-stage accounting,
-- canonical tracker-side DR icon setter, and visible per-category countdowns.
-- 1.40.0: Independent arena-partner frame with health/power values and a
--            BigDebuffs portrait, controlled by the existing Arena Mode setting.
-- 1.41.0: Arena-partner health and power labels now reuse the same compact
--            number formatter as the player/target frames (100k, 1.2m, etc.).
-- 1.42.0: Added secure left/right click targeting to the custom player frame and
--            arena-partner frame, using the same SecureUnitButtonTemplate action
--            as the addon's compact group frames. Existing visual/data logic retained.
-- 1.43.0: Arena enemy cards now each have a secure click layer statically bound
--            to their matching arena1..arena5 unit token. Existing panel data and
--            player/partner click behavior retained.
-- 1.44.0: Arena-only state hardening: GUID-verified health/death reads, clear
--            unbound slots, stable faction trinket icons and GUID-only trinket
--            state, bounded native DR countdowns, and no persistent IMM tiles.
--            Existing non-arena frame and tracker modules are unchanged.
-- 1.31.0: 12.0.7 spell-data coverage audit; Devourer CC/defensive/cooldown additions;
--            DR aura visual-list parity. Existing runtime tracking logic retained.
-- 1.18.0: category-aware DR custom icon rendering in both UI rows, native unit tooltips
-- on player/target/target-of-target/focus frames, and separate large/small helpful-buff
-- rows on nameplates. NPC aura collection/cache logic and PvP CD/DR observation logic
-- are intentionally unchanged from 1.17.0.
-- No memory patching, native-function hooks, or secret-value extraction.

local ADDON, NS = ...
local VERSION = "1.53.0"

local UNKNOWN_ICON = 134400
local UPDATE_INTERVAL = 0.12
local NAMEPLATE_AURA_REFRESH = 0.70
local FRAME_AURA_REFRESH = 0.70

local DB = FirestormRoot.ui
_G.FirestormWaittnbleedUIRuntime = type(_G.FirestormWaittnbleedUIRuntime) == "table" and _G.FirestormWaittnbleedUIRuntime or {}
-- The partner frame is recreated on each UI load; do not retain stale frame or
-- ticker handles across /reload. Only saved placement lives in SavedVariables.
_G.FirestormWaittnbleedUIRuntime.arenaPartner = {}
_G.FirestormWaittnbleedUIRuntime.arenaPartner3 = {}
_G.FirestormWaittnbleedUIRuntime.playerCastBar = {}
_G.FirestormWaittnbleedUIRuntime.importantBuffBar = {}
local playerBuffBarState = _G.FirestormWaittnbleedUIRuntime.importantBuffBar
_G.FirestormWaittnbleedUIRuntime.mapOpen = false
_G.FirestormWaittnbleedUIRuntime.savedVisibility = nil
_G.FirestormWaittnbleedUIRuntime.recentInterruptCasts = {}
_G.FirestormWaittnbleedUIRuntime.sentInterruptCasts = {}
_G.FirestormWaittnbleedUIRuntime.pendingInterrupts = {}
_G.FirestormWaittnbleedClassColorCache = type(_G.FirestormWaittnbleedClassColorCache) == "table" and _G.FirestormWaittnbleedClassColorCache or {}

local DEFAULTS = {
    editMode = false,
    showComboPoints = true,
    comboPointMax = 7,
    positions = {},
    playerBuffBar = {
        includeDefaults = true,
        customSpellIDs = {},
        iconSize = 30,
    },
    partyFrameStyle = "simple", -- simple = name + health only; full = all current party details
    showGroupFrameAuras = false, -- keep party/raid aura rows off unless explicitly enabled
    auraFilters = { HARMFUL = {}, HELPFUL = {} },
    onlyShowSelectedAuras = { HARMFUL = false, HELPFUL = false },
    customIcons = {},
    -- Defaults for compact, player-only nameplate aura presentation.
    nameplateOnlyPlayerAuras = true,
    nameplateAuraMode = "important", -- "important" or "all" (player-sourced only)
    bigDebuffPortraitEnabled = true,
    bigDebuffPortraitSize = 44,
    nameplateOffsetX = 0,
    nameplateOffsetY = 0,
    showCCAlerts = true,
    allyCCMode = "healers", -- "healers" (default) or "all"
    showEnemyCooldowns = true,
    showFriendlyCooldowns = true,
    showDR = true,
    drResetSeconds = 16.5,
    showInterrupts = true,
    showCombatAlerts = true,
    maxCooldownIcons = 4,

    enabled = true,
    showPlayerFrame = true,
    showTargetFrame = true,
    showTargetOfTarget = true,
    showFocusFrame = true,
    showGroupFrames = true,
    showRaidFrames = true,
    arenaModeEnabled = true,
    showArenaFrames = true,
    showBossFrames = true,
    showNameplates = true,
    showFriendlyNameplates = true,
    showAuras = true,
    showBuffs = true,
    showDebuffs = true,
    showCastBars = true,
    showPowerBar = true,
    showPercentText = true,
    showLevelText = true,
    hideBlizzardUnitFrames = true,
    hideBlizzardNameplateFrames = true,
    nameplateWidth = 220,
    nameplateHeight = 24,
    nameplateBuffCount = 6,
    nameplateDebuffCount = 6,
    frameAuraCount = 4,
    nameplateAuraSize = 21,
    frameAuraSize = 18,
    importantAuraSize = 24,
    frameWidth = 270,
    frameHeight = 82,
    frameScale = 1.0,
    nameplateScale = 1.0,
}

local function CopyDefaults(dst, src)
    for key, value in pairs(src) do
        if type(value) == "table" then
            if type(dst[key]) ~= "table" then dst[key] = {} end
            CopyDefaults(dst[key], value)
        elseif dst[key] == nil then
            dst[key] = value
        end
    end
end
CopyDefaults(DB, DEFAULTS)
if DB.allyCCMode ~= "all" then DB.allyCCMode = "healers" end
DB.showTargetOfTarget = DB.showTargetOfTarget ~= false
-- This build is deliberately custom-UI-only. Keep both player factions' custom
-- nameplates enabled and never reveal Blizzard's native unit/nameplate visuals.
DB.enabled = true
DB.showNameplates = true
DB.showFriendlyNameplates = true
DB.hideBlizzardUnitFrames = true
DB.hideBlizzardNameplateFrames = true
-- Discard the previous live-plate drag offset once. Earlier builds could save a
-- temporary plate position as the shared offset, making the overlay jump vertically.
if DB.nameplateLayoutVersion ~= 1 then
    DB.nameplateOffsetX, DB.nameplateOffsetY = 0, 0
    DB.nameplateLayoutVersion = 1
end
if DB.nameplateStyleVersion ~= 3 then
    DB.nameplateWidth = 220
    DB.nameplateHeight = 24
    DB.hideBlizzardNameplateFrames = true
    DB.nameplateStyleVersion = 3
end
if DB.compactVisualVersion ~= 1 then
    DB.nameplateBuffCount, DB.nameplateDebuffCount = 6, 6
    DB.frameAuraCount = 4
    DB.nameplateAuraSize, DB.frameAuraSize, DB.importantAuraSize = 21, 18, 24
    DB.compactVisualVersion = 1
end
if type(DB.comboPointMax) ~= "number" or DB.comboPointMax < 1 then DB.comboPointMax = 7 end
DB.nameplateBuffCount = math.max(1, math.min(80, tonumber(DB.nameplateBuffCount) or 6))
DB.nameplateDebuffCount = math.max(1, math.min(80, tonumber(DB.nameplateDebuffCount) or 6))
DB.frameAuraCount = math.max(1, math.min(20, tonumber(DB.frameAuraCount) or 4))
DB.nameplateAuraSize = math.max(14, math.min(36, tonumber(DB.nameplateAuraSize) or 21))
DB.frameAuraSize = math.max(14, math.min(30, tonumber(DB.frameAuraSize) or 18))
DB.importantAuraSize = math.max(18, math.min(36, tonumber(DB.importantAuraSize) or 24))
DB.auraFilters = type(DB.auraFilters) == "table" and DB.auraFilters or {}
DB.auraFilters.HARMFUL = type(DB.auraFilters.HARMFUL) == "table" and DB.auraFilters.HARMFUL or {}
DB.auraFilters.HELPFUL = type(DB.auraFilters.HELPFUL) == "table" and DB.auraFilters.HELPFUL or {}
DB.onlyShowSelectedAuras = type(DB.onlyShowSelectedAuras) == "table" and DB.onlyShowSelectedAuras or {}
DB.customIcons = type(DB.customIcons) == "table" and DB.customIcons or {}
DB.playerBuffBar = type(DB.playerBuffBar) == "table" and DB.playerBuffBar or {}
DB.playerBuffBar.includeDefaults = DB.playerBuffBar.includeDefaults ~= false
DB.playerBuffBar.customSpellIDs = type(DB.playerBuffBar.customSpellIDs) == "table"
    and DB.playerBuffBar.customSpellIDs or {}
DB.playerBuffBar.iconSize = math.max(24, math.min(36, tonumber(DB.playerBuffBar.iconSize) or 30))
-- 1.12.0: show all player/player-pet sourced buffs and debuffs on nameplates by
-- default. The previous "important" default hid ordinary DoTs, wounds and other
-- applied effects on NPC targets. Migrate once, then respect the user's setting.
if DB.nameplateAuraModeVersion ~= 1 then
    DB.nameplateAuraMode = "all"
    DB.nameplateAuraModeVersion = 1
elseif DB.nameplateAuraMode ~= "all" and DB.nameplateAuraMode ~= "important" then
    DB.nameplateAuraMode = "all"
end
if type(DB.nameplateOnlyPlayerAuras) ~= "boolean" then DB.nameplateOnlyPlayerAuras = true end
if type(DB.bigDebuffPortraitEnabled) ~= "boolean" then DB.bigDebuffPortraitEnabled = true end
DB.bigDebuffPortraitSize = math.max(30, math.min(56, tonumber(DB.bigDebuffPortraitSize) or 44))
if DB.partyFrameStyle ~= "full" then DB.partyFrameStyle = "simple" end

local runtimeErrors = FWRuntimeErrors
local function Protected(label, fn, ...)
    local ok, a, b, c, d, e = pcall(fn, ...)
    if ok then return true, a, b, c, d, e end
    local now = (GetTime and GetTime()) or 0
    local where, message = tostring(label), tostring(a)
    local last = runtimeErrors[#runtimeErrors]
    if last and last.where == where and last.message == message and now - (last.time or 0) < 5 then
        last.repeats = (last.repeats or 1) + 1
        last.time = now
    else
        runtimeErrors[#runtimeErrors + 1] = { where = where, message = message, time = now, repeats = 1 }
        if #runtimeErrors > 50 then table.remove(runtimeErrors, 1) end
    end
    return false, a
end

local function IsSecret(value)
    -- Firestorm's custom client exposes the unit/aura values used by this addon
    -- to Lua AddOns. Keep this compatibility helper, but do not discard those
    -- values based on the retail secret-value marker.
    return false
end

local function SafeField(object, key)
    if object == nil or IsSecret(object) then return nil end
    local ok, value = pcall(function() return object[key] end)
    if ok and not IsSecret(value) then return value end
    return nil
end

local function SafeNumber(value)
    if value == nil or IsSecret(value) then return nil end
    if type(value) == "number" then return value end
    local ok, result = pcall(tonumber, value)
    if ok and type(result) == "number" then return result end
    return nil
end

local function SafeString(value)
    if value == nil or IsSecret(value) or type(value) ~= "string" then return nil end
    return value
end

local function SafeBoolean(value)
    if value == nil or IsSecret(value) then return nil end
    if type(value) == "boolean" then return value end
    local ok, result = pcall(function() return value == true end)
    if ok then return result end
    return nil
end

local function InstallAddonScopedErrorHandler()
    if type(geterrorhandler) ~= "function" or type(seterrorhandler) ~= "function" then return end
    if _G.FirestormWaittnbleedErrorHandlerInstalled then return end

    local okPrevious, previousHandler = pcall(geterrorhandler)
    if not okPrevious or type(previousHandler) ~= "function" then return end

    local recent = {}
    local wrapper = function(message, ...)
        local text = tostring(message or "unknown Lua error")
        local trace = ""
        if type(debugstack) == "function" then
            local okTrace, value = pcall(debugstack, 2, 24, 24)
            if okTrace and type(value) == "string" then trace = value end
        end
        local source = text .. "\n" .. trace
        local fromThisAddon = source:find("FirestormWaittnbleed.lua", 1, true) ~= nil
            or source:find("FirestormWaittnbleed_1.8.0.lua", 1, true) ~= nil
        if fromThisAddon then
            local now = (type(GetTime) == "function" and GetTime()) or 0
            local key = text:sub(1, 240)
            local previous = recent[key]
            if previous and now - previous.time < 8 then
                previous.count = previous.count + 1
                previous.time = now
                if previous.entry then previous.entry.repeats = previous.count end
            else
                local entry = { where = "uncaught addon callback", message = text .. (trace ~= "" and ("\n" .. trace) or ""), time = now, repeats = 1 }
                runtimeErrors[#runtimeErrors + 1] = entry
                if #runtimeErrors > 50 then table.remove(runtimeErrors, 1) end
                recent[key] = { time = now, count = 1, entry = entry }
            end
            return
        end
        return previousHandler(message, ...)
    end

    local okSet = pcall(seterrorhandler, wrapper)
    if okSet then _G.FirestormWaittnbleedErrorHandlerInstalled = true end
end

InstallAddonScopedErrorHandler()

local function SafeCall(fn, ...)
    if type(fn) ~= "function" then return false end
    return pcall(fn, ...)
end

-- UI module has its own timer helper. The CD/DR tracker is declared in a later
-- independent do-scope, so its SafeAfter local is intentionally not visible here.
local function SafeAfter(delay, fn)
    if type(fn) ~= "function" then return false end
    delay = math.max(0, tonumber(delay) or 0)
    if C_Timer and type(C_Timer.After) == "function" then
        local ok = pcall(C_Timer.After, delay, function()
            Protected("UI delayed callback", fn)
        end)
        if ok then return true end
    end
    return Protected("UI immediate timer fallback", fn)
end

-- Keep both hostile and friendly player plates enabled outside combat too.
-- 60 yards is the documented maximum for the standard player nameplate range;
-- the client/server still controls object streaming and actual render distance.
local REQUIRED_NAMEPLATE_CVARS = {
    nameplateShowAll = "1",
    nameplateShowEnemies = "1",
    nameplateShowFriendlyPlayers = "1",
    nameplateMaxDistance = "60",
    nameplatePlayerMaxDistance = "60",
    nameplateMinAlpha = "1",
    nameplateMaxAlpha = "1",
}
local REQUIRED_NAMEPLATE_CVARS_LOWER = {}
for cvarName in pairs(REQUIRED_NAMEPLATE_CVARS) do
    REQUIRED_NAMEPLATE_CVARS_LOWER[cvarName:lower()] = true
end

local function EnsureNameplateVisibilityCVars()
    if type(GetCVar) ~= "function" or type(SetCVar) ~= "function" then return end
    for cvarName, wanted in pairs(REQUIRED_NAMEPLATE_CVARS) do
        local ok, current = pcall(GetCVar, cvarName)
        local matches = false
        if ok then
            local currentNumber = tonumber(current)
            local wantedNumber = tonumber(wanted)
            if currentNumber ~= nil and wantedNumber ~= nil then
                matches = math.abs(currentNumber - wantedNumber) < 0.0001
            else
                matches = tostring(current) == wanted
            end
        end
        if not matches then pcall(SetCVar, cvarName, wanted) end
    end
end

local function Clamp(value, minimum, maximum)
    value = SafeNumber(value) or minimum
    if value < minimum then return minimum end
    if value > maximum then return maximum end
    return value
end

-- Read an aura field without coercing or comparing its value. This is used only
-- for fields that Blizzard permits to be handed directly to a display widget/API.
local function ReadAuraFieldRaw(object, key)
    if object == nil or IsSecret(object) then return nil end
    local ok, value = pcall(function() return object[key] end)
    if ok then return value end
    return nil
end

-- Spell-icon fallback follows the user's CD/DR tracker strategy:
-- aura texture -> C_Spell.GetSpellTexture -> GetSpellInfo icon -> generic fallback.
local function GetSpellTextureSafe(spellID)
    spellID = SafeNumber(spellID)
    if not spellID then return UNKNOWN_ICON end

    if C_Spell and type(C_Spell.GetSpellTexture) == "function" then
        local ok, texture = pcall(C_Spell.GetSpellTexture, spellID)
        if ok and not IsSecret(texture) and texture ~= nil
            and tonumber(texture) ~= UNKNOWN_ICON
            and not (type(texture) == "string" and texture:lower():find("question", 1, true)) then
            return texture
        end
    end

    if C_Spell and type(C_Spell.GetSpellInfo) == "function" then
        local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
        if ok and type(info) == "table" and not IsSecret(info) then
            local icon = SafeField(info, "iconID") or SafeField(info, "icon")
            if icon ~= nil and not IsSecret(icon) and tonumber(icon) ~= UNKNOWN_ICON
                and not (type(icon) == "string" and icon:lower():find("question", 1, true)) then
                return icon
            end
        end
    end

    -- Firestorm builds may expose the classic tuple even when the modern C_Spell
    -- texture lookup is unavailable. The fourth return value is the spell icon.
    if type(GetSpellInfo) == "function" then
        local ok, _, _, legacyIcon = pcall(GetSpellInfo, spellID)
        if ok and legacyIcon ~= nil and not IsSecret(legacyIcon)
            and tonumber(legacyIcon) ~= UNKNOWN_ICON
            and not (type(legacyIcon) == "string" and legacyIcon:lower():find("question", 1, true)) then
            return legacyIcon
        end
    end

    return UNKNOWN_ICON
end

local function GetAuraTexture(aura)
    local icon = ReadAuraFieldRaw(aura, "icon")
    if IsSecret(icon) then return icon, true end
    if icon ~= nil then return icon, false end

    icon = ReadAuraFieldRaw(aura, "iconFileID")
    if IsSecret(icon) then return icon, true end
    if icon ~= nil then return icon, false end

    local spellID = SafeNumber(SafeField(aura, "spellId") or SafeField(aura, "spellID"))
    if spellID then return GetSpellTextureSafe(spellID), false end
    return UNKNOWN_ICON, false
end

local function ResolveCustomIconEntry(entry)
    if type(entry) == "table" then
        local texture = entry.fileID or entry.texture or entry.iconFileID or entry.icon
        if (type(texture) == "number" and texture > 0)
            or (type(texture) == "string" and texture ~= "") then
            return texture
        end
        local iconSpellID = SafeNumber(entry.spellID or entry.iconSpellID or entry.iconSpellId)
        if iconSpellID and iconSpellID > 0 then
            local spellTexture = GetSpellTextureSafe(iconSpellID)
            if spellTexture ~= nil and tonumber(spellTexture) ~= UNKNOWN_ICON then return spellTexture end
        end
    elseif type(entry) == "number" or type(entry) == "string" then
        return entry
    end
    return nil
end

-- Spell IDs are priority hints, not filters: ordinary visible auras are still shown.
local IMPORTANT_DEFENSIVES = {
    [1022] = 1,       -- Blessing of Protection
    [642] = 2,        -- Divine Shield
    [45438] = 3,      -- Ice Block
    [31224] = 4,      -- Cloak of Shadows
    [5277] = 5,       -- Evasion
    [186265] = 6,     -- Aspect of the Turtle
    [33206] = 7,      -- Pain Suppression
    [6940] = 8,       -- Blessing of Sacrifice
    [22812] = 9,      -- Barkskin
    [61336] = 10,     -- Survival Instincts
    [47585] = 11,     -- Dispersion
    [198589] = 12,    -- Blur
    [196555] = 13,    -- Netherwalk
    [118038] = 14,    -- Die by the Sword
    [871] = 15,       -- Shield Wall
    [102342] = 16,    -- Ironbark
    [97462] = 17,     -- Rallying Cry
    [108271] = 18,    -- Astral Shift
    [22842] = 19,     -- Frenzied Regeneration
    [1044] = 20,      -- Blessing of Freedom
}

local IMPORTANT_CC = {
    [118] = 1, [51514] = 2, [33786] = 3, [605] = 4, [2094] = 5,
    [1776] = 6, [6770] = 7, [20066] = 8, [3355] = 9, [19386] = 10,
    [8122] = 11, [5782] = 12, [5484] = 13, [30283] = 14, [89766] = 15,
    [115078] = 16, [1833] = 17, [5211] = 18, [99] = 19, [2637] = 20,
    [200196] = 21, [211881] = 22, [202933] = 23, [207167] = 24,
    [207685] = 25, [31661] = 26, [82691] = 27, [64695] = 28,
}


-- Expanded PvP CC / defensive lists derived from the user's supplied Firestorm tracker data.
-- These are spell-ID classification data only; all display and event code below is original.
local PVP_CC_AURAS = {    [99] = true, [118] = true, [122] = true, [339] = true, [408] = true, [1260833] = true, [605] = true, [710] = true, [853] = true,
    [1098] = true, [1330] = true, [1513] = true, [1776] = true, [1833] = true, [2094] = true, [2637] = true, [3355] = true,
    [5211] = true, [5246] = true, [5484] = true, [6358] = true, [6770] = true, [6789] = true, [8122] = true, [9484] = true,
    [10326] = true, [15487] = true, [20066] = true, [20549] = true, [22703] = true, [24394] = true, [28271] = true, [28272] = true,
    [30283] = true, [31661] = true, [31935] = true, [32752] = true, [33395] = true, [33786] = true, [45334] = true, [47476] = true,
    [51514] = true, [61025] = true, [61305] = true, [61721] = true, [61780] = true, [64044] = true, [64695] = true, [77505] = true,
    [81261] = true, [82691] = true, [87204] = true, [89766] = true, [91797] = true, [91800] = true, [102359] = true, [105421] = true,
    [105771] = true, [107079] = true, [108194] = true, [114404] = true, [115078] = true, [115268] = true, [116706] = true, [117526] = true,
    [118345] = true, [118699] = true, [118905] = true, [119381] = true, [126819] = true, [130616] = true, [132168] = true,
    [132169] = true, [157997] = true, [161353] = true, [161354] = true, [161355] = true, [161372] = true, [163505] = true, [170855] = true,
    [179057] = true, [190925] = true, [196364] = true, [196942] = true, [197214] = true, [198121] = true, [198909] = true, [199042] = true,
    [199085] = true, [200196] = true, [200200] = true, [201787] = true, [202244] = true, [202274] = true, [202346] = true,
    [203123] = true, [203337] = true, [204085] = true, [204490] = true, [205364] = true, [205630] = true, [207167] = true, [207685] = true,
    [207777] = true, [208618] = true, [209749] = true, [210141] = true, [210873] = true, [211004] = true, [211010] = true, [211015] = true,
    [211881] = true, [212638] = true, [213491] = true, [213688] = true, [213691] = true, [214459] = true, [217824] = true, [217832] = true,
    [221527] = true, [221562] = true, [228600] = true, [233395] = true, [233759] = true, [235963] = true, [236077] = true, [236236] = true,
    [247564] = true, [255723] = true, [255941] = true, [261589] = true, [269352] = true, [277778] = true, [277784] = true, [277787] = true,
    [277792] = true, [285515] = true, [287254] = true, [287712] = true, [305485] = true, [307871] = true, [309328] = true, [316593] = true,
    [316595] = true, [321395] = true, [323996] = true, [324382] = true, [334693] = true, [353084] = true, [355689] = true, [356356] = true,
    [356727] = true, [356738] = true, [357021] = true, [358861] = true, [360806] = true, [370970] = true, [372245] = true, [374776] = true, [377048] = true, [378760] = true, [383121] = true, [385149] = true, [385954] = true, [386770] = true, [388673] = true,
    [389831] = true, [391622] = true, [392061] = true, [393456] = true, [407031] = true, [407032] = true, [410065] = true, [410201] = true,
    [427773] = true, [445134] = true, [451517] = true, [454787] = true, [460392] = true, [460614] = true,
    -- 12.0.7 parity additions: applied DR effects that were present in DR_SPELLS
    -- but missing from the explicit major-CC/nameplate list.
    [39965] = true, [55536] = true, [75148] = true, [145047] = true, [162480] = true, [171017] = true, [171018] = true, [201158] = true, [202933] = true, [268966] = true, [324263] = true, [325321] = true, [331866] = true, [332423] = true, [342375] = true, [354831] = true, [355596] = true, [357768] = true, [378441] = true, [408544] = true, [458605] = true, [460396] = true, [461489] = true, [1234195] = true,
    -- Wave of Debilitation: Void Nova follow-up slow/attack-cast-speed debuff;
    -- deliberately displayed as a major CC-related debuff, but it is NOT a DR application.
    [453263] = true,
}
local PVP_DEFENSIVE_AURAS = {    [498] = true, [642] = true, [871] = true, [974] = true, [1022] = true, [5277] = true, [6940] = true, [8178] = true,
    [15286] = true, [18499] = true, [22812] = true, [22842] = true, [23920] = true, [29166] = true, [31224] = true, [31230] = true,
    [31850] = true, [33206] = true, [45182] = true, [45438] = true, [47585] = true, [47788] = true, [48707] = true, [48743] = true,
    [48792] = true, [49039] = true, [53480] = true, [61336] = true, [79206] = true, [81782] = true, [86659] = true, [97463] = true,
    [102342] = true, [102558] = true, [104773] = true, [108271] = true, [108416] = true, [113862] = true, [116849] = true, [117679] = true,
    [118038] = true, [120954] = true, [122278] = true, [122783] = true, [125174] = true, [132158] = true, [132578] = true, [145629] = true,
    [147833] = true, [161495] = true, [184364] = true, [184662] = true, [186265] = true, [196555] = true, [199450] = true, [199507] = true,
    [201633] = true, [202162] = true, [202748] = true, [204018] = true, [209426] = true, [209584] = true, [210256] = true, [210294] = true,
    [212295] = true, [212641] = true, [212704] = true, [212800] = true, [213610] = true, [213664] = true, [213871] = true, [216331] = true,
    [228050] = true, [232559] = true, [232707] = true, [232708] = true, [248519] = true, [264735] = true, [269513] = true, [289655] = true,
    [305497] = true, [317929] = true, [319454] = true, [342246] = true, [345231] = true, [353319] = true, [354610] = true, [357170] = true,
    [359816] = true, [363534] = true, [363916] = true, [370889] = true, [370960] = true, [374348] = true, [374349] = true, [377362] = true,
    [378078] = true, [378081] = true, [378441] = true, [378464] = true, [383648] = true, [384100] = true, [385391] = true, [390239] = true,
    [403876] = true, [408558] = true, [409293] = true, [410358] = true, [414658] = true, [421453] = true, [424655] = true, [432180] = true,
    [443026] = true, [443609] = true, [444741] = true, [454863] = true, [456499] = true, [462823] = true, [473909] = true, [1219209] = true,
    [1221107] = true,
    [1241937] = true, -- Soul Immolation (Devourer; 5-second self-heal / defensive window)
}
-- Major offensive helpful auras. Spell classifications follow the supplied BigDebuffs Mainline reference; current BG capture confirms several active examples including Avenging Wrath, Avatar, Shadow Blades, Metamorphosis and Shadow Dance.
local NAMEPLATE_MAJOR_AURAS = {
    -- Offensive classifications from supplied BigDebuffs plus modern BG aura IDs.
    OFFENSIVE = {
    [66] = true, [1719] = true, [5217] = true, [10060] = true, [12051] = true, [12472] = true, [13750] = true, [19574] = true,
    [29166] = true, [31884] = true, [32612] = true, [33891] = true, [47568] = true, [51271] = true, [51690] = true, [52437] = true,
    [63560] = true, [102543] = true, [102558] = true, [102560] = true, [106951] = true, [107574] = true, [108291] = true, [108292] = true,
    [108293] = true, [108294] = true, [114049] = true, [114050] = true, [114051] = true, [115192] = true, [117679] = true, [121471] = true,
    [132158] = true, [137639] = true, [145152] = true, [162264] = true, [185422] = true, [186254] = true, [186289] = true, [188501] = true,
    [190319] = true, [191634] = true, [193357] = true, [193359] = true, [194223] = true, [194249] = true, [197871] = true, [197874] = true,
    [198144] = true, [199261] = true, [202335] = true, [202425] = true, [204361] = true, [204362] = true, [205025] = true, [206804] = true,
    [207289] = true, [212283] = true, [215652] = true, [216331] = true, [231895] = true, [256735] = true, [260402] = true, [265273] = true,
    [267171] = true, [288613] = true, [319454] = true, [322105] = true, [322431] = true, [333957] = true, [342242] = true, [359844] = true,
    [360952] = true, [360966] = true, [365362] = true, [375087] = true, [375986] = true, [378081] = true, [383269] = true, [383410] = true,
    [383874] = true, [384352] = true, [387184] = true, [389539] = true, [390195] = true, [390414] = true, [391109] = true, [391528] = true,
    [394758] = true, [400456] = true, [414664] = true, [442726] = true, [443028] = true, [443454] = true, [454351] = true, [454373] = true,
    [1218125] = true, [1249658] = true, [345228] = true, [345230] = true,
    [1264297] = true, [1261872] = true, [1271144] = true,
    [1217607] = true, -- Void Metamorphosis (Devourer Demon Hunter major offensive form)
    },
    -- Defensive / immunity / external support cooldown classifications.
    DEFENSIVE = {
    [17] = true, [136] = true, [498] = true, [642] = true, [871] = true, [1022] = true, [1044] = true, [1966] = true,
    [5277] = true, [5384] = true, [6940] = true, [8178] = true, [11327] = true, [12975] = true, [15286] = true, [19236] = true,
    [22812] = true, [22842] = true, [23920] = true, [27827] = true, [31224] = true, [31850] = true, [33206] = true, [45182] = true,
    [45438] = true, [47585] = true, [47788] = true, [48707] = true, [48792] = true, [50334] = true, [53480] = true, [54216] = true,
    [55233] = true, [58984] = true, [61336] = true, [64843] = true, [65116] = true, [81256] = true, [81782] = true, [86659] = true,
    [97463] = true, [102342] = true, [104773] = true, [108271] = true, [108416] = true, [110909] = true, [110960] = true, [113862] = true,
    [114052] = true, [116849] = true, [118038] = true, [118337] = true, [120954] = true, [122278] = true, [122783] = true, [125174] = true,
    [132578] = true, [145629] = true, [147833] = true, [155835] = true, [157128] = true, [184364] = true, [184662] = true, [186265] = true,
    [187827] = true, [194679] = true, [194844] = true, [196555] = true, [197721] = true, [199448] = true, [199450] = true, [199545] = true,
    [200183] = true, [200851] = true, [201633] = true, [202162] = true, [202748] = true, [204018] = true, [205629] = true, [206803] = true,
    [207495] = true, [207498] = true, [209426] = true, [209584] = true, [209997] = true, [210256] = true, [210294] = true, [211336] = true,
    [212295] = true, [212641] = true, [212800] = true, [213610] = true, [213664] = true, [213871] = true, [215769] = true, [219809] = true,
    [227847] = true, [228050] = true, [232707] = true, [247563] = true, [248519] = true, [260881] = true, [264735] = true, [271466] = true,
    [273104] = true, [289655] = true, [305395] = true, [305497] = true, [317929] = true, [320224] = true, [323524] = true, [325174] = true,
    [328530] = true, [329543] = true, [330752] = true, [333889] = true, [342246] = true, [345231] = true, [353319] = true, [354610] = true,
    [357170] = true, [357210] = true, [359816] = true, [362699] = true, [363522] = true, [363916] = true, [370960] = true, [373447] = true,
    [374348] = true, [377362] = true, [378078] = true, [378441] = true, [378464] = true, [386208] = true, [394112] = true, [403631] = true,
    [403876] = true, [404977] = true, [406732] = true, [408558] = true, [409293] = true, [410358] = true, [414273] = true, [414658] = true,
    [415246] = true, [421453] = true, [432180] = true, [433874] = true, [442204] = true, [443026] = true, [444741] = true, [446035] = true,
    [454863] = true, [456499] = true, [462823] = true, [472433] = true, [473909] = true, [1219209] = true, [1221107] = true, [1241937] = true, [385391] = true,
    },
}

local ENEMY_COOLDOWN_SECONDS = {[1766] = 15,       -- Kick
    [2139] = 20,       -- Counterspell
    [6552] = 15,       -- Pummel
    [57994] = 12,      -- Wind Shear
    [47528] = 15,      -- Mind Freeze
    [183752] = 15,     -- Disrupt
    [116705] = 15,     -- Spear Hand Strike
    [351338] = 20,     -- Quell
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

    -- Additional interrupt / stop / defensive cooldowns (retail baseline estimates).
    [147362] = 24,      -- Counter Shot
    [187707] = 15,      -- Muzzle
    [19647] = 24,       -- Spell Lock
    [119910] = 24,      -- Spell Lock (Grimoire)
    [20594] = 120,      -- Stoneform
    [42292] = 120,      -- PvP Trinket (legacy ID)
    [195710] = 120,     -- Honorable Medallion
    [208683] = 120,     -- Gladiator's Medallion
    [336126] = 120,     -- Gladiator's Medallion (current arena spell ID)
    [31821] = 120,      -- Aura Mastery
    [633] = 600,        -- Lay on Hands
    [184662] = 60,      -- Shield of Vengeance
    [498] = 60,         -- Divine Protection
    [6940] = 120,       -- Blessing of Sacrifice
    [47585] = 120,      -- Dispersion
    [62618] = 180,      -- Power Word: Barrier
    [108968] = 300,     -- Void Shift
    [740] = 180,        -- Tranquility
    [102342] = 90,      -- Ironbark
    [106898] = 120,     -- Stampeding Roar
    [102560] = 180,     -- Incarnation: Avatar of Ashamane (approx)
    [1966] = 15,        -- Feint
    [1856] = 120,       -- Vanish
    [110960] = 120,      -- Greater Invisibility (estimate)
    [342245] = 50,      -- Alter Time
    [414658] = 240,     -- Ice Cold (talent)
    [122278] = 90,      -- Dampen Harm
    [122783] = 90,      -- Diffuse Magic
    [116849] = 120,     -- Life Cocoon
    [116844] = 45,      -- Ring of Peace
    [115078] = 45,      -- Paralysis
    [115176] = 120,     -- Zen Meditation
    [115310] = 120,     -- Revival
    [198103] = 120,     -- Earth Elemental (not always defensive)
    [98008] = 180,      -- Spirit Link Totem
    [108280] = 180,     -- Healing Tide Totem
    [196555] = 180,     -- Netherwalk
    [187827] = 180,     -- Metamorphosis
    [51052] = 120,      -- Anti-Magic Zone
    [49576] = 25,       -- Death Grip (grip utility)
    [47568] = 120,      -- Empower Rune Weapon
    [108416] = 60,      -- Dark Pact
    [113858] = 120,     -- Dark Soul (varies)
    [18499] = 30,       -- Berserker Rage
    [118038] = 120,     -- Die by the Sword
    [1719] = 90,        -- Recklessness
    [100] = 20,         -- Charge (utility; not really defensive)
    [202168] = 25,      -- Impending Victory? (not universal)
    [370665] = 120,     -- Rescue
    [357210] = 120,     -- Deep Breath (mobility; not defensive)
    [374227] = 120,     -- Zephyr
    [363534] = 60,      -- Rewind

    -- Additional 12.0.7 player PvP cooldowns / interrupt records.
    [1260833] = 20, -- Kidney Shot (Midnight spell ID; 12.0.x baseline)
    [408] = 30, -- Kidney Shot (12.0.7 baseline; custom server may tune)
    [871] = 180, -- Shield Wall
    [19236] = 90, -- Desperate Prayer
    [31850] = 90, -- Ardent Defender
    [53480] = 120, -- Roar of Sacrifice
    [55233] = 90, -- Vampiric Blood
    [78675] = 60, -- Solar Beam (Balance Druid interrupt)
    [86659] = 180, -- Guardian of Ancient Kings
    [106839] = 15, -- Skull Bash (Druid interrupt)
    [109304] = 60, -- Exhilaration
    [122470] = 90, -- Touch of Karma cast alias
    [125174] = 90, -- Touch of Karma
    [132409] = 24, -- Spell Lock (Warlock pet; Demonology can differ)
    [184364] = 108, -- Enraged Regeneration
    [204018] = 300, -- Blessing of Spellwarding (talent variant)
    [204021] = 60, -- Fiery Brand
    [264735] = 90, -- Survival of the Fittest
    [342246] = 50, -- Alter Time
    [342247] = 50, -- Alter Time cast alias
    [357170] = 60, -- Time Dilation
    [370960] = 180, -- Emerald Communion (PvP talent)
    [414659] = 240, -- Ice Cold (canonical talent spell)
    -- Devourer Demon Hunter (Midnight 12.0.7) cooldowns. These keys are cast IDs;
    -- their applied auras are separately classified in the CC/defensive tables.
    [1234195] = 45,  -- Void Nova (2-second stun; applied aura is also 1234195)
    [217832] = 45,   -- Imprison (incapacitate; cast/aura ID)
    [207684] = 120,  -- Sigil of Misery (applied aura 207685; talent may reduce cooldown)
    [452487] = 120,  -- Sigil of Misery cast-ID variant (applied aura 207685)
    [202137] = 90,   -- Sigil of Silence (Vengeance talent; applied aura 204490)
    [1246167] = 90, -- The Hunt (Devourer talent cast ID; 1.5-minute cooldown)
    [370965] = 90,  -- The Hunt legacy/alternate cast ID (applied root aura 370970)
    [1245412] = 30, -- Voidblade (Devourer; 1 charge)
    [1241937] = 60, -- Soul Immolation (Devourer; 1 charge, self-heal)
}
for spellID in pairs(PVP_CC_AURAS) do
    if not IMPORTANT_CC[spellID] then IMPORTANT_CC[spellID] = 50 end
end
for spellID in pairs(PVP_DEFENSIVE_AURAS) do
    if not IMPORTANT_DEFENSIVES[spellID] then IMPORTANT_DEFENSIVES[spellID] = 50 end
end


-- Diminishing-return classification data from the supplied Firestorm tracker.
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
    [427773] = "disorient", -- Blind (applied aura ID in current 12.0.7 data.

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
    [203123] = "stun", [163505] = "stun",
    [5211] = "stun", [202244] = "stun", [325321] = "stun",
    [372245] = "stun", [408544] = "stun", [117526] = "stun",
    [357021] = "stun", [24394] = "stun", [389831] = "stun",
    [119381] = "stun", [458605] = "stun", [202346] = "stun",
    [853] = "stun", [255941] = "stun", [64044] = "stun",
    [200200] = "stun", [1833] = "stun", [408] = "stun", [1260833] = "stun",
    [118905] = "stun", [118345] = "stun", [305485] = "stun",
    [89766] = "stun", [171017] = "stun", [171018] = "stun",
    [30283] = "stun", [385954] = "stun", -- Shockwave is tracked by applied aura 132168, not cast-only alias 46968.
    [132168] = "stun", [145047] = "stun", [132169] = "stun",
    [105771] = "stun", -- Warbringer/Charge applied stun aura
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
    [157997] = "root", -- Ice Nova
    [370970] = "root", -- The Hunt

    -- Silence
    -- Rogue aura identities verified in the supplied BG capture: 1330 = Garrote - Silence;
    -- 703 = Garrote bleed only (not DR); 256148 = Iron Wire damage reduction (not DR).
    [47476] = "silence", [374776] = "silence", [204490] = "silence",
    [410065] = "silence", [202933] = "silence", [356727] = "silence",
    [354831] = "silence", [355596] = "silence", [217824] = "silence",
    [15487] = "silence", [1330] = "silence", [196364] = "silence",
    [81261] = "silence", -- Solar Beam applied silence aura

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
    [431620] = "knockback", [186387] = "knockback", -- Ursol's Vortex is tracked by applied aura 127797, not cast-only alias 102793.
    [236776] = "knockback", [236777] = "knockback", [462031] = "knockback",
    [157981] = "knockback", [51490] = "knockback", [368970] = "knockback",
    [357214] = "knockback",
}
local DR_CATEGORY_ORDER = { "stun", "disorient", "incapacitate", "root", "silence", "disarm" }
local DR_CATEGORY_LABELS = {
    stun = "Stun", disorient = "Disorient", incapacitate = "Incapacitate",
    root = "Root", silence = "Silence", disarm = "Disarm",
}
local DR_CATEGORY_ICONS = {
    stun = 853, disorient = 33786, incapacitate = 118,
    root = 339, silence = 15487, disarm = 236077,
}

local INTERRUPT_LOCKOUTS = {
    [1766] = 3, [6552] = 3, [47528] = 3, [183752] = 3, [116705] = 3,
    [96231] = 3, [78675] = 5, [106839] = 3, [147362] = 3, [187707] = 3,
    [2139] = 6, [57994] = 2, [351338] = 3, [132409] = 5, [119910] = 5,
}

local IMPORTANT_OFFENSIVES = {
    [31884] = true, [121471] = true, [13750] = true, [1719] = true,
    [190319] = true, [12472] = true, [51271] = true, [191427] = true,
    [106951] = true, [102560] = true, [194223] = true, [262161] = true,
    [365350] = true, [390386] = true, [360952] = true, [375087] = true,
    [279302] = true, [205025] = true, [207289] = true, [323764] = true,
}

local CLASS_COLORS = RAID_CLASS_COLORS or {}
-- UnitClass can briefly return nil during nameplate/token recycling. Remember the
-- last confirmed class by player GUID so long-lived BG nameplates never fall back
-- to a reaction/brown color after the initial discovery.
local widgetsByUnit = {}
local primaryFrames = {}
local compactFrames = {}
local nameplateWidgets = {}
-- The arena-partner display keeps runtime state in its own private UI-runtime
-- subtable so it does not consume the parent UI module's local-register budget.
-- Full aura records learned from UNIT_AURA are retained by destination GUID.
-- This is essential on Firestorm: some NPC nameplate tokens expose incomplete
-- indexed snapshots even though UNIT_AURA delivers the actual added/updated data.
local nameplateAuraEventCache = {}
local nameplateAuraResolvedGUID = {}
-- NPC aura state is deliberately separate from the PvP/player aura and tracker state.
-- It is keyed by the aura's destination GUID, not by current target/focus or a
-- recyclable nameplate token. This lets multiple NPCs retain their own effects.
local npcAuraStateByGUID = {}
-- A nameplateN token is recyclable. Only the GUID announced by its latest
-- NAME_PLATE_UNIT_ADDED generation may be painted by this widget.
local nameplateEpoch = {}
local nameplateEventGUID = {}
local nativeFrameAlpha = {}
local nativePlateAlpha = {}
local enabled = DB.enabled ~= false
local editMode = DB.editMode == true
local trackedCooldowns, interruptStates = {}, {}
local drStates, activeDRAuras = {}, {}
local ccAlertPanel, combatAlertPanel, editPanel, nameplatePreview
local UpdateAllWidgets
local RefreshDRRow
local ScanDRAuras
local IsEnemyToken
local SetNameplatePreviewEditable
local ApplyNameplateTheme
local combatAlertExpires = 0
local elapsed = 0
local ccAlertElapsed = 0
local lastAuraRefresh = 0

local function MakeTexture(parent, layer, color)
    local texture = parent:CreateTexture(nil, layer or "ARTWORK")
    if color then texture:SetColorTexture(color[1], color[2], color[3], color[4] or 1) end
    return texture
end

local function MakeText(parent, template, point, relativeTo, relativePoint, x, y)
    local text = parent:CreateFontString(nil, "OVERLAY", template or "GameFontNormalSmall")
    text:SetPoint(point, relativeTo or parent, relativePoint or point, x or 0, y or 0)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(false)
    return text
end

local function SetFontStringSize(fontString, size)
    if not fontString then return end
    size = math.max(7, math.min(24, tonumber(size) or 10))
    if fontString._fwFontSize == size then return end
    local ok, path, _, flags = pcall(fontString.GetFont, fontString)
    if ok and path then
        pcall(fontString.SetFont, fontString, path, size, flags)
        fontString._fwFontSize = size
    end
end

local function MakePanel(parent, width, height, strata, frameType, template)
    local frame = CreateFrame(frameType or "Frame", nil, parent, template)
    frame:SetSize(width, height)
    frame:SetFrameStrata(strata or "HIGH")

    frame.shadow = MakeTexture(frame, "BACKGROUND", { 0, 0, 0, 0.72 })
    frame.shadow:SetPoint("TOPLEFT", frame, "TOPLEFT", -3, 3)
    frame.shadow:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 3, -3)

    frame.bg = MakeTexture(frame, "BACKGROUND", { 0.012, 0.016, 0.024, 0.97 })
    frame.bg:SetAllPoints(frame)

    frame.edge = MakeTexture(frame, "BORDER", { 0.25, 0.31, 0.40, 1 })
    frame.edge:SetPoint("TOPLEFT", frame, "TOPLEFT", -1, 1)
    frame.edge:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 1, -1)

    frame.inner = MakeTexture(frame, "ARTWORK", { 0.035, 0.045, 0.062, 0.46 })
    frame.inner:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
    frame.inner:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)

    frame.accent = MakeTexture(frame, "OVERLAY", { 0.20, 0.62, 0.96, 1 })
    frame.accent:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
    frame.accent:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -1)
    frame.accent:SetHeight(2)

    frame.sideAccent = MakeTexture(frame, "OVERLAY", { 0.20, 0.62, 0.96, 1 })
    frame.sideAccent:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
    frame.sideAccent:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 1, 1)
    frame.sideAccent:SetWidth(2)
    return frame
end

-- Secure click action shared by the custom player and arena-partner frames.
-- The visual frames remain ordinary addon frames; this full-size secure child
-- receives clicks and performs the protected target action without insecure
-- TargetUnit calls (including while the player is in combat).
_G.FirestormWaittnbleedUIRuntime.SetSecureUnitTarget = function(button, unit)
    if not button or type(button.SetAttribute) ~= "function" or type(unit) ~= "string" then
        return false
    end
    if button._fwSecureTargetUnit == unit then return true end

    if type(InCombatLockdown) == "function" then
        local ok, locked = pcall(InCombatLockdown)
        if ok and SafeBoolean(locked) == true then
            return false
        end
    end

    local okUnit = pcall(button.SetAttribute, button, "unit", unit)
    local okType = pcall(button.SetAttribute, button, "type1", "target")
    local okAnyType = pcall(button.SetAttribute, button, "*type1", "target")
    if okUnit and okType and okAnyType then
        button._fwSecureTargetUnit = unit
        return true
    end
    return false
end

_G.FirestormWaittnbleedUIRuntime.CreateSecureTargetClickLayer = function(owner, unit, frameLevelOffset)
    if not owner or type(CreateFrame) ~= "function" then return nil end
    local ok, button = pcall(CreateFrame, "Button", nil, owner, "SecureUnitButtonTemplate")
    if not ok or not button then return nil end

    pcall(button.SetAllPoints, button, owner)
    local strataOK, strata = pcall(owner.GetFrameStrata, owner)
    if strataOK and strata and button.SetFrameStrata then
        pcall(button.SetFrameStrata, button, strata)
    end
    local levelOK, level = pcall(owner.GetFrameLevel, owner)
    if levelOK and type(level) == "number" and button.SetFrameLevel then
        pcall(button.SetFrameLevel, button, level + (frameLevelOffset or 35))
    end
    if type(button.RegisterForClicks) == "function" then
        pcall(button.RegisterForClicks, button, "AnyUp")
    end
    if type(button.EnableMouse) == "function" then
        pcall(button.EnableMouse, button, true)
    end
    _G.FirestormWaittnbleedUIRuntime.SetSecureUnitTarget(button, unit)
    if type(button.Show) == "function" then pcall(button.Show, button) end
    return button
end

-- The secure click layer sits above the visual controls, so forward its hover
-- tooltip to the BigDebuffs aura when the cursor is over that icon; elsewhere
-- show the represented unit tooltip. This keeps the old aura tooltip available.
_G.FirestormWaittnbleedUIRuntime.BindSecureTargetTooltip = function(button, owner)
    if not button or not owner or type(button.SetScript) ~= "function" then return end
    button:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        Protected("secure unit-click tooltip", function()
            local icon = owner.bigDebuffIcon
            local trinketIcon = owner.trinketIcon
            local hoveringTrinket = false
            if trinketIcon and type(trinketIcon.IsMouseOver) == "function" then
                local ok, value = pcall(trinketIcon.IsMouseOver, trinketIcon)
                hoveringTrinket = ok and SafeBoolean(value) == true
            end
            local hoveringIcon = false
            if icon and type(icon.IsMouseOver) == "function" then
                local ok, value = pcall(icon.IsMouseOver, icon)
                hoveringIcon = ok and SafeBoolean(value) == true
            end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            if hoveringTrinket then
                GameTooltip:SetText("PvP Stun Trinket", 1, 0.82, 0.25)
                if type(GameTooltip.AddLine) == "function" then
                    GameTooltip:AddLine(trinketIcon.status or "Arena trinket cooldown status unavailable", 0.78, 0.84, 0.92, true)
                end
            elseif hoveringIcon and icon.unit and icon.auraIndex and type(GameTooltip.SetUnitAura) == "function" then
                GameTooltip:SetUnitAura(icon.unit, icon.auraIndex, icon.filter)
            elseif hoveringIcon and icon.spellID and type(GameTooltip.SetSpellByID) == "function" then
                GameTooltip:SetSpellByID(icon.spellID)
                if icon.auraName and type(GameTooltip.AddLine) == "function" then
                    GameTooltip:AddLine(icon.auraName, 0.85, 0.85, 0.85, true)
                end
            elseif hoveringIcon and icon.auraName and type(GameTooltip.SetText) == "function" then
                GameTooltip:SetText(icon.auraName, 1, 1, 1, true)
            else
                local unit = owner._fwPartnerUnit or owner.unit
                if owner.isArenaPartnerFrame and not owner._fwPartnerUnit then
                    GameTooltip:Hide()
                    return
                end
                if not unit or type(GameTooltip.SetUnit) ~= "function" then
                    GameTooltip:Hide()
                    return
                end
                GameTooltip:SetUnit(unit)
            end
            GameTooltip:Show()
        end)
    end)
    button:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
end

local function ApplySavedPosition(frame, key, point, relativePoint, x, y)
    frame.positionKey = key
    -- Keep the current layout's factory position separately from SavedVariables.
    -- This permits RESET POSITIONS to work live without /reload (which would
    -- destroy the in-memory GUID-keyed PvP observation session).
    frame._fwDefaultPosition = {
        point = point, relativePoint = relativePoint, x = x, y = y,
    }
    frame:ClearAllPoints()
    local saved = DB.positions and DB.positions[key]
    if type(saved) == "table" then
        frame:SetPoint(saved.point or point, UIParent, saved.relativePoint or relativePoint, saved.x or x, saved.y or y)
    else
        frame:SetPoint(point, UIParent, relativePoint, x, y)
    end
end

local function ReanchorNameplateWidgets()
    for _, widget in pairs(nameplateWidgets) do
        if widget and widget.GetParent then
            local anchor = widget.nameplateAnchor or widget:GetParent()
            if anchor then
                widget:ClearAllPoints()
                widget:SetPoint("CENTER", anchor, "CENTER", DB.nameplateOffsetX or 0, DB.nameplateOffsetY or 0)
            end
        end
    end
end

local function SaveWidgetPosition(widget)
    if not widget then return end
    if widget.isNameplate then
        -- Live nameplate children are anchored to Blizzard's moving plate and must
        -- never call StartMoving. Move the detached preview to change shared offsets.
        return
    elseif widget.isNameplatePreview then
        local wx, wy = widget:GetCenter()
        local px, py = UIParent:GetCenter()
        if wx and wy and px and py then
            DB.nameplateOffsetX = wx - px
            DB.nameplateOffsetY = wy - py
        end
        widget:ClearAllPoints()
        widget:SetPoint("CENTER", UIParent, "CENTER", DB.nameplateOffsetX or 0, DB.nameplateOffsetY or 0)
        ReanchorNameplateWidgets()
    elseif widget.positionKey then
        local wx, wy = widget:GetCenter()
        local px, py = UIParent:GetCenter()
        if wx and wy and px and py then
            local x, y = wx - px, wy - py
            DB.positions = DB.positions or {}
            DB.positions[widget.positionKey] = { point = "CENTER", relativePoint = "CENTER", x = x, y = y }
            widget:ClearAllPoints()
            widget:SetPoint("CENTER", UIParent, "CENTER", x, y)
        end
    end
end

local function SetFrameEditable(widget)
    if not widget then return end
    if widget.isNameplate then
        if widget.dragHandle then
            widget.dragHandle:EnableMouse(false)
            widget.dragHandle:Hide()
        end
        widget:SetMovable(false)
        return
    end
    if not widget.dragHandle then
        local handle = CreateFrame("Button", nil, widget)
        handle:SetHeight(18)
        handle:SetPoint("TOPLEFT", widget, "TOPLEFT", 1, -1)
        handle:SetPoint("TOPRIGHT", widget, "TOPRIGHT", -1, -1)
        handle:SetFrameLevel((widget:GetFrameLevel() or 1) + 40)
        handle:RegisterForDrag("LeftButton")
        handle.bg = handle:CreateTexture(nil, "BACKGROUND")
        handle.bg:SetAllPoints(handle)
        handle.bg:SetColorTexture(0.025, 0.09, 0.15, 0.94)
        handle.label = handle:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        handle.label:SetPoint("CENTER", handle, "CENTER", 0, 0)
        handle.label:SetText("DRAG TO MOVE")
        handle.label:SetTextColor(0.42, 0.84, 1, 1)
        handle.owner = widget
        handle:SetScript("OnDragStart", function(self)
            if not editMode then return end
            local owner = self.owner
            if not owner then return end
            owner:SetMovable(true)
            owner:SetClampedToScreen(true)
            owner:StartMoving()
        end)
        handle:SetScript("OnDragStop", function(self)
            local owner = self.owner
            if not owner then return end
            owner:StopMovingOrSizing()
            SaveWidgetPosition(owner)
        end)
        widget.dragHandle = handle
    end

    local handle = widget.dragHandle
    local baseLevelOK, baseLevel = SafeCall(widget.GetFrameLevel, widget)
    baseLevel = (baseLevelOK and SafeNumber(baseLevel)) or 1
    local targetClickOverlay = widget._fwTargetRightClickButton
    if editMode then
        -- The target frame has a transparent full-frame right-click button at
        -- frameLevel+1000. It must not sit above the edit drag handle.
        if targetClickOverlay then
            pcall(targetClickOverlay.EnableMouse, targetClickOverlay, false)
            pcall(targetClickOverlay.Hide, targetClickOverlay)
        end
        pcall(handle.SetFrameStrata, handle, "DIALOG")
        pcall(handle.SetFrameLevel, handle, baseLevel + 1200)
        handle:EnableMouse(true)
        handle:Show()
        widget:SetFrameStrata("DIALOG")
    else
        pcall(handle.SetFrameLevel, handle, baseLevel + 40)
        handle:EnableMouse(false)
        handle:Hide()
        widget:SetMovable(false)
        widget:SetFrameStrata("HIGH")
        if targetClickOverlay then
            pcall(targetClickOverlay.SetFrameStrata, targetClickOverlay, widget:GetFrameStrata())
            pcall(targetClickOverlay.SetFrameLevel, targetClickOverlay, baseLevel + 1000)
            pcall(targetClickOverlay.EnableMouse, targetClickOverlay, true)
            pcall(targetClickOverlay.Show, targetClickOverlay)
        end
    end
end

local function ResetAllSavedPositions()
    DB.positions = {}
    DB.nameplateOffsetX, DB.nameplateOffsetY = 0, 0

    local function ResetWidget(widget)
        if not widget or widget.isNameplate then return end
        local defaults = widget._fwDefaultPosition
        if defaults then
            widget:ClearAllPoints()
            widget:SetPoint(defaults.point or "CENTER", UIParent,
                defaults.relativePoint or defaults.point or "CENTER",
                defaults.x or 0, defaults.y or 0)
        end
        -- Re-run edit wiring as part of reset. In particular this restores the
        -- target drag handle above its context-menu overlay after any UI reset.
        SetFrameEditable(widget)
    end

    for _, widget in pairs(primaryFrames) do ResetWidget(widget) end
    for _, widget in pairs(compactFrames) do ResetWidget(widget) end
    ResetWidget(_G.FirestormWaittnbleedUIRuntime.arenaPartner.frame)
    ResetWidget(_G.FirestormWaittnbleedUIRuntime.arenaPartner3.frame)
    ResetWidget(_G.FirestormWaittnbleedUIRuntime.playerCastBar.frame)
    ResetWidget(playerBuffBarState.frame)
    ResetWidget(ccAlertPanel)
    ResetWidget(combatAlertPanel)
    ResetWidget(editPanel)

    if nameplatePreview then
        nameplatePreview:ClearAllPoints()
        nameplatePreview:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
        SetFrameEditable(nameplatePreview)
    end
    ReanchorNameplateWidgets()
end

local function SetEditMode(enabledState)
    editMode = enabledState == true
    DB.editMode = editMode
    for _, widget in pairs(primaryFrames) do SetFrameEditable(widget) end
    for _, widget in pairs(compactFrames) do SetFrameEditable(widget) end
    for _, widget in pairs(nameplateWidgets) do SetFrameEditable(widget) end
    local partnerState = _G.FirestormWaittnbleedUIRuntime.arenaPartner
    if partnerState.frame then SetFrameEditable(partnerState.frame) end
    local thirdPartnerState = _G.FirestormWaittnbleedUIRuntime.arenaPartner3
    if thirdPartnerState.frame then SetFrameEditable(thirdPartnerState.frame) end
    local playerCastState = _G.FirestormWaittnbleedUIRuntime.playerCastBar
    if playerCastState.frame then SetFrameEditable(playerCastState.frame) end
    if type(playerCastState.update) == "function" then
        Protected("player castbar edit refresh", playerCastState.update)
    end
    if playerBuffBarState.frame then
        SetFrameEditable(playerBuffBarState.frame)
    end
    if type(playerBuffBarState.refresh) == "function" then
        Protected("important player buff bar edit refresh", playerBuffBarState.refresh)
    end
    SetNameplatePreviewEditable()
    if type(partnerState.refresh) == "function" then
        Protected("arena partner edit refresh", partnerState.refresh, true)
    end
    if type(thirdPartnerState.refresh) == "function" then
        Protected("third arena partner edit refresh", thirdPartnerState.refresh, true)
    end
    if ccAlertPanel then
        SetFrameEditable(ccAlertPanel)
        if editMode then ccAlertPanel:Show() end
    end
    if combatAlertPanel then
        SetFrameEditable(combatAlertPanel)
        if editMode then
            combatAlertPanel.icon.texture:SetTexture(GetSpellTextureSafe(1022))
            combatAlertPanel.label:SetText("IMPORTANT SPELL ALERT PREVIEW")
            combatAlertPanel:Show()
        elseif combatAlertExpires <= ((GetTime and GetTime()) or 0) then
            combatAlertPanel:Hide()
        end
    end
    if editPanel then
        SetFrameEditable(editPanel)
        if editMode then editPanel:Show() else editPanel:Hide() end
    end
    if UpdateAllWidgets then Protected("edit-mode visibility refresh", UpdateAllWidgets, true) end
    if print then print("FWPF edit mode: " .. (editMode and "UNLOCKED — drag frames to move" or "locked")) end
end

local function MakeBar(parent, width, height, texturePath)
    local bar = CreateFrame("StatusBar", nil, parent)
    bar:SetSize(width, height)
    -- A solid white fill texture is tinted uniformly by SetStatusBarColor. The
    -- old raid-bar art had a baked gradient which looked brown/segmented under
    -- repeated class/reaction tint updates.
    bar:SetStatusBarTexture(texturePath or "Interface\\Buttons\\WHITE8X8")
    bar:SetMinMaxValues(0, 100)
    bar:SetValue(0)

    bar.bg = MakeTexture(bar, "BACKGROUND", { 0, 0, 0, 1 })
    bar.bg:SetAllPoints(bar)
    bar.borderTop = MakeTexture(bar, "OVERLAY", { 0.24, 0.29, 0.36, 1 })
    bar.borderTop:SetPoint("TOPLEFT", bar, "TOPLEFT", -1, 1)
    bar.borderTop:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 1, 1)
    bar.borderTop:SetHeight(1)
    bar.borderBottom = MakeTexture(bar, "OVERLAY", { 0.24, 0.29, 0.36, 1 })
    bar.borderBottom:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", -1, -1)
    bar.borderBottom:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 1, -1)
    bar.borderBottom:SetHeight(1)
    bar.borderLeft = MakeTexture(bar, "OVERLAY", { 0.24, 0.29, 0.36, 1 })
    bar.borderLeft:SetPoint("TOPLEFT", bar, "TOPLEFT", -1, 1)
    bar.borderLeft:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", -1, -1)
    bar.borderLeft:SetWidth(1)
    bar.borderRight = MakeTexture(bar, "OVERLAY", { 0.24, 0.29, 0.36, 1 })
    bar.borderRight:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 1, 1)
    bar.borderRight:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 1, -1)
    bar.borderRight:SetWidth(1)
    bar.sheen = MakeTexture(bar, "OVERLAY", { 1, 1, 1, 0.045 })
    bar.sheen:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
    bar.sheen:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 0, 0)
    bar.sheen:SetHeight(math.max(1, height * 0.35))
    -- Avoid a translucent second tone across the class-colored fill.
    bar.sheen:Hide()
    return bar
end

local function SetBarPercent(bar, unit, apiName, arg1, arg2, arg3)
    if not bar or not unit then return end
    -- Firestorm's custom client exposes ordinary numeric unit values to AddOns.
    -- Read current/max directly instead of relying on retail Unit*Percent helpers.
    local current, maximum
    if apiName == "UnitHealthPercent" then
        local okCurrent, valueCurrent = SafeCall(UnitHealth, unit)
        local okMaximum, valueMaximum = SafeCall(UnitHealthMax, unit)
        current = okCurrent and SafeNumber(valueCurrent) or nil
        maximum = okMaximum and SafeNumber(valueMaximum) or nil
    elseif apiName == "UnitPowerPercent" then
        local okCurrent, valueCurrent = SafeCall(UnitPower, unit, arg1)
        local okMaximum, valueMaximum = SafeCall(UnitPowerMax, unit, arg1)
        current = okCurrent and SafeNumber(valueCurrent) or nil
        maximum = okMaximum and SafeNumber(valueMaximum) or nil
    end
    if apiName == "UnitHealthPercent" then
        local deadOK, deadValue = SafeCall(UnitIsDeadOrGhost, unit)
        local deadState = deadOK and SafeBoolean(deadValue) or nil
        -- Some Firestorm NPC respawns briefly expose 0/0 or 0/max while the unit
        -- is already alive. Do not leave a permanently empty stale nameplate: use
        -- a full provisional value until the client publishes the real health.
        if deadState == false and (current == nil or maximum == nil or maximum <= 0 or current <= 0) then
            if maximum and maximum > 0 then
                current = maximum
            else
                current, maximum = 1, 1
            end
        end
    end
    if current == nil or maximum == nil or maximum <= 0 then return end
    pcall(function()
        bar:SetMinMaxValues(0, maximum)
        bar:SetValue(math.max(0, math.min(maximum, current)))
    end)
end

local function SetNameText(fontString, unit, isNameplate)
    if not fontString then return false end

    -- Resolve a real unit name from the client. A nameplateN token is an internal
    -- unit identifier, never a display name; showing it caused "nameplate" text
    -- to overlap native NPC names when UnitName was briefly unavailable.
    local name
    local ok, value = SafeCall(UnitName, unit)
    if ok and type(value) == "string" and value ~= "" then name = value end
    if name == nil and type(GetUnitName) == "function" then
        local nameOK, nameValue = SafeCall(GetUnitName, unit, true)
        if nameOK and type(nameValue) == "string" and nameValue ~= "" then name = nameValue end
    end
    if name == nil and type(UnitFullName) == "function" then
        local fullOK, fullValue, realm = SafeCall(UnitFullName, unit)
        if fullOK and type(fullValue) == "string" and fullValue ~= "" then
            if type(realm) == "string" and realm ~= "" then name = fullValue .. "-" .. realm
            else name = fullValue end
        end
    end

    if isNameplate and (name == unit or (type(name) == "string" and name:match("^nameplate%d+$"))) then
        name = nil
    end
    if name == nil then
        if isNameplate then
            pcall(fontString.SetText, fontString, "")
            pcall(fontString.SetAlpha, fontString, 1)
            pcall(fontString.Show, fontString)
            return false
        end
        name = tostring(unit or "Unknown")
    end

    pcall(fontString.SetText, fontString, name)
    pcall(fontString.SetAlpha, fontString, 1)
    pcall(fontString.Show, fontString)
    return true
end

local function GetClassColor(unit)
    local guidOK, guidValue = SafeCall(UnitGUID, unit)
    local guid = guidOK and SafeString(guidValue) or nil
    local ok, _, classFile = SafeCall(UnitClass, unit)
    classFile = ok and SafeString(classFile) or nil

    -- GetPlayerInfoByGUID is an additional lookup path on custom-client builds
    -- where UnitClass intermittently fails for distant/temporarily hidden plates.
    if (not classFile or not CLASS_COLORS[classFile]) and guid and type(GetPlayerInfoByGUID) == "function" then
        local infoOK, _, englishClass = SafeCall(GetPlayerInfoByGUID, guid)
        if infoOK and SafeString(englishClass) and CLASS_COLORS[englishClass] then
            classFile = englishClass
        end
    end
    if classFile and CLASS_COLORS[classFile] then
        if guid then _G.FirestormWaittnbleedClassColorCache[guid] = classFile end
    elseif guid and _G.FirestormWaittnbleedClassColorCache[guid] then
        classFile = _G.FirestormWaittnbleedClassColorCache[guid]
    end

    if classFile and CLASS_COLORS[classFile] then
        local color = CLASS_COLORS[classFile]
        return color.r or 0.7, color.g or 0.7, color.b or 0.7
    end
    return nil
end

local function ColorHealthBar(widget, unit)
    if not widget or not widget.health then return end
    local r, g, b = GetClassColor(unit)
    if not r then
        local guidOK, guidValue = SafeCall(UnitGUID, unit)
        local guid = guidOK and SafeString(guidValue) or nil
        local ok, isPlayer = SafeCall(UnitIsPlayer, unit)
        isPlayer = (ok and SafeBoolean(isPlayer) == true) or (guid and guid:match("^Player%-") ~= nil)
        if isPlayer then
            -- Missing class metadata must never turn a player nameplate brown.
            r, g, b = 0.25, 0.68, 0.95
        else
            local reactionOK, reaction = SafeCall(UnitReaction, "player", unit)
            reaction = reactionOK and SafeNumber(reaction) or nil
            if reaction and reaction >= 5 then
                r, g, b = 0.18, 0.72, 0.32
            elseif reaction == 4 then
                r, g, b = 0.92, 0.78, 0.20
            else
                r, g, b = 0.88, 0.20, 0.18
            end
        end
    end
    pcall(widget.health.SetStatusBarColor, widget.health, r, g, b, 1)
end

local function ColorNameText(fontString, unit)
    if not fontString then return end
    local r, g, b = GetClassColor(unit)
    if not r then
        local ok, reaction = SafeCall(UnitReaction, "player", unit)
        reaction = ok and SafeNumber(reaction) or nil
        if reaction == 4 then r, g, b = 1, 0.82, 0.25
        elseif reaction and reaction >= 5 then r, g, b = 0.30, 0.86, 0.42
        else r, g, b = 1, 0.32, 0.28 end
    end
    pcall(fontString.SetTextColor, fontString, r, g, b, 1)
end

local function SetPercentText(fontString, unit)
    if not fontString then return end
    local okCurrent, current = SafeCall(UnitHealth, unit)
    local okMaximum, maximum = SafeCall(UnitHealthMax, unit)
    current = okCurrent and SafeNumber(current) or nil
    maximum = okMaximum and SafeNumber(maximum) or nil
    if current == nil or maximum == nil or maximum <= 0 then
        fontString:SetText("")
        return
    end
    fontString:SetFormattedText("%.0f%%", math.max(0, math.min(100, current / maximum * 100)))
end

local function SafeSetUnitPortrait(texture, unit)
    if not texture then return end
    if type(SetPortraitTexture) == "function" then
        pcall(SetPortraitTexture, texture, unit)
    end
end

local function CreateAuraIcon(parent, size)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(size, size)

    button.back = MakeTexture(button, "BACKGROUND", { 0.015, 0.018, 0.024, 1 })
    button.back:SetPoint("TOPLEFT", button, "TOPLEFT", -1, 1)
    button.back:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 1, -1)

    button.texture = MakeTexture(button, "ARTWORK")
    button.texture:SetAllPoints(button)
    button.texture:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    button.cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    button.cooldown:SetAllPoints(button)
    if button.cooldown.SetDrawEdge then button.cooldown:SetDrawEdge(false) end
    if button.cooldown.SetDrawBling then button.cooldown:SetDrawBling(false) end
    if button.cooldown.SetHideCountdownNumbers then button.cooldown:SetHideCountdownNumbers(false) end

    button.count = MakeText(button, "GameFontNormalSmall", "TOPRIGHT", button, "TOPRIGHT", -1, -1)
    button.count:SetJustifyH("RIGHT")

    button.timer = MakeText(button, "GameFontNormalSmall", "BOTTOM", button, "BOTTOM", 0, 1)
    button.timer:SetJustifyH("CENTER")
    button.timer:SetTextColor(1, 0.94, 0.78, 1)
    button.timer:SetShadowColor(0, 0, 0, 1)
    button.timer:SetShadowOffset(1, -1)
    button.count:SetTextColor(1, 1, 1, 1)
    button.count:SetShadowColor(0, 0, 0, 1)
    button.count:SetShadowOffset(1, -1)

    button.glow = MakeTexture(button, "OVERLAY")
    button.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    button.glow:SetBlendMode("ADD")
    button.glow:SetPoint("CENTER", button, "CENTER", 0, 0)
    button.glow:SetSize(size * 1.75, size * 1.75)
    button.glow:Hide()

    button.border = MakeTexture(button, "BACKGROUND", { 0.08, 0.08, 0.08, 1 })
    button.border:SetAllPoints(button)
    button.texture:ClearAllPoints()
    button.texture:SetPoint("TOPLEFT", button, "TOPLEFT", 1, -1)
    button.texture:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -1, 1)

    button:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        Protected("aura tooltip", function()
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if self.unit and self.auraIndex and type(GameTooltip.SetUnitAura) == "function" then
                GameTooltip:SetUnitAura(self.unit, self.auraIndex, self.filter)
            elseif self.spellID and type(GameTooltip.SetSpellByID) == "function" then
                GameTooltip:SetSpellByID(self.spellID)
                if self.auraName and type(GameTooltip.AddLine) == "function" then
                    GameTooltip:AddLine(self.auraName, 0.85, 0.85, 0.85, true)
                end
            elseif self.auraName and type(GameTooltip.SetText) == "function" then
                GameTooltip:SetText(self.auraName, 1, 1, 1, true)
            else
                GameTooltip:Hide()
                return
            end
            GameTooltip:Show()
        end)
    end)
    button:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
    button:Hide()
    return button
end

local function EnsureAuraRow(parent, key)
    if parent[key] then return parent[key] end
    local row = CreateFrame("Frame", nil, parent)
    row:SetSize(1, 1)
    row.icons = {}
    parent[key] = row
    return row
end

local function SetIconBorder(icon, kind, important, dispelName)
    local r, g, b = 0.13, 0.15, 0.18
    if kind == "CC" then r, g, b = 0.95, 0.28, 0.20
    elseif kind == "DEF" then r, g, b = 0.98, 0.76, 0.20
    elseif kind == "HARMFUL" then r, g, b = 0.72, 0.20, 0.18
    elseif kind == "HELPFUL" then r, g, b = 0.18, 0.58, 0.36 end
    if dispelName == "Magic" then r, g, b = 0.22, 0.58, 0.98
    elseif dispelName == "Curse" then r, g, b = 0.72, 0.30, 0.92
    elseif dispelName == "Disease" then r, g, b = 0.65, 0.43, 0.20
    elseif dispelName == "Poison" then r, g, b = 0.25, 0.82, 0.25 end
    if important then r, g, b = 1, 0.80, 0.25 end
    icon.border:SetColorTexture(r, g, b, 1)
    if important then
        icon.glow:SetVertexColor(r, g, b, 0.75)
        icon.glow:Show()
    else
        icon.glow:Hide()
    end
end

local function AuraPriority(spellID, harmful)
    if not spellID then return nil, nil end
    if harmful and IMPORTANT_CC[spellID] then return IMPORTANT_CC[spellID], "CC" end
    if not harmful and IMPORTANT_DEFENSIVES[spellID] then return IMPORTANT_DEFENSIVES[spellID], "DEF" end
    return nil, harmful and "HARMFUL" or "HELPFUL"
end

local function IsClientImportantAura(spellID)
    if not spellID or not C_Spell or type(C_Spell.IsSpellImportant) ~= "function" then return false end
    local ok, value = SafeCall(C_Spell.IsSpellImportant, spellID)
    return ok and SafeBoolean(value) == true
end

NAMEPLATE_MAJOR_AURAS.IsMajorHelpful = function(item)
    if type(item) ~= "table" then return false end
    local spellID = SafeNumber(item.spellID)
    if item.category == "DEF" or item.clientImportant == true or item.isBossAura == true then
        return true
    end
    if not spellID then return false end
    return IMPORTANT_DEFENSIVES[spellID] ~= nil
        or PVP_DEFENSIVE_AURAS[spellID] == true
        or NAMEPLATE_MAJOR_AURAS.DEFENSIVE[spellID] == true
        or NAMEPLATE_MAJOR_AURAS.OFFENSIVE[spellID] == true
end

NAMEPLATE_MAJOR_AURAS.Priority = function(item)
    local spellID = type(item) == "table" and SafeNumber(item.spellID) or nil
    if spellID and IMPORTANT_DEFENSIVES[spellID] then return IMPORTANT_DEFENSIVES[spellID] end
    if spellID and (PVP_DEFENSIVE_AURAS[spellID] or NAMEPLATE_MAJOR_AURAS.DEFENSIVE[spellID]) then return 30 end
    if spellID and NAMEPLATE_MAJOR_AURAS.OFFENSIVE[spellID] then return 50 end
    if item and item.clientImportant then return 80 end
    if item and item.isBossAura then return 90 end
    return 999
end

local function IsPlayerSourcedAura(aura)
    -- Prefer the explicit client flag. The GUID fallback covers custom NPC aura
    -- templates that provide sourceGUID but omit sourceUnit/isFromPlayerOrPlayerPet.
    if SafeBoolean(SafeField(aura, "isFromPlayerOrPlayerPet")) == true then return true end
    local sourceGUID = SafeString(SafeField(aura, "sourceGUID"))
    if sourceGUID then
        local playerGUID = SafeGUID("player")
        local petGUID = SafeGUID("pet")
        if sourceGUID == playerGUID or sourceGUID == petGUID then return true end
    end

    -- sourceUnit is also checked so auras applied by OTHER player characters are included.
    local sourceUnit = SafeString(SafeField(aura, "sourceUnit"))
    if not sourceUnit then return false end
    local okPlayer, isPlayer = SafeCall(UnitIsPlayer, sourceUnit)
    if okPlayer and SafeBoolean(isPlayer) == true then return true end
    local okControlled, isControlled = SafeCall(UnitPlayerControlled, sourceUnit)
    if okControlled and SafeBoolean(isControlled) == true then return true end
    if type(UnitIsUnit) == "function" then
        for _, localUnit in ipairs({ "player", "pet", "vehicle" }) do
            local sameOK, same = SafeCall(UnitIsUnit, sourceUnit, localUnit)
            if sameOK and SafeBoolean(same) == true then return true end
        end
    end
    return false
end

-- Player nameplates stay curated to player-sourced effects when that option is
-- enabled. NPCs are intentionally not source-filtered: this custom client often
-- omits or inconsistently fills aura source metadata for NPC targets, and that
-- caused different NPC nameplates to lose otherwise visible buffs/debuffs.
local function IsPlayerControlledNameplateUnit(unit)
    local okPlayer, isPlayer = SafeCall(UnitIsPlayer, unit)
    if okPlayer and SafeBoolean(isPlayer) == true then return true end
    -- Pets/vehicles are not players themselves, but may still be controlled by one.
    local okControlled, isControlled = SafeCall(UnitPlayerControlled, unit)
    if okControlled and SafeBoolean(isControlled) == true then return true end
    return false
end

local IsNPCUnitForAura

local function AuraUnitGUID(unit)
    if type(unit) ~= "string" or type(UnitGUID) ~= "function" then return nil end
    local ok, guid = SafeCall(UnitGUID, unit)
    return ok and SafeString(guid) or nil
end

local function ResolveNameplateAuraGUID(unit)
    if type(unit) ~= "string" then return nil end
    local guid = AuraUnitGUID(unit)
    if guid then return guid end
    guid = nameplateAuraResolvedGUID[unit] or nameplateEventGUID[unit]
    if guid then return guid end
    local widget = nameplateWidgets[unit]
    return widget and SafeString(widget.boundGUID) or nil
end

-- NPC nameplate aura snapshots on this client are not consistently complete.
-- In the supplied recorder capture, target snapshots exposed active effects for
-- Creature GUIDs even when an earlier nameplate snapshot for that same creature
-- had returned zero. Only exact-GUID aliases are accepted; this cannot mix NPCs.
local NPC_AURA_ALIAS_UNITS = {
    "target", "focus", "mouseover", "softenemy", "softfriend",
    "targettarget", "focustarget",
}

local function GetExactGUIDAuraUnits(guid, primaryUnit)
    local units, seen = {}, {}
    local function Add(candidate, allowAuthorizedPrimary)
        if type(candidate) ~= "string" or candidate == "" or seen[candidate] then return end
        local candidateGUID = AuraUnitGUID(candidate)
        local matches = candidateGUID == guid
        if not matches and allowAuthorizedPrimary and candidate:match("^nameplate%d+$") then
            matches = ResolveNameplateAuraGUID(candidate) == guid
        end
        if matches and IsNPCUnitForAura(candidate, guid) then
            seen[candidate] = true
            units[#units + 1] = candidate
        end
    end
    Add(primaryUnit, true)
    for _, alias in ipairs(NPC_AURA_ALIAS_UNITS) do Add(alias, false) end
    return units
end

local function AuraCacheBucketKey(guid, unit)
    if type(guid) == "string" and guid ~= "" then return guid end
    -- Some NPC templates expose a nameplate and UNIT_AURA data before UnitGUID
    -- becomes readable. A token+generation cache still lets that plate render its
    -- own event records without allowing a recycled nameplateN token to inherit them.
    if type(unit) == "string" and unit:match("^nameplate%d+$") then
        local resolved = nameplateAuraResolvedGUID[unit]
        if type(resolved) == "string" and resolved ~= "" then return resolved end
        return "UNIT:" .. unit .. ":" .. tostring(nameplateEpoch[unit] or 0)
    end
    return nil
end

local function AuraCacheKey(aura, filter)
    local auraID = SafeNumber(ReadAuraFieldRaw(aura, "auraInstanceID"))
    if auraID then return "A:" .. tostring(auraID) end

    local spellID = SafeNumber(SafeField(aura, "spellId") or SafeField(aura, "spellID")) or 0
    local sourceGUID = SafeString(SafeField(aura, "sourceGUID"))
    local sourceUnit = SafeString(SafeField(aura, "sourceUnit"))
    if not sourceGUID and sourceUnit then sourceGUID = AuraUnitGUID(sourceUnit) end
    local expiration = SafeNumber(SafeField(aura, "expirationTime")) or 0
    local auraName = SafeString(SafeField(aura, "name")) or ""
    return table.concat({ "S", filter or "?", tostring(spellID), sourceGUID or "?",
        tostring(expiration), auraName }, ":")
end

local function GetAuraFilterForRecord(aura, fallbackFilter)
    local harmful = SafeBoolean(SafeField(aura, "isHarmful"))
    local helpful = SafeBoolean(SafeField(aura, "isHelpful"))
    if harmful == true then return "HARMFUL" end
    if helpful == true then return "HELPFUL" end
    if harmful == nil and helpful == nil then return fallbackFilter end
    return nil
end

local function StoreNameplateAuraRecord(cacheKey, unit, aura, fallbackFilter, index)
    if type(cacheKey) ~= "string" or cacheKey == "" or type(aura) ~= "table" or IsSecret(aura) then return false end
    local filter = GetAuraFilterForRecord(aura, fallbackFilter)
    if not filter then return false end
    local cache = nameplateAuraEventCache[cacheKey]
    if not cache then
        cache = { HARMFUL = {}, HELPFUL = {}, lastSeen = 0 }
        nameplateAuraEventCache[cacheKey] = cache
    end
    local key = AuraCacheKey(aura, filter)
    cache[filter][key] = {
        aura = aura,
        unit = unit,
        index = index,
        filter = filter,
        lastSeen = (type(GetTime) == "function" and GetTime()) or 0,
    }
    cache.lastSeen = (type(GetTime) == "function" and GetTime()) or cache.lastSeen or 0
    return true
end

local function RemoveNameplateAuraRecord(cacheKey, auraID, previousAura, fallbackUnit)
    if type(cacheKey) ~= "string" or cacheKey == "" then return end
    local cache = nameplateAuraEventCache[cacheKey]
    if not cache then return end
    local id = SafeNumber(auraID)
    if id then
        local key = "A:" .. tostring(id)
        cache.HARMFUL[key] = nil
        cache.HELPFUL[key] = nil
    elseif type(previousAura) == "table" then
        for _, filter in ipairs({ "HARMFUL", "HELPFUL" }) do
            cache[filter][AuraCacheKey(previousAura, filter)] = nil
        end
    end
end

local function SnapshotNameplateAuraRecords(cacheKey, unit)
    if not cacheKey or not unit or not C_UnitAuras
        or type(C_UnitAuras.GetAuraDataByIndex) ~= "function" then return false end
    local capturedAny = false
    for _, filter in ipairs({ "HARMFUL", "HELPFUL" }) do
        for index = 1, 80 do
            local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, index, filter)
            if not ok then break end
            if aura == nil then break end
            if StoreNameplateAuraRecord(cacheKey, unit, aura, filter, index) then capturedAny = true end
        end
    end
    return capturedAny
end

local function ExtractAuraPayload(entry)
    if type(entry) ~= "table" then return nil end
    local data = SafeField(entry, "data")
    if type(data) == "table" then return data end
    return entry
end

local function IsNPCAuraGUID(guid)
    if type(guid) ~= "string" then return false end
    -- Firestorm's creature nameplates use Creature- GUIDs. Vehicle GUIDs are
    -- included as well; Player- GUIDs and player-controlled pets stay on the
    -- established PvP/player display path.
    return guid:match("^Creature%-") ~= nil or guid:match("^Vehicle%-") ~= nil
end

IsNPCUnitForAura = function(unit, guid)
    if not IsNPCAuraGUID(guid) then return false end
    local okPlayer, isPlayer = SafeCall(UnitIsPlayer, unit)
    if okPlayer and SafeBoolean(isPlayer) == true then return false end
    local okControlled, controlled = SafeCall(UnitPlayerControlled, unit)
    if okControlled and SafeBoolean(controlled) == true then return false end
    return true
end

local NPC_AURA_COPY_FIELDS = {
    "auraInstanceID", "spellId", "spellID", "name", "icon", "iconFileID",
    "isHarmful", "isHelpful", "applications", "charges", "duration",
    "expirationTime", "sourceGUID", "sourceUnit", "targetGUID", "unit",
    "dispelName", "isBossAura", "isFromPlayerOrPlayerPet", "canApplyAura",
    "isNameplateOnly", "isRaid", "isStealable", "timeMod",
}

local function CopyNPCUnitAura(aura, fallbackFilter, destinationGUID, unit)
    if type(aura) ~= "table" or IsSecret(aura) then return nil end
    local copy = {}
    for _, field in ipairs(NPC_AURA_COPY_FIELDS) do
        local value = ReadAuraFieldRaw(aura, field)
        if value ~= nil and not IsSecret(value) then copy[field] = value end
    end
    if copy.spellId == nil then copy.spellId = copy.spellID end
    if copy.spellID == nil then copy.spellID = copy.spellId end
    if copy.targetGUID == nil then copy.targetGUID = destinationGUID end
    if copy.unit == nil then copy.unit = unit end

    local harmful = SafeBoolean(copy.isHarmful)
    local helpful = SafeBoolean(copy.isHelpful)
    if harmful == nil and helpful == nil then
        if fallbackFilter == "HARMFUL" then
            copy.isHarmful, copy.isHelpful = true, false
        elseif fallbackFilter == "HELPFUL" then
            copy.isHelpful, copy.isHarmful = true, false
        end
    end
    return copy
end

local function GetNPCAuraBucket(guid)
    if not IsNPCAuraGUID(guid) then return nil end
    local bucket = npcAuraStateByGUID[guid]
    if not bucket then
        bucket = { HARMFUL = {}, HELPFUL = {}, lastSeen = 0 }
        npcAuraStateByGUID[guid] = bucket
    end
    return bucket
end

local function StoreNPCAuraRecord(destinationGUID, unit, aura, fallbackFilter, index)
    if not IsNPCAuraGUID(destinationGUID) then return false end
    local copy = CopyNPCUnitAura(aura, fallbackFilter, destinationGUID, unit)
    if not copy then return false end
    local filter = GetAuraFilterForRecord(copy, fallbackFilter)
    if filter ~= "HARMFUL" and filter ~= "HELPFUL" then return false end
    local bucket = GetNPCAuraBucket(destinationGUID)
    local key = AuraCacheKey(copy, filter)
    bucket[filter][key] = {
        aura = copy,
        unit = unit,
        index = index,
        filter = filter,
        lastSeen = (type(GetTime) == "function" and GetTime()) or 0,
    }
    bucket.lastSeen = (type(GetTime) == "function" and GetTime()) or bucket.lastSeen or 0
    return true
end

local function RemoveNPCAuraRecord(destinationGUID, auraID, previousAura)
    local bucket = IsNPCAuraGUID(destinationGUID) and npcAuraStateByGUID[destinationGUID] or nil
    if not bucket then return end
    local id = SafeNumber(auraID)
    if id then
        local wanted = "A:" .. tostring(id)
        bucket.HARMFUL[wanted] = nil
        bucket.HELPFUL[wanted] = nil
    elseif type(previousAura) == "table" then
        local copy = CopyNPCUnitAura(previousAura, nil, destinationGUID, nil) or previousAura
        for _, filter in ipairs({ "HARMFUL", "HELPFUL" }) do
            bucket[filter][AuraCacheKey(copy, filter)] = nil
        end
    end
end

local function SnapshotNPCAuras(unit, guid)
    if not IsNPCAuraGUID(guid) or not C_UnitAuras
        or type(C_UnitAuras.GetAuraDataByIndex) ~= "function" then return end
    local scanUnits = GetExactGUIDAuraUnits(guid, unit)
    for _, scanUnit in ipairs(scanUnits) do
        for _, filter in ipairs({ "HARMFUL", "HELPFUL" }) do
            for index = 1, 80 do
                local ok, aura = SafeCall(C_UnitAuras.GetAuraDataByIndex, scanUnit, index, filter)
                if not ok or aura == nil then break end
                StoreNPCAuraRecord(guid, scanUnit, aura, filter, index)
            end
        end
    end
end

local function UpdateNPCAuraStateFromEvent(unit, updateInfo)
    if type(unit) ~= "string" then return {} end
    local eventGUID = AuraUnitGUID(unit)
    if not eventGUID and type(updateInfo) == "table" then
        eventGUID = SafeString(SafeField(updateInfo, "guid"))
    end
    if not eventGUID and type(unit) == "string" and unit:match("^nameplate%d+$") then
        eventGUID = nameplateAuraResolvedGUID[unit] or nameplateEventGUID[unit]
        if not eventGUID then
            local widget = nameplateWidgets[unit]
            eventGUID = widget and SafeString(widget.boundGUID) or nil
        end
    end
    local affected = {}

    local function DestinationForAura(aura)
        local targetGUID = type(aura) == "table" and SafeString(SafeField(aura, "targetGUID")) or nil
        local destination = targetGUID or eventGUID
        if IsNPCAuraGUID(destination) then
            affected[destination] = true
            return destination
        end
        return nil
    end

    -- Only enter the independent NPC path when the event unit itself is an NPC,
    -- or an aura payload explicitly names an NPC destination. A player receiving
    -- an NPC debuff (for example Screech) remains a player aura, not an NPC aura.
    local eventIsNPC = IsNPCUnitForAura(unit, eventGUID)
    local added = type(updateInfo) == "table"
        and (SafeField(updateInfo, "addedAuras") or SafeField(updateInfo, "added")) or nil
    local updatedRecords = type(updateInfo) == "table" and SafeField(updateInfo, "updated") or nil
    local removedRecords = type(updateInfo) == "table" and SafeField(updateInfo, "removed") or nil
    local hasNPCTarget = false
    if type(added) == "table" then
        for _, entry in ipairs(added) do
            if DestinationForAura(ExtractAuraPayload(entry)) then hasNPCTarget = true end
        end
    end
    if type(updatedRecords) == "table" then
        for _, entry in ipairs(updatedRecords) do
            if DestinationForAura(ExtractAuraPayload(entry)) then hasNPCTarget = true end
        end
    end
    if type(removedRecords) == "table" then
        for _, entry in ipairs(removedRecords) do
            if DestinationForAura(SafeField(entry, "previousAura")) then hasNPCTarget = true end
        end
    end
    if not eventIsNPC and not hasNPCTarget then return affected end

    if eventIsNPC then affected[eventGUID] = true end

    if type(added) == "table" then
        for _, entry in ipairs(added) do
            local aura = ExtractAuraPayload(entry)
            local destination = DestinationForAura(aura)
            if not destination and eventIsNPC then destination = eventGUID end
            if destination then StoreNPCAuraRecord(destination, unit, aura, nil, nil) end
        end
    end

    -- Native updatedAuraInstanceIDs carry IDs only; fetch the updated aura and
    -- route it by targetGUID (falling back to the event unit's GUID).
    local updatedIDs = type(updateInfo) == "table"
        and (SafeField(updateInfo, "updatedAuraInstanceIDs") or SafeField(updateInfo, "updatedIDs")) or nil
    if type(updatedIDs) == "table" then
        for _, auraID in ipairs(updatedIDs) do
            local fetched
            if C_UnitAuras and type(C_UnitAuras.GetAuraDataByAuraInstanceID) == "function" then
                local ok, aura = SafeCall(C_UnitAuras.GetAuraDataByAuraInstanceID, unit, auraID)
                if ok and type(aura) == "table" then fetched = aura end
            end
            local destination = DestinationForAura(fetched)
            if not destination and eventIsNPC then destination = eventGUID end
            if destination and fetched then StoreNPCAuraRecord(destination, unit, fetched, nil, nil) end
        end
    end

    if type(updatedRecords) == "table" then
        for _, entry in ipairs(updatedRecords) do
            local aura = ExtractAuraPayload(entry)
            local destination = DestinationForAura(aura)
            if not destination and eventIsNPC then destination = eventGUID end
            if destination then StoreNPCAuraRecord(destination, unit, aura, nil, nil) end
        end
    end

    local removedIDs = type(updateInfo) == "table"
        and (SafeField(updateInfo, "removedAuraInstanceIDs") or SafeField(updateInfo, "removedIDs")) or nil
    if type(removedIDs) == "table" and eventIsNPC then
        for _, auraID in ipairs(removedIDs) do RemoveNPCAuraRecord(eventGUID, auraID) end
    end

    if type(removedRecords) == "table" then
        for _, entry in ipairs(removedRecords) do
            local previousAura = SafeField(entry, "previousAura")
            local destination = DestinationForAura(previousAura)
            if not destination and eventIsNPC then destination = eventGUID end
            if destination then
                RemoveNPCAuraRecord(destination, SafeField(entry, "auraInstanceID"), previousAura)
            end
        end
    end

    -- Partial Firestorm indexed snapshots must never erase a valid aura delta.
    -- Full and partial callbacks are additive; only explicit removal or expiry
    -- deletes records from this NPC-specific cache.
    if eventIsNPC then SnapshotNPCAuras(unit, eventGUID) end

    return affected
end

local function UpdateNameplateAuraEventCache(unit, updateInfo)
    if type(unit) ~= "string" then return nil end
    local liveGUID = AuraUnitGUID(unit)
    local guid = liveGUID
    if not guid and type(updateInfo) == "table" then
        guid = SafeString(SafeField(updateInfo, "guid"))
    end

    -- Some recorded/custom event payloads include targetGUID on each aura even
    -- when UnitGUID(unit) is temporarily unavailable. Resolve that before giving up.
    local added = type(updateInfo) == "table"
        and (SafeField(updateInfo, "addedAuras") or SafeField(updateInfo, "added")) or nil
    if not guid and type(added) == "table" then
        for _, entry in ipairs(added) do
            local aura = ExtractAuraPayload(entry)
            guid = aura and SafeString(SafeField(aura, "targetGUID")) or nil
            if guid then break end
        end
    end
    if not liveGUID and guid and unit:match("^nameplate%d+$") then
        nameplateAuraResolvedGUID[unit] = guid
    end
    local cacheKey = liveGUID and AuraCacheBucketKey(liveGUID, unit)
        or AuraCacheBucketKey(nil, unit) or guid
    if not cacheKey then return nil end

    local bucket = nameplateAuraEventCache[cacheKey]
    if not bucket then
        bucket = { HARMFUL = {}, HELPFUL = {}, lastSeen = 0 }
        nameplateAuraEventCache[cacheKey] = bucket
    end

    local recognizedDelta = false
    if type(updateInfo) == "table" then
        -- Native UNIT_AURA payload: addedAuras contains full aura records.
        if type(added) == "table" then
            for _, entry in ipairs(added) do
                local aura = ExtractAuraPayload(entry)
                if aura and StoreNameplateAuraRecord(cacheKey, unit, aura, nil, nil) then
                    recognizedDelta = true
                end
            end
        end

        -- Native updateInfo only supplies IDs for updated entries. Fetch the new
        -- record from the event unit alias; if this fails, keep the previous cache
        -- entry and let the next full/indexed snapshot fill it in.
        local updatedIDs = SafeField(updateInfo, "updatedAuraInstanceIDs")
            or SafeField(updateInfo, "updatedIDs")
        if type(updatedIDs) == "table" then
            for _, auraID in ipairs(updatedIDs) do
                local fetched
                if C_UnitAuras and type(C_UnitAuras.GetAuraDataByAuraInstanceID) == "function" then
                    local ok, aura = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID, unit, auraID)
                    if ok and type(aura) == "table" then fetched = aura end
                end
                if fetched and StoreNameplateAuraRecord(cacheKey, unit, fetched, nil, nil) then
                    recognizedDelta = true
                end
            end
        end

        -- Normalized recorder-compatible updates have the complete aura under .data.
        local updatedRecords = SafeField(updateInfo, "updated")
        if type(updatedRecords) == "table" then
            for _, entry in ipairs(updatedRecords) do
                local aura = ExtractAuraPayload(entry)
                if aura and StoreNameplateAuraRecord(cacheKey, unit, aura, nil, nil) then
                    recognizedDelta = true
                end
            end
        end

        local removedIDs = SafeField(updateInfo, "removedAuraInstanceIDs")
            or SafeField(updateInfo, "removedIDs")
        if type(removedIDs) == "table" then
            for _, auraID in ipairs(removedIDs) do
                RemoveNameplateAuraRecord(cacheKey, auraID)
                recognizedDelta = true
            end
        end
        local removedRecords = SafeField(updateInfo, "removed")
        if type(removedRecords) == "table" then
            for _, entry in ipairs(removedRecords) do
                local auraID = SafeField(entry, "auraInstanceID")
                local previousAura = SafeField(entry, "previousAura")
                RemoveNameplateAuraRecord(cacheKey, auraID, previousAura, unit)
                recognizedDelta = true
            end
        end

        -- Full updates must be followed by a complete indexed scan. This scan is
        -- additive: Firestorm may return an incomplete NPC nameplate snapshot, so
        -- an empty/partial result must never erase valid aura records from deltas.
        local fullUpdate = SafeBoolean(SafeField(updateInfo, "isFullUpdate")) == true
            or SafeBoolean(SafeField(updateInfo, "full")) == true
        if fullUpdate or not recognizedDelta then
            SnapshotNameplateAuraRecords(cacheKey, unit)
        end
    else
        SnapshotNameplateAuraRecords(cacheKey, unit)
    end

    bucket.lastSeen = (type(GetTime) == "function" and GetTime()) or bucket.lastSeen or 0
    return guid or cacheKey
end

local function AppendAuraDisplayItem(result, seen, aura, dataUnit, filter, index,
    restrictToPlayerSource, useCuratedPlayerMode, npcBypassFilters)
    if type(aura) ~= "table" or IsSecret(aura) then return end
    local spellID = SafeNumber(SafeField(aura, "spellId") or SafeField(aura, "spellID"))
    local harmful = filter == "HARMFUL"
    local priority, category = AuraPriority(spellID, harmful)
    local applications = SafeNumber(SafeField(aura, "applications") or SafeField(aura, "charges"))
    local auraIDRaw = ReadAuraFieldRaw(aura, "auraInstanceID")
    local auraIDSecret = IsSecret(auraIDRaw)
    local auraID = auraIDSecret and nil or SafeNumber(auraIDRaw)
    local key = AuraCacheKey(aura, filter)
    if seen[key] then return end

    local texture, textureIsSecret = GetAuraTexture(aura)
    local iconKey = spellID and (filter .. ":" .. tostring(spellID)) or nil
    local overrideTexture = iconKey and ResolveCustomIconEntry(DB.customIcons[iconKey]) or nil
    if overrideTexture ~= nil then texture, textureIsSecret = overrideTexture, false end

    local filterMap = DB.auraFilters and DB.auraFilters[filter]
    local rule
    if spellID and filterMap then rule = filterMap[tostring(spellID)] end
    local onlySelected = DB.onlyShowSelectedAuras and DB.onlyShowSelectedAuras[filter] == true
    local fromPlayer = IsPlayerSourcedAura(aura)
    local clientImportant = IsClientImportantAura(spellID)
    local isBossAura = SafeBoolean(SafeField(aura, "isBossAura")) == true
    local item = {
        index = index,
        filter = filter,
        unit = dataUnit,
        spellID = spellID,
        texture = texture,
        textureIsSecret = textureIsSecret,
        applications = applications,
        auraID = auraID,
        auraIDRaw = auraIDRaw,
        auraIDSecret = auraIDSecret,
        hasAuraID = auraIDSecret or auraID ~= nil,
        duration = SafeNumber(SafeField(aura, "duration")),
        expirationTime = SafeNumber(SafeField(aura, "expirationTime")),
        auraName = SafeString(SafeField(aura, "name")),
        priority = priority or 999,
        category = category,
        clientImportant = clientImportant,
        isBossAura = isBossAura,
        important = priority ~= nil or clientImportant or isBossAura,
        fromPlayer = fromPlayer,
        dispelName = SafeString(SafeField(aura, "dispelName")),
    }

    -- NPC effects must not inherit PvP/player whitelist, blacklist, or source
    -- restrictions. Saved PvP filters remain unchanged for players and pets.
    local includeAura = npcBypassFilters or ((rule ~= false) and (not onlySelected or rule == true))
    if includeAura and not npcBypassFilters and restrictToPlayerSource and not fromPlayer then
        -- Keep enemy-player debuffs limited to effects sourced by this player/pet.
        -- Positive target buffs are different: all sources are relevant to the
        -- right-hand buff display, especially external class cooldowns.
        if harmful then includeAura = false end
    end
    if includeAura and not npcBypassFilters and useCuratedPlayerMode and not onlySelected and rule ~= true then
        if harmful then
            includeAura = item.category == "CC" or PVP_CC_AURAS[spellID] == true
                or clientImportant or isBossAura
        else
            -- Helpful nameplate auras are all eligible for the small right-hand
            -- row; IsMajorHelpfulAura() separately promotes major effects to the
            -- large row. Explicit per-spell hide / whitelist settings still apply.
            includeAura = true
        end
    end
    if includeAura then
        seen[key] = true
        result[#result + 1] = item
    end
end

local function ScanAuraList(unit, filter, isNameplate)
    local result, seen = {}, {}
    local canScanByIndex = C_UnitAuras and type(C_UnitAuras.GetAuraDataByIndex) == "function"
    local guid = isNameplate and ResolveNameplateAuraGUID(unit) or nil
    local npcPlate = isNameplate and IsNPCUnitForAura(unit, guid) or false

    local playerControlledPlate = isNameplate and IsPlayerControlledNameplateUnit(unit) or false
    local restrictToPlayerSource = playerControlledPlate and DB.nameplateOnlyPlayerAuras ~= false
    local useCuratedPlayerMode = playerControlledPlate and DB.nameplateAuraMode ~= "all"
    local cacheKey = isNameplate and AuraCacheBucketKey(guid, unit) or nil
    local scanUnits, scanSeen = { unit }, { [unit] = true }

    if npcPlate and guid then
        -- The recorder shows that target/focus can expose the complete aura list
        -- when the matching nameplate token's indexed snapshot is empty/incomplete.
        -- Merge only tokens whose UnitGUID is exactly the same creature GUID.
        scanUnits = GetExactGUIDAuraUnits(guid, unit)
        scanSeen = {}
        for _, candidate in ipairs(scanUnits) do scanSeen[candidate] = true end
    elseif not npcPlate and guid and canScanByIndex then
        -- Preserve the established exact-GUID alias aggregation for player plates.
        for _, alias in ipairs({ "target", "focus", "mouseover", "targettarget", "focustarget", "softenemy" }) do
            if not scanSeen[alias] and AuraUnitGUID(alias) == guid then
                scanSeen[alias] = true
                scanUnits[#scanUnits + 1] = alias
            end
        end
    end

    if canScanByIndex then
        for _, scanUnit in ipairs(scanUnits) do
            for index = 1, 80 do
                local ok, aura = SafeCall(C_UnitAuras.GetAuraDataByIndex, scanUnit, index, filter)
                if not ok or aura == nil then break end
                if npcPlate then
                    StoreNPCAuraRecord(guid, scanUnit, aura, filter, index)
                else
                    if cacheKey then StoreNameplateAuraRecord(cacheKey, scanUnit, aura, filter, index) end
                    AppendAuraDisplayItem(result, seen, aura, scanUnit, filter, index,
                        restrictToPlayerSource, useCuratedPlayerMode, false)
                end
            end
        end
    end

    -- NPC display is backed by its own per-destination-GUID state. It is not
    -- filtered by the PvP nameplate source option or PvP aura whitelist settings.
    if npcPlate and guid then
        local bucket = npcAuraStateByGUID[guid]
        local cachedList = bucket and bucket[filter]
        if cachedList then
            local now = (type(GetTime) == "function" and GetTime()) or 0
            for key, record in pairs(cachedList) do
                local aura = record and record.aura
                if type(aura) == "table" then
                    local expiration = SafeNumber(SafeField(aura, "expirationTime"))
                    if expiration and expiration > 0 and now > expiration + 0.20 then
                        cachedList[key] = nil
                    else
                        AppendAuraDisplayItem(result, seen, aura, unit, filter,
                            record.index, false, false, true)
                    end
                end
            end
        end
    elseif cacheKey then
        -- Unchanged PvP/player event cache path.
        local cache = nameplateAuraEventCache[cacheKey]
        local cachedList = cache and cache[filter]
        if cachedList then
            local now = (type(GetTime) == "function" and GetTime()) or 0
            for key, record in pairs(cachedList) do
                local aura = record and record.aura
                if type(aura) == "table" then
                    local expiration = SafeNumber(SafeField(aura, "expirationTime"))
                    if expiration and expiration > 0 and now > expiration + 0.20 then
                        cachedList[key] = nil
                    else
                        AppendAuraDisplayItem(result, seen, aura, unit, filter,
                            record.index, restrictToPlayerSource, useCuratedPlayerMode, false)
                    end
                end
            end
        end
    end

    table.sort(result, function(a, b)
        if a.important ~= b.important then return a.important end
        if a.priority ~= b.priority then return a.priority < b.priority end
        if a.fromPlayer ~= b.fromPlayer then return a.fromPlayer end
        return (a.index or 999) < (b.index or 999)
    end)
    return result
end

local activeAuraTimerIcons, auraTimerTicker = {}, nil
local auraTimerFallbackFrame, auraTimerFallbackElapsed = nil, 0
local function RemoveAuraTimerIcon(icon)
    if icon then activeAuraTimerIcons[icon] = nil end
end

local function HasActiveAuraTimerIcons()
    return next(activeAuraTimerIcons) ~= nil
end

local function UpdateAuraTimerLabels()
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local any = false
    for icon in pairs(activeAuraTimerIcons) do
        local expiration = icon._expirationTime
        if not icon:IsShown() or type(expiration) ~= "number" or expiration <= now then
            activeAuraTimerIcons[icon] = nil
            icon._expirationTime = nil
            if icon.timer then icon.timer:SetText(""); icon.timer:Hide() end
        else
            any = true
            local remaining = expiration - now
            local label = remaining >= 60 and string.format("%dm", math.ceil(remaining / 60))
                or tostring(math.max(1, math.ceil(remaining)))
            if icon._timerLabel ~= label then
                icon._timerLabel = label
                icon.timer:SetText(label)
            end
            icon.timer:Show()
        end
    end
    if not any then
        if auraTimerTicker then auraTimerTicker:Cancel(); auraTimerTicker = nil end
        if auraTimerFallbackFrame then auraTimerFallbackFrame:SetScript("OnUpdate", nil) end
    end
end

local function StartAuraTimerDriver()
    if auraTimerTicker or not HasActiveAuraTimerIcons() then return end
    if C_Timer and type(C_Timer.NewTicker) == "function" then
        auraTimerTicker = C_Timer.NewTicker(0.25, function()
            Protected("shared aura timer", UpdateAuraTimerLabels)
        end)
    else
        if not auraTimerFallbackFrame then auraTimerFallbackFrame = CreateFrame("Frame") end
        auraTimerFallbackElapsed = 0
        auraTimerFallbackFrame:SetScript("OnUpdate", function(_, elapsed)
            auraTimerFallbackElapsed = auraTimerFallbackElapsed + elapsed
            if auraTimerFallbackElapsed >= 0.25 then
                auraTimerFallbackElapsed = 0
                Protected("shared aura timer fallback", UpdateAuraTimerLabels)
            end
        end)
    end
end

local function RegisterAuraTimerIcon(icon, expiration)
    icon._expirationTime = type(expiration) == "number" and expiration or nil
    if not icon._expirationTime then
        RemoveAuraTimerIcon(icon)
        if icon.timer then icon.timer:SetText(""); icon.timer:Hide() end
        return
    end
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local remaining = icon._expirationTime - now
    if remaining <= 0 then
        RemoveAuraTimerIcon(icon)
        icon._expirationTime = nil
        if icon.timer then icon.timer:SetText(""); icon.timer:Hide() end
        return
    end
    activeAuraTimerIcons[icon] = true
    local label = remaining >= 60 and string.format("%dm", math.ceil(remaining / 60))
        or tostring(math.max(1, math.ceil(remaining)))
    if icon.timer then
        if icon._timerLabel ~= label then
            icon._timerLabel = label
            icon.timer:SetText(label)
        end
        icon.timer:Show()
    end
    StartAuraTimerDriver()
end

local function ApplyAuraIcon(icon, item, unit, filter, rowSize)
    icon:SetSize(rowSize, rowSize)
    icon.glow:SetSize(rowSize * 1.75, rowSize * 1.75)

    local textureSet = false
    if item.textureIsSecret then
        textureSet = pcall(icon.texture.SetTexture, icon.texture, item.texture)
    elseif type(item.texture) == "number" or type(item.texture) == "string" then
        textureSet = pcall(icon.texture.SetTexture, icon.texture, item.texture)
    end
    if not textureSet then pcall(icon.texture.SetTexture, icon.texture, UNKNOWN_ICON) end

    icon.unit = item.unit or unit
    icon.auraIndex = item.index
    icon.filter = item.filter or filter
    icon.spellID = item.spellID
    icon.auraName = item.auraName
    if item.applications and item.applications > 1 then
        icon.count:SetText(item.applications)
        icon.count:Show()
    else
        icon.count:SetText("")
        icon.count:Hide()
    end
    SetIconBorder(icon, item.category, item.important, item.dispelName)

    local cooldownSet = false
    -- This client exposes numeric aura expiration/duration fields. Prefer them;
    -- ask Blizzard's duration-object API only when the direct values are absent.
    if type(item.expirationTime) == "number" and type(item.duration) == "number" and item.duration > 0
        and type(icon.cooldown.SetCooldown) == "function" then
        local started = item.expirationTime - item.duration
        cooldownSet = pcall(icon.cooldown.SetCooldown, icon.cooldown, started, item.duration)
    elseif item.hasAuraID and C_UnitAuras and type(C_UnitAuras.GetAuraDuration) == "function"
        and type(icon.cooldown.SetCooldownFromDurationObject) == "function" then
        local auraID = item.auraIDSecret and item.auraIDRaw or item.auraID
        local ok, durationObject = pcall(C_UnitAuras.GetAuraDuration, icon.unit, auraID)
        if ok and durationObject then
            cooldownSet = pcall(icon.cooldown.SetCooldownFromDurationObject, icon.cooldown, durationObject)
        end
    end
    if cooldownSet then icon.cooldown:Show() else icon.cooldown:Hide() end

    local trackerDB = FirestormRoot.tracker or {}
    local timerSize = filter == "HARMFUL" and trackerDB.activeDebuffTimerFontSize
        or trackerDB.activeBuffTimerFontSize or 10
    SetFontStringSize(icon.timer, timerSize)
    icon._timerLabel = nil
    icon:Show()
    if type(item.expirationTime) == "number" and type(item.duration) == "number" and item.duration > 0 then
        RegisterAuraTimerIcon(icon, item.expirationTime)
    else
        RegisterAuraTimerIcon(icon, nil)
    end
end

local function UpdateBigDebuffPortrait(widget, buffs, debuffs)
    if not widget or not widget.bigDebuffIcon then return end
    local icon = widget.bigDebuffIcon
    if not DB.showAuras or DB.bigDebuffPortraitEnabled == false then
        icon:Hide()
        return
    end

    local candidates = {}
    for _, item in ipairs(debuffs or {}) do
        if not item.isKickLockout and (item.category == "CC" or PVP_CC_AURAS[item.spellID] == true
            or item.clientImportant or item.isBossAura) then
            candidates[#candidates + 1] = {
                item = item, tier = 1, priority = item.priority or 999,
            }
        end
    end
    for _, item in ipairs(buffs or {}) do
        if item.category == "DEF" or PVP_DEFENSIVE_AURAS[item.spellID] == true
            or item.clientImportant or item.isBossAura then
            candidates[#candidates + 1] = {
                item = item, tier = 2, priority = item.priority or 999,
            }
        end
    end
    table.sort(candidates, function(a, b)
        if a.tier ~= b.tier then return a.tier < b.tier end
        if a.priority ~= b.priority then return a.priority < b.priority end
        local ae, be = a.item.expirationTime or math.huge, b.item.expirationTime or math.huge
        return ae < be
    end)

    local chosen = candidates[1] and candidates[1].item
    if not chosen then
        icon:Hide()
        RemoveAuraTimerIcon(icon)
        icon._expirationTime = nil
        return
    end
    local size = math.max(30, math.min(56, tonumber(DB.bigDebuffPortraitSize) or 44))
    ApplyAuraIcon(icon, chosen, widget.unit, chosen.filter, size)
    icon:SetFrameLevel((widget:GetFrameLevel() or 1) + 25)
    icon:Show()
end

local function RenderAuraRow(row, items, unit, filter, maxCount, size, largeOnly)
    if not row then return end
    local shown = 0
    local gap = 3
    for _, item in ipairs(items or {}) do
        if (not largeOnly) or item.important then
            shown = shown + 1
            if shown > maxCount then break end
            local icon = row.icons[shown]
            if not icon then
                icon = CreateAuraIcon(row, size)
                row.icons[shown] = icon
            end
            icon:ClearAllPoints()
            icon:SetPoint("LEFT", row, "LEFT", (shown - 1) * (size + gap), 0)
            ApplyAuraIcon(icon, item, unit, filter, size)
        end
    end
    for index = shown + 1, #row.icons do row.icons[index]:Hide() end
    if shown > 0 then
        row:SetSize(shown * size + (shown - 1) * gap, size)
        row:Show()
    else
        row:Hide()
    end
end

-- Nameplate aura icons use a compact 3-column stack. This keeps a large number
-- of active effects beside the plate rather than stretching a long horizontal strip.
local function RenderNameplateAuraGrid(row, items, unit, filter, maxCount, size, side)
    if not row then return end
    local gap, columns, shown = 3, 3, 0
    for _, item in ipairs(items or {}) do
        shown = shown + 1
        if shown > maxCount then break end
        local icon = row.icons[shown]
        if not icon then
            icon = CreateAuraIcon(row, size)
            row.icons[shown] = icon
        end
        icon:ClearAllPoints()
        local column = (shown - 1) % columns
        local line = math.floor((shown - 1) / columns)
        if side == "LEFT" then
            -- First icon is nearest to the plate; extra columns grow outward left.
            icon:SetPoint("TOPRIGHT", row, "TOPRIGHT", -column * (size + gap), -line * (size + gap))
        else
            -- First icon is nearest to the plate; extra columns grow outward right.
            icon:SetPoint("TOPLEFT", row, "TOPLEFT", column * (size + gap), -line * (size + gap))
        end
        ApplyAuraIcon(icon, item, unit, filter, size)
    end
    for index = shown + 1, #row.icons do row.icons[index]:Hide() end

    if shown > 0 then
        local rows = math.ceil(shown / columns)
        row:SetSize(math.min(shown, columns) * size + (math.min(shown, columns) - 1) * gap, rows * size + (rows - 1) * gap)
        local anchor = row.anchorTo or row.anchorFrame
        if row.anchorTo and row.anchorFrame then
            local shownOK, anchorShown = SafeCall(row.anchorTo.IsShown, row.anchorTo)
            if not shownOK or SafeBoolean(anchorShown) ~= true then
                anchor = row.anchorFrame
            end
        end
        if anchor then
            row:ClearAllPoints()
            if side == "LEFT" then
                row:SetPoint("RIGHT", anchor, "LEFT", -6, 0)
            else
                row:SetPoint("LEFT", anchor, "RIGHT", 6, 0)
            end
        end
        row:Show()
    else
        for index = 1, #row.icons do row.icons[index]:Hide() end
        row:SetSize(1, 1)
        row:Hide()
    end
end

local function RefreshAuraRows(widget, isNameplate)
    if not DB.showAuras or not widget or not widget.unit then
        if widget then
            for _, key in ipairs({ "ccRow", "defRow", "buffRow", "debuffRow" }) do
                if widget[key] then widget[key]:Hide() end
            end
            if widget.bigDebuffIcon then widget.bigDebuffIcon:Hide() end
        end
        return
    end

    local buffs = DB.showBuffs and ScanAuraList(widget.unit, "HELPFUL", isNameplate) or {}
    local debuffs = DB.showDebuffs and ScanAuraList(widget.unit, "HARMFUL", isNameplate) or {}
    local kickLockoutAdded = false

    -- A successful kick creates a short-lived school-lockout indicator. It is a
    -- presentation-only entry: it never enters ScanAuraList, the PvP DR ledger,
    -- aura-instance accounting, or saved spell classification tables.
    if isNameplate and DB.showInterrupts then
        local guidOK, guidValue = SafeCall(UnitGUID, widget.unit)
        local guid = guidOK and SafeString(guidValue) or widget.boundGUID or nameplateEventGUID[widget.unit]
        local kick = guid and interruptStates[guid]
        local now = (type(GetTime) == "function" and GetTime()) or 0
        if kick and SafeNumber(kick.readyAt) and kick.readyAt > now then
            table.insert(debuffs, 1, {
                spellID = kick.spellID or 1766,
                texture = GetSpellTextureSafe(kick.spellID or 1766),
                category = "CC",
                important = true,
                priority = -10000,
                duration = kick.duration,
                expirationTime = kick.readyAt,
                filter = "HARMFUL",
                auraName = "School lockout — " .. tostring(math.max(1, math.ceil(kick.readyAt - now))) .. "s",
                isKickLockout = true,
            })
            kickLockoutAdded = true
        end
    end
    UpdateBigDebuffPortrait(widget, buffs, debuffs)

    local cc, normalDebuffs = {}, {}
    for _, item in ipairs(debuffs) do
        if item.category == "CC" or PVP_CC_AURAS[item.spellID] == true then
            cc[#cc + 1] = item
        else
            normalDebuffs[#normalDebuffs + 1] = item
        end
    end
    local defenses, normalBuffs = {}, {}
    for _, item in ipairs(buffs) do
        if item.category == "DEF" or PVP_DEFENSIVE_AURAS[item.spellID] == true then
            defenses[#defenses + 1] = item
        else
            normalBuffs[#normalBuffs + 1] = item
        end
    end

    local majorNameplateBuffs, smallNameplateBuffs = {}, {}
    if isNameplate then
        for _, item in ipairs(buffs) do
            if NAMEPLATE_MAJOR_AURAS.IsMajorHelpful(item) then
                item._fwMajorPriority = NAMEPLATE_MAJOR_AURAS.Priority(item)
                majorNameplateBuffs[#majorNameplateBuffs + 1] = item
            else
                smallNameplateBuffs[#smallNameplateBuffs + 1] = item
            end
        end
        table.sort(majorNameplateBuffs, function(a, b)
            local ap, bp = a._fwMajorPriority or 999, b._fwMajorPriority or 999
            if ap ~= bp then return ap < bp end
            local ae = SafeNumber(a.expirationTime) or math.huge
            local be = SafeNumber(b.expirationTime) or math.huge
            if ae ~= be then return ae < be end
            return (SafeNumber(a.spellID) or 0) < (SafeNumber(b.spellID) or 0)
        end)
    end

    local trackerVisuals = FirestormRoot.tracker or {}
    local buffSize = Clamp(trackerVisuals.activeBuffIconSize or (isNameplate and DB.nameplateAuraSize or DB.frameAuraSize), 14, 44)
    local debuffSize = Clamp(trackerVisuals.activeDebuffIconSize or (isNameplate and DB.nameplateAuraSize or DB.frameAuraSize), 14, 44)
    local bigSize = math.max(DB.importantAuraSize or 24, debuffSize * 2)
    local npcGUID = isNameplate and ResolveNameplateAuraGUID(widget.unit) or nil
    local npcNameplate = isNameplate and IsNPCUnitForAura(widget.unit, npcGUID) or false
    local maxBuffs = isNameplate and (npcNameplate and 24 or DB.nameplateBuffCount) or DB.frameAuraCount
    local maxDebuffs = isNameplate and (npcNameplate and 24 or DB.nameplateDebuffCount) or DB.frameAuraCount

    if isNameplate then
        -- PvP plates retain one enlarged CC icon. NPC plates show up to four CC
        -- icons plus 24 ordinary buffs/debuffs; ordinary DoTs must not disappear
        -- merely because they are not in the PvP DR category list.
        local ccIconSize = math.min(60, math.max(debuffSize * 2, bigSize))
        RenderNameplateAuraGrid(widget.ccRow, cc, widget.unit, "HARMFUL",
            npcNameplate and 4 or (kickLockoutAdded and 2 or 1), ccIconSize, "LEFT")
        if widget.debuffRow then widget.debuffRow.anchorTo = widget.ccRow end
        RenderNameplateAuraGrid(widget.debuffRow, normalDebuffs, widget.unit, "HARMFUL", maxDebuffs, debuffSize, "LEFT")

        if npcNameplate then
            -- NPC aura presentation is intentionally unchanged from 1.17.0.
            RenderNameplateAuraGrid(widget.buffRow, buffs, widget.unit, "HELPFUL", maxBuffs, buffSize, "RIGHT")
            if widget.defRow then widget.defRow:Hide() end
        else
            -- Mirror the left-side CC / ordinary-debuff hierarchy on the right:
            -- major offensive/defensive helpful effects are large, ordinary positive
            -- buffs remain small. The small row follows the large row when present.
            local majorBuffSize = Clamp(math.max(DB.importantAuraSize or 24, buffSize * 1.75), 26, 44)
            RenderNameplateAuraGrid(widget.defRow, majorNameplateBuffs, widget.unit, "HELPFUL", 4, majorBuffSize, "RIGHT")
            if widget.defRow then
                widget.defRow:ClearAllPoints()
                widget.defRow:SetPoint("TOPLEFT", widget, "TOPRIGHT", 6, 0)
                widget.defRow:SetFrameLevel((widget:GetFrameLevel() or 1) + 18)
            end
            RenderNameplateAuraGrid(widget.buffRow, smallNameplateBuffs, widget.unit, "HELPFUL", maxBuffs, buffSize, "RIGHT")
            if widget.buffRow then
                widget.buffRow:ClearAllPoints()
                local majorShown = false
                if widget.defRow then
                    local ok, shown = SafeCall(widget.defRow.IsShown, widget.defRow)
                    majorShown = ok and SafeBoolean(shown) == true
                end
                if majorShown then
                    widget.buffRow:SetPoint("TOPLEFT", widget.defRow, "BOTTOMLEFT", 0, -3)
                else
                    widget.buffRow:SetPoint("TOPLEFT", widget, "TOPRIGHT", 6, 0)
                end
                widget.buffRow:SetFrameLevel((widget:GetFrameLevel() or 1) + 17)
            end
        end
    else
        RenderAuraRow(widget.ccRow, cc, widget.unit, "HARMFUL", 4, math.min(60, math.max(bigSize, debuffSize * 2)), false)
        RenderAuraRow(widget.defRow, defenses, widget.unit, "HELPFUL", 4, math.max(bigSize, buffSize * 1.5), false)
        RenderAuraRow(widget.buffRow, normalBuffs, widget.unit, "HELPFUL", maxBuffs, buffSize, false)
        RenderAuraRow(widget.debuffRow, normalDebuffs, widget.unit, "HARMFUL", maxDebuffs, debuffSize, false)
    end
end

local function SafeGUID(unit)
    if type(unit) ~= "string" or type(UnitGUID) ~= "function" then return nil end
    local ok, guid = SafeCall(UnitGUID, unit)
    guid = ok and SafeString(guid) or nil
    return guid
end

local function CreateTrackerIcon(parent, size)
    local icon = CreateAuraIcon(parent, size)
    icon:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        Protected("tracker tooltip", function()
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if self.spellID and GameTooltip.SetSpellByID then
                GameTooltip:SetSpellByID(self.spellID)
            elseif self.tooltipText then
                GameTooltip:SetText(self.tooltipText, 1, 1, 1, true)
            end
            if self.tooltipText and self.spellID then GameTooltip:AddLine(self.tooltipText, 0.8, 0.8, 0.8, true) end
            GameTooltip:Show()
        end)
    end)
    return icon
end

local function RefreshSpellCooldownRow(widget)
    if not widget or not widget.trackerRow or not widget.unit then return end
    local guid = SafeGUID(widget.unit)
    if not guid then widget.trackerRow:Hide(); return end
    local enemy = IsEnemyToken(widget.unit)
    local friendOK, friendValue = SafeCall(UnitIsFriend, "player", widget.unit)
    local friendly = friendOK and SafeBoolean(friendValue) == true
    local sideEnabled = (enemy == true and DB.showEnemyCooldowns)
        or (friendly and DB.showFriendlyCooldowns)
    local now = GetTime and GetTime() or 0
    local items = {}
    local cooldowns = trackedCooldowns[guid]
    if sideEnabled and cooldowns then
        for spellID, state in pairs(cooldowns) do
            local remaining = (state.readyAt or 0) - now
            if remaining > 0 then
                local sideLabel = state.friendly and "ally" or "enemy"
                items[#items + 1] = { spellID = spellID, startAt = state.startAt, duration = state.duration,
                    remaining = remaining, kind = "CD", tooltip = "Estimated " .. sideLabel .. " cooldown: " .. math.ceil(remaining) .. "s" }
            end
        end
    end
    local kick = interruptStates[guid]
    if DB.showInterrupts and kick and kick.readyAt > now then
        items[#items + 1] = { spellID = kick.spellID, startAt = kick.startAt, duration = kick.duration,
            remaining = kick.readyAt - now, kind = "KICK", tooltip = "Interrupted — school lockout: " .. math.ceil(kick.readyAt - now) .. "s" }
    end
    table.sort(items, function(a, b)
        if a.kind ~= b.kind then return a.kind == "KICK" end
        return a.remaining < b.remaining
    end)
    local maxCount = DB.maxCooldownIcons or 4
    local shown = math.min(#items, maxCount)
    local size = widget.isNameplate and 18 or 20
    local gap = 2
    for index = 1, shown do
        local item = items[index]
        local icon = widget.trackerRow.icons[index]
        if not icon then
            icon = CreateTrackerIcon(widget.trackerRow, size)
            widget.trackerRow.icons[index] = icon
        end
        icon:SetSize(size, size)
        icon:ClearAllPoints()
        icon:SetPoint("LEFT", widget.trackerRow, "LEFT", (index - 1) * (size + gap), 0)
        icon.texture:SetTexture(GetSpellTextureSafe(item.spellID))
        icon.spellID = item.spellID
        icon.tooltipText = item.tooltip
        icon.border:SetColorTexture(item.kind == "KICK" and 0.95 or 0.30, item.kind == "KICK" and 0.24 or 0.64, item.kind == "KICK" and 0.18 or 0.95, 1)
        if item.startAt and item.duration and item.duration > 0 then
            pcall(icon.cooldown.SetCooldown, icon.cooldown, item.startAt, item.duration)
        else
            icon.cooldown:Hide()
        end
        icon.count:SetText(tostring(math.max(1, math.ceil(item.remaining))))
        icon.count:Show()
        icon:Show()
    end
    for index = shown + 1, #widget.trackerRow.icons do widget.trackerRow.icons[index]:Hide() end
    if shown > 0 then
        widget.trackerRow:SetSize(shown * size + (shown - 1) * gap, size)
        widget.trackerRow:Show()
    else
        widget.trackerRow:Hide()
    end
end

local function CreateCastBar(parent, width, textOnStatusBar)
    local holder = CreateFrame("Frame", nil, parent)
    holder.isNameplateCastBar = (textOnStatusBar == true)
    holder:SetSize(width, 10)
    holder.bg = MakeTexture(holder, "BACKGROUND", { 0, 0, 0, 0.92 })
    holder.bg:SetAllPoints(holder)
    holder.bar = CreateFrame("StatusBar", nil, holder)
    holder.bar:SetAllPoints(holder)
    holder.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    holder.bar:SetStatusBarColor(0.90, 0.70, 0.16, 1)
    -- A StatusBar is a child frame and therefore draws over FontStrings parented
    -- directly to holder. For nameplates, parent the spell label to the StatusBar
    -- itself so its OVERLAY region is always rendered above the moving fill texture.
    -- Other unit-frame castbars keep their original parent/layering unchanged.
    local textParent = textOnStatusBar and holder.bar or holder
    holder.text = MakeText(textParent, "GameFontNormalSmall", "LEFT", holder, "LEFT", 3, 0)
    holder.text:SetTextColor(1, 1, 1, 1)
    -- Nameplate-only success feedback. It shares the StatusBar overlay parent so
    -- the message is rendered above the moving fill, exactly like the cast label.
    if textOnStatusBar then
        holder.kickText = MakeText(textParent, "GameFontNormal", "CENTER", holder, "CENTER", 0, 0)
        holder.kickText:SetJustifyH("CENTER")
        if type(holder.kickText.SetJustifyV) == "function" then holder.kickText:SetJustifyV("MIDDLE") end
        holder.kickText:SetTextColor(0.88, 1, 0.90, 1)
        holder.kickText:SetShadowColor(0, 0, 0, 1)
        holder.kickText:SetShadowOffset(1, -1)
        holder.kickText:SetDrawLayer("OVERLAY", 7)
        local kickFontOK, kickFontPath, kickFontSize = pcall(holder.kickText.GetFont, holder.kickText)
        if kickFontOK and kickFontPath then
            pcall(holder.kickText.SetFont, holder.kickText, kickFontPath,
                math.max(13, kickFontSize or 13), "THICKOUTLINE")
        end
        holder.kickText:SetText("KICK SUCCESS")
        holder.kickText:Hide()
    end
    holder.icon = MakeTexture(holder, "ARTWORK")
    holder.icon:SetSize(10, 10)
    holder.icon:SetPoint("RIGHT", holder, "LEFT", -2, 0)
    holder.icon:Hide()
    holder.shield = MakeTexture(holder, "OVERLAY", { 0.25, 0.62, 0.95, 0.75 })
    holder.shield:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, 0)
    holder.shield:SetSize(3, 10)
    holder:Hide()
    return holder
end

_G.FirestormWaittnbleedUIRuntime.ReadNameplateCastInfo = function(unit)
    if type(unit) ~= "string" then return nil end

    if type(UnitCastingInfo) == "function" then
        local ok, name, displayName, textureID, startTimeMS, endTimeMS,
            isTradeSkill, castID, notInterruptible, spellID, isEmpowered = pcall(UnitCastingInfo, unit)
        local hasCastEvidence = ok and (IsSecret(name) or name ~= nil
            or displayName ~= nil or textureID ~= nil or castID ~= nil
            or startTimeMS ~= nil or endTimeMS ~= nil or spellID ~= nil)
        if hasCastEvidence then
            local idString = SafeString(castID)
            local idNumber = SafeNumber(castID)
            local startValue = SafeNumber(startTimeMS)
            local endValue = SafeNumber(endTimeMS)
            local spellValue = SafeNumber(spellID)
            local identity = idString or (idNumber and tostring(idNumber))
            if not identity then
                identity = (spellValue and tostring(spellValue) or "?") .. ":"
                    .. (startValue and tostring(math.floor(startValue + 0.5)) or "?")
            end
            return {
                name = name, displayName = displayName, textureID = textureID,
                startTimeMS = startValue, endTimeMS = endValue,
                castID = idString or idNumber, notInterruptible = notInterruptible,
                spellID = spellValue, isChannel = false, isEmpowered = isEmpowered,
                identity = "CAST:" .. tostring(identity) .. ":" .. tostring(startValue or "?"),
            }
        end
    end

    if type(UnitChannelInfo) == "function" then
        local ok, name, displayName, textureID, startTimeMS, endTimeMS,
            isTradeSkill, notInterruptible, spellID, isEmpowered = pcall(UnitChannelInfo, unit)
        local hasChannelEvidence = ok and (IsSecret(name) or name ~= nil
            or displayName ~= nil or textureID ~= nil or startTimeMS ~= nil
            or endTimeMS ~= nil or spellID ~= nil)
        if hasChannelEvidence then
            local startValue = SafeNumber(startTimeMS)
            local endValue = SafeNumber(endTimeMS)
            local spellValue = SafeNumber(spellID)
            local identity = (spellValue and tostring(spellValue) or "?") .. ":"
                .. (startValue and tostring(math.floor(startValue + 0.5)) or "?")
            return {
                name = name, displayName = displayName, textureID = textureID,
                startTimeMS = startValue, endTimeMS = endValue,
                castID = nil, notInterruptible = notInterruptible,
                spellID = spellValue, isChannel = true, isEmpowered = isEmpowered,
                identity = "CHANNEL:" .. identity,
            }
        end
    end
    return nil
end

_G.FirestormWaittnbleedUIRuntime.UpdateNameplateCastBar = function(castBar, unit, forceTimer)
    if not castBar or not DB.showCastBars then
        if castBar then castBar:Hide() end
        return
    end
    castBar.unit = unit
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local messageUntil = castBar.kickMessageUntil
    local info = _G.FirestormWaittnbleedUIRuntime.ReadNameplateCastInfo(unit)

    -- A stale DurationObject can briefly survive a cancelled cast on Firestorm
    -- aliases. UnitCastingInfo/UnitChannelInfo are therefore the authority for
    -- whether a cast is still present; a duration object alone never creates one.
    if not info then
        if castBar.suppressUntilNextStart then
            if castBar.kickText and messageUntil and now < messageUntil then
                castBar:Show()
            else
                if castBar.kickText then
                    castBar.kickText:SetAlpha(1)
                    castBar.kickText:Hide()
                end
                castBar:Hide()
            end
            return
        end

        -- START can arrive a tick before UnitCastingInfo/UnitChannelInfo becomes
        -- readable on Firestorm's nameplate alias. Keep the event identity alive
        -- briefly and render a provisional spell label instead of dropping it.
        if castBar.hasActiveCast and castBar.pendingCastStartUntil
            and now <= castBar.pendingCastStartUntil then
            local pendingSpellID = SafeNumber(castBar.activeCastSpellID)
            local pendingName, pendingIcon
            if pendingSpellID and type(GetSpellInfo) == "function" then
                local spellOK, spellName, _, spellIcon = SafeCall(GetSpellInfo, pendingSpellID)
                if spellOK then
                    pendingName = SafeString(spellName)
                    pendingIcon = spellIcon
                end
            end
            if castBar.text then
                castBar.text:SetText(pendingName or (pendingSpellID and ("Casting " .. tostring(pendingSpellID)) or "Casting..."))
                castBar.text:Show()
            end
            if pendingIcon and castBar.icon then
                castBar.icon:SetTexture(pendingIcon)
                castBar.icon:Show()
            elseif pendingSpellID and castBar.icon then
                castBar.icon:SetTexture(GetSpellTextureSafe(pendingSpellID))
                castBar.icon:Show()
            elseif castBar.icon then
                castBar.icon:Hide()
            end
            if castBar.kickText then castBar.kickText:Hide() end
            if castBar.shield then castBar.shield:Hide() end
            if castBar.bar then
                castBar.bar:SetStatusBarColor(0.90, 0.70, 0.16, 1)
                castBar.bar:SetMinMaxValues(0, 1)
                castBar.bar:SetValue(1)
            end
            castBar:Show()
            return
        end

        -- A transient API gap during an already displayed cast must not erase
        -- its state before the matching STOP/INTERRUPTED callback is dispatched.
        if castBar.hasActiveCast and castBar.lastCastInfoAt
            and (now - castBar.lastCastInfoAt) <= 0.24 then
            return
        end

        castBar.hasActiveCast = false
        castBar.activeCastGUID = nil
        castBar.activeCastAPIID = nil
        castBar.activeCastSpellID = nil
        castBar.activeCastIdentity = nil
        castBar.activeCastKind = nil
        castBar.activeCastSucceeded = nil
        castBar.pendingCastStartUntil = nil
        castBar.lastCastInfoAt = nil
        castBar.timerKey = nil
        castBar:Hide()
        return
    end

    local identity = info.identity
    if not identity and castBar.activeCastGUID then
        identity = "EVENT:" .. tostring(castBar.activeCastGUID)
    end

    if castBar.suppressUntilNextStart then
        local isDifferentCast = identity and castBar.lastStoppedIdentity
            and identity ~= castBar.lastStoppedIdentity
        if isDifferentCast then
            castBar.suppressUntilNextStart = nil
            castBar.kickMessageUntil = nil
            castBar.kickMessageFadeAt = nil
            castBar.lastStoppedIdentity = nil
            castBar.lastStoppedCastGUID = nil
            castBar.lastStoppedSpellID = nil
            if castBar.kickText then
                castBar.kickText:SetAlpha(1)
                castBar.kickText:Hide()
            end
        else
            if castBar.kickText and messageUntil and now < messageUntil then
                castBar:Show()
            else
                if castBar.kickText then
                    castBar.kickText:SetAlpha(1)
                    castBar.kickText:Hide()
                end
                castBar:Hide()
            end
            return
        end
    end

    local identityChanged = identity and castBar.activeCastIdentity
        and identity ~= castBar.activeCastIdentity
    if identityChanged then
        -- The previous cast disappeared and a different cast is now visible.
        -- Do not let its castGUID/success state leak into the new cast.
        castBar.activeCastGUID = nil
        castBar.activeCastSucceeded = nil
        castBar.forceNotInterruptible = nil
        castBar.timerKey = nil
    end
    if identity then castBar.activeCastIdentity = identity end
    castBar.activeCastSpellID = info.spellID or castBar.activeCastSpellID
    castBar.activeCastKind = info.isChannel and (info.isEmpowered and "empower" or "channel")
        or (info.isEmpowered and "empower" or "cast")
    castBar.activeCastStartTimeMS = info.startTimeMS
    castBar.activeCastEndTimeMS = info.endTimeMS
    castBar.activeCastAPIID = SafeString(info.castID) or (info.castID and tostring(info.castID))
    if not castBar.activeCastGUID and castBar.activeCastAPIID then
        castBar.activeCastGUID = castBar.activeCastAPIID
    end
    castBar.lastCastInfoAt = now
    castBar.pendingCastStartUntil = nil
    castBar.hasActiveCast = true

    if castBar.kickText then
        castBar.kickText:SetAlpha(1)
        castBar.kickText:Hide()
    end
    castBar:SetScript("OnUpdate", nil)
    if castBar.text then
        castBar.text:SetAlpha(1)
        castBar.text:Show()
        if IsSecret(info.name) then
            castBar.text:SetText(info.name)
        elseif info.name ~= nil then
            castBar.text:SetText(info.name)
        elseif not IsSecret(info.displayName) and info.displayName ~= nil then
            castBar.text:SetText(info.displayName)
        else
            castBar.text:SetText("")
        end
    end

    local safeTexture = not IsSecret(info.textureID) and info.textureID or nil
    if safeTexture ~= nil then
        castBar.icon:SetTexture(safeTexture)
        castBar.icon:Show()
    elseif info.spellID then
        castBar.icon:SetTexture(GetSpellTextureSafe(info.spellID))
        castBar.icon:Show()
    else
        castBar.icon:Hide()
    end

    local noInterrupt = SafeBoolean(info.notInterruptible)
    if noInterrupt == nil then noInterrupt = castBar.forceNotInterruptible end
    if noInterrupt == true then
        castBar.bar:SetStatusBarColor(0.45, 0.55, 0.68, 1)
        castBar.shield:Show()
    else
        castBar.bar:SetStatusBarColor(0.90, 0.70, 0.16, 1)
        castBar.shield:Hide()
    end

    if type(castBar.bar.SetReverseFill) == "function" then
        pcall(castBar.bar.SetReverseFill, castBar.bar, info.isChannel == true)
    end

    local timerKey = tostring(identity or "unknown") .. ":"
        .. tostring(info.startTimeMS or "?") .. ":" .. tostring(info.endTimeMS or "?")
    if forceTimer or castBar.timerKey ~= timerKey then
        local timerApplied = false
        local durationFunction = info.isChannel and UnitChannelDuration or UnitCastingDuration
        if type(durationFunction) == "function" then
            local ok, duration = pcall(durationFunction, unit)
            if ok and (IsSecret(duration) or duration ~= nil) then
                timerApplied = pcall(castBar.bar.SetTimerDuration, castBar.bar, duration)
            end
        end
        castBar.timerUsesObject = timerApplied == true
        castBar.timerKey = timerKey
        if not timerApplied then
            if type(castBar.bar.SetTimerDuration) == "function" then
                pcall(castBar.bar.SetTimerDuration, castBar.bar, nil)
            end
            if info.startTimeMS and info.endTimeMS and info.endTimeMS > info.startTimeMS then
                pcall(castBar.bar.SetMinMaxValues, castBar.bar, info.startTimeMS, info.endTimeMS)
            else
                pcall(castBar.bar.SetMinMaxValues, castBar.bar, 0, 1)
            end
        end
    end

    -- TimerDuration normally animates itself. When that API is unavailable or
    -- returns no object, use the real cast start/end milliseconds as a polling
    -- fallback so the bar still moves on 12.0.7.
    if not castBar.timerUsesObject then
        if info.startTimeMS and info.endTimeMS and info.endTimeMS > info.startTimeMS then
            pcall(castBar.bar.SetValue, castBar.bar, math.max(info.startTimeMS,
                math.min(info.endTimeMS, now * 1000)))
        else
            pcall(castBar.bar.SetValue, castBar.bar, 1)
        end
    end
    castBar:Show()
end

_G.FirestormWaittnbleedUIRuntime.UpdateGenericCastBar = function(castBar, unit)
    if castBar and castBar.suppressForDetachedPlayerCast == true then
        castBar:Hide()
        return
    end
    if not castBar or not DB.showCastBars then
        if castBar then castBar:Hide() end
        return
    end
    castBar.unit = unit
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local messageUntil = castBar.kickMessageUntil
    if castBar.suppressUntilNextStart then
        if castBar.kickText and messageUntil and now < messageUntil then
            castBar:Show()
        else
            if castBar.kickText then
                castBar.kickText:Hide()
                castBar.kickText:SetAlpha(1)
            end
            castBar:Hide()
        end
        return
    end
    if castBar.kickText and messageUntil and now < messageUntil then
        castBar:Show()
        return
    end
    if castBar.kickText then
        castBar.kickText:Hide()
        castBar.kickText:SetAlpha(1)
    end
    if castBar.text then
        castBar.text:SetAlpha(1)
        castBar.text:Show()
    end

    local timerApplied = false
    if type(UnitCastingDuration) == "function" then
        local ok, duration = pcall(UnitCastingDuration, unit)
        if ok and (IsSecret(duration) or duration ~= nil) then
            timerApplied = pcall(castBar.bar.SetTimerDuration, castBar.bar, duration)
        end
    end
    if not timerApplied and type(UnitChannelDuration) == "function" then
        local ok, duration = pcall(UnitChannelDuration, unit)
        if ok and (IsSecret(duration) or duration ~= nil) then
            timerApplied = pcall(castBar.bar.SetTimerDuration, castBar.bar, duration)
        end
    end
    if not timerApplied then
        castBar.hasActiveCast = false
        castBar:Hide()
        return
    end
    castBar.hasActiveCast = true
    castBar:Show()
    pcall(function()
        local name, displayName, textureID, _, _, _, _, notInterruptible, spellID = UnitCastingInfo(unit)
        if not IsSecret(name) and name == nil then
            local channelName, channelDisplay, channelTexture, _, _, _, _, channelNotInterruptible, channelSpellID = UnitChannelInfo(unit)
            name = channelName
            displayName = channelDisplay
            textureID = channelTexture
            notInterruptible = channelNotInterruptible
            spellID = channelSpellID
        end
        if IsSecret(name) then
            castBar.text:SetText(name)
        elseif name ~= nil then
            castBar.text:SetText(name)
        elseif not IsSecret(displayName) and displayName ~= nil then
            castBar.text:SetText(displayName)
        else
            castBar.text:SetText("")
        end
        local safeTexture = not IsSecret(textureID) and textureID or nil
        local safeSpellID = SafeNumber(spellID)
        if safeTexture ~= nil then
            castBar.icon:SetTexture(safeTexture)
            castBar.icon:Show()
        elseif safeSpellID then
            castBar.icon:SetTexture(GetSpellTextureSafe(safeSpellID))
            castBar.icon:Show()
        else
            castBar.icon:Hide()
        end
        if SafeBoolean(notInterruptible) == true then
            castBar.bar:SetStatusBarColor(0.45, 0.55, 0.68, 1)
            castBar.shield:Show()
        else
            castBar.bar:SetStatusBarColor(0.90, 0.70, 0.16, 1)
            castBar.shield:Hide()
        end
    end)
end

-- ============================================================================
-- Independent draggable PLAYER CAST BAR (1.46.0)
-- It reads only the local player's cast/channel APIs and has its own position.
-- The original player-frame castbar is hidden to avoid duplicate presentation;
-- target, focus, group and nameplate castbars keep their existing behavior.
-- ============================================================================
_G.FirestormWaittnbleedUIRuntime.playerCastBar.initialize = function()
    local state = _G.FirestormWaittnbleedUIRuntime.playerCastBar
    if state.initialized then return end
    state.initialized = true

    local panel = MakePanel(UIParent, 344, 48, "HIGH")
    panel:SetClampedToScreen(true)
    ApplySavedPosition(panel, "playerCastBar", "CENTER", "CENTER", 0, -185)
    panel.title = MakeText(panel, "GameFontNormalSmall", "TOP", panel, "TOP", 0, -3)
    panel.title:SetPoint("LEFT", panel, "LEFT", 6, 0)
    panel.title:SetPoint("RIGHT", panel, "RIGHT", -6, 0)
    panel.title:SetJustifyH("CENTER")
    panel.title:SetText("MY CAST")
    panel.title:SetTextColor(0.72, 0.88, 1, 1)

    local castBar = CreateCastBar(panel, 328, true)
    castBar.isNameplateCastBar = false
    castBar:SetSize(328, 18)
    castBar:ClearAllPoints()
    castBar:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 8, 7)
    castBar.bar:SetAllPoints(castBar)
    castBar.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    castBar.bar:SetStatusBarColor(0.90, 0.70, 0.16, 1)
    castBar.icon:ClearAllPoints()
    castBar.icon:SetPoint("LEFT", castBar, "LEFT", 3, 0)
    castBar.icon:SetSize(16, 16)
    castBar.icon:SetDrawLayer("OVERLAY", 6)
    castBar.shield:SetSize(4, 16)
    castBar.shield:SetPoint("TOPRIGHT", castBar, "TOPRIGHT", 0, 0)
    if castBar.kickText then castBar.kickText:Hide() end

    -- Critical layering: text is parented to the StatusBar (not its container)
    -- and rendered on a high OVERLAY sublevel above the animated fill texture.
    castBar.text:ClearAllPoints()
    castBar.text:SetPoint("LEFT", castBar, "LEFT", 23, 0)
    castBar.text:SetPoint("RIGHT", castBar, "RIGHT", -7, 0)
    castBar.text:SetJustifyH("CENTER")
    castBar.text:SetWordWrap(false)
    castBar.text:SetDrawLayer("OVERLAY", 7)
    castBar.text:SetTextColor(1, 1, 1, 1)
    castBar.text:SetShadowColor(0, 0, 0, 1)
    castBar.text:SetShadowOffset(1, -1)
    SetFontStringSize(castBar.text, 12)
    local fontOK, fontPath = SafeCall(castBar.text.GetFont, castBar.text)
    if fontOK and fontPath then
        pcall(castBar.text.SetFont, castBar.text, fontPath, 12, "THICKOUTLINE")
    end

    panel.castBar = castBar
    state.frame = panel
    state.castBar = castBar
    state.elapsed = 0

    local function ShowEditPreview()
        panel.title:SetText("MY CAST — PREVIEW")
        castBar.text:SetText("YOUR SPELL NAME APPEARS HERE")
        castBar.text:Show()
        castBar.icon:SetTexture(GetSpellTextureSafe(116))
        castBar.icon:Show()
        castBar.shield:Hide()
        if type(castBar.bar.SetReverseFill) == "function" then
            pcall(castBar.bar.SetReverseFill, castBar.bar, false)
        end
        castBar.bar:SetMinMaxValues(0, 1)
        castBar.bar:SetValue(0.62)
        castBar.bar:SetStatusBarColor(0.90, 0.70, 0.16, 1)
        castBar:Show()
        panel:Show()
    end

    state.update = function()
        if not state.frame or not state.castBar then return end
        if DB.enabled == false or DB.showCastBars == false
            or _G.FirestormWaittnbleedUIRuntime.mapOpen == true then
            panel:Hide()
            castBar:Hide()
            return
        end

        local info = _G.FirestormWaittnbleedUIRuntime.ReadNameplateCastInfo("player")
        if not info then
            castBar.hasActiveCast = false
            castBar.timerKey = nil
            if editMode then
                ShowEditPreview()
            else
                castBar:Hide()
                panel:Hide()
            end
            return
        end

        panel.title:SetText("MY CAST")
        local spellName = info.name
        if IsSecret(spellName) then
            castBar.text:SetText(spellName)
        elseif spellName ~= nil and spellName ~= "" then
            castBar.text:SetText(spellName)
        elseif not IsSecret(info.displayName) and info.displayName ~= nil then
            castBar.text:SetText(info.displayName)
        elseif info.spellID then
            castBar.text:SetText("Casting " .. tostring(info.spellID))
        else
            castBar.text:SetText("Casting...")
        end
        castBar.text:SetAlpha(1)
        castBar.text:Show()

        local safeTexture = not IsSecret(info.textureID) and info.textureID or nil
        if safeTexture ~= nil then
            castBar.icon:SetTexture(safeTexture)
            castBar.icon:Show()
        elseif info.spellID then
            castBar.icon:SetTexture(GetSpellTextureSafe(info.spellID))
            castBar.icon:Show()
        else
            castBar.icon:Hide()
        end

        local notInterruptible = SafeBoolean(info.notInterruptible)
        if notInterruptible == true then
            castBar.bar:SetStatusBarColor(0.45, 0.55, 0.68, 1)
            castBar.shield:Show()
        else
            castBar.bar:SetStatusBarColor(0.90, 0.70, 0.16, 1)
            castBar.shield:Hide()
        end
        if type(castBar.bar.SetReverseFill) == "function" then
            pcall(castBar.bar.SetReverseFill, castBar.bar, info.isChannel == true)
        end

        local timerKey = tostring(info.identity or "player-cast") .. ":"
            .. tostring(info.startTimeMS or "?") .. ":" .. tostring(info.endTimeMS or "?")
        if castBar.timerKey ~= timerKey then
            local timerApplied = false
            local durationFunction = info.isChannel and UnitChannelDuration or UnitCastingDuration
            if type(durationFunction) == "function" then
                local okDuration, duration = pcall(durationFunction, "player")
                if okDuration and (IsSecret(duration) or duration ~= nil) then
                    timerApplied = pcall(castBar.bar.SetTimerDuration, castBar.bar, duration)
                end
            end
            castBar.timerUsesObject = timerApplied == true
            castBar.timerKey = timerKey
            if not timerApplied then
                if type(castBar.bar.SetTimerDuration) == "function" then
                    pcall(castBar.bar.SetTimerDuration, castBar.bar, nil)
                end
                if info.startTimeMS and info.endTimeMS and info.endTimeMS > info.startTimeMS then
                    pcall(castBar.bar.SetMinMaxValues, castBar.bar, info.startTimeMS, info.endTimeMS)
                else
                    pcall(castBar.bar.SetMinMaxValues, castBar.bar, 0, 1)
                end
            end
        end

        if not castBar.timerUsesObject then
            if info.startTimeMS and info.endTimeMS and info.endTimeMS > info.startTimeMS then
                local nowMS = ((type(GetTime) == "function" and GetTime()) or 0) * 1000
                pcall(castBar.bar.SetValue, castBar.bar,
                    math.max(info.startTimeMS, math.min(info.endTimeMS, nowMS)))
            else
                pcall(castBar.bar.SetValue, castBar.bar, 0)
            end
        end

        castBar.hasActiveCast = true
        panel:Show()
        castBar:Show()
    end

    -- Use a separate frame for edit/visibility and polling. The panel itself remains
    -- freely movable and its DRAG TO MOVE handle never overlaps the spell-name bar.
    SetFrameEditable(panel)
    local playerFrame = primaryFrames and primaryFrames.player
    if playerFrame and playerFrame.castBar then
        playerFrame.castBar.suppressForDetachedPlayerCast = true
        playerFrame.castBar:Hide()
    end

    if C_Timer and type(C_Timer.NewTicker) == "function" then
        local okTicker, ticker = pcall(C_Timer.NewTicker, 0.05, function()
            Protected("player castbar refresh", state.update)
        end)
        if okTicker then state.ticker = ticker end
    else
        state.driver = CreateFrame("Frame")
        state.driver:SetScript("OnUpdate", function(_, delta)
            state.elapsed = state.elapsed + (delta or 0)
            if state.elapsed >= 0.05 then
                state.elapsed = 0
                Protected("player castbar refresh", state.update)
            end
        end)
    end

    Protected("initial player castbar refresh", state.update)
end

local function UpdateCastBar(castBar, unit, forceTimer)
    if castBar and castBar.isNameplateCastBar then
        return _G.FirestormWaittnbleedUIRuntime.UpdateNameplateCastBar(castBar, unit, forceTimer)
    end
    return _G.FirestormWaittnbleedUIRuntime.UpdateGenericCastBar(castBar, unit)
end

-- All nameplate cast-stop feedback is handled here. "KICK SUCCESS" is reserved
-- for a confirmed SPELL_INTERRUPT/correlated interrupt ability; ordinary CC or
-- cancelled casts display "CAST INTERRUPTED" and never create a school lockout.
_G.FirestormWaittnbleedUIRuntime.ShowNameplateCastStopFeedback = function(castBar, message, isKick)
    if not castBar or not castBar.kickText or not DB.showCastBars then
        if castBar then
            castBar.suppressUntilNextStart = true
            castBar:Hide()
        end
        return
    end

    local now = (type(GetTime) == "function" and GetTime()) or 0
    if castBar.hasActiveCast then
        castBar.lastStoppedIdentity = castBar.activeCastIdentity
        castBar.lastStoppedCastGUID = castBar.activeCastGUID
        castBar.lastStoppedSpellID = castBar.activeCastSpellID
    end
    castBar.hasActiveCast = false
    castBar.activeCastGUID = nil
    castBar.activeCastAPIID = nil
    castBar.activeCastSpellID = nil
    castBar.activeCastKind = nil
    castBar.activeCastSucceeded = nil
    castBar.pendingCastStartUntil = nil
    castBar.lastCastInfoAt = nil
    castBar.timerKey = nil
    castBar.suppressUntilNextStart = true
    castBar.kickMessageUntil = now + 2.0
    castBar.kickMessageFadeAt = now + 1.60
    castBar.kickText:SetText(message or (isKick and "KICK SUCCESS" or "CAST INTERRUPTED"))
    castBar.kickText:SetAlpha(1)
    castBar.kickText:Show()
    if castBar.text then castBar.text:Hide() end
    if castBar.icon then castBar.icon:Hide() end
    if castBar.shield then castBar.shield:Hide() end
    if castBar.bar then
        castBar.bar:SetMinMaxValues(0, 1)
        castBar.bar:SetValue(1)
        if isKick then
            castBar.bar:SetStatusBarColor(0.16, 0.72, 0.28, 1)
        else
            castBar.bar:SetStatusBarColor(0.48, 0.30, 0.22, 1)
        end
    end
    castBar:Show()
    castBar:SetScript("OnUpdate", function(self)
        local tickNow = (type(GetTime) == "function" and GetTime()) or 0
        local untilTime = self.kickMessageUntil
        if not untilTime then
            self:SetScript("OnUpdate", nil)
            if self.suppressUntilNextStart then self:Hide() end
            return
        end
        local fadeAt = self.kickMessageFadeAt or (untilTime - 0.40)
        if tickNow >= untilTime then
            self.kickMessageUntil = nil
            self.kickMessageFadeAt = nil
            self.kickText:SetAlpha(1)
            self.kickText:Hide()
            self:SetScript("OnUpdate", nil)
            if self.suppressUntilNextStart then
                self:Hide()
            else
                UpdateCastBar(self, self.unit)
            end
        elseif tickNow >= fadeAt then
            local fadeDuration = math.max(0.01, untilTime - fadeAt)
            self.kickText:SetAlpha(math.max(0, math.min(1, (untilTime - tickNow) / fadeDuration)))
        else
            self.kickText:SetAlpha(1)
        end
    end)
end

_G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID = function(unit)
    if type(unit) ~= "string" then return nil end
    local guid = SafeGUID(unit)
    if guid then return guid end
    local widget = nameplateWidgets[unit] or widgetsByUnit[unit]
    if widget and widget.boundGUID then return widget.boundGUID end
    return nameplateEventGUID[unit]
end

_G.FirestormWaittnbleedUIRuntime.ForEachNameplateWidgetForGUID = function(guid, unit, callback)
    local found = false
    local seen = {}
    for nameplateUnit, widget in pairs(nameplateWidgets) do
        if widget and widget.isNameplate and widget.castBar then
            local liveGUID = SafeGUID(nameplateUnit) or widget.boundGUID or nameplateEventGUID[nameplateUnit]
            local sameUnit = nameplateUnit == unit
            local sameGUID = guid and liveGUID == guid
            if (sameUnit or sameGUID) and not seen[widget] then
                local hostile = IsEnemyToken(nameplateUnit)
                if hostile == true or (sameUnit and IsEnemyToken(unit) == true) then
                    seen[widget] = true
                    found = true
                    callback(widget, nameplateUnit)
                end
            end
        end
    end

    -- Some clients deliver unit spellcast events through target/arena aliases
    -- while the matching nameplate token is momentarily unavailable.
    if not found and type(unit) == "string" then
        local widget = widgetsByUnit[unit] or nameplateWidgets[unit]
        if widget and widget.castBar and IsEnemyToken(unit) == true then
            callback(widget, unit)
            found = true
        end
    end
    return found
end

_G.FirestormWaittnbleedUIRuntime.NameplateCastEventMatches = function(castBar, castGUID, spellID)
    if not castBar or not castBar.hasActiveCast then return false end
    local eventGUID = SafeString(castGUID)
    local eventSpellID = SafeNumber(spellID)
    local activeGUID = SafeString(castBar.activeCastGUID)
    local activeAPIID = SafeString(castBar.activeCastAPIID)
    local activeSpellID = SafeNumber(castBar.activeCastSpellID)
    if eventGUID and activeGUID and eventGUID ~= activeGUID then return false end
    if eventGUID and not activeGUID and activeAPIID and eventGUID ~= activeAPIID then return false end
    if eventSpellID and activeSpellID and eventSpellID ~= activeSpellID then return false end
    return true
end

_G.FirestormWaittnbleedUIRuntime.UpdateNameplateCastBarsForUnit = function(unit, castGUID, spellID, forceTimer, interruptible)
    local guid = _G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID(unit)
    _G.FirestormWaittnbleedUIRuntime.ForEachNameplateWidgetForGUID(guid, unit, function(widget, nameplateUnit)
        local castBar = widget.castBar
        if castBar then
            if interruptible ~= nil and _G.FirestormWaittnbleedUIRuntime.NameplateCastEventMatches(castBar, castGUID, spellID) then
                castBar.forceNotInterruptible = (interruptible == false)
            end
            if not castBar.suppressUntilNextStart or (castBar.kickMessageUntil or 0) <= ((GetTime and GetTime()) or 0) then
                _G.FirestormWaittnbleedUIRuntime.UpdateNameplateCastBar(castBar, nameplateUnit, forceTimer == true)
            end
        end
    end)
end

_G.FirestormWaittnbleedUIRuntime.BeginNameplateCastForUnit = function(unit, castGUID, spellID, castKind)
    local guid = _G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID(unit)
    _G.FirestormWaittnbleedUIRuntime.ForEachNameplateWidgetForGUID(guid, unit, function(widget, nameplateUnit)
        local castBar = widget.castBar
        if castBar then
            castBar.hasActiveCast = true
            castBar.activeCastGUID = SafeString(castGUID)
            castBar.activeCastAPIID = nil
            castBar.activeCastSpellID = SafeNumber(spellID)
            castBar.pendingCastStartUntil = ((type(GetTime) == "function" and GetTime()) or 0) + 0.50
            castBar.lastCastInfoAt = nil
            castBar.activeCastKind = castKind or "cast"
            castBar.activeCastIdentity = nil
            castBar.activeCastSucceeded = false
            castBar.activeCastEndTimeMS = nil
            castBar.activeCastStartTimeMS = nil
            castBar.forceNotInterruptible = nil
            castBar.timerKey = nil
            castBar.suppressUntilNextStart = nil
            castBar.kickMessageUntil = nil
            castBar.kickMessageFadeAt = nil
            castBar.lastStoppedIdentity = nil
            castBar.lastStoppedCastGUID = nil
            castBar.lastStoppedSpellID = nil
            castBar:SetScript("OnUpdate", nil)
            if castBar.kickText then
                castBar.kickText:SetAlpha(1)
                castBar.kickText:Hide()
            end
            _G.FirestormWaittnbleedUIRuntime.UpdateNameplateCastBar(castBar, nameplateUnit, true)
        end
    end)
end

_G.FirestormWaittnbleedUIRuntime.MarkNameplateCastSucceeded = function(unit, castGUID, spellID)
    local guid = _G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID(unit)
    _G.FirestormWaittnbleedUIRuntime.ForEachNameplateWidgetForGUID(guid, unit, function(widget)
        local castBar = widget.castBar
        if _G.FirestormWaittnbleedUIRuntime.NameplateCastEventMatches(castBar, castGUID, spellID) then
            castBar.activeCastSucceeded = true
        end
    end)
end

_G.FirestormWaittnbleedUIRuntime.HasMatchingNameplateCastForUnit = function(unit, castGUID, spellID)
    local guid = _G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID(unit)
    local matched = false
    _G.FirestormWaittnbleedUIRuntime.ForEachNameplateWidgetForGUID(guid, unit, function(widget)
        if _G.FirestormWaittnbleedUIRuntime.NameplateCastEventMatches(widget.castBar, castGUID, spellID) then
            matched = true
        end
    end)
    return matched, guid
end

_G.FirestormWaittnbleedUIRuntime.StopNameplateCastForUnit = function(unit, message, isKick, castGUID, spellID)
    local guid = _G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID(unit)
    local matched = false
    _G.FirestormWaittnbleedUIRuntime.ForEachNameplateWidgetForGUID(guid, unit, function(widget)
        local castBar = widget.castBar
        if _G.FirestormWaittnbleedUIRuntime.NameplateCastEventMatches(castBar, castGUID, spellID) then
            matched = true
            _G.FirestormWaittnbleedUIRuntime.ShowNameplateCastStopFeedback(castBar, message, isKick)
        end
    end)
    return matched, guid
end

_G.FirestormWaittnbleedUIRuntime.StopNameplateCastBarsForUnit = function(unit, castGUID, spellID)
    local guid = _G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID(unit)
    local matched = false
    _G.FirestormWaittnbleedUIRuntime.ForEachNameplateWidgetForGUID(guid, unit, function(widget)
        local castBar = widget.castBar
        if _G.FirestormWaittnbleedUIRuntime.NameplateCastEventMatches(castBar, castGUID, spellID) then
            matched = true
            castBar.lastStoppedIdentity = castBar.activeCastIdentity
            castBar.lastStoppedCastGUID = castBar.activeCastGUID
            castBar.lastStoppedSpellID = castBar.activeCastSpellID
            castBar.hasActiveCast = false
            castBar.activeCastGUID = nil
            castBar.activeCastAPIID = nil
            castBar.activeCastSpellID = nil
            castBar.activeCastKind = nil
            castBar.activeCastSucceeded = nil
            castBar.pendingCastStartUntil = nil
            castBar.lastCastInfoAt = nil
            castBar.timerKey = nil
            castBar.suppressUntilNextStart = true
            castBar.kickMessageUntil = nil
            castBar.kickMessageFadeAt = nil
            castBar:SetScript("OnUpdate", nil)
            if castBar.kickText then
                castBar.kickText:SetAlpha(1)
                castBar.kickText:Hide()
            end
            castBar:Hide()
        end
    end)
    return matched
end

_G.FirestormWaittnbleedUIRuntime.ResumeNameplateCastBars = function(unit, castGUID, spellID, castKind)
    return _G.FirestormWaittnbleedUIRuntime.BeginNameplateCastForUnit(unit, castGUID, spellID, castKind)
end

_G.FirestormWaittnbleedUIRuntime.FinishNameplateCastForUnit = function(unit, castGUID, spellID, event)
    local guid = _G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID(unit)
    local matched = false
    _G.FirestormWaittnbleedUIRuntime.ForEachNameplateWidgetForGUID(guid, unit, function(widget)
        local castBar = widget.castBar
        if _G.FirestormWaittnbleedUIRuntime.NameplateCastEventMatches(castBar, castGUID, spellID) then
            matched = true
            local natural = (event == "UNIT_SPELLCAST_STOP"
                or event == "UNIT_SPELLCAST_CHANNEL_STOP"
                or event == "UNIT_SPELLCAST_EMPOWER_STOP") and (function()
                local endTime = SafeNumber(castBar.activeCastEndTimeMS)
                local nowMS = ((type(GetTime) == "function" and GetTime()) or 0) * 1000
                if castBar.activeCastKind == "cast" and castBar.activeCastSucceeded == true then return true end
                if endTime then return nowMS >= (endTime - 180) end
                return castBar.activeCastSucceeded == true and castBar.activeCastKind ~= "channel"
            end)()
            if natural then
                castBar.hasActiveCast = false
                castBar.lastStoppedIdentity = castBar.activeCastIdentity
                castBar.lastStoppedCastGUID = castBar.activeCastGUID
                castBar.lastStoppedSpellID = castBar.activeCastSpellID
                castBar.activeCastGUID = nil
                castBar.activeCastAPIID = nil
                castBar.activeCastSpellID = nil
                castBar.activeCastIdentity = nil
                castBar.activeCastKind = nil
                castBar.activeCastSucceeded = nil
                castBar.pendingCastStartUntil = nil
                castBar.lastCastInfoAt = nil
                castBar.timerKey = nil
                castBar.suppressUntilNextStart = true
                castBar.kickMessageUntil = nil
                castBar.kickMessageFadeAt = nil
                castBar:SetScript("OnUpdate", nil)
                if castBar.kickText then
                    castBar.kickText:SetAlpha(1)
                    castBar.kickText:Hide()
                end
                castBar:Hide()
            else
                _G.FirestormWaittnbleedUIRuntime.ShowNameplateCastStopFeedback(
                    castBar, "CAST STOPPED", false)
            end
        end
    end)
    return matched, guid
end


local function UpdatePowerBar(widget, unit)
    if not widget.power or not DB.showPowerBar then
        if widget.power then widget.power:Hide() end
        return
    end
    local powerType = nil
    local ok, pType = SafeCall(UnitPowerType, unit)
    if ok then powerType = SafeNumber(pType) end
    if powerType == nil then
        widget.power:Hide()
        return
    end
    local colors = (PowerBarColor and PowerBarColor[powerType]) or nil
    if colors and colors.r then
        widget.power:SetStatusBarColor(colors.r, colors.g, colors.b, 1)
    else
        widget.power:SetStatusBarColor(0.15, 0.50, 0.90, 1)
    end
    SetBarPercent(widget.power, unit, "UnitPowerPercent", powerType)
    widget.power:Show()
end


local function FormatUnitNumber(value)
    local number = SafeNumber(value)
    if number == nil then return nil end
    number = math.floor(number + 0.5)
    local sign = number < 0 and "-" or ""
    local absolute = math.abs(number)
    if absolute >= 100000 and absolute < 1000000 then
        local thousands = math.floor(absolute / 1000 + 0.5)
        if thousands >= 1000 then return sign .. "1m" end
        return sign .. tostring(thousands) .. "k"
    elseif absolute >= 1000000 and absolute < 10000000 then
        local compact = string.format("%.1f", absolute / 1000000):gsub("%.0$", "")
        return sign .. compact .. "m"
    elseif absolute >= 10000000 then
        return sign .. tostring(math.floor(absolute / 1000000 + 0.5)) .. "m"
    end
    if type(BreakUpLargeNumbers) == "function" then
        local ok, formatted = pcall(BreakUpLargeNumbers, number)
        if ok and type(formatted) == "string" then return formatted end
    end
    return string.format("%.0f", number)
end

local function UpdateResourceNumberText(fontString, currentFunction, unit, powerType)
    if not fontString then return end
    if type(currentFunction) ~= "function" then
        fontString:SetText("")
        return
    end
    local okCurrent, current = SafeCall(currentFunction, unit, powerType)
    current = okCurrent and SafeNumber(current) or nil
    if current == nil then
        fontString:SetText("")
        return
    end
    -- Center the live value only; maximum values are already represented by the bar.
    fontString:SetText(FormatUnitNumber(current) or "0")
    pcall(fontString.SetTextColor, fontString, 1, 1, 1, 1)
    pcall(fontString.SetShadowColor, fontString, 0, 0, 0, 1)
    pcall(fontString.SetShadowOffset, fontString, 1, -1)
    local fontOK, fontPath = pcall(fontString.GetFont, fontString)
    if fontOK and fontPath then pcall(fontString.SetFont, fontString, fontPath, 11, "THICKOUTLINE") end
    pcall(fontString.SetAlpha, fontString, 1)
    pcall(fontString.Show, fontString)
end

local function UpdateResourceValueTexts(widget, unit)
    if not widget then return end
    local showValues = (unit == "player" or unit == "target" or unit == "targettarget" or unit == "focus")
    if widget.valueOverlay and widget.valueOverlay.SetFrameLevel and widget.GetFrameLevel then
        local ok, baseLevel = pcall(widget.GetFrameLevel, widget)
        if ok and baseLevel then pcall(widget.valueOverlay.SetFrameLevel, widget.valueOverlay, baseLevel + 40) end
    end
    if widget.healthValueText then
        if showValues and widget.health then
            if widget.healthValueText.SetDrawLayer then pcall(widget.healthValueText.SetDrawLayer, widget.healthValueText, "OVERLAY", 7) end
            widget.healthValueText:ClearAllPoints()
            widget.healthValueText:SetPoint("CENTER", widget.health, "CENTER", 0, 0)
            widget.healthValueText:SetWidth(math.max(24, widget.health:GetWidth() - 4))
            widget.healthValueText:SetHeight(math.max(12, widget.health:GetHeight()))
            widget.healthValueText:SetJustifyH("CENTER")
            if widget.healthValueText.SetJustifyV then widget.healthValueText:SetJustifyV("MIDDLE") end
            UpdateResourceNumberText(widget.healthValueText, UnitHealth, unit)
            widget.healthValueText:Show()
        else
            widget.healthValueText:SetText("")
            widget.healthValueText:Hide()
        end
    end

    if widget.powerValueText then
        if showValues and widget.power and widget.power:IsShown() then
            if widget.powerValueText.SetDrawLayer then pcall(widget.powerValueText.SetDrawLayer, widget.powerValueText, "OVERLAY", 7) end
            widget.powerValueText:ClearAllPoints()
            widget.powerValueText:SetPoint("CENTER", widget.power, "CENTER", 0, 0)
            widget.powerValueText:SetWidth(math.max(24, widget.power:GetWidth() - 4))
            widget.powerValueText:SetHeight(math.max(12, widget.power:GetHeight()))
            widget.powerValueText:SetJustifyH("CENTER")
            if widget.powerValueText.SetJustifyV then widget.powerValueText:SetJustifyV("MIDDLE") end
            local ok, powerType = SafeCall(UnitPowerType, unit)
            powerType = ok and SafeNumber(powerType) or nil
            if powerType ~= nil then
                UpdateResourceNumberText(widget.powerValueText, UnitPower, unit, powerType)
                widget.powerValueText:Show()
            else
                widget.powerValueText:SetText("")
                widget.powerValueText:Hide()
            end
        else
            widget.powerValueText:SetText("")
            widget.powerValueText:Hide()
        end
    end
end


local function UpdateComboPoints(widget, unit)
    if not widget or not widget.comboPips then return end
    local function HidePips()
        for _, pip in ipairs(widget.comboPips) do pip:Hide() end
        if widget.comboRow then widget.comboRow:Hide() end
    end

    if unit ~= "player" or DB.showComboPoints == false then
        HidePips()
        return
    end

    local _, classFile = UnitClass("player")
    if classFile ~= "ROGUE" then
        HidePips()
        return
    end

    local powerType = (Enum and Enum.PowerType and Enum.PowerType.ComboPoints) or 4
    local okPoints, points = SafeCall(UnitPower, "player", powerType)
    points = okPoints and SafeNumber(points) or 0
    local okMaximum, maximum = SafeCall(UnitPowerMax, "player", powerType)
    maximum = okMaximum and SafeNumber(maximum) or nil
    if maximum == nil or maximum <= 0 then maximum = DB.comboPointMax or 7 end
    maximum = math.floor(maximum)
    maximum = math.max(1, math.min(7, maximum))
    points = math.max(0, math.floor(points or 0))
    local chargedPoints = {}
    -- Retail's charged-power API returns the 1-based slots carrying a charge.
    -- Use the client state directly instead of inferring Supercharger from casts.
    if type(GetUnitChargedPowerPoints) == "function" then
        local okCharged, chargedIndices = SafeCall(GetUnitChargedPowerPoints, "player")
        if okCharged and type(chargedIndices) == "table" then
            for _, rawIndex in pairs(chargedIndices) do
                local chargedIndex = SafeNumber(rawIndex)
                if chargedIndex and chargedIndex >= 1 and chargedIndex <= 7 then
                    chargedPoints[math.floor(chargedIndex)] = true
                end
            end
        end
    end

    if widget.comboRow then widget.comboRow:Show() end
    for index, pip in ipairs(widget.comboPips) do
        if index <= maximum then
            local isCharged = chargedPoints[index] == true
            local isFull = index <= points
            local shape = isCharged and "square" or "orb"
            if pip._fwComboShape ~= shape then
                local texture = isCharged
                    and "Interface\\AddOns\\FirestormWaittnbleed\\Media\\ComboSquare"
                    or "Interface\\AddOns\\FirestormWaittnbleed\\Media\\ComboOrb"
                local glowTexture = isCharged
                    and "Interface\\AddOns\\FirestormWaittnbleed\\Media\\ComboSquareGlow"
                    or "Interface\\AddOns\\FirestormWaittnbleed\\Media\\ComboOrbGlow"
                pip.edge:SetTexture(texture)
                pip.fill:SetTexture(texture)
                pip.glow:SetTexture(glowTexture)
                pip._fwComboShape = shape
            end

            if isCharged then
                -- Charged empty point: black square. Charged filled point: blue
                -- square with a blue additive glow. The square silhouette keeps
                -- Supercharger visually distinct from ordinary red combo orbs.
                if isFull then
                    pip.edge:SetVertexColor(0.48, 0.82, 1.00, 1)
                    pip.fill:SetVertexColor(0.045, 0.34, 0.98, 1)
                    pip.glow:SetVertexColor(0.035, 0.28, 1.00, 0.95)
                    pip.glow:Show()
                else
                    pip.edge:SetVertexColor(0.58, 0.67, 0.82, 1)
                    pip.fill:SetVertexColor(0.025, 0.035, 0.055, 1)
                    pip.glow:Hide()
                end
            elseif isFull then
                -- Original normal combo-point presentation is unchanged.
                pip.edge:SetVertexColor(1.00, 0.54, 0.34, 1)
                pip.fill:SetVertexColor(1.00, 0.12, 0.055, 1)
                pip.glow:SetVertexColor(1.00, 0.025, 0.015, 0.95)
                pip.glow:Show()
            else
                pip.edge:SetVertexColor(0.66, 0.73, 0.84, 1)
                pip.fill:SetVertexColor(0.15, 0.18, 0.23, 1)
                pip.glow:Hide()
            end
            pip:Show()
        else
            pip:Hide()
        end
    end
end

local function IsPartyOrRaidUnit(unit)
    return type(unit) == "string" and (unit:match("^party%d+$") ~= nil or unit:match("^raid%d+$") ~= nil)
end

local function ApplyCompactPartyStyle(widget, unit)
    if not widget or not widget.isCompact or not IsPartyOrRaidUnit(unit) then return false end
    local simple = DB.partyFrameStyle ~= "full"
    if simple then
        widget:SetSize(166, 27)
        widget.name:ClearAllPoints()
        widget.name:SetPoint("TOPLEFT", widget, "TOPLEFT", 7, -4)
        widget.name:SetWidth(152)
        widget.name:SetJustifyH("LEFT")
        widget.percent:Hide()
        widget.label:Hide()
        widget.health:ClearAllPoints()
        widget.health:SetSize(152, 7)
        widget.health:SetPoint("BOTTOMLEFT", widget, "BOTTOMLEFT", 7, 4)
        if widget.power then widget.power:Hide() end
        if widget.powerValueText then widget.powerValueText:Hide() end
        if widget.castBar then widget.castBar:Hide() end
        for _, key in ipairs({ "ccRow", "defRow", "buffRow", "debuffRow", "trackerRow", "drRow" }) do
            if widget[key] then widget[key]:Hide() end
        end
    else
        widget:SetSize(184, 44)
        widget.name:ClearAllPoints()
        widget.name:SetPoint("TOPLEFT", widget, "TOPLEFT", 7, -6)
        widget.name:SetWidth(126)
        widget.percent:ClearAllPoints()
        widget.percent:SetPoint("TOPRIGHT", widget, "TOPRIGHT", -7, -6)
        widget.percent:Show()
        widget.label:ClearAllPoints()
        widget.label:SetPoint("BOTTOMRIGHT", widget, "BOTTOMRIGHT", -7, 3)
        widget.label:Show()
        widget.health:ClearAllPoints()
        widget.health:SetSize(168, 9)
        widget.health:SetPoint("TOPLEFT", widget, "TOPLEFT", 7, -23)
    end
    return simple
end

local function ResetNameplateWidgetForGUID(widget, guid, epoch)
    if not widget then return end
    widget.boundGUID = guid
    widget.boundEpoch = epoch
    for _, key in ipairs({ "ccRow", "defRow", "buffRow", "debuffRow", "trackerRow", "drRow" }) do
        local row = widget[key]
        if row then
            row:Hide()
            for _, icon in ipairs(row.icons or {}) do icon:Hide() end
        end
    end
    if widget.castBar then
        widget.castBar:Hide()
        if widget.castBar.text then widget.castBar.text:SetText("") end
    end
    if widget.name then widget.name:SetText(""); widget.name:SetAlpha(1); widget.name:Show() end
    if widget.nameLayer then widget.nameLayer:SetAlpha(1); widget.nameLayer:Show() end
    if widget.percent then widget.percent:SetText("") end
    if widget.targetMark then widget.targetMark:Hide() end
    if widget.focusMark then widget.focusMark:Hide() end
end

local function UpdateUnitWidget(widget, unit, forceAura)
    if not widget or not unit then return end
    if _G.FirestormWaittnbleedUIRuntime.mapOpen then widget:Hide(); return end
    widget.unit = unit
    if widget.isNameplate then
        -- The widget must still be the active widget for this token. A stale
        -- callback from an earlier plate occupant may never update a new plate.
        if nameplateWidgets[unit] ~= widget then
            widget:Hide()
            return
        end
        local liveGUID = SafeGUID(unit)
        local liveEpoch = nameplateEpoch[unit] or 0
        if widget.boundEpoch ~= nil and widget.boundEpoch ~= liveEpoch then
            widget:Hide()
            return
        end
        local authorizedGUID = nameplateEventGUID[unit]
        -- A GUID lookup may be temporarily unavailable on this custom client.
        -- That must not suppress the actual custom health/name plate: the active
        -- NAME_PLATE_UNIT_ADDED generation is sufficient to render it. Whenever
        -- both GUID values are readable, still enforce the identity guard.
        if liveGUID and authorizedGUID and authorizedGUID ~= liveGUID then
            widget:Hide()
            return
        end
        if liveGUID and widget.boundGUID and widget.boundGUID ~= liveGUID then
            widget:Hide()
            return
        end
        if liveGUID and not widget.boundGUID then widget.boundGUID = liveGUID end
        -- Re-read only when a GUID is currently available; nil is not a failure.
        local confirmGUID = SafeGUID(unit)
        if liveGUID and confirmGUID and confirmGUID ~= liveGUID then
            widget:Hide()
            return
        end
    end
    if unit == "targettarget" and not DB.showTargetOfTarget and not editMode then
        widget:Hide()
        return
    end

    local exists
    if widget.isNameplate then
        -- NAME_PLATE_UNIT_ADDED / the live nameplate token is authoritative here.
        -- UnitExists can return an unreadable/secret result on this client; that must
        -- not suppress the custom name, health, cast and aura display.
        exists = true
    else
        local existsOK, value = SafeCall(UnitExists, unit)
        exists = existsOK and SafeBoolean(value)
    end
    if exists == false then
        if editMode then
            widget:Show()
            if widget.name then widget.name:SetText("Select " .. unit .. " to preview") end
            if widget.percent then widget.percent:SetText("EDIT") end
            if widget.health then
                widget.health:SetMinMaxValues(0, 100)
                widget.health:SetValue(0)
            end
            if widget.castBar then widget.castBar:Hide() end
            return
        end
        widget:Hide()
        return
    end
    if exists == nil and not widget.isNameplate then
        -- A missing/secret existence result is ambiguous for ordinary unit tokens.
        widget:Show()
        return
    end

    widget:Show()
    if widget.name then
        SetNameText(widget.name, unit, widget.isNameplate)
        ColorNameText(widget.name, unit)
        if widget.isNameplate then
            if widget.nameLayer then
                pcall(widget.nameLayer.SetAlpha, widget.nameLayer, 1)
                pcall(widget.nameLayer.Show, widget.nameLayer)
            end
            pcall(widget.name.SetAlpha, widget.name, 1)
            pcall(widget.name.Show, widget.name)
        end
    end
    if widget.portrait then SafeSetUnitPortrait(widget.portrait, unit) end
    if widget.health then
        ColorHealthBar(widget, unit)
        SetBarPercent(widget.health, unit, "UnitHealthPercent")
    end
    if widget.percent and DB.showPercentText then
        SetPercentText(widget.percent, unit)
        widget.percent:Show()
    elseif widget.percent then
        widget.percent:Hide()
    end
    if widget.level and DB.showLevelText then
        local ok, level = SafeCall(UnitLevel, unit)
        level = ok and SafeNumber(level) or nil
        widget.level:SetText(level and level > 0 and ("Lv " .. level) or "")
    end
    ColorHealthBar(widget, unit)
    local ar, ag, ab = GetClassColor(unit)
    if not ar then
        local reactionOK, reaction = SafeCall(UnitReaction, "player", unit)
        reaction = reactionOK and SafeNumber(reaction) or nil
        if reaction and reaction >= 5 then ar, ag, ab = 0.20, 0.72, 0.40
        elseif reaction == 4 then ar, ag, ab = 0.92, 0.72, 0.18
        else ar, ag, ab = 0.88, 0.22, 0.20 end
    end
    if widget.accent then widget.accent:SetColorTexture(ar, ag, ab, 1) end
    if widget.sideAccent then widget.sideAccent:SetColorTexture(ar, ag, ab, 1) end
    UpdatePowerBar(widget, unit)
    UpdateResourceValueTexts(widget, unit)
    UpdateCastBar(widget.castBar, unit)
    UpdateComboPoints(widget, unit)
    -- The integrated CD/DR engine below owns cooldown and DR presentation.
    if widget.trackerRow then widget.trackerRow:Hide() end
    if widget.drRow then widget.drRow:Hide() end

    local compactGroupUnit = widget.isCompact and IsPartyOrRaidUnit(unit)
    local compactGroupNoAuras = compactGroupUnit and (DB.partyFrameStyle ~= "full" or DB.showGroupFrameAuras ~= true)
    if forceAura and not compactGroupNoAuras then
        RefreshAuraRows(widget, widget.isNameplate)
    elseif compactGroupNoAuras then
        for _, key in ipairs({ "ccRow", "defRow", "buffRow", "debuffRow", "trackerRow", "drRow" }) do
            if widget[key] then widget[key]:Hide() end
        end
    end
    if ApplyCompactPartyStyle(widget, unit) then
        -- Simple party mode intentionally contains only the unit name and health bar.
        if widget.percent then widget.percent:Hide() end
        if widget.label then widget.label:Hide() end
        if widget.castBar then widget.castBar:Hide() end
        if widget.power then widget.power:Hide() end
        for _, key in ipairs({ "ccRow", "defRow", "buffRow", "debuffRow", "trackerRow", "drRow" }) do
            if widget[key] then widget[key]:Hide() end
        end
        if widget.healthValueText then widget.healthValueText:Show() end
        if widget.powerValueText then widget.powerValueText:Hide() end
    else
        UpdateResourceValueTexts(widget, unit)
    end

    -- Recheck after all token-based API calls. If a client callback raced with a
    -- recycled nameplateN token, never leave the previous player's visuals visible.
    if widget.isNameplate then
        local finalGUID = SafeGUID(unit)
        local finalEpoch = nameplateEpoch[unit] or 0
        local finalAuthorizedGUID = nameplateEventGUID[unit]
        if (widget.boundEpoch ~= nil and widget.boundEpoch ~= finalEpoch)
            or (finalGUID and widget.boundGUID and finalGUID ~= widget.boundGUID)
            or (finalGUID and finalAuthorizedGUID and finalAuthorizedGUID ~= finalGUID) then
            widget:Hide()
            return
        end
        if finalGUID and not widget.boundGUID then widget.boundGUID = finalGUID end
    end
end

-- Successful interrupt presentation is owned by this UI/nameplate module. Combat
-- log SPELL_INTERRUPT is preferred when the custom client emits it. The unit-event
-- fallback correlates UNIT_SPELLCAST_INTERRUPTED with a recently observed interrupt
-- cast, so a normal manual cast cancel is not mislabeled as a kick.
_G.FirestormWaittnbleedUIRuntime.RefreshNameplateKickState = function(guid, state, showMessage)
    if not guid then return end
    for unit, widget in pairs(nameplateWidgets) do
        if widget and widget.isNameplate then
            local liveGUID = SafeGUID(unit) or widget.boundGUID or nameplateEventGUID[unit]
            if liveGUID == guid and IsEnemyToken(unit) == true then
                -- Rebuild the aura rows after interruptStates[guid] is populated;
                -- RefreshAuraRows inserts the synthetic kick icon with a timer.
                UpdateUnitWidget(widget, unit, true)
                if showMessage and widget.castBar and DB.showCastBars then
                    local castBar = widget.castBar
                    local now = (type(GetTime) == "function" and GetTime()) or 0
                    local active = castBar.hasActiveCast == true
                        and (not state.interruptedSpellID
                            or SafeNumber(castBar.activeCastSpellID) == state.interruptedSpellID)
                    local upgradeable = castBar.suppressUntilNextStart == true
                        and (castBar.kickMessageUntil or 0) > now
                        and (not state.interruptedSpellID
                            or castBar.lastStoppedSpellID == state.interruptedSpellID)
                    if active or upgradeable then
                        _G.FirestormWaittnbleedUIRuntime.ShowNameplateCastStopFeedback(castBar, "KICK SUCCESS", true)
                    end
                end
            end
        end
    end
end

_G.FirestormWaittnbleedUIRuntime.RegisterSuccessfulInterrupt = function(destGUID, sourceGUID, spellID, sourceName, destName, interruptedSpellID)
    if not DB.showInterrupts or not destGUID then return nil end
    spellID = SafeNumber(spellID) or 1766
    local duration = INTERRUPT_LOCKOUTS[spellID] or 3
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local state = {
        spellID = spellID,
        startAt = now,
        duration = duration,
        readyAt = now + duration,
        sourceGUID = sourceGUID,
        sourceName = sourceName,
        destName = destName,
        interruptedSpellID = SafeNumber(interruptedSpellID),
    }
    interruptStates[destGUID] = state
    _G.FirestormWaittnbleedUIRuntime.RefreshNameplateKickState(destGUID, state, true)
    -- Cleanup is scheduled even if the enemy nameplate is temporarily not visible.
    SafeAfter(duration + 0.08, function()
        if interruptStates[destGUID] == state then
            interruptStates[destGUID] = nil
            for liveUnit, liveWidget in pairs(nameplateWidgets) do
                if liveWidget and liveWidget.isNameplate
                    and ((SafeGUID(liveUnit) or liveWidget.boundGUID) == destGUID) then
                    UpdateUnitWidget(liveWidget, liveUnit, true)
                end
            end
        end
    end)
    return state
end

_G.FirestormWaittnbleedUIRuntime.NormalizeCastPlayerName = function(name)
    name = SafeString(name)
    if not name then return nil end
    name = name:gsub("%-.*$", "")
    return name:lower()
end

_G.FirestormWaittnbleedUIRuntime.GetCastUnitName = function(unit, guid)
    local ok, name = SafeCall(UnitName, unit)
    name = ok and SafeString(name) or nil
    if not name and type(GetUnitName) == "function" then
        local nameOK, value = SafeCall(GetUnitName, unit, true)
        name = nameOK and SafeString(value) or nil
    end
    if not name and type(UnitFullName) == "function" then
        local fullOK, value, realm = SafeCall(UnitFullName, unit)
        if fullOK and SafeString(value) then
            name = value
            if SafeString(realm) and realm ~= "" then name = name .. "-" .. realm end
        end
    end
    if not name and guid then
        for plateUnit, widget in pairs(nameplateWidgets) do
            local liveGUID = SafeGUID(plateUnit) or (widget and widget.boundGUID) or nameplateEventGUID[plateUnit]
            if liveGUID == guid then
                local plateOK, plateName = SafeCall(UnitName, plateUnit)
                if plateOK and SafeString(plateName) then name = plateName; break end
                if widget and widget.name and type(widget.name.GetText) == "function" then
                    local textOK, textValue = SafeCall(widget.name.GetText, widget.name)
                    if textOK and SafeString(textValue) and textValue ~= "" then name = textValue; break end
                end
            end
        end
    end
    return _G.FirestormWaittnbleedUIRuntime.NormalizeCastPlayerName(name)
end

_G.FirestormWaittnbleedUIRuntime.RecordSentInterruptCast = function(unit, targetName, castGUID, spellID)
    spellID = SafeNumber(spellID)
    if not spellID or not INTERRUPT_LOCKOUTS[spellID] then return end
    local guid = SafeGUID(unit)
    if not guid then return end
    local friendOK, friendValue = SafeCall(UnitIsFriend, "player", unit)
    if not friendOK or SafeBoolean(friendValue) ~= true then return end
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local list = _G.FirestormWaittnbleedUIRuntime.sentInterruptCasts
    if type(list) ~= "table" then
        list = {}
        _G.FirestormWaittnbleedUIRuntime.sentInterruptCasts = list
    end
    list[#list + 1] = {
        sourceGUID = guid,
        spellID = spellID,
        castGUID = SafeString(castGUID),
        targetName = _G.FirestormWaittnbleedUIRuntime.NormalizeCastPlayerName(targetName),
        time = now,
    }
    while #list > 24 do table.remove(list, 1) end
    for index = #list, 1, -1 do
        if now - (list[index].time or 0) > 2.0 then table.remove(list, index) end
    end
end

_G.FirestormWaittnbleedUIRuntime.RecordRecentInterruptCast = function(unit, castGUID, spellID)
    spellID = SafeNumber(spellID)
    if not spellID or not INTERRUPT_LOCKOUTS[spellID] then return end
    local guid = SafeGUID(unit)
    if not guid then return end
    local friendOK, friendValue = SafeCall(UnitIsFriend, "player", unit)
    if not friendOK or SafeBoolean(friendValue) ~= true then return end
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local castID = SafeString(castGUID)
    local sentList = _G.FirestormWaittnbleedUIRuntime.sentInterruptCasts or {}
    local sentIndex, sentMatch
    for index = #sentList, 1, -1 do
        local sent = sentList[index]
        local age = now - (sent.time or 0)
        if age > 2.0 or age < -0.05 then
            table.remove(sentList, index)
        elseif sent.sourceGUID == guid and sent.spellID == spellID
            and ((castID and sent.castGUID == castID) or (not castID and age <= 0.80)) then
            sentIndex, sentMatch = index, sent
            break
        end
    end
    local targetName = sentMatch and sentMatch.targetName or nil
    if sentIndex then table.remove(sentList, sentIndex) end

    -- Only target-bound successful interrupt casts are eligible for a KICK label.
    -- An un-targeted recent kick is never assigned to an arbitrary enemy.
    if targetName then
        local recentList = _G.FirestormWaittnbleedUIRuntime.recentInterruptCasts
        recentList[#recentList + 1] = {
            sourceGUID = guid,
            spellID = spellID,
            castGUID = castID,
            targetName = targetName,
            time = now,
        }
        while #recentList > 16 do table.remove(recentList, 1) end
        for index = #recentList, 1, -1 do
            if now - (recentList[index].time or 0) > 0.80 then
                table.remove(recentList, index)
            end
        end
    end

    -- If the target's interrupted event arrived first, correlate only to the
    -- explicit target on UNIT_SPELLCAST_SENT. Never bind to whichever enemy was
    -- most recently interrupted in the whole arena.
    if targetName then
        local pendingTable = _G.FirestormWaittnbleedUIRuntime.pendingInterrupts
        for destGUID, pending in pairs(pendingTable) do
            local age = now - (pending.time or 0)
            if age > 0.80 or age < -0.05 then
                pendingTable[destGUID] = nil
            elseif destGUID ~= guid and pending.destName == targetName then
                pendingTable[destGUID] = nil
                _G.FirestormWaittnbleedUIRuntime.RegisterSuccessfulInterrupt(destGUID, guid, spellID,
                    nil, nil, pending.interruptedSpellID)
                break
            end
        end
    end
end

_G.FirestormWaittnbleedUIRuntime.FindRecentInterruptCast = function(destGUID, unit)
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local destName = _G.FirestormWaittnbleedUIRuntime.GetCastUnitName(unit, destGUID)
    if not destName then return nil end
    local list = _G.FirestormWaittnbleedUIRuntime.recentInterruptCasts
    local bestIndex, best
    for index = #list, 1, -1 do
        local entry = list[index]
        local age = now - (entry.time or 0)
        if age > 0.80 or age < -0.05 then
            table.remove(list, index)
        elseif entry.sourceGUID ~= destGUID and entry.targetName == destName
            and age >= 0 and (not best or entry.time > best.time) then
            bestIndex, best = index, entry
        end
    end
    if bestIndex then table.remove(list, bestIndex) end
    return best
end

_G.FirestormWaittnbleedUIRuntime.HandleUnitSpellcastInterrupted = function(unit, castGUID, interruptedSpellID)
    if type(unit) ~= "string" then return false end
    local guid = _G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID(unit)
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local interruptedID = SafeNumber(interruptedSpellID)

    local matchingCast = _G.FirestormWaittnbleedUIRuntime.HasMatchingNameplateCastForUnit(
        unit, castGUID, interruptedID)
    if not matchingCast then return false end

    local existing = guid and interruptStates[guid]
    if existing and (existing.readyAt or 0) > now and now - (existing.startAt or 0) < 0.75
        and (not interruptedID or existing.interruptedSpellID == interruptedID) then
        return _G.FirestormWaittnbleedUIRuntime.StopNameplateCastForUnit(
            unit, "KICK SUCCESS", true, castGUID, interruptedID)
    end

    local recent = guid and _G.FirestormWaittnbleedUIRuntime.FindRecentInterruptCast(guid, unit) or nil
    if recent and guid then
        _G.FirestormWaittnbleedUIRuntime.RegisterSuccessfulInterrupt(
            guid, recent.sourceGUID, recent.spellID, nil, nil, interruptedID)
        return true
    end

    -- UNIT_SPELLCAST_INTERRUPTED is authoritative that the cast ended, even when
    -- no kick can be proven. This covers silence/stun/other non-kick interrupts.
    local stopped = _G.FirestormWaittnbleedUIRuntime.StopNameplateCastForUnit(
        unit, "CAST INTERRUPTED", false, castGUID, interruptedID)
    if stopped and guid then
        _G.FirestormWaittnbleedUIRuntime.pendingInterrupts[guid] = {
            time = now,
            interruptedSpellID = interruptedID,
            interruptedCastGUID = SafeString(castGUID),
            destName = _G.FirestormWaittnbleedUIRuntime.GetCastUnitName(unit, guid),
            unit = unit,
        }
    end
    return stopped
end

_G.FirestormWaittnbleedUIRuntime.IsCastStoppingControlAura = function(aura)
    local spellID = SafeNumber(SafeField(aura, "spellId") or SafeField(aura, "spellID"))
    if not spellID then return false end
    local category = DR_SPELLS[spellID]
    local function isHardCategory(value)
        return value == "stun" or value == "disorient"
            or value == "incapacitate" or value == "silence"
    end
    if type(category) == "string" then return isHardCategory(category) end
    if type(category) == "table" then
        for _, value in ipairs(category) do
            if isHardCategory(value) then return true end
        end
    end
    return false
end

_G.FirestormWaittnbleedUIRuntime.HasNewCastStoppingControlAura = function(unit, updateInfo)
    local added = type(updateInfo) == "table" and SafeField(updateInfo, "addedAuras") or nil
    if type(added) == "table" then
        for _, aura in pairs(added) do
            if _G.FirestormWaittnbleedUIRuntime.IsCastStoppingControlAura(aura) then return true end
        end
    end

    -- Some Firestorm UNIT_AURA payloads omit addedAuras. Fall back to the live
    -- harmful aura snapshot for the same visible nameplate GUID.
    local guid = _G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID(unit)
    if not guid then return false end
    for nameplateUnit, widget in pairs(nameplateWidgets) do
        if widget and widget.isNameplate then
            local liveGUID = SafeGUID(nameplateUnit) or widget.boundGUID or nameplateEventGUID[nameplateUnit]
            if liveGUID == guid and IsEnemyToken(nameplateUnit) == true then
                local auras = ScanAuraList(nameplateUnit, "HARMFUL", true)
                for _, aura in ipairs(auras or {}) do
                    if _G.FirestormWaittnbleedUIRuntime.IsCastStoppingControlAura(aura) then return true end
                end
            end
        end
    end
    return false
end

_G.FirestormWaittnbleedUIRuntime.IsNameplateCastActiveForUnit = function(unit)
    local guid = _G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID(unit)
    local active = false
    _G.FirestormWaittnbleedUIRuntime.ForEachNameplateWidgetForGUID(guid, unit, function(widget)
        local castBar = widget.castBar
        if castBar and not castBar.suppressUntilNextStart and castBar.hasActiveCast == true then
            active = true
        end
    end)
    return active
end

_G.FirestormWaittnbleedUIRuntime.HandleEnemyCastStoppingAura = function(unit, updateInfo)
    if type(unit) ~= "string" or IsEnemyToken(unit) ~= true then return end
    if _G.FirestormWaittnbleedUIRuntime.HasNewCastStoppingControlAura(unit, updateInfo)
        and _G.FirestormWaittnbleedUIRuntime.IsNameplateCastActiveForUnit(unit) then
        -- CC applications stop a cast but do not create a school lockout. Only
        -- display the interruption banner when a cast was actually in progress.
        _G.FirestormWaittnbleedUIRuntime.StopNameplateCastForUnit(unit, "CAST INTERRUPTED", false)
    end
end

_G.FirestormWaittnbleedUIRuntime.HandleInterruptCombatLog = function()
    if type(CombatLogGetCurrentEventInfo) ~= "function" then return end
    local _, subevent, _, sourceGUID, sourceName, _, _, destGUID, destName, _, _, spellID, _, _, interruptedSpellID = CombatLogGetCurrentEventInfo()
    if subevent ~= "SPELL_INTERRUPT" then return end
    sourceGUID = SafeString(sourceGUID)
    destGUID = SafeString(destGUID)
    if not destGUID then return end
    _G.FirestormWaittnbleedUIRuntime.RegisterSuccessfulInterrupt(destGUID, sourceGUID, spellID, SafeString(sourceName), SafeString(destName), interruptedSpellID)
end

local function CreateUnitFrame(unit, label, point, relativePoint, x, y)
    local frameHeight = DB.frameHeight + (unit == "player" and 16 or 0)
    local frame = MakePanel(UIParent, DB.frameWidth, frameHeight, "HIGH")
    frame:SetScale(DB.frameScale)
    ApplySavedPosition(frame, unit, point, relativePoint, x, y)
    frame.unit = unit
    frame.isNameplate = false

    frame.portraitBorder = MakeTexture(frame, "BORDER", { 0.18, 0.24, 0.31, 1 })
    frame.portraitBorder:SetSize(44, 44)
    frame.portraitBorder:SetPoint("TOPLEFT", frame, "TOPLEFT", 7, -7)
    frame.portrait = MakeTexture(frame, "ARTWORK")
    frame.portrait:SetPoint("TOPLEFT", frame.portraitBorder, "TOPLEFT", 2, -2)
    frame.portrait:SetPoint("BOTTOMRIGHT", frame.portraitBorder, "BOTTOMRIGHT", -2, 2)
    frame.bigDebuffIcon = CreateAuraIcon(frame, DB.bigDebuffPortraitSize or 44)
    frame.bigDebuffIcon:SetPoint("CENTER", frame.portrait, "CENTER", 0, 0)
    frame.bigDebuffIcon:SetFrameLevel((frame:GetFrameLevel() or 1) + 25)
    frame.bigDebuffIcon:Hide()

    frame.title = MakeText(frame, "GameFontNormalSmall", "TOPLEFT", frame, "TOPLEFT", 57, -8)
    frame.title:SetText(label)
    frame.name = MakeText(frame, "GameFontHighlight", "TOPLEFT", frame, "TOPLEFT", 57, -25)
    frame.name:SetWidth(DB.frameWidth - 115)
    frame.name:SetJustifyH("LEFT")
    frame.level = MakeText(frame, "GameFontNormalSmall", "TOPRIGHT", frame, "TOPRIGHT", -8, -9)
    frame.level:SetJustifyH("RIGHT")
    frame.percent = MakeText(frame, "GameFontHighlightSmall", "RIGHT", frame, "RIGHT", -9, -37)
    frame.percent:SetJustifyH("RIGHT")

    frame.health = MakeBar(frame, DB.frameWidth - 74, 13)
    frame.health:SetPoint("TOPLEFT", frame, "TOPLEFT", 57, -40)
    frame.health:SetStatusBarColor(0.15, 0.75, 0.25, 1)

    frame.power = MakeBar(frame, DB.frameWidth - 74, 9)
    frame.power:SetPoint("TOPLEFT", frame.health, "BOTTOMLEFT", 0, -4)
    frame.power:SetStatusBarColor(0.15, 0.50, 0.90, 1)

    if unit == "player" or unit == "target" or unit == "targettarget" or unit == "focus" then
        -- Keep resource numbers on a separate, high-level overlay instead of
        -- parenting the FontStrings to the StatusBars. This prevents the bar fill
        -- from painting over the values on custom-client UI layouts.
        frame.valueOverlay = CreateFrame("Frame", nil, frame)
        frame.valueOverlay:SetAllPoints(frame)
        frame.valueOverlay:EnableMouse(false)
        frame.valueOverlay:SetFrameStrata("HIGH")
        frame.valueOverlay:SetFrameLevel((frame:GetFrameLevel() or 1) + 40)
        frame.healthValueText = MakeText(frame.valueOverlay, "GameFontHighlightSmall", "CENTER", frame.health, "CENTER", 0, 0)
        frame.healthValueText:SetJustifyH("CENTER")
        frame.healthValueText:SetTextColor(1, 1, 1, 1)
        frame.healthValueText:SetDrawLayer("OVERLAY", 7)
        frame.healthValueText:SetAlpha(1)
        frame.healthValueText:SetShadowColor(0, 0, 0, 1)
        frame.healthValueText:SetShadowOffset(1, -1)
        do local ok, path = pcall(frame.healthValueText.GetFont, frame.healthValueText); if ok and path then pcall(frame.healthValueText.SetFont, frame.healthValueText, path, 11, "THICKOUTLINE") end end
        frame.powerValueText = MakeText(frame.valueOverlay, "GameFontHighlightSmall", "CENTER", frame.power, "CENTER", 0, 0)
        frame.powerValueText:SetJustifyH("CENTER")
        frame.powerValueText:SetTextColor(1, 1, 1, 1)
        frame.powerValueText:SetDrawLayer("OVERLAY", 7)
        frame.powerValueText:SetAlpha(1)
        frame.powerValueText:SetShadowColor(0, 0, 0, 1)
        frame.powerValueText:SetShadowOffset(1, -1)
        do local ok, path = pcall(frame.powerValueText.GetFont, frame.powerValueText); if ok and path then pcall(frame.powerValueText.SetFont, frame.powerValueText, path, 11, "THICKOUTLINE") end end
    end

    frame.castBar = CreateCastBar(frame, DB.frameWidth - 74)
    frame.castBar:SetPoint("TOPLEFT", frame.power, "BOTTOMLEFT", 0, -4)
    frame.castBar:SetHeight(8)

    if unit == "player" then
        frame.comboRow = CreateFrame("Frame", nil, frame)
        frame.comboRow:SetSize(7 * 20, 24)
        frame.comboRow:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 54, 1)
        frame.comboPips = {}
        local orbTexture = "Interface\\AddOns\\FirestormWaittnbleed\\Media\\ComboOrb"
        local glowTexture = "Interface\\AddOns\\FirestormWaittnbleed\\Media\\ComboOrbGlow"
        for index = 1, 7 do
            local pip = CreateFrame("Frame", nil, frame.comboRow)
            pip:SetSize(18, 18)
            pip:SetPoint("LEFT", frame.comboRow, "LEFT", (index - 1) * 20, 0)
            pip.glow = pip:CreateTexture(nil, "BACKGROUND")
            pip.glow:SetTexture(glowTexture)
            pip.glow:SetBlendMode("ADD")
            pip.glow:SetPoint("CENTER", pip, "CENTER", 0, 0)
            pip.glow:SetSize(29, 29)
            pip.glow:SetVertexColor(1, 0.025, 0.015, 0.95)
            pip.glow:Hide()
            pip.edge = pip:CreateTexture(nil, "BORDER")
            pip.edge:SetTexture(orbTexture)
            pip.edge:SetAllPoints(pip)
            pip.edge:SetVertexColor(0.62, 0.69, 0.80, 1)
            pip.fill = pip:CreateTexture(nil, "ARTWORK")
            pip.fill:SetTexture(orbTexture)
            pip.fill:SetPoint("TOPLEFT", pip, "TOPLEFT", 2.5, -2.5)
            pip.fill:SetPoint("BOTTOMRIGHT", pip, "BOTTOMRIGHT", -2.5, 2.5)
            pip.fill:SetVertexColor(0.15, 0.18, 0.23, 1)
            pip._fwComboShape = "orb"
            pip:Hide()
            frame.comboPips[index] = pip
        end
    end

    frame.ccRow = EnsureAuraRow(frame, "ccRow")
    frame.defRow = EnsureAuraRow(frame, "defRow")
    frame.buffRow = EnsureAuraRow(frame, "buffRow")
    frame.debuffRow = EnsureAuraRow(frame, "debuffRow")
    frame.trackerRow = EnsureAuraRow(frame, "trackerRow")
    frame.drRow = EnsureAuraRow(frame, "drRow")
    frame.drRow:SetPoint("BOTTOM", frame, "TOP", 0, 4)
    frame.trackerRow:SetPoint("BOTTOM", frame.drRow, "TOP", 0, 2)
    frame.ccRow:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, 4)
    frame.defRow:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", 0, 4)
    frame.buffRow:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 0, -4)
    frame.debuffRow:SetPoint("TOPRIGHT", frame, "BOTTOMRIGHT", 0, -4)

    widgetsByUnit[unit] = frame
    if unit == "player" or unit == "target" or unit == "targettarget" or unit == "focus" then
        local function ShowUnitTooltip(owner)
            if not GameTooltip or type(frame.unit) ~= "string" then return end
            local existsOK, exists = SafeCall(UnitExists, frame.unit)
            if existsOK and SafeBoolean(exists) == false then
                pcall(GameTooltip.Hide, GameTooltip)
                return
            end
            pcall(GameTooltip.SetOwner, GameTooltip, owner or frame, "ANCHOR_RIGHT")
            if type(GameTooltip.ClearLines) == "function" then pcall(GameTooltip.ClearLines, GameTooltip) end
            if type(GameTooltip.SetUnit) == "function" then
                local ok = pcall(GameTooltip.SetUnit, GameTooltip, frame.unit)
                if ok then pcall(GameTooltip.Show, GameTooltip) end
            end
        end
        local function HideUnitTooltip()
            if GameTooltip then pcall(GameTooltip.Hide, GameTooltip) end
        end
        local function BindUnitTooltip(region)
            if not region or type(region.SetScript) ~= "function" then return end
            if type(region.EnableMouse) == "function" then region:EnableMouse(true) end
            region:SetScript("OnEnter", function(self) ShowUnitTooltip(self) end)
            region:SetScript("OnLeave", HideUnitTooltip)
        end

        local function IsUnitFlag(fn, ...)
            if type(fn) ~= "function" then return false end
            local ok, value = pcall(fn, ...)
            return ok and SafeBoolean(value) == true
        end

        local function GetTargetPopupKind()
            if IsUnitFlag(_G.UnitIsUnit, "target", "player") then return "SELF" end
            if IsUnitFlag(_G.UnitIsUnit, "target", "vehicle") then return "VEHICLE" end
            if IsUnitFlag(_G.UnitIsUnit, "target", "pet") then return "PET" end
            if IsUnitFlag(_G.UnitIsOtherPlayersBattlePet, "target") then return "OTHERBATTLEPET" end
            if IsUnitFlag(_G.UnitIsBattlePet, "target") then return "BATTLEPET" end
            if IsUnitFlag(_G.UnitIsOtherPlayersPet, "target") then return "OTHERPET" end

            local guid = SafeGUID("target")
            local isPlayer = IsUnitFlag(_G.UnitIsPlayer, "target")
                or (type(guid) == "string" and guid:match("^Player%-") ~= nil)
            if isPlayer then
                if IsUnitFlag(_G.UnitInRaid, "target") then return "RAID_PLAYER" end
                if IsUnitFlag(_G.UnitInParty, "target") then return "PARTY" end
                if IsUnitFlag(_G.UnitIsMercenary, "player") then
                    return IsUnitFlag(_G.UnitCanAttack, "player", "target") and "ENEMY_PLAYER" or "PLAYER"
                end
                return IsUnitFlag(_G.UnitCanCooperate, "player", "target") and "PLAYER" or "ENEMY_PLAYER"
            end
            return "TARGET", _G.RAID_TARGET_ICON
        end

        local function ReanchorTargetPopup(menu, owner)
            if not menu then return false end
            if type(menu.ClearAllPoints) == "function" then pcall(menu.ClearAllPoints, menu) end
            if type(menu.SetPoint) == "function" then pcall(menu.SetPoint, menu, "LEFT", owner or frame, "RIGHT", 2, 0) end
            if type(menu.SetFrameStrata) == "function" then pcall(menu.SetFrameStrata, menu, "DIALOG") end
            if type(menu.Show) == "function" then pcall(menu.Show, menu) end
            return true
        end

        local function TargetTokenIsDefinitelyAbsent()
            -- UnitExists can be unreadable/secret on Firestorm while the target
            -- frame still has a valid target. Only reject an explicit false.
            local ok, value = SafeCall(UnitExists, "target")
            return ok and SafeBoolean(value) == false
        end

        local function OpenDefaultTargetMenu()
            if frame.unit ~= "target" or TargetTokenIsDefinitelyAbsent() then return false end

            -- Use the exact Blizzard FrameXML entry point first. It builds the
            -- correct PLAYER/ENEMY_PLAYER/PARTY/RAID_PLAYER/TARGET menu and passes
            -- the custom frame as ownerFrame for the standard Invite/Whisper/
            -- Inspect/etc. actions.
            local nativeOpen = _G.TargetFrame_OpenMenu
            if type(nativeOpen) == "function" then
                local ok = pcall(nativeOpen, frame)
                if ok then return true end
            end

            -- Direct modern UnitPopup path for custom clients which expose the
            -- menu factory but not the Blizzard TargetFrame wrapper.
            local openMenu = _G.UnitPopup_OpenMenu
            if type(openMenu) == "function" then
                local which, name = GetTargetPopupKind()
                local contextData = {
                    fromTargetFrame = true,
                    ownerFrame = frame,
                    unit = "target",
                    name = name,
                }
                if which then
                    local ok, menu = pcall(openMenu, which, contextData)
                    if ok and ReanchorTargetPopup(menu, frame) then return true end
                end
            end

            -- Legacy UnitPopup_ShowMenu / UIDropDownMenu fallback. This also
            -- works when the custom client retains the older dropdown templates.
            local showMenu = _G.UnitPopup_ShowMenu
            local initialize = _G.UIDropDownMenu_Initialize
            local toggle = _G.ToggleDropDownMenu
            if type(showMenu) == "function" and type(initialize) == "function" and type(toggle) == "function" then
                local which, name = GetTargetPopupKind()
                local dropdown = _G.TargetFrameDropDown
                if not dropdown and type(CreateFrame) == "function" then
                    local ok, created = pcall(CreateFrame, "Frame", "FirestormWaittnbleedTargetDropDown", UIParent, "UIDropDownMenuTemplate")
                    if ok then dropdown = created; _G.FirestormWaittnbleedTargetDropDown = created end
                end
                if dropdown and which then
                    local initOK = pcall(initialize, dropdown, function(self)
                        showMenu(dropdown, which, "target", name)
                    end, "MENU")
                    if initOK then
                        local toggleOK = pcall(toggle, 1, nil, dropdown, frame, "LEFT", 2, 0)
                        if toggleOK then return true end
                    end
                end
            end
            return false
        end

        local function BindTargetContextMenu(region)
            if frame.unit ~= "target" or not region or type(region.SetScript) ~= "function" then return end
            if region._fwTargetContextBound then return end
            region._fwTargetContextBound = true
            if type(region.EnableMouse) == "function" then region:EnableMouse(true) end
            local previousOnMouseUp = type(region.GetScript) == "function" and region:GetScript("OnMouseUp") or nil
            region:SetScript("OnMouseUp", function(self, button, ...)
                if button == "RightButton" then OpenDefaultTargetMenu() end
                if type(previousOnMouseUp) == "function" then
                    return previousOnMouseUp(self, button, ...)
                end
            end)
        end

        local function InstallTargetRightClickButton()
            if frame.unit ~= "target" or frame._fwTargetRightClickButton then return end
            local button = CreateFrame("Button", nil, frame)
            button:SetAllPoints(frame)
            button:SetFrameStrata(frame:GetFrameStrata())
            local levelOK, frameLevel = SafeCall(frame.GetFrameLevel, frame)
            if levelOK then button:SetFrameLevel(frameLevel + 1000) end
            button:EnableMouse(true)
            button:RegisterForClicks("RightButtonUp")
            button:SetScript("OnClick", function(self, mouseButton)
                if mouseButton == "RightButton" then
                    local opened = OpenDefaultTargetMenu()
                    if not opened and _G.FirestormWaittnbleedRuntimeErrors then
                        local errors = _G.FirestormWaittnbleedRuntimeErrors
                        errors[#errors + 1] = { where = "target context menu", message = "No supported UnitPopup menu entry point was available" }
                        while #errors > 30 do table.remove(errors, 1) end
                    end
                end
            end)
            button:SetScript("OnEnter", function(self) ShowUnitTooltip(self) end)
            button:SetScript("OnLeave", HideUnitTooltip)
            button:Show()
            frame._fwTargetRightClickButton = button
        end

        frame._fwBindTargetContextMenu = BindTargetContextMenu
        frame._fwOpenDefaultTargetMenu = OpenDefaultTargetMenu
        BindUnitTooltip(frame)
        BindUnitTooltip(frame.health)
        BindUnitTooltip(frame.power)
        BindUnitTooltip(frame.castBar)
        if unit == "player" then
            frame._fwSecureTargetButton = _G.FirestormWaittnbleedUIRuntime.CreateSecureTargetClickLayer(frame, "player", 35)
            if frame._fwSecureTargetButton then
                -- Preserve the normal unit and BigDebuffs tooltips when the secure
                -- click layer is the top mouse receiver over the frame.
                _G.FirestormWaittnbleedUIRuntime.BindSecureTargetTooltip(frame._fwSecureTargetButton, frame)
            end
        end
        BindTargetContextMenu(frame)
        BindTargetContextMenu(frame.portrait)
        BindTargetContextMenu(frame.bigDebuffIcon)
        BindTargetContextMenu(frame.health)
        BindTargetContextMenu(frame.power)
        BindTargetContextMenu(frame.castBar)
        InstallTargetRightClickButton()
        for _, rowKey in ipairs({ "ccRow", "defRow", "buffRow", "debuffRow", "trackerRow", "drRow" }) do
            local row = frame[rowKey]
            if row then
                BindTargetContextMenu(row)
                for _, icon in ipairs(row.icons or {}) do BindTargetContextMenu(icon) end
            end
        end
    end

    SetFrameEditable(frame)
    frame:Show()
    return frame
end

primaryFrames = {}
local function InitializePrimaryFrames()
    if DB.showPlayerFrame then
        primaryFrames.player = CreateUnitFrame("player", "PLAYER", "BOTTOMLEFT", "BOTTOMLEFT", 26, 178)
    end
    if DB.showTargetFrame then
        primaryFrames.target = CreateUnitFrame("target", "TARGET", "BOTTOM", "BOTTOM", 0, 178)
    end
    -- Target-of-Target is always instantiated so it can be enabled immediately
    -- from configuration without a reload; its saved position uses its own key.
    primaryFrames.targettarget = CreateUnitFrame("targettarget", "TARGET OF TARGET", "BOTTOM", "BOTTOM", 0, 278)
    if DB.showFocusFrame then
        primaryFrames.focus = CreateUnitFrame("focus", "FOCUS", "BOTTOMRIGHT", "BOTTOMRIGHT", -26, 178)
    end
end

local function CreateCompactUnitFrame(unit, label)
    -- Compact unit frames are secure unit buttons: left-click targets the represented
    -- party/raid member. Frames are pre-created at PLAYER_LOGIN so the protected
    -- template and unit attributes already exist before combat lockdown.
    local frame = MakePanel(UIParent, 184, 44, "HIGH", "Button", "SecureUnitButtonTemplate")
    frame.unit = unit
    frame.isCompact = true
    frame.isNameplate = false
    if type(frame.RegisterForClicks) == "function" then frame:RegisterForClicks("AnyUp") end
    if type(frame.SetAttribute) == "function" then
        pcall(frame.SetAttribute, frame, "unit", unit)
        pcall(frame.SetAttribute, frame, "type1", "target")
        pcall(frame.SetAttribute, frame, "*type1", "target")
    end
    frame.name = MakeText(frame, "GameFontNormalSmall", "TOPLEFT", frame, "TOPLEFT", 7, -6)
    frame.name:SetWidth(126)
    frame.percent = MakeText(frame, "GameFontHighlightSmall", "TOPRIGHT", frame, "TOPRIGHT", -7, -6)
    frame.percent:SetJustifyH("RIGHT")
    frame.label = MakeText(frame, "GameFontNormalSmall", "BOTTOMRIGHT", frame, "BOTTOMRIGHT", -7, 3)
    frame.label:SetText(label or "")
    frame.health = MakeBar(frame, 168, 9)
    frame.health:SetPoint("TOPLEFT", frame, "TOPLEFT", 7, -23)
    frame.healthValueText = MakeText(frame, "GameFontHighlightSmall", "CENTER", frame.health, "CENTER", 0, 0)
    frame.healthValueText:SetJustifyH("CENTER")
    frame.healthValueText:SetTextColor(1, 1, 1, 1)
    frame.powerValueText = MakeText(frame, "GameFontHighlightSmall", "CENTER", frame, "CENTER", 0, 0)
    frame.powerValueText:SetJustifyH("CENTER")
    frame.powerValueText:SetTextColor(1, 1, 1, 1)
    frame.powerValueText:SetPoint("CENTER", frame, "CENTER", 0, -15)
    frame.castBar = CreateCastBar(frame, 168)
    frame.castBar:SetPoint("TOPLEFT", frame.health, "BOTTOMLEFT", 0, -3)
    frame.castBar:SetHeight(7)
    frame.ccRow = EnsureAuraRow(frame, "ccRow")
    frame.defRow = EnsureAuraRow(frame, "defRow")
    frame.buffRow = EnsureAuraRow(frame, "buffRow")
    frame.debuffRow = EnsureAuraRow(frame, "debuffRow")
    frame.trackerRow = EnsureAuraRow(frame, "trackerRow")
    frame.drRow = EnsureAuraRow(frame, "drRow")
    frame.drRow:SetPoint("BOTTOM", frame, "TOP", 0, 3)
    frame.trackerRow:SetPoint("BOTTOM", frame.drRow, "TOP", 0, 2)
    frame.ccRow:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, 3)
    frame.defRow:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", 0, 3)
    frame.buffRow:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 0, -3)
    frame.debuffRow:SetPoint("TOPRIGHT", frame, "BOTTOMRIGHT", 0, -3)
    compactFrames[unit] = frame
    widgetsByUnit[unit] = frame
    SetFrameEditable(frame)
    return frame
end

local function PrecreateSecureCompactFrames()
    if type(InCombatLockdown) == "function" then
        local ok, locked = pcall(InCombatLockdown)
        if ok and locked then return false end
    end
    local groups = {
        { prefix = "party", count = 4 },
        { prefix = "raid", count = 40 },
        { prefix = "arena", count = 5 },
        { prefix = "boss", count = 5 },
    }
    for _, spec in ipairs(groups) do
        for index = 1, spec.count do
            local unit = spec.prefix .. index
            local frame = compactFrames[unit] or CreateCompactUnitFrame(unit, string.upper(spec.prefix) .. " " .. index)
            frame._shouldShow = false
            frame:Hide()
        end
    end
    return true
end

local function UnitExistsSafe(unit)
    local ok, exists = SafeCall(UnitExists, unit)
    return ok and SafeBoolean(exists) == true
end

-- Keep this feature in a nested lexical scope so its helper locals do not
-- consume the main UI module chunk's 200-local register budget.
do
local partnerState = _G.FirestormWaittnbleedUIRuntime.arenaPartner
local thirdPartnerState = _G.FirestormWaittnbleedUIRuntime.arenaPartner3
-- ============================================================================
-- Independent ARENA PARTNER frames (1.48.0)
-- party1 is the second teammate (2v2/3v3); party2 is the third teammate (3v3).
-- Each frame owns its position, secure targeting, aura portrait and trinket CD.
-- Existing party/raid, player/target and arena-opponent modules are untouched.
-- ============================================================================
local function IsArenaPartnerContext()
    if type(IsInInstance) == "function" then
        local ok, inside, instanceType = SafeCall(IsInInstance)
        if ok and SafeBoolean(inside) == true and SafeString(instanceType) == "arena" then
            return true
        end
    end
    if C_PvP and type(C_PvP.IsArena) == "function" then
        local ok, value = SafeCall(C_PvP.IsArena)
        if ok and SafeBoolean(value) == true then return true end
    end
    -- Arena unit tokens are authoritative on this custom client if the instance
    -- type or C_PvP state has not finished updating yet.
    for index = 1, 5 do
        local token = "arena" .. index
        if UnitExistsSafe(token) or SafeGUID(token) ~= nil then return true end
    end
    return false
end

local function ResolveArenaPartnerUnit(partnerIndex)
    -- In arena group tokens, party1 is teammate #2 and party2 is teammate #3.
    -- Do not fall through to party1 for the third frame: it must never duplicate
    -- the second teammate when a third group member is missing/unavailable.
    local unit = "party" .. tostring(partnerIndex or 1)
    if UnitExistsSafe(unit) then return unit end
    return nil
end

local function FormatPartnerValue(value)
    -- Share the same abbreviation thresholds and rounding behavior used by
    -- player/target/target-of-target/focus overlays (100k, 1.2m, etc.).
    return FormatUnitNumber(value) or "—"
end

local function SetPartnerResourceText(fontString, currentFunction, maximumFunction, unit, powerType)
    if not fontString then return end
    local okCurrent, current
    local okMaximum, maximum
    if powerType ~= nil then
        okCurrent, current = SafeCall(currentFunction, unit, powerType)
        okMaximum, maximum = SafeCall(maximumFunction, unit, powerType)
    else
        okCurrent, current = SafeCall(currentFunction, unit)
        okMaximum, maximum = SafeCall(maximumFunction, unit)
    end
    current = okCurrent and SafeNumber(current) or nil
    maximum = okMaximum and SafeNumber(maximum) or nil
    if current == nil or maximum == nil or maximum < 0 then
        fontString:SetText("—")
    else
        fontString:SetText(FormatPartnerValue(current) .. " / " .. FormatPartnerValue(maximum))
    end
    fontString:Show()
end

local function SetPartnerFont(fontString, size)
    if not fontString then return end
    local ok, path = SafeCall(fontString.GetFont, fontString)
    if ok and path then pcall(fontString.SetFont, fontString, path, size or 9, "THICKOUTLINE") end
    pcall(fontString.SetTextColor, fontString, 1, 1, 1, 1)
    pcall(fontString.SetShadowColor, fontString, 0, 0, 0, 1)
    pcall(fontString.SetShadowOffset, fontString, 1, -1)
    pcall(fontString.SetAlpha, fontString, 1)
    if fontString.SetDrawLayer then pcall(fontString.SetDrawLayer, fontString, "OVERLAY", 7) end
    if fontString.SetJustifyV then pcall(fontString.SetJustifyV, fontString, "MIDDLE") end
end

local function SetPartnerTrinketBorder(icon, r, g, b, a)
    if not icon or not icon.borderEdges then return end
    for _, edge in ipairs(icon.borderEdges) do
        if edge then pcall(edge.SetColorTexture, edge, r, g, b, a or 1) end
    end
end

local function ClearPartnerTrinket(frame, status)
    local icon = frame and frame.trinketIcon
    if not icon then return end
    if icon.cooldown then
        pcall(icon.cooldown.Clear, icon.cooldown)
        pcall(icon.cooldown.Hide, icon.cooldown)
    end
    icon.cooldownActive = false
    icon.cooldownMode = nil
    icon.cooldownSignature = nil
    icon.durationObject = nil
    icon.timer:SetText("")
    icon.timer:Hide()
    icon.texture:SetDesaturated(true)
    icon.status = status or "Waiting for arena trinket data"
    SetPartnerTrinketBorder(icon, 0.42, 0.48, 0.56, 1)
    icon:Show()
end

local PARTNER_PVP_TRINKET_SPELLS = { [336126] = true, [42292] = true }
local PARTNER_PVP_TRINKET_COOLDOWN = 120

local function GetPartnerTrinketTexture(unit)
    local ok, faction = SafeCall(UnitFactionGroup, unit)
    if ok and faction == "Alliance" then return 133452 end
    if ok and faction == "Horde" then return 133453 end
    return 336126
end

local function HandlePartnerTrinketCast(state, partnerIndex, unit, castGUID, spellID)
    if type(unit) ~= "string" or unit ~= ("party" .. tostring(partnerIndex)) then return false end
    spellID = SafeNumber(spellID)
    if not spellID or not PARTNER_PVP_TRINKET_SPELLS[spellID] then return false end
    local guid = SafeGUID(unit)
    if not guid then return false end

    state.trinketCooldowns = state.trinketCooldowns or {}
    state.trinketCastDedup = state.trinketCastDedup or {}
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local hasCastGUID = castGUID ~= nil and tostring(castGUID) ~= ""
    local dedupeKey = guid .. "|" .. (hasCastGUID
        and ("CAST:" .. tostring(castGUID)) or ("SPELL:" .. tostring(spellID)))
    local prior = state.trinketCastDedup[dedupeKey]
    if prior and (hasCastGUID or now - prior < 0.60) then return true end
    state.trinketCastDedup[dedupeKey] = now

    state.trinketCooldowns[guid] = {
        spellID = spellID,
        startAt = now,
        duration = PARTNER_PVP_TRINKET_COOLDOWN,
        readyAt = now + PARTNER_PVP_TRINKET_COOLDOWN,
        castGUID = castGUID,
    }
    return true
end

local function UpdatePartnerTrinket(frame, unit, state)
    local icon = frame and frame.trinketIcon
    if not icon then return end

    icon.texture:SetTexture(GetPartnerTrinketTexture(unit))
    icon.texture:SetDesaturated(false)

    local guid = SafeGUID(unit)
    local record = guid and state and state.trinketCooldowns and state.trinketCooldowns[guid] or nil
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local remaining = record and ((record.readyAt or 0) - now) or 0
    local active = record ~= nil and remaining > 0
    local signature = record and (tostring(record.startAt) .. ":" .. tostring(record.duration)) or nil

    if active then
        if not icon.cooldownActive or icon.cooldownSignature ~= signature then
            pcall(icon.cooldown.SetCooldown, icon.cooldown, record.startAt, record.duration)
        end
        pcall(icon.cooldown.Show, icon.cooldown)
        icon.cooldownActive = true
        icon.cooldownMode = "numeric"
        icon.cooldownSignature = signature
        icon.timer:SetText(tostring(math.max(1, math.ceil(remaining))))
        icon.timer:Show()
        SetPartnerTrinketBorder(icon, 1.0, 0.36, 0.06, 1)
        icon.status = "PvP stun trinket cooldown active — " .. tostring(math.max(1, math.ceil(remaining))) .. "s remaining"
    else
        if icon.cooldownActive or icon.cooldownMode then pcall(icon.cooldown.Clear, icon.cooldown) end
        pcall(icon.cooldown.Hide, icon.cooldown)
        icon.cooldownActive = false
        icon.cooldownMode = nil
        icon.cooldownSignature = nil
        icon.timer:SetText("READY")
        icon.timer:Show()
        SetPartnerTrinketBorder(icon, 0.24, 0.82, 0.40, 1)
        icon.status = record and "PvP stun trinket ready" or "No stun-trinket use observed; currently shown as ready"
    end
    icon:Show()
end

local function CreatePartnerTrinketIcon(frame)
    local icon = CreateFrame("Frame", nil, frame)
    icon:SetSize(48, 48)
    icon:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -7)
    icon:SetFrameLevel((frame:GetFrameLevel() or 1) + 30)
    icon.texture = icon:CreateTexture(nil, "ARTWORK")
    icon.texture:SetPoint("TOPLEFT", icon, "TOPLEFT", 2, -2)
    icon.texture:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", -2, 2)
    icon.texture:SetTexture(336126)
    icon.cooldown = CreateFrame("Cooldown", nil, icon, "CooldownFrameTemplate")
    icon.cooldown:SetAllPoints(icon)
    if icon.cooldown.SetDrawEdge then icon.cooldown:SetDrawEdge(false) end
    if icon.cooldown.SetDrawBling then icon.cooldown:SetDrawBling(false) end
    icon.borderEdges = {}
    local thickness = 2
    local function Edge(pointA, pointB, width, height)
        local edge = icon:CreateTexture(nil, "OVERLAY")
        edge:SetColorTexture(0.42, 0.48, 0.56, 1)
        edge:SetPoint(pointA, icon, pointA)
        edge:SetPoint(pointB, icon, pointB)
        if width then edge:SetWidth(width) end
        if height then edge:SetHeight(height) end
        icon.borderEdges[#icon.borderEdges + 1] = edge
    end
    Edge("TOPLEFT", "TOPRIGHT", nil, thickness)
    Edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, thickness)
    Edge("TOPLEFT", "BOTTOMLEFT", thickness, nil)
    Edge("TOPRIGHT", "BOTTOMRIGHT", thickness, nil)
    icon.timer = icon:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    icon.timer:SetPoint("CENTER", icon, "CENTER", 0, 0)
    icon.timer:SetFontObject(GameFontNormalSmall)
    icon.timer:SetTextColor(1, 1, 1, 1)
    icon.timer:SetShadowColor(0, 0, 0, 1)
    icon.timer:SetShadowOffset(1, -1)
    icon.timer:SetText("READY")
    icon.status = "Waiting for arena trinket data"
    icon:EnableMouse(true)
    ClearPartnerTrinket({ trinketIcon = icon }, "Waiting for arena trinket data")
    return icon
end

local function ClearArenaPartnerBigDebuff(frame)
    local icon = frame and frame.bigDebuffIcon
    if not icon then return end
    if not icon:IsShown() and not icon.unit and not icon._expirationTime then return end
    RemoveAuraTimerIcon(icon)
    icon._expirationTime = nil
    icon.unit, icon.auraIndex, icon.filter = nil, nil, nil
    icon.spellID, icon.auraName, icon.auraID = nil, nil, nil
    if icon.cooldown then
        pcall(icon.cooldown.Hide, icon.cooldown)
        if type(icon.cooldown.Clear) == "function" then pcall(icon.cooldown.Clear, icon.cooldown) end
    end
    if icon.count then icon.count:SetText("") end
    if icon.timer then icon.timer:SetText("") end
    if icon.glow then icon.glow:Hide() end
    icon:Hide()
end

local function CreateArenaPartnerFrame(state, partnerIndex)
    if state.frame then return state.frame end

    local frame = MakePanel(UIParent, DB.frameWidth + 64, DB.frameHeight + 16, "HIGH")
    frame:SetScale(DB.frameScale)
    frame.unit = "party" .. partnerIndex
    frame.isNameplate = false
    frame.isArenaPartnerFrame = true
    frame.arenaPartnerIndex = partnerIndex + 1
    local positionKey = partnerIndex == 1 and "arenaPartner" or "arenaPartner3"
    local defaultX = partnerIndex == 1 and 26 or (26 + DB.frameWidth + 84)
    ApplySavedPosition(frame, positionKey, "BOTTOMLEFT", "BOTTOMLEFT", defaultX, 70)

    frame.valueOverlay = CreateFrame("Frame", nil, frame)
    frame.valueOverlay:SetAllPoints(frame)
    frame.valueOverlay:EnableMouse(false)
    frame.valueOverlay:SetFrameStrata("HIGH")
    frame.valueOverlay:SetFrameLevel((frame:GetFrameLevel() or 1) + 40)

    frame.portraitBorder = MakeTexture(frame, "BORDER", { 0.18, 0.24, 0.31, 1 })
    frame.portraitBorder:SetSize(44, 44)
    frame.portraitBorder:SetPoint("TOPLEFT", frame, "TOPLEFT", 7, -7)
    frame.portrait = MakeTexture(frame, "ARTWORK")
    frame.portrait:SetPoint("TOPLEFT", frame.portraitBorder, "TOPLEFT", 2, -2)
    frame.portrait:SetPoint("BOTTOMRIGHT", frame.portraitBorder, "BOTTOMRIGHT", -2, 2)

    frame.bigDebuffIcon = CreateAuraIcon(frame, DB.bigDebuffPortraitSize or 44)
    frame.bigDebuffIcon:SetPoint("CENTER", frame.portrait, "CENTER", 0, 0)
    frame.bigDebuffIcon:SetFrameLevel((frame:GetFrameLevel() or 1) + 25)
    frame.bigDebuffIcon:Hide()

    frame.title = MakeText(frame, "GameFontNormalSmall", "TOPLEFT", frame, "TOPLEFT", 57, -8)
    frame.title:SetText(partnerIndex == 1 and "ARENA PARTNER 2" or "ARENA PARTNER 3")
    frame.name = MakeText(frame, "GameFontHighlight", "TOPLEFT", frame, "TOPLEFT", 57, -25)
    frame.name:SetWidth(DB.frameWidth - 115)
    frame.name:SetJustifyH("LEFT")

    frame.health = MakeBar(frame, DB.frameWidth - 74, 15)
    frame.health:SetPoint("TOPLEFT", frame, "TOPLEFT", 57, -42)
    frame.healthValueText = MakeText(frame.valueOverlay, "GameFontHighlightSmall", "CENTER", frame.health, "CENTER", 0, 0)
    frame.healthValueText:SetWidth(DB.frameWidth - 80)
    frame.healthValueText:SetHeight(15)
    frame.healthValueText:SetJustifyH("CENTER")
    SetPartnerFont(frame.healthValueText, 9)

    frame.power = MakeBar(frame, DB.frameWidth - 74, 11)
    frame.power:SetPoint("TOPLEFT", frame.health, "BOTTOMLEFT", 0, -5)
    frame.powerValueText = MakeText(frame.valueOverlay, "GameFontHighlightSmall", "CENTER", frame.power, "CENTER", 0, 0)
    frame.powerValueText:SetWidth(DB.frameWidth - 80)
    frame.powerValueText:SetHeight(11)
    frame.powerValueText:SetJustifyH("CENTER")
    SetPartnerFont(frame.powerValueText, 8)

    frame.trinketIcon = CreatePartnerTrinketIcon(frame)
    frame.trinketLabel = MakeText(frame, "GameFontNormalSmall", "BOTTOM", frame.trinketIcon, "BOTTOM", 0, -13)
    frame.trinketLabel:SetText("STUN TRINKET")
    frame.trinketLabel:SetTextColor(0.82, 0.86, 0.92, 1)
    frame.trinketLabel:SetFontObject(GameFontNormalSmall)

    frame._fwSecureTargetButton = _G.FirestormWaittnbleedUIRuntime.CreateSecureTargetClickLayer(
        frame, "party" .. partnerIndex, 35)
    if frame._fwSecureTargetButton then
        _G.FirestormWaittnbleedUIRuntime.BindSecureTargetTooltip(frame._fwSecureTargetButton, frame)
    end

    SetFrameEditable(frame)
    frame:Hide()
    state.frame = frame
    return frame
end

local function ShowArenaPartnerEditPreview(frame, partnerIndex)
    frame.unit = "party" .. partnerIndex
    frame._fwPartnerUnit = nil
    frame._fwAuraUnit = nil
    frame.title:SetText(partnerIndex == 1 and "ARENA PARTNER 2 — PREVIEW" or "ARENA PARTNER 3 — PREVIEW")
    frame.name:SetText(partnerIndex == 1 and "Second teammate health / mana / BigDebuffs" or "Third teammate health / mana / BigDebuffs")
    frame.name:SetTextColor(0.72, 0.86, 1, 1)
    frame.portrait:SetTexture(UNKNOWN_ICON)
    frame.health:SetMinMaxValues(0, 100)
    frame.health:SetValue(82)
    frame.health:SetStatusBarColor(0.20, 0.72, 0.30, 1)
    frame.power:SetMinMaxValues(0, 100)
    frame.power:SetValue(68)
    frame.power:SetStatusBarColor(0.15, 0.50, 0.90, 1)
    frame.healthValueText:SetText("82k / 100k")
    frame.powerValueText:SetText("68k / 100k")
    ClearArenaPartnerBigDebuff(frame)
    frame.bigDebuffIcon.texture:SetTexture(UNKNOWN_ICON)
    frame.bigDebuffIcon:Show()
    ClearPartnerTrinket(frame, "Preview — arena stun trinket cooldown")
    frame.trinketIcon.texture:SetTexture(336126)
    frame.trinketIcon.texture:SetDesaturated(false)
    frame.trinketIcon.timer:SetText("CD")
    frame.trinketIcon.timer:Show()
    SetPartnerTrinketBorder(frame.trinketIcon, 1.0, 0.36, 0.06, 1)
    frame:Show()
end

local function UpdateArenaPartnerFrameLive(frame, unit, refreshAuras, state)
    -- Unit-token binding is a protected attribute change. Update it as soon as
    -- the current teammate token is known and only out of combat; the secure
    -- button then performs the target action without a taint-prone Lua callback.
    local clickButton = frame._fwSecureTargetButton
    if clickButton then
        local bound = _G.FirestormWaittnbleedUIRuntime.SetSecureUnitTarget(clickButton, unit)
        if type(clickButton.EnableMouse) == "function" then
            pcall(clickButton.EnableMouse, clickButton, bound == true)
        end
    end
    frame.unit = unit
    frame._fwPartnerUnit = unit
    frame.title:SetText(frame.arenaPartnerIndex == 2 and "ARENA PARTNER 2" or "ARENA PARTNER 3")
    SetNameText(frame.name, unit, false)
    ColorNameText(frame.name, unit)
    ColorHealthBar(frame, unit)
    SafeSetUnitPortrait(frame.portrait, unit)

    local r, g, b = GetClassColor(unit)
    if r then
        frame.accent:SetColorTexture(r, g, b, 1)
        frame.sideAccent:SetColorTexture(r, g, b, 1)
    end

    SetBarPercent(frame.health, unit, "UnitHealthPercent")
    SetPartnerResourceText(frame.healthValueText, UnitHealth, UnitHealthMax, unit)

    local powerOK, powerType = SafeCall(UnitPowerType, unit)
    powerType = powerOK and SafeNumber(powerType) or nil
    local powerCurrentOK, powerCurrent
    local powerMaximumOK, powerMaximum
    if powerType ~= nil then
        powerCurrentOK, powerCurrent = SafeCall(UnitPower, unit, powerType)
        powerMaximumOK, powerMaximum = SafeCall(UnitPowerMax, unit, powerType)
    else
        powerCurrentOK, powerCurrent = SafeCall(UnitPower, unit)
        powerMaximumOK, powerMaximum = SafeCall(UnitPowerMax, unit)
    end
    powerCurrent = powerCurrentOK and SafeNumber(powerCurrent) or nil
    powerMaximum = powerMaximumOK and SafeNumber(powerMaximum) or nil
    if powerType ~= nil and powerCurrent ~= nil and powerMaximum ~= nil and powerMaximum > 0 then
        local colors = (PowerBarColor and PowerBarColor[powerType]) or nil
        if colors and colors.r then
            frame.power:SetStatusBarColor(colors.r, colors.g, colors.b, 1)
        else
            frame.power:SetStatusBarColor(0.15, 0.50, 0.90, 1)
        end
        frame.power:SetMinMaxValues(0, powerMaximum)
        frame.power:SetValue(math.max(0, math.min(powerMaximum, powerCurrent)))
        SetPartnerResourceText(frame.powerValueText, UnitPower, UnitPowerMax, unit, powerType)
        frame.power:Show()
        frame.powerValueText:Show()
    else
        frame.power:Hide()
        frame.powerValueText:SetText("")
        frame.powerValueText:Hide()
    end

    UpdatePartnerTrinket(frame, unit, state)
    if refreshAuras then
        local buffs = DB.showBuffs and ScanAuraList(unit, "HELPFUL", false) or {}
        local debuffs = DB.showDebuffs and ScanAuraList(unit, "HARMFUL", false) or {}
        UpdateBigDebuffPortrait(frame, buffs, debuffs)
    end
    frame:Show()
end

local function RefreshArenaPartnerFrame(state, partnerIndex, refreshAuras)
    local frame = state.frame
    if not frame then return end

    if DB.enabled == false or DB.arenaModeEnabled == false
        or _G.FirestormWaittnbleedUIRuntime.mapOpen == true then
        ClearArenaPartnerBigDebuff(frame)
        ClearPartnerTrinket(frame, "Arena Mode disabled or map open")
        frame:Hide()
        return
    end

    if not IsArenaPartnerContext() then
        if editMode then
            ShowArenaPartnerEditPreview(frame, partnerIndex)
        else
            ClearArenaPartnerBigDebuff(frame)
            ClearPartnerTrinket(frame)
            frame:Hide()
        end
        return
    end

    local unit = ResolveArenaPartnerUnit(partnerIndex)
    if not unit then
        if editMode then
            ShowArenaPartnerEditPreview(frame, partnerIndex)
        else
            frame.unit = "party" .. partnerIndex
            frame._fwPartnerUnit = nil
            ClearArenaPartnerBigDebuff(frame)
            ClearPartnerTrinket(frame, "Waiting for teammate " .. tostring(partnerIndex + 1))
            frame:Hide()
        end
        return
    end

    local identityChanged = frame._fwPartnerUnit ~= unit
    UpdateArenaPartnerFrameLive(frame, unit, refreshAuras == true or identityChanged, state)
end

local function InitializeArenaPartnerFrame(state, partnerIndex)
    state.trinketCooldowns = state.trinketCooldowns or {}
    state.trinketCastDedup = state.trinketCastDedup or {}
    CreateArenaPartnerFrame(state, partnerIndex)
    state.refresh = function(refreshAuras)
        RefreshArenaPartnerFrame(state, partnerIndex, refreshAuras)
    end
    if not state.driver then
        state.driver = CreateFrame("Frame")
        for _, event in ipairs({
            "PLAYER_ENTERING_WORLD", "GROUP_ROSTER_UPDATE", "PARTY_MEMBERS_CHANGED",
            "ARENA_OPPONENT_UPDATE", "ARENA_CROWD_CONTROL_SPELL_UPDATE",
            "UNIT_SPELLCAST_SUCCEEDED",
            "WORLD_MAP_OPEN", "WORLD_MAP_CLOSE",
            "UNIT_HEALTH", "UNIT_HEALTH_FREQUENT", "UNIT_MAXHEALTH",
            "UNIT_POWER_UPDATE", "UNIT_POWER_FREQUENT", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER",
            "UNIT_AURA", "UNIT_NAME_UPDATE", "UNIT_FLAGS", "UNIT_FACTION", "UNIT_CONNECTION",
        }) do
            pcall(state.driver.RegisterEvent, state.driver, event)
        end
        state.driver:SetScript("OnEvent", function(_, event, unit, castGUID, spellID)
            local refreshAuras = event == "UNIT_AURA" or event == "GROUP_ROSTER_UPDATE"
                or event == "PARTY_MEMBERS_CHANGED" or event == "ARENA_OPPONENT_UPDATE"
                or event == "PLAYER_ENTERING_WORLD"
            if event:match("^UNIT_") then
                if type(unit) ~= "string" or unit ~= ("party" .. partnerIndex) then return end
                if event == "UNIT_AURA" then refreshAuras = true end
                if event == "UNIT_SPELLCAST_SUCCEEDED" then
                    HandlePartnerTrinketCast(state, partnerIndex, unit, castGUID, spellID)
                end
            end
            if state.refresh then
                Protected("arena partner " .. tostring(partnerIndex + 1) .. " event " .. tostring(event), state.refresh, refreshAuras)
            end
        end)
    end

    if not state.ticker and C_Timer and type(C_Timer.NewTicker) == "function" then
        local auraElapsed = FRAME_AURA_REFRESH
        local ok, ticker = pcall(C_Timer.NewTicker, 0.20, function()
            auraElapsed = auraElapsed + 0.20
            local refreshAuras = auraElapsed >= FRAME_AURA_REFRESH
            if refreshAuras then auraElapsed = 0 end
            if state.refresh then
                Protected("arena partner " .. tostring(partnerIndex + 1) .. " periodic refresh", state.refresh, refreshAuras)
            end
        end)
        if ok then state.ticker = ticker end
    elseif not state.ticker then
        local elapsed = 0
        state.driver:SetScript("OnUpdate", function(_, delta)
            elapsed = elapsed + (delta or 0)
            if elapsed >= 0.20 then
                elapsed = 0
                if state.refresh then
                    Protected("arena partner " .. tostring(partnerIndex + 1) .. " fallback refresh", state.refresh, true)
                end
            end
        end)
    end

    if state.refresh then state.refresh(true) end
end

partnerState.initialize = function() InitializeArenaPartnerFrame(partnerState, 1) end
thirdPartnerState.initialize = function() InitializeArenaPartnerFrame(thirdPartnerState, 2) end
end -- independent arena-partner lexical scope

local function PlaceCompactFrame(frame, point, relativePoint, x, y, width)
    ApplySavedPosition(frame, frame.unit or "compact", point, relativePoint, x, y)
    local simpleParty = IsPartyOrRaidUnit(frame.unit) and DB.partyFrameStyle ~= "full"
    frame:SetWidth(simpleParty and 166 or (width or 184))
    if simpleParty then frame:SetHeight(27) else frame:SetHeight(44) end
    SetFrameEditable(frame)
end

local function RefreshDynamicUnitFrames()
    local wanted = {}

    if DB.showGroupFrames then
        local inRaid = false
        if type(IsInRaid) == "function" then
            local ok, value = SafeCall(IsInRaid)
            inRaid = ok and SafeBoolean(value) == true
        end
        if inRaid then
            if DB.showRaidFrames ~= false then
                local count = 40
                if type(GetNumGroupMembers) == "function" then
                    local ok, value = SafeCall(GetNumGroupMembers)
                    count = math.min(40, math.max(0, ok and SafeNumber(value) or 40))
                end
                for index = 1, count do
                    local unit = "raid" .. index
                    if UnitExistsSafe(unit) then
                        local frame = compactFrames[unit] or CreateCompactUnitFrame(unit, "RAID " .. index)
                        local column = math.floor((index - 1) / 10)
                        local row = (index - 1) % 10
                        PlaceCompactFrame(frame, "TOPLEFT", "TOPLEFT", 18 + column * (DB.partyFrameStyle == "simple" and 174 or 190), -150 - row * (DB.partyFrameStyle == "simple" and 32 or 47), 184)
                        frame.label:SetText("R" .. index)
                        frame._shouldShow = true
                        frame:Show()
                        UpdateUnitWidget(frame, unit, true)
                        wanted[unit] = true
                    end
                end
            end
        else
            local inGroup = false
            if type(IsInGroup) == "function" then
                local ok, value = SafeCall(IsInGroup)
                inGroup = ok and SafeBoolean(value) == true
            end
            if inGroup then
                local count = 4
                if type(GetNumSubgroupMembers) == "function" then
                    local ok, value = SafeCall(GetNumSubgroupMembers)
                    count = math.min(4, math.max(0, ok and SafeNumber(value) or 4))
                end
                for index = 1, count do
                    local unit = "party" .. index
                    if UnitExistsSafe(unit) then
                        local frame = compactFrames[unit] or CreateCompactUnitFrame(unit, "PARTY " .. index)
                        PlaceCompactFrame(frame, "TOPLEFT", "TOPLEFT", 20, -150 - (index - 1) * (DB.partyFrameStyle == "simple" and 32 or 52), 184)
                        frame.label:SetText("P" .. index)
                        frame._shouldShow = true
                        frame:Show()
                        UpdateUnitWidget(frame, unit, true)
                        wanted[unit] = true
                    end
                end
            end
        end
    end

    local arenaIndex = 0
    if DB.showArenaFrames and DB.arenaModeEnabled ~= false then
        for index = 1, 5 do
            local unit = "arena" .. index
            if UnitExistsSafe(unit) then
                arenaIndex = arenaIndex + 1
                local frame = compactFrames[unit] or CreateCompactUnitFrame(unit, "ARENA " .. index)
                PlaceCompactFrame(frame, "TOPRIGHT", "TOPRIGHT", -20, -170 - (arenaIndex - 1) * 52, 184)
                frame.label:SetText("A" .. index)
                frame._shouldShow = true
                frame:Show()
                UpdateUnitWidget(frame, unit, true)
                wanted[unit] = true
            end
        end
    end

    local bossIndex = 0
    if DB.showBossFrames then
        for index = 1, 5 do
            local unit = "boss" .. index
            if UnitExistsSafe(unit) then
                bossIndex = bossIndex + 1
                local frame = compactFrames[unit] or CreateCompactUnitFrame(unit, "BOSS " .. index)
                PlaceCompactFrame(frame, "TOPRIGHT", "TOPRIGHT", -20, -170 - (arenaIndex + bossIndex - 1) * 52, 184)
                frame.label:SetText("B" .. index)
                frame._shouldShow = true
                frame:Show()
                UpdateUnitWidget(frame, unit, true)
                wanted[unit] = true
            end
        end
    end

    for unit, frame in pairs(compactFrames) do
        frame._shouldShow = wanted[unit] == true
        if not wanted[unit] then frame:Hide() end
    end
end

local function CreateNameplateWidget(plate, unit)
    local width = DB.nameplateWidth or 270
    local height = DB.nameplateHeight or 34
    -- This is deliberately an ordinary mouse-transparent frame, not an insecure
    -- TargetUnit button. The invisible-but-shown Blizzard UnitFrame remains below
    -- it and receives the click using the game's native secure nameplate handling.
    local frame = CreateFrame("Frame", nil, plate)
    frame._fwCustomNameplate = true
    frame.secureUnitButton = false
    frame.unit = unit
    frame.boundGUID = SafeGUID(unit)
    if type(frame.EnableMouse) == "function" then frame:EnableMouse(false) end
    frame:SetSize(width, height)
    frame:SetFrameStrata("HIGH")
    local parentLevelOK, parentLevel = SafeCall(plate.GetFrameLevel, plate)
    if parentLevelOK and parentLevel then frame:SetFrameLevel(parentLevel + 10) end
    frame:SetScale(DB.nameplateScale or 1)
    frame.nameplateAnchor = plate
    frame:SetPoint("CENTER", plate, "CENTER", DB.nameplateOffsetX or 0, DB.nameplateOffsetY or 0)
    frame.unit = unit
    frame.isNameplate = true

    -- No large panel: the permanent visual is a class-colored health bar enclosed
    -- by a thick reaction-colored border (friendly green / hostile red).
    frame.bg = MakeTexture(frame, "BACKGROUND", { 0, 0, 0, 0 })
    frame.bg:SetAllPoints(frame)
    local borderSize = 3
    frame.borderTop = MakeTexture(frame, "OVERLAY", { 0.9, 0.2, 0.2, 1 })
    frame.borderTop:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    frame.borderTop:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    frame.borderTop:SetHeight(borderSize)
    frame.borderBottom = MakeTexture(frame, "OVERLAY", { 0.9, 0.2, 0.2, 1 })
    frame.borderBottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    frame.borderBottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    frame.borderBottom:SetHeight(borderSize)
    frame.borderLeft = MakeTexture(frame, "OVERLAY", { 0.9, 0.2, 0.2, 1 })
    frame.borderLeft:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    frame.borderLeft:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    frame.borderLeft:SetWidth(borderSize)
    frame.borderRight = MakeTexture(frame, "OVERLAY", { 0.9, 0.2, 0.2, 1 })
    frame.borderRight:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    frame.borderRight:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    frame.borderRight:SetWidth(borderSize)

    frame.health = MakeBar(frame, width - borderSize * 2, height - borderSize * 2)
    frame.health:SetPoint("CENTER", frame, "CENTER", 0, 0)
    if type(frame.health.EnableMouse) == "function" then frame.health:EnableMouse(false) end

    -- The text overlay is also mouse-transparent so clicking the name itself
    -- reaches the native nameplate UnitFrame beneath this visual.
    frame.nameLayer = CreateFrame("Frame", nil, frame)
    frame.nameLayer:SetAllPoints(frame.health)
    frame.nameLayer:EnableMouse(false)
    frame.nameLayer:SetFrameStrata("HIGH")
    local healthLevelOK, healthLevel = SafeCall(frame.health.GetFrameLevel, frame.health)
    frame.nameLayer:SetFrameLevel((healthLevelOK and healthLevel or frame:GetFrameLevel()) + 8)
    frame.name = MakeText(frame.nameLayer, "GameFontNormalLarge", "CENTER", frame.nameLayer, "CENTER", 0, 0)
    frame.name:SetDrawLayer("OVERLAY", 7)
    frame.name:SetWidth(width - 20)
    frame.name:SetJustifyH("CENTER")
    if type(frame.name.SetJustifyV) == "function" then frame.name:SetJustifyV("MIDDLE") end
    frame.name:SetTextColor(1, 1, 1, 1)
    frame.name:SetShadowColor(0, 0, 0, 1)
    frame.name:SetShadowOffset(1, -1)
    frame.name:SetAlpha(1)
    do
        local ok, fontPath, fontSize = pcall(frame.name.GetFont, frame.name)
        if ok and fontPath then pcall(frame.name.SetFont, frame.name, fontPath, math.max(14, fontSize or 14), "THICKOUTLINE") end
    end
    frame.name:Show()
    frame.nameLayer:Show()
    frame.percent = nil
    frame.level = nil
    frame.power = nil

    -- Nameplate castbar: make it as tall as the healthbar so active casts are
    -- immediately visible. Keep this presentation override local to nameplates;
    -- player/target/party/raid and arena castbars retain their existing sizing.
    frame.castBar = CreateCastBar(frame, width - borderSize * 2, true)
    frame.castBar:SetPoint("TOPLEFT", frame.health, "BOTTOMLEFT", 0, -4)
    local nameplateBarHeight = height - borderSize * 2
    frame.castBar:SetHeight(nameplateBarHeight)

    -- Center a bold, high-contrast spell name inside the thicker castbar.
    -- The spell icon remains outside the left edge so it cannot cover the text.
    if frame.castBar.text then
        frame.castBar.text:ClearAllPoints()
        frame.castBar.text:SetPoint("CENTER", frame.castBar, "CENTER", 0, 0)
        frame.castBar.text:SetWidth(width - borderSize * 2 - 12)
        frame.castBar.text:SetJustifyH("CENTER")
        if type(frame.castBar.text.SetJustifyV) == "function" then
            frame.castBar.text:SetJustifyV("MIDDLE")
        end
        if type(frame.castBar.text.SetWordWrap) == "function" then
            frame.castBar.text:SetWordWrap(false)
        end
        frame.castBar.text:SetTextColor(1, 1, 1, 1)
        frame.castBar.text:SetShadowColor(0, 0, 0, 1)
        frame.castBar.text:SetShadowOffset(1, -1)
        frame.castBar.text:SetDrawLayer("OVERLAY", 7)
        local fontOK, fontPath, fontSize = pcall(frame.castBar.text.GetFont, frame.castBar.text)
        if fontOK and fontPath then
            pcall(frame.castBar.text.SetFont, frame.castBar.text, fontPath,
                math.max(12, fontSize or 12), "THICKOUTLINE")
        end
    end
    if frame.castBar.icon then
        frame.castBar.icon:SetSize(16, 16)
        frame.castBar.icon:ClearAllPoints()
        frame.castBar.icon:SetPoint("RIGHT", frame.castBar, "LEFT", -3, 0)
    end

    frame.ccRow = EnsureAuraRow(frame, "ccRow")
    frame.defRow = EnsureAuraRow(frame, "defRow")
    frame.buffRow = EnsureAuraRow(frame, "buffRow")
    frame.debuffRow = EnsureAuraRow(frame, "debuffRow")
    frame.trackerRow = EnsureAuraRow(frame, "trackerRow")
    frame.drRow = EnsureAuraRow(frame, "drRow")
    frame.drRow:SetPoint("BOTTOM", frame, "TOP", 0, 4)
    frame.trackerRow:SetPoint("BOTTOM", frame.drRow, "TOP", 0, 2)
    frame.debuffRow:SetPoint("RIGHT", frame, "LEFT", -6, 0)
    frame.buffRow:SetPoint("LEFT", frame, "RIGHT", 6, 0)
    frame.debuffRow.nameplateSide = "LEFT"
    frame.buffRow.nameplateSide = "RIGHT"
    frame.debuffRow.anchorFrame = frame
    frame.buffRow.anchorFrame = frame
    frame.ccRow.anchorFrame = frame
    frame.debuffRow.anchorTo = frame.ccRow
    frame.ccRow:Hide()
    frame.defRow:Hide()

    frame.targetMark = MakeText(frame, "GameFontNormalSmall", "TOPRIGHT", frame, "TOPRIGHT", -5, -4)
    frame.targetMark:SetText("TARGET")
    frame.targetMark:SetTextColor(1, 0.78, 0.18, 1)
    frame.targetMark:Hide()
    frame.focusMark = MakeText(frame, "GameFontNormalSmall", "TOPRIGHT", frame, "TOPRIGHT", -5, -4)
    frame.focusMark:SetText("FOCUS")
    frame.focusMark:SetTextColor(0.30, 0.80, 1, 1)
    frame.focusMark:Hide()
    SetFrameEditable(frame)
    return frame
end

local function IsFriendlyUnit(unit)
    if type(UnitIsFriend) == "function" then
        local ok, friendly = SafeCall(UnitIsFriend, "player", unit)
        if ok then
            local result = SafeBoolean(friendly)
            if result ~= nil then return result end
        end
    end
    local ok, reaction = SafeCall(UnitReaction, "player", unit)
    reaction = ok and SafeNumber(reaction) or nil
    if reaction ~= nil then return reaction >= 5 end
    return nil
end

local function IsHostileUnit(unit)
    if type(UnitIsEnemy) == "function" then
        local ok, hostile = SafeCall(UnitIsEnemy, "player", unit)
        if ok then
            local result = SafeBoolean(hostile)
            if result ~= nil then return result end
        end
    end
    local ok, reaction = SafeCall(UnitReaction, "player", unit)
    reaction = ok and SafeNumber(reaction) or nil
    if reaction ~= nil then return reaction < 4 end
    return nil
end

ApplyNameplateTheme = function(widget, unit)
    if not widget then return end
    if widget.isNameplate then
        local liveGUID = SafeGUID(unit)
        local liveEpoch = nameplateEpoch[unit] or 0
        local authorizedGUID = nameplateEventGUID[unit]
        if (widget.boundEpoch ~= nil and widget.boundEpoch ~= liveEpoch)
            or (liveGUID and widget.boundGUID and liveGUID ~= widget.boundGUID)
            or (liveGUID and authorizedGUID and authorizedGUID ~= liveGUID) then
            widget:Hide()
            return
        end
        if liveGUID and not widget.boundGUID then widget.boundGUID = liveGUID end
    end

    local friendly = IsFriendlyUnit(unit)
    local hostile = IsHostileUnit(unit)
    local edgeR, edgeG, edgeB
    if friendly == true then
        edgeR, edgeG, edgeB = 0.12, 0.95, 0.34
    elseif hostile == true then
        edgeR, edgeG, edgeB = 1.00, 0.12, 0.10
    else
        edgeR, edgeG, edgeB = 0.95, 0.68, 0.12
    end

    -- Health fill is set only by ColorHealthBar. Keeping two independent tint
    -- paths caused class-color sections to be overwritten by a brown fallback.

    -- Final identity check after all token-based lookups and immediately before
    -- painting. A nameplateN token can be recycled between event callbacks.
    if widget.isNameplate then
        local finalGUID = SafeGUID(unit)
        local finalEpoch = nameplateEpoch[unit] or 0
        local finalAuthorizedGUID = nameplateEventGUID[unit]
        if (widget.boundEpoch ~= nil and widget.boundEpoch ~= finalEpoch)
            or (finalGUID and widget.boundGUID and finalGUID ~= widget.boundGUID)
            or (finalGUID and finalAuthorizedGUID and finalAuthorizedGUID ~= finalGUID) then
            widget:Hide()
            return
        end
        if finalGUID and not widget.boundGUID then widget.boundGUID = finalGUID end
    end

    for _, border in ipairs({ widget.borderTop, widget.borderBottom, widget.borderLeft, widget.borderRight }) do
        if border then border:SetColorTexture(edgeR, edgeG, edgeB, 1) end
    end
    if widget.health then ColorHealthBar(widget, unit) end
end

local function ShouldShowNameplate(unit)
    if not enabled or not DB.showNameplates then return false end
    if type(unit) ~= "string" or not unit:match("^nameplate%d+$") then return false end
    if not DB.showFriendlyNameplates and IsFriendlyUnit(unit) == true then return false end
    -- The NAME_PLATE_UNIT_ADDED event establishes token validity. UnitExists is
    -- intentionally not used as a gate because its result may be secret.
    return true
end

local function HideNativeNameplateTextRegions(root)
    if not root then return end
    local visited = {}
    local function Visit(frame, depth)
        if not frame or visited[frame] or depth > 10 then return end
        visited[frame] = true
        -- Never recurse into the addon-owned bar: its name and icon counters must
        -- remain visible while all native nameplate text is suppressed.
        local markerOK, isCustom = pcall(function() return frame._fwCustomNameplate end)
        if markerOK and isCustom == true then return end

        local function HideIfFontString(region)
            if not region then return end
            local typeOK, objectType = SafeCall(region.GetObjectType, region)
            if typeOK and objectType == "FontString" then
                pcall(region.SetAlpha, region, 0)
                pcall(region.Hide, region)
            end
        end
        local okRegions = pcall(function()
            local function ProcessRegions(...)
                for index = 1, select("#", ...) do
                    HideIfFontString(select(index, ...))
                end
            end
            ProcessRegions(frame:GetRegions())
        end)
        local okChildren = pcall(function()
            local children = {}
            local function CollectChildren(...)
                for index = 1, select("#", ...) do
                    local child = select(index, ...)
                    if child then children[#children + 1] = child end
                end
            end
            CollectChildren(frame:GetChildren())
            for _, child in ipairs(children) do Visit(child, depth + 1) end
        end)
    end
    Visit(root, 0)
end

local function SetNativeNameplateVisible(plate, visible)
    if not plate then return end
    local unitFrame = SafeField(plate, "UnitFrame")
    if unitFrame then
        -- Do not Hide() or detach the secure Blizzard plate: the custom bar is a
        -- sibling under the nameplate root and relies on that root for positioning.
        -- Alpha zero removes native art while preserving the live unit/hit-test object.
        if type(unitFrame.EnableMouse) == "function" then pcall(unitFrame.EnableMouse, unitFrame, true) end
        if type(unitFrame.SetMouseClickEnabled) == "function" then pcall(unitFrame.SetMouseClickEnabled, unitFrame, true) end
        pcall(unitFrame.SetAlpha, unitFrame, 0)
    end
    -- Some NPC name strings are siblings of UnitFrame under the nameplate root.
    -- Hide every Blizzard-owned FontString in the native subtree, not just UnitFrame.
    -- SetNativeNameplateVisible is called on add and during the visibility reconcile,
    -- so late-created native labels are suppressed as well.
    HideNativeNameplateTextRegions(plate)
end


local function GetNameplateUnitToken(plate)
    local token = SafeString(SafeField(plate, "unitToken"))
        or SafeString(SafeField(plate, "namePlateUnitToken"))
    if token and token:match("^nameplate%d+$") then return token end
    local unitFrame = SafeField(plate, "UnitFrame")
    token = unitFrame and (SafeString(SafeField(unitFrame, "unit"))
        or SafeString(SafeField(unitFrame, "displayedUnit")))
    if token and token:match("^nameplate%d+$") then return token end
    return nil
end

local function ScheduleNameplateAuraRefresh(unit, widget, guid, epoch)
    if not C_Timer or type(C_Timer.After) ~= "function" then return end
    -- On some Firestorm NPC templates the plate token is published before its
    -- C_UnitAuras snapshot. Retry a few short times, guarded by token epoch + GUID,
    -- rather than leaving the first empty snapshot on screen until another aura event.
    for _, delay in ipairs({ 0.14, 0.38, 0.82 }) do
        pcall(C_Timer.After, delay, function()
            Protected("delayed nameplate aura refresh", function()
                if nameplateWidgets[unit] ~= widget then return end
                if (nameplateEpoch[unit] or 0) ~= epoch then return end
                local liveGUID = SafeGUID(unit)
                if guid and liveGUID and liveGUID ~= guid then return end
                local authorizedGUID = nameplateEventGUID[unit]
                if liveGUID and authorizedGUID and liveGUID ~= authorizedGUID then return end
                local shownOK, shown = SafeCall(widget.IsShown, widget)
                if shownOK and shown then RefreshAuraRows(widget, true) end
            end)
        end)
    end
end

local function AddNameplate(unit, expectedGUID, expectedEpoch)
    if not ShouldShowNameplate(unit) or not C_NamePlate or type(C_NamePlate.GetNamePlateForUnit) ~= "function" then
        return
    end
    local liveEpoch = nameplateEpoch[unit] or 0
    if expectedEpoch ~= nil and liveEpoch ~= expectedEpoch then return end

    -- GUIDs are used to prevent recycled-token mixups when available, but they
    -- are not required to create or keep the custom nameplate visible.
    local liveGUID = SafeGUID(unit)
    if expectedGUID and liveGUID and liveGUID ~= expectedGUID then return end
    local authorizedGUID = nameplateEventGUID[unit]
    if liveGUID and authorizedGUID and authorizedGUID ~= liveGUID then return end
    if liveGUID and not authorizedGUID then
        authorizedGUID = liveGUID
        nameplateEventGUID[unit] = liveGUID
    end

    local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
    if not ok or not plate then return end

    local confirmGUID = SafeGUID(unit)
    if liveGUID and confirmGUID and confirmGUID ~= liveGUID then return end
    if expectedGUID and confirmGUID and confirmGUID ~= expectedGUID then return end
    if expectedEpoch ~= nil and (nameplateEpoch[unit] or 0) ~= expectedEpoch then return end

    local bindGUID = confirmGUID or liveGUID or expectedGUID or authorizedGUID
    local existing = nameplateWidgets[unit]
    if existing and existing:GetParent() == plate then
        existing.nameplateAnchor = plate
        existing.unit = unit
        liveEpoch = nameplateEpoch[unit] or 0
        -- A new event generation always resets old occupant visuals even when
        -- the current client cannot expose a GUID for the new occupant yet.
        if existing.boundEpoch ~= liveEpoch or (bindGUID and existing.boundGUID ~= bindGUID) then
            ResetNameplateWidgetForGUID(existing, bindGUID, liveEpoch)
        elseif not existing.boundGUID and bindGUID then
            existing.boundGUID = bindGUID
        end
        existing:Show()
        SetNativeNameplateVisible(plate, true)
        UpdateUnitWidget(existing, unit, true)
        if ApplyNameplateTheme then ApplyNameplateTheme(existing, unit) end
        ScheduleNameplateAuraRefresh(unit, existing, bindGUID, liveEpoch)
        return existing
    end
    if existing then existing:Hide(); nameplateWidgets[unit] = nil end

    local widget = CreateNameplateWidget(plate, unit)
    widget.boundGUID = bindGUID
    widget.boundEpoch = nameplateEpoch[unit] or 0
    nameplateWidgets[unit] = widget
    SetNativeNameplateVisible(plate, true)
    UpdateUnitWidget(widget, unit, true)
    if ApplyNameplateTheme then ApplyNameplateTheme(widget, unit) end
    ScheduleNameplateAuraRefresh(unit, widget, bindGUID, widget.boundEpoch)
    return widget
end

local function RemoveNameplate(unit, expectedGUID, expectedEpoch)
    local widget = nameplateWidgets[unit]
    expectedGUID = expectedGUID or (widget and widget.boundGUID) or nameplateEventGUID[unit]
    local scheduledEpoch = expectedEpoch or nameplateEpoch[unit]
    SafeAfter(0.10, function()
        if scheduledEpoch and nameplateEpoch[unit] ~= scheduledEpoch then return end
        local liveGUID = SafeGUID(unit)
        local plate
        if C_NamePlate and type(C_NamePlate.GetNamePlateForUnit) == "function" then
            local ok, value = pcall(C_NamePlate.GetNamePlateForUnit, unit)
            if ok then plate = value end
        end
        -- If the plate is still attached to this token, the REMOVED callback was
        -- stale/out of order. Preserve it even if UnitGUID is temporarily unreadable.
        if plate then
            if liveGUID then
                nameplateEventGUID[unit] = liveGUID
                local currentWidget = nameplateWidgets[unit]
                if currentWidget and currentWidget.boundGUID and currentWidget.boundGUID ~= liveGUID then
                    currentWidget:Hide()
                    nameplateWidgets[unit] = nil
                end
            end
            Protected("refresh live nameplate after removal race", AddNameplate, unit, liveGUID or expectedGUID, scheduledEpoch)
            return
        end
        local currentWidget = nameplateWidgets[unit]
        if expectedGUID and currentWidget and currentWidget.boundGUID ~= expectedGUID then return end
        if currentWidget then
            currentWidget:Hide()
            if nameplateWidgets[unit] == currentWidget then nameplateWidgets[unit] = nil end
        end
        -- Keep the authorization map aligned with the token's live identity;
        -- never leave the departed player's GUID attached to a recycled token.
        nameplateEventGUID[unit] = liveGUID
        nameplateAuraResolvedGUID[unit] = nil
    end)
end

local function RefreshNameplateAurasForUnitGUID(guid)
    if type(guid) ~= "string" or guid == "" then return end
    for plateUnit, plateWidget in pairs(nameplateWidgets) do
        local plateGUID = SafeGUID(plateUnit)
        local boundGUID = plateWidget and SafeString(plateWidget.boundGUID) or nil
        if (plateGUID == guid or nameplateAuraResolvedGUID[plateUnit] == guid
            or nameplateEventGUID[plateUnit] == guid or boundGUID == guid)
            and plateWidget and plateWidget:IsShown() then
            RefreshAuraRows(plateWidget, true)
        end
    end
end

local function RefreshAllAurasForUnit(unit)
    local widget = compactFrames[unit] or widgetsByUnit[unit]
    if widget then
        local hideGroupAuras = widget.isCompact and IsPartyOrRaidUnit(unit)
            and (DB.partyFrameStyle ~= "full" or DB.showGroupFrameAuras ~= true)
        if hideGroupAuras then
            for _, key in ipairs({ "ccRow", "defRow", "buffRow", "debuffRow", "trackerRow", "drRow" }) do
                if widget[key] then widget[key]:Hide() end
            end
        else
            RefreshAuraRows(widget, false)
        end
    end
    local plateWidget = nameplateWidgets[unit]
    if plateWidget then RefreshAuraRows(plateWidget, true) end
    -- UNIT_AURA can arrive for "target", "mouseover", party/raid aliases or the
    -- nameplate token. Match by GUID so the visible plate is refreshed regardless
    -- of which alias the custom client used for the event.
    local guid = SafeGUID(unit)
    if guid then RefreshNameplateAurasForUnitGUID(guid) end
end

IsEnemyToken = function(unit)
    local ok, value = SafeCall(UnitIsEnemy, "player", unit)
    if ok then
        local result = SafeBoolean(value)
        if result ~= nil then return result end
    end
    ok, value = SafeCall(UnitCanAttack, "player", unit)
    if ok then return SafeBoolean(value) end
    return nil
end

local function DRKeyForAura(aura, spellID)
    local auraID = SafeNumber(SafeField(aura, "auraInstanceID"))
    if auraID then return "A:" .. tostring(auraID), auraID end
    local sourceUnit = SafeString(SafeField(aura, "sourceUnit"))
    local sourceGUID = sourceUnit and SafeGUID(sourceUnit) or "unknown"
    return "S:" .. tostring(spellID) .. ":" .. sourceGUID, nil
end

local function GetDRState(guid, category)
    drStates[guid] = drStates[guid] or {}
    local state = drStates[guid][category]
    if not state then
        state = { count = 0, known = false, active = {}, activeCount = 0, resetAt = nil, currentSpellID = nil }
        drStates[guid][category] = state
    end
    return state
end

local function CountDRAuras(state)
    local count = 0
    for _ in pairs(state.active) do count = count + 1 end
    state.activeCount = count
    return count
end

local function ResetDRIfExpired(state, now)
    if (state.activeCount or 0) == 0 and state.resetAt and now >= state.resetAt then
        state.count = 0
        state.known = true
        state.resetAt = nil
        state.currentSpellID = nil
    end
end

local function AddDRAura(guid, unit, aura, fromSnapshot)
    if not DB.showDR or not aura or IsSecret(aura) then return end
    local spellID = SafeNumber(SafeField(aura, "spellId") or SafeField(aura, "spellID"))
    local categories = spellID and DR_SPELLS[spellID]
    if not spellID or not categories then return end
    if type(categories) == "string" then categories = { categories } end
    local key, auraID = DRKeyForAura(aura, spellID)
    activeDRAuras[guid] = activeDRAuras[guid] or {}
    local active = activeDRAuras[guid]
    local existing = active[key]
    local duration = SafeNumber(SafeField(aura, "duration"))
    local expiration = SafeNumber(SafeField(aura, "expirationTime"))
    if existing then
        existing.duration = duration or existing.duration
        existing.expirationTime = expiration or existing.expirationTime
        return
    end
    active[key] = { key = key, auraID = auraID, spellID = spellID, categories = categories,
        duration = duration, expirationTime = expiration, unit = unit }
    local now = GetTime and GetTime() or 0
    for _, category in ipairs(categories) do
        if category ~= "taunt" and category ~= "knockback" then
            local state = GetDRState(guid, category)
            if fromSnapshot then
                state.known = false
            elseif state.known then
                state.count = math.min((state.count or 0) + 1, 3)
            end
            state.active[key] = true
            state.activeCount = CountDRAuras(state)
            state.currentSpellID = spellID
            state.resetAt = nil
            state.lastAppliedAt = now
        end
    end
end

local function RemoveDRAura(guid, keyOrID)
    local active = activeDRAuras[guid]
    if not active then return end
    local keyText = tostring(keyOrID)
    local key = keyText:match("^[AS]:") and keyText or ("A:" .. keyText)
    local entry = active[key]
    if not entry then
        for candidate, item in pairs(active) do
            if (item.auraID and tostring(item.auraID) == keyText) or candidate == keyText then
                key, entry = candidate, item
                break
            end
        end
    end
    if not entry then return end
    active[key] = nil
    local now = GetTime and GetTime() or 0
    for _, category in ipairs(entry.categories or {}) do
        local state = drStates[guid] and drStates[guid][category]
        if state then
            state.active[key] = nil
            state.activeCount = CountDRAuras(state)
            if state.activeCount == 0 then state.resetAt = now + (DB.drResetSeconds or 16) end
        end
    end
end

ScanDRAuras = function(unit)
    if not DB.showDR or type(unit) ~= "string" then return end
    local guid = SafeGUID(unit)
    if not guid or not guid:match("^Player%-") or IsEnemyToken(unit) ~= true then return end
    local current = {}
    if C_UnitAuras and type(C_UnitAuras.GetAuraDataByIndex) == "function" then
        for index = 1, 80 do
            local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, index, "HARMFUL")
            if not ok or aura == nil then break end
            local spellID = SafeNumber(SafeField(aura, "spellId") or SafeField(aura, "spellID"))
            if spellID and DR_SPELLS[spellID] then
                local key = DRKeyForAura(aura, spellID)
                current[key] = true
                AddDRAura(guid, unit, aura, true)
            end
        end
    end
    local previous = activeDRAuras[guid]
    if previous then
        local stale = {}
        for key in pairs(previous) do if not current[key] then stale[#stale + 1] = key end end
        for _, key in ipairs(stale) do RemoveDRAura(guid, key) end
    end
end

local function HandleDRUnitAura(unit, updateInfo)
    if not DB.showDR or type(unit) ~= "string" then return end
    local guid = SafeGUID(unit)
    if not guid or not guid:match("^Player%-") or IsEnemyToken(unit) ~= true then return end
    if type(updateInfo) ~= "table" or SafeBoolean(SafeField(updateInfo, "isFullUpdate")) == true then
        ScanDRAuras(unit)
        return
    end
    local added = SafeField(updateInfo, "addedAuras")
    if type(added) == "table" then
        for _, aura in ipairs(added) do AddDRAura(guid, unit, aura, false) end
    end
    local updated = SafeField(updateInfo, "updatedAuraInstanceIDs")
    if type(updated) == "table" and C_UnitAuras and type(C_UnitAuras.GetAuraDataByAuraInstanceID) == "function" then
        for _, auraID in ipairs(updated) do
            local ok, aura = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID, unit, auraID)
            if ok and aura then AddDRAura(guid, unit, aura, false) end
        end
    end
    local removed = SafeField(updateInfo, "removedAuraInstanceIDs")
    if type(removed) == "table" then
        for _, auraID in ipairs(removed) do RemoveDRAura(guid, auraID) end
    end
end

RefreshDRRow = function(widget)
    if not widget or not widget.drRow or not widget.unit then return end
    if not DB.showDR then widget.drRow:Hide(); return end
    local guid = SafeGUID(widget.unit)
    local categories = guid and drStates[guid]
    if not categories then widget.drRow:Hide(); return end
    local now = GetTime and GetTime() or 0
    local items = {}
    for _, category in ipairs(DR_CATEGORY_ORDER) do
        local state = categories[category]
        if state then
            state.activeCount = CountDRAuras(state)
            ResetDRIfExpired(state, now)
            local remaining = nil
            if state.resetAt and state.resetAt > now then remaining = state.resetAt - now end
            if state.activeCount > 0 or remaining then
                local label, color
                if not state.known then label, color = "", { 0.66, 0.70, 0.76 }
                elseif state.count <= 0 then label, color = "100", { 0.20, 0.88, 0.38 }
                elseif state.count == 1 then label, color = "50", { 0.98, 0.79, 0.20 }
                elseif state.count == 2 then label, color = "25", { 1, 0.43, 0.12 }
                else label, color = "IMM", { 1, 0.18, 0.18 } end
                items[#items + 1] = { category = category, spellID = state.currentSpellID or DR_CATEGORY_ICONS[category],
                    label = label, color = color, remaining = remaining, resetAt = state.resetAt }
            end
        end
    end
    local shown = math.min(#items, 6)
    local size, gap = widget.isNameplate and 16 or 18, 2
    for index = 1, shown do
        local item = items[index]
        local icon = widget.drRow.icons[index]
        if not icon then icon = CreateTrackerIcon(widget.drRow, size); widget.drRow.icons[index] = icon end
        icon:SetSize(size, size)
        icon:ClearAllPoints()
        icon:SetPoint("LEFT", widget.drRow, "LEFT", (index - 1) * (size + gap), 0)
        local categoryKey = tostring(item.category):lower()
        local customTexture
        local sharedBridge = _G.FirestormWaittnbleedTrackerBridge
        if sharedBridge and type(sharedBridge.GetDRCategoryIcon) == "function" then
            local ok, value = pcall(sharedBridge.GetDRCategoryIcon, item.category, nil, false)
            if ok then customTexture = value end
        end
        customTexture = customTexture
            or ResolveCustomIconEntry(DB.drCategoryIcons and DB.drCategoryIcons[categoryKey])
            or ResolveCustomIconEntry(DB.customIcons["DR:" .. categoryKey])
            or ResolveCustomIconEntry(DB.customIcons["DR_CATEGORY:" .. categoryKey])
            or ResolveCustomIconEntry(DB.customIcons[categoryKey])
        if customTexture == nil and item.spellID then
            customTexture = ResolveCustomIconEntry(DB.customIcons["DR:" .. tostring(item.spellID)])
        end
        icon.texture:SetTexture(customTexture or GetSpellTextureSafe(item.spellID))
        icon.spellID = item.spellID
        icon.tooltipText = DR_CATEGORY_LABELS[item.category] .. " DR: next " .. item.label .. "%"
        if item.resetAt then icon.tooltipText = icon.tooltipText .. " | resets in " .. math.ceil(item.remaining or 0) .. "s" end
        icon.border:SetColorTexture(item.color[1], item.color[2], item.color[3], 1)
        icon.count:SetText(item.label or "")
        if item.label and item.label ~= "" then icon.count:Show() else icon.count:Hide() end
        if item.remaining and item.remaining > 0 and type(icon.cooldown.SetCooldown) == "function" then
            local duration = DB.drResetSeconds or 16
            pcall(icon.cooldown.SetCooldown, icon.cooldown, item.resetAt - duration, duration)
            icon.cooldown:Show()
        else
            icon.cooldown:Hide()
        end
        icon:Show()
    end
    for index = shown + 1, #widget.drRow.icons do widget.drRow.icons[index]:Hide() end
    if shown > 0 then widget.drRow:SetSize(shown * size + (shown - 1) * gap, size); widget.drRow:Show()
    else widget.drRow:Hide() end
end

local function HandlePlayerCast(unit, castGUID, spellID)
    if (not DB.showEnemyCooldowns and not DB.showFriendlyCooldowns) or type(unit) ~= "string" then return end
    spellID = SafeNumber(spellID)
    local duration = spellID and ENEMY_COOLDOWN_SECONDS[spellID]
    if not duration then return end
    local guid = SafeGUID(unit)
    if not guid or not guid:match("^Player%-") then return end
    local enemy = IsEnemyToken(unit)
    local friendOK, friendValue = SafeCall(UnitIsFriend, "player", unit)
    local friendly = friendOK and SafeBoolean(friendValue) == true
    if enemy == true and not DB.showEnemyCooldowns then return end
    if friendly and not DB.showFriendlyCooldowns then return end
    if enemy ~= true and not friendly then return end

    local now = GetTime and GetTime() or 0
    trackedCooldowns[guid] = trackedCooldowns[guid] or {}
    trackedCooldowns[guid][spellID] = {
        spellID = spellID, startAt = now, duration = duration,
        readyAt = now + duration, castGUID = castGUID, friendly = friendly,
    }
end

local combatAlertSerial = 0
local function ShowCombatAlert(message, spellID, color)
    if not DB.showCombatAlerts or not combatAlertPanel then return end
    combatAlertPanel.icon.texture:SetTexture(GetSpellTextureSafe(spellID))
    combatAlertPanel.icon.spellID = spellID
    combatAlertPanel.label:SetText(message or "IMPORTANT ENEMY SPELL")
    local c = color or { 1, 0.68, 0.16 }
    combatAlertPanel.accent:SetColorTexture(c[1], c[2], c[3], 1)
    combatAlertPanel:Show()
    combatAlertSerial = combatAlertSerial + 1
    local serial = combatAlertSerial
    combatAlertExpires = (GetTime and GetTime() or 0) + 3.0
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(3.05, function()
            if serial == combatAlertSerial and not editMode and combatAlertPanel then
                combatAlertPanel:Hide()
                combatAlertExpires = 0
            end
        end)
    end
end

local function HandleCombatLog()
    if type(CombatLogGetCurrentEventInfo) ~= "function" then return end
    local _, subevent, _, sourceGUID, sourceName, _, _, destGUID, destName, _, _, spellID, spellName, _, interruptedSpellID = CombatLogGetCurrentEventInfo()
    sourceGUID, sourceName = SafeString(sourceGUID), SafeString(sourceName)
    destGUID, destName = SafeString(destGUID), SafeString(destName)
    spellID = SafeNumber(spellID)
    spellName = SafeString(spellName)
    interruptedSpellID = SafeNumber(interruptedSpellID)
    local now = GetTime and GetTime() or 0

    if subevent == "SPELL_INTERRUPT" and DB.showInterrupts then
        local lockout = spellID and INTERRUPT_LOCKOUTS[spellID] or 3
        if destGUID then
            interruptStates[destGUID] = { spellID = spellID or 1766, startAt = now, duration = lockout, readyAt = now + lockout,
                sourceName = sourceName, destName = destName, interruptedSpellID = interruptedSpellID }
        end
    end

    if (subevent == "SPELL_AURA_APPLIED" or subevent == "SPELL_AURA_REFRESH" or subevent == "SPELL_CAST_SUCCESS")
        and spellID and (PVP_DEFENSIVE_AURAS[spellID] or IMPORTANT_OFFENSIVES[spellID]) then
        local isImportantEnemyCast = false
        for unit, widget in pairs(nameplateWidgets) do
            if widget and SafeGUID(unit) == sourceGUID and IsEnemyToken(unit) == true then
                isImportantEnemyCast = true
                break
            end
        end
        if not isImportantEnemyCast then
            for unit, widget in pairs(widgetsByUnit) do
                if widget and SafeGUID(unit) == sourceGUID and IsEnemyToken(unit) == true then
                    isImportantEnemyCast = true
                    break
                end
            end
        end
        if isImportantEnemyCast then
            local label = sourceName or "Enemy"
            label = label .. " used " .. (spellName or ("Spell " .. spellID))
            ShowCombatAlert(label, spellID, PVP_DEFENSIVE_AURAS[spellID] and { 1, 0.72, 0.20 } or { 0.95, 0.30, 0.24 })
        end
    end
end

local function RefreshFriendlyCCAlerts()
    if not ccAlertPanel then return end
    if not DB.showCCAlerts or not enabled then
        if editMode then
            ccAlertPanel.label:SetText("FRIENDLY CC ALERT PREVIEW")
            ccAlertPanel:Show()
        else
            ccAlertPanel:Hide()
        end
        return
    end
    local units = { "player" }
    local inRaid = false
    if type(IsInRaid) == "function" then
        local ok, value = SafeCall(IsInRaid)
        inRaid = ok and SafeBoolean(value) == true
    end
    if inRaid then
        local count = 40
        if type(GetNumGroupMembers) == "function" then
            local ok, value = SafeCall(GetNumGroupMembers)
            count = math.min(40, math.max(0, ok and SafeNumber(value) or 40))
        end
        for index = 1, count do units[#units + 1] = "raid" .. index end
    else
        for index = 1, 4 do units[#units + 1] = "party" .. index end
    end
    local active = {}
    local healerCount = 0
    local mode = DB.allyCCMode == "all" and "all" or "healers"
    for _, unit in ipairs(units) do
        if UnitExistsSafe(unit) then
            local roleOK, role = SafeCall(UnitGroupRolesAssigned, unit)
            local isHealer = roleOK and role == "HEALER"
            if mode == "all" or isHealer then
                local auras = ScanAuraList(unit, "HARMFUL")
                for _, item in ipairs(auras) do
                    if item.category == "CC" then
                        item.unit = unit
                        item.priority = tonumber(item.priority) or 0
                        if isHealer then
                            item.healer = true
                            item.important = true
                            item.priority = -100
                            healerCount = healerCount + 1
                        end
                        active[#active + 1] = item
                    end
                end
            end
        end
    end
    table.sort(active, function(a, b)
        if a.priority ~= b.priority then return a.priority < b.priority end
        return (a.index or 0) < (b.index or 0)
    end)
    local count = #active
    if mode == "healers" then
        ccAlertPanel.label:SetText(count > 0 and ("HEALER CC  •  " .. count) or "HEALER CC")
    else
        ccAlertPanel.label:SetText(count > 0 and ("ALLY CROWD CONTROL  •  " .. count) or "ALLY CROWD CONTROL")
    end
    RenderAuraRow(ccAlertPanel.row, active, "player", "HARMFUL", 8, DB.importantAuraSize, false)
    if count > 0 or editMode then ccAlertPanel:Show() else ccAlertPanel:Hide() end
end

SetNameplatePreviewEditable = function()
    if not nameplatePreview then return end
    nameplatePreview.isNameplatePreview = true
    SetFrameEditable(nameplatePreview)
    if editMode then nameplatePreview:Show() else nameplatePreview:Hide() end
end

local function CreateNameplatePreview()
    if nameplatePreview then return end
    nameplatePreview = MakePanel(UIParent, DB.nameplateWidth, DB.nameplateHeight, "DIALOG")
    nameplatePreview:SetPoint("CENTER", UIParent, "CENTER", DB.nameplateOffsetX or 0, DB.nameplateOffsetY or 0)
    nameplatePreview.isNameplatePreview = true
    nameplatePreview.name = MakeText(nameplatePreview, "GameFontHighlightSmall", "TOPLEFT", nameplatePreview, "TOPLEFT", 7, -6)
    nameplatePreview.name:SetText("NAMEPLATE PREVIEW  •  DRAG TO SHIFT ALL PLATES")
    nameplatePreview.name:SetWidth(DB.nameplateWidth - 64)
    nameplatePreview.percent = MakeText(nameplatePreview, "GameFontHighlightSmall", "TOPRIGHT", nameplatePreview, "TOPRIGHT", -7, -6)
    nameplatePreview.percent:SetText("100%")
    nameplatePreview.health = MakeBar(nameplatePreview, DB.nameplateWidth - 14, 12)
    nameplatePreview.health:SetPoint("TOPLEFT", nameplatePreview, "TOPLEFT", 7, -22)
    nameplatePreview.health:SetStatusBarColor(0.20, 0.70, 0.42, 1)
    nameplatePreview.health:SetMinMaxValues(0, 100)
    nameplatePreview.health:SetValue(76)
    nameplatePreview.cast = MakeBar(nameplatePreview, DB.nameplateWidth - 14, 8)
    nameplatePreview.cast:SetPoint("TOPLEFT", nameplatePreview.health, "BOTTOMLEFT", 0, -4)
    nameplatePreview.cast:SetStatusBarColor(0.95, 0.68, 0.16, 1)
    nameplatePreview.cast:SetMinMaxValues(0, 100)
    nameplatePreview.cast:SetValue(42)
    nameplatePreview.cast:Show()
    nameplatePreview:Hide()
end

local function CreateTrackerPanels()
    CreateNameplatePreview()
    if not ccAlertPanel then
        ccAlertPanel = MakePanel(UIParent, 260, 52, "DIALOG")
        ApplySavedPosition(ccAlertPanel, "ccAlertPanel", "TOP", "TOP", 0, -48)
        ccAlertPanel.label = MakeText(ccAlertPanel, "GameFontNormalSmall", "TOPLEFT", ccAlertPanel, "TOPLEFT", 8, -7)
        ccAlertPanel.label:SetTextColor(1, 0.42, 0.35, 1)
        ccAlertPanel.row = EnsureAuraRow(ccAlertPanel, "row")
        ccAlertPanel.row:SetPoint("BOTTOMLEFT", ccAlertPanel, "BOTTOMLEFT", 8, 5)
        SetFrameEditable(ccAlertPanel)
    end
    if not combatAlertPanel then
        combatAlertPanel = MakePanel(UIParent, 310, 42, "DIALOG")
        ApplySavedPosition(combatAlertPanel, "combatAlertPanel", "TOP", "TOP", 0, -108)
        combatAlertPanel.icon = CreateTrackerIcon(combatAlertPanel, 30)
        combatAlertPanel.icon:SetPoint("LEFT", combatAlertPanel, "LEFT", 6, 0)
        combatAlertPanel.label = MakeText(combatAlertPanel, "GameFontHighlight", "LEFT", combatAlertPanel, "LEFT", 44, 0)
        combatAlertPanel.label:SetWidth(255)
        combatAlertPanel.label:SetJustifyH("LEFT")
        combatAlertPanel:Hide()
        SetFrameEditable(combatAlertPanel)
    end
end

local function MakeEditButton(parent, text, width, onClick)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width, 22)
    button.bg = MakeTexture(button, "BACKGROUND", { 0.10, 0.15, 0.22, 1 })
    button.bg:SetAllPoints(button)
    button.border = MakeTexture(button, "BORDER", { 0.28, 0.40, 0.54, 1 })
    button.border:SetPoint("TOPLEFT", button, "TOPLEFT", -1, 1)
    button.border:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 1, -1)
    button.text = MakeText(button, "GameFontNormalSmall", "CENTER", button, "CENTER", 0, 0)
    button.text:SetText(text)
    button:SetScript("OnClick", onClick)
    button:SetScript("OnEnter", function(self) self.bg:SetColorTexture(0.16, 0.26, 0.38, 1) end)
    button:SetScript("OnLeave", function(self) self.bg:SetColorTexture(0.10, 0.15, 0.22, 1) end)
    return button
end

local function CreateEditPanel()
    if editPanel then return end
    editPanel = MakePanel(UIParent, 430, 62, "DIALOG")
    ApplySavedPosition(editPanel, "editPanel", "TOP", "TOP", 0, -18)
    SetFrameEditable(editPanel)
    editPanel.label = MakeText(editPanel, "GameFontNormalSmall", "TOPLEFT", editPanel, "TOPLEFT", 9, -7)
    editPanel.label:SetText("FWPF EDIT MODE  •  Drag frames; drag the center preview to shift all nameplates")
    editPanel.label:SetTextColor(0.42, 0.82, 1, 1)
    editPanel.lock = MakeEditButton(editPanel, "LOCK UI", 82, function() SetEditMode(false) end)
    editPanel.lock:SetPoint("BOTTOMLEFT", editPanel, "BOTTOMLEFT", 9, 7)
    editPanel.reset = MakeEditButton(editPanel, "RESET POSITIONS", 116, function()
        ResetAllSavedPositions()
        print("FWPF positions reset in place. Current cooldown/DR observations were preserved.")
    end)
    editPanel.reset:SetPoint("LEFT", editPanel.lock, "RIGHT", 7, 0)
    editPanel:Hide()
end

local function ApplyNativeUnitFrameSetting()
    local frames = { PlayerFrame, TargetFrame, FocusFrame, PartyFrame, CompactPartyFrame,
        CompactRaidFrameContainer, BossTargetFrameContainer, PetFrame,
        ArenaEnemyFrame1, ArenaEnemyFrame2, ArenaEnemyFrame3, ArenaEnemyFrame4, ArenaEnemyFrame5 }
    for _, frame in pairs(frames) do
        if frame then
            if nativeFrameAlpha[frame] == nil then
                local ok, alpha = SafeCall(frame.GetAlpha, frame)
                nativeFrameAlpha[frame] = ok and SafeNumber(alpha) or 1
            end
            pcall(frame.SetAlpha, frame, 0)
        end
    end
end

local function ApplyNativePlateSetting()
    if C_NamePlate and type(C_NamePlate.GetNamePlates) == "function" then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        if ok and type(plates) == "table" then
            for _, plate in ipairs(plates) do
                SetNativeNameplateVisible(plate, true)
            end
        end
    end
    -- Also cover any plate already associated with our own widget if this client
    -- does not include it in GetNamePlates() during a transition frame.
    for unit in pairs(nameplateWidgets) do
        if C_NamePlate and type(C_NamePlate.GetNamePlateForUnit) == "function" then
            local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
            if ok and plate then SetNativeNameplateVisible(plate, true) end
        end
    end
end

local function ApplyVisibility()
    enabled = DB.enabled ~= false
    local uiVisible = enabled and not _G.FirestormWaittnbleedUIRuntime.mapOpen
    for _, widget in pairs(primaryFrames) do
        if uiVisible then widget:Show() else widget:Hide() end
    end
    for _, widget in pairs(compactFrames) do
        if uiVisible then
            if widget._shouldShow then widget:Show() end
        else
            widget:Hide()
        end
    end
    for _, widget in pairs(nameplateWidgets) do
        if uiVisible then widget:Show() else widget:Hide() end
    end
    local partnerState = _G.FirestormWaittnbleedUIRuntime.arenaPartner
    if not uiVisible and partnerState.frame then partnerState.frame:Hide() end
    if type(partnerState.refresh) == "function" then
        Protected("arena partner visibility refresh", partnerState.refresh, false)
    end
    local thirdPartnerState = _G.FirestormWaittnbleedUIRuntime.arenaPartner3
    if not uiVisible and thirdPartnerState.frame then thirdPartnerState.frame:Hide() end
    if type(thirdPartnerState.refresh) == "function" then
        Protected("third arena partner visibility refresh", thirdPartnerState.refresh, false)
    end
    if nameplatePreview then
        if uiVisible and editMode then nameplatePreview:Show() else nameplatePreview:Hide() end
    end
    if not uiVisible then
        if editPanel then editPanel:Hide() end
        if nameplatePreview then nameplatePreview:Hide() end
        if ccAlertPanel then ccAlertPanel:Hide() end
        if combatAlertPanel then combatAlertPanel:Hide() end
    elseif editPanel and editMode then
        editPanel:Show()
    end

    local config = _G.FirestormWaittnbleedConfigFrame
    if _G.FirestormWaittnbleedUIRuntime.mapOpen then
        if config then pcall(config.Hide, config) end
    elseif _G.FirestormWaittnbleedUIRuntime.savedVisibility and config then
        if _G.FirestormWaittnbleedUIRuntime.savedVisibility.config then
            pcall(config.Show, config)
            if config.Raise then pcall(config.Raise, config) end
        end
    end

    ApplyNativeUnitFrameSetting()
    ApplyNativePlateSetting()
    if uiVisible and C_NamePlate and type(C_NamePlate.GetNamePlates) == "function" then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        if ok and type(plates) == "table" then
            for _, plate in ipairs(plates) do
                local unit = GetNameplateUnitToken(plate)
                if unit then
                    local liveGUID = SafeGUID(unit)
                    if liveGUID and not nameplateEventGUID[unit] then nameplateEventGUID[unit] = liveGUID end
                    SetNativeNameplateVisible(plate, true)
                    AddNameplate(unit, liveGUID, nameplateEpoch[unit] or 0)
                end
            end
        end
    end
end

_G.FirestormWaittnbleedUIRuntime.SetMapOpen = function(open)
    open = open == true
    if _G.FirestormWaittnbleedUIRuntime.mapOpen == open then return end
    if open then
        local function IsShown(frame)
            if not frame or type(frame.IsShown) ~= "function" then return false end
            local ok, value = pcall(frame.IsShown, frame)
            return ok and value == true
        end
        local config = _G.FirestormWaittnbleedConfigFrame
        _G.FirestormWaittnbleedUIRuntime.savedVisibility = {
            editPanel = IsShown(editPanel),
            nameplatePreview = IsShown(nameplatePreview),
            ccAlertPanel = IsShown(ccAlertPanel),
            combatAlertPanel = IsShown(combatAlertPanel),
            config = IsShown(config),
        }
        _G.FirestormWaittnbleedUIRuntime.mapOpen = true
        ApplyVisibility()
    else
        _G.FirestormWaittnbleedUIRuntime.mapOpen = false
        ApplyVisibility()
        local saved = _G.FirestormWaittnbleedUIRuntime.savedVisibility
        if saved then
            if editPanel then editPanel:SetShown(saved.editPanel == true) end
            if nameplatePreview then nameplatePreview:SetShown(saved.nameplatePreview == true and editMode) end
            if ccAlertPanel then ccAlertPanel:SetShown(saved.ccAlertPanel == true) end
            if combatAlertPanel then
                local stillActive = combatAlertExpires > ((GetTime and GetTime()) or 0)
                combatAlertPanel:SetShown(saved.combatAlertPanel == true and stillActive)
            end
            _G.FirestormWaittnbleedUIRuntime.savedVisibility = nil
        end
        if UpdateAllWidgets then Protected("map close UI refresh", UpdateAllWidgets, true) end
    end
    -- MY DR is deliberately implemented in an independent module and is not
    -- part of ApplyVisibility's normal frame tables. Synchronize its presentation
    -- with the world map without hiding the frame: its OnUpdate loop also advances
    -- DR reset deadlines, so keep it running while fully transparent/noninteractive.
    local selfDRFrame = _G.FirestormWaittnbleedSelfDRFrame
    if selfDRFrame then
        if type(selfDRFrame._fwSetMapHidden) == "function" then
            pcall(selfDRFrame._fwSetMapHidden, open)
        else
            pcall(selfDRFrame.SetAlpha, selfDRFrame, open and 0 or 1)
            pcall(selfDRFrame.EnableMouse, selfDRFrame, not open)
        end
    end

    if FirestormWaittnbleedTrackerBridge and FirestormWaittnbleedTrackerBridge.Refresh then
        pcall(FirestormWaittnbleedTrackerBridge.Refresh)
    end
end

_G.FirestormWaittnbleedUIRuntime.InstallMapHooks = function()
    local map = _G.WorldMapFrame
    if not map then return false end
    if not map._fwWaittnbleedVisibilityHooked and type(map.HookScript) == "function" then
        map:HookScript("OnShow", function() _G.FirestormWaittnbleedUIRuntime.SetMapOpen(true) end)
        map:HookScript("OnHide", function() _G.FirestormWaittnbleedUIRuntime.SetMapOpen(false) end)
        map._fwWaittnbleedVisibilityHooked = true
    end
    if type(map.IsShown) == "function" then
        local ok, shown = pcall(map.IsShown, map)
        if ok then _G.FirestormWaittnbleedUIRuntime.SetMapOpen(shown == true) end
    end
    return true
end

local function HandleUnitAura(unit, updateInfo)
    if type(unit) ~= "string" then return end
    local npcAffectedGUIDs = UpdateNPCAuraStateFromEvent(unit, updateInfo)
    local auraGUID = UpdateNameplateAuraEventCache(unit, updateInfo)
    _G.FirestormWaittnbleedUIRuntime.HandleEnemyCastStoppingAura(unit, updateInfo)
    RefreshAllAurasForUnit(unit)
    if auraGUID then RefreshNameplateAurasForUnitGUID(auraGUID) end
    for affectedGUID in pairs(npcAffectedGUIDs or {}) do
        RefreshNameplateAurasForUnitGUID(affectedGUID)
    end
end

local function OnEvent(_, event, ...)
    if event == "COMBAT_LOG_EVENT_UNFILTERED" then
        Protected("successful interrupt combat log", _G.FirestormWaittnbleedUIRuntime.HandleInterruptCombatLog)
    elseif event == "PLAYER_LOGIN" then
        EnsureNameplateVisibilityCVars()
        _G.FirestormWaittnbleedUIRuntime.InstallMapHooks()
        if C_Timer and type(C_Timer.After) == "function" then
            pcall(C_Timer.After, 0.5, _G.FirestormWaittnbleedUIRuntime.InstallMapHooks)
        end
    elseif event == "WORLD_MAP_OPEN" then
        _G.FirestormWaittnbleedUIRuntime.SetMapOpen(true)
    elseif event == "WORLD_MAP_CLOSE" then
        _G.FirestormWaittnbleedUIRuntime.SetMapOpen(false)
    elseif event == "CVAR_UPDATE" then
        local changedCVar = ...
        if type(changedCVar) == "string" and REQUIRED_NAMEPLATE_CVARS_LOWER[changedCVar:lower()] then
            EnsureNameplateVisibilityCVars()
        end
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        local unit = ...
        if type(unit) == "string" and unit:match("^nameplate%d+$") then
            nameplateEpoch[unit] = (nameplateEpoch[unit] or 0) + 1
            nameplateAuraResolvedGUID[unit] = nil
            local epoch = nameplateEpoch[unit]
            local eventGUID = SafeGUID(unit)
            nameplateEventGUID[unit] = eventGUID
            local function TryBindNameplate(attempt)
                SafeAfter(attempt == 1 and 0.04 or 0.10, function()
                    if nameplateEpoch[unit] ~= epoch then return end
                    local liveGUID = SafeGUID(unit)
                    if eventGUID and liveGUID and liveGUID ~= eventGUID then return end
                    if liveGUID then
                        eventGUID = liveGUID
                        nameplateEventGUID[unit] = liveGUID
                    end
                    -- Crucial 1.11 change: bind the custom bar/name immediately even
                    -- when UnitGUID is unavailable. Retry later to attach GUID state
                    -- for tracker identity and token-reuse protection.
                    Protected("nameplate added", AddNameplate, unit, liveGUID or eventGUID, epoch)
                    if not liveGUID and attempt < 4 then TryBindNameplate(attempt + 1) end
                end)
            end
            TryBindNameplate(1)
        end
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        local unit = ...
        if type(unit) == "string" then
            local oldWidget = nameplateWidgets[unit]
            local expectedGUID = (oldWidget and oldWidget.boundGUID) or nameplateEventGUID[unit]
            local epoch = nameplateEpoch[unit] or 0
            RemoveNameplate(unit, expectedGUID, epoch)
        end
    elseif event == "UNIT_AURA" then
        local unit, updateInfo = ...
        Protected("unit aura update", HandleUnitAura, unit, updateInfo)
        if unit == "player" then
            if primaryFrames.player then
                Protected("player charged combo-point refresh", UpdateComboPoints, primaryFrames.player, "player")
            end
            if type(playerBuffBarState.refresh) == "function" then
                Protected("player important buff aura refresh", playerBuffBarState.refresh)
            end
        end
        if ccAlertPanel then Protected("friendly CC refresh", RefreshFriendlyCCAlerts) end
    elseif event == "UNIT_HEALTH" or event == "UNIT_HEALTH_FREQUENT" or event == "UNIT_MAXHEALTH"
        or event == "UNIT_FLAGS" or event == "UNIT_FACTION" or event == "UNIT_CONNECTION"
        or event == "UNIT_NAME_UPDATE" or event == "UNIT_MODEL_CHANGED"
        or event == "UNIT_POWER_FREQUENT" or event == "UNIT_POWER_UPDATE"
        or event == "UNIT_MAXPOWER" or event == "UNIT_DISPLAYPOWER" or event == "UNIT_COMBO_POINTS" then
        local unit = ...
        local widget = widgetsByUnit[unit] or nameplateWidgets[unit]
        if widget then Protected("unit resource refresh", UpdateUnitWidget, widget, unit, false) end
        if unit == "player" and primaryFrames.player then UpdateComboPoints(primaryFrames.player, "player") end
    elseif event == "PLAYER_TALENT_UPDATE" or event == "PLAYER_SPECIALIZATION_CHANGED"
        or event == "ACTIVE_TALENT_GROUP_CHANGED" or event == "TRAIT_CONFIG_UPDATED"
        or event == "TRAIT_CONFIG_LIST_UPDATED" or event == "PLAYER_PVP_TALENT_UPDATE" then
        if primaryFrames.player then
            Protected("player combo-point talent refresh", UpdateComboPoints, primaryFrames.player, "player")
        end
    elseif event == "UNIT_SPELLCAST_INTERRUPTED" then
        local unit, castGUID, interruptedSpellID = ...
        _G.FirestormWaittnbleedUIRuntime.HandleUnitSpellcastInterrupted(unit, castGUID, interruptedSpellID)
    elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START"
        or event == "UNIT_SPELLCAST_EMPOWER_START" then
        local unit, castGUID, spellID = ...
        local kind = event == "UNIT_SPELLCAST_CHANNEL_START" and "channel"
            or (event == "UNIT_SPELLCAST_EMPOWER_START" and "empower" or "cast")
        _G.FirestormWaittnbleedUIRuntime.ResumeNameplateCastBars(unit, castGUID, spellID, kind)
    elseif event == "UNIT_SPELLCAST_DELAYED" or event == "UNIT_SPELLCAST_CHANNEL_UPDATE"
        or event == "UNIT_SPELLCAST_EMPOWER_UPDATE" then
        local unit, castGUID, spellID = ...
        _G.FirestormWaittnbleedUIRuntime.UpdateNameplateCastBarsForUnit(unit, castGUID, spellID, true)
    elseif event == "UNIT_SPELLCAST_INTERRUPTIBLE" or event == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" then
        local unit, castGUID, spellID = ...
        _G.FirestormWaittnbleedUIRuntime.UpdateNameplateCastBarsForUnit(
            unit, castGUID, spellID, false, event == "UNIT_SPELLCAST_INTERRUPTIBLE")
    elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_FAILED"
        or event == "UNIT_SPELLCAST_FAILED_QUIET" or event == "UNIT_SPELLCAST_CHANNEL_STOP"
        or event == "UNIT_SPELLCAST_EMPOWER_STOP" then
        local unit, castGUID, spellID = ...
        if event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_FAILED_QUIET" then
            local guid = _G.FirestormWaittnbleedUIRuntime.ResolveNameplateEventGUID(unit)
            local matchingCast = _G.FirestormWaittnbleedUIRuntime.HasMatchingNameplateCastForUnit(
                unit, castGUID, spellID)
            if matchingCast then
                local recent = guid and _G.FirestormWaittnbleedUIRuntime.FindRecentInterruptCast(guid, unit) or nil
                local existing = guid and interruptStates[guid]
                if recent and guid then
                    _G.FirestormWaittnbleedUIRuntime.RegisterSuccessfulInterrupt(
                        guid, recent.sourceGUID, recent.spellID, nil, nil, SafeNumber(spellID))
                elseif existing and (existing.readyAt or 0) > ((type(GetTime) == "function" and GetTime()) or 0)
                    and ((type(GetTime) == "function" and GetTime()) or 0) - (existing.startAt or 0) < 0.75
                    and (not SafeNumber(spellID) or existing.interruptedSpellID == SafeNumber(spellID)) then
                    _G.FirestormWaittnbleedUIRuntime.StopNameplateCastForUnit(
                        unit, "KICK SUCCESS", true, castGUID, spellID)
                else
                    _G.FirestormWaittnbleedUIRuntime.StopNameplateCastForUnit(
                        unit, "CAST STOPPED", false, castGUID, spellID)
                end
            end
        else
            _G.FirestormWaittnbleedUIRuntime.FinishNameplateCastForUnit(unit, castGUID, spellID, event)
        end
    elseif event == "UNIT_SPELLCAST_SENT" then
        local unit, targetName, castGUID, spellID = ...
        _G.FirestormWaittnbleedUIRuntime.RecordSentInterruptCast(unit, targetName, castGUID, spellID)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, castGUID, spellID = ...
        _G.FirestormWaittnbleedUIRuntime.MarkNameplateCastSucceeded(unit, castGUID, spellID)
        _G.FirestormWaittnbleedUIRuntime.RecordRecentInterruptCast(unit, castGUID, spellID)
        -- Bundled CD/DR module owns PvP cooldown tracking.
    elseif event == "PLAYER_TARGET_CHANGED" then
        if primaryFrames.target then UpdateUnitWidget(primaryFrames.target, "target", true) end
        if primaryFrames.targettarget then UpdateUnitWidget(primaryFrames.targettarget, "targettarget", true) end
        if UpdateAllWidgets then UpdateAllWidgets(false) end
        local targetGUID = SafeGUID("target")
        if targetGUID then
            RefreshNameplateAurasForUnitGUID(targetGUID)
            if C_Timer and type(C_Timer.After) == "function" then
                for _, delay in ipairs({ 0.16, 0.42 }) do
                    pcall(C_Timer.After, delay, function()
                        local currentGUID = SafeGUID("target")
                        if currentGUID then RefreshNameplateAurasForUnitGUID(currentGUID) end
                    end)
                end
            end
        end
    elseif event == "UNIT_TARGET" then
        local unit = ...
        if unit == "target" and primaryFrames.targettarget then
            UpdateUnitWidget(primaryFrames.targettarget, "targettarget", true)
            UpdateResourceValueTexts(primaryFrames.targettarget, "targettarget")
        end
    elseif event == "PLAYER_FOCUS_CHANGED" then
        if primaryFrames.focus then UpdateUnitWidget(primaryFrames.focus, "focus", true) end
        if UpdateAllWidgets then UpdateAllWidgets(false) end
        local focusGUID = SafeGUID("focus")
        if focusGUID then
            RefreshNameplateAurasForUnitGUID(focusGUID)
            SafeAfter(0.16, function()
                local currentGUID = SafeGUID("focus")
                if currentGUID then RefreshNameplateAurasForUnitGUID(currentGUID) end
            end)
        end
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        local mouseoverGUID = SafeGUID("mouseover")
        if mouseoverGUID then RefreshNameplateAurasForUnitGUID(mouseoverGUID) end
    elseif event == "PLAYER_ENTERING_WORLD" then
        for guid in pairs(nameplateAuraEventCache) do nameplateAuraEventCache[guid] = nil end
        for guid in pairs(npcAuraStateByGUID) do npcAuraStateByGUID[guid] = nil end
        for unit in pairs(nameplateAuraResolvedGUID) do nameplateAuraResolvedGUID[unit] = nil end
        EnsureNameplateVisibilityCVars()
        for unit, widget in pairs(primaryFrames) do
            UpdateUnitWidget(widget, unit, true)
        end
        RefreshDynamicUnitFrames()
        if C_NamePlate and type(C_NamePlate.GetNamePlates) == "function" then
            local ok, plates = pcall(C_NamePlate.GetNamePlates)
            if ok and type(plates) == "table" then
                for _, plate in ipairs(plates) do
                    local unit = GetNameplateUnitToken(plate)
                    SetNativeNameplateVisible(plate, true)
                    if unit then AddNameplate(unit, SafeGUID(unit), nameplateEpoch[unit] or 0) end
                end
            end
        end
        ApplyNativeUnitFrameSetting()
        if ccAlertPanel then Protected("friendly CC refresh", RefreshFriendlyCCAlerts) end
        ReanchorNameplateWidgets()
        -- Rebuild drag handles after zoning/reload in case the client recreated UI frames.
        Protected("edit mode reapply", SetEditMode, DB.editMode == true)
    elseif event == "GROUP_ROSTER_UPDATE" or event == "PARTY_MEMBERS_CHANGED"
        or event == "ARENA_OPPONENT_UPDATE" or event == "INSTANCE_ENCOUNTER_ENGAGE_UNIT" then
        Protected("dynamic frame refresh", RefreshDynamicUnitFrames)
        if ccAlertPanel then Protected("friendly CC refresh", RefreshFriendlyCCAlerts) end
    elseif event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" then
        EnsureNameplateVisibilityCVars()
        UpdateAllWidgets(true)
        if C_Timer and type(C_Timer.After) == "function" then
            pcall(C_Timer.After, 0.25, function()
                if UpdateAllWidgets then Protected("post-resurrection UI refresh", UpdateAllWidgets, true) end
            end)
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        ApplyNativeUnitFrameSetting()
    end
end

local events = CreateFrame("Frame")
for _, event in ipairs({
    "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_TARGET_CHANGED", "UNIT_TARGET", "PLAYER_FOCUS_CHANGED",
    "WORLD_MAP_OPEN", "WORLD_MAP_CLOSE", "PLAYER_ALIVE", "PLAYER_UNGHOST",
    "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "UNIT_AURA", "PLAYER_REGEN_ENABLED",
    "CVAR_UPDATE", "UNIT_HEALTH", "UNIT_HEALTH_FREQUENT", "UNIT_MAXHEALTH", "UNIT_FLAGS",
    "UNIT_FACTION", "UNIT_CONNECTION", "UNIT_NAME_UPDATE", "UNIT_MODEL_CHANGED",
    "UNIT_POWER_FREQUENT", "UNIT_DISPLAYPOWER",
    "UNIT_POWER_UPDATE", "UNIT_MAXPOWER", "UNIT_COMBO_POINTS", "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED",
    "PLAYER_TALENT_UPDATE", "PLAYER_SPECIALIZATION_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED",
    "TRAIT_CONFIG_UPDATED", "TRAIT_CONFIG_LIST_UPDATED", "PLAYER_PVP_TALENT_UPDATE",
    "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_FAILED_QUIET", "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_CHANNEL_STOP",
    "UNIT_SPELLCAST_EMPOWER_START", "UNIT_SPELLCAST_EMPOWER_UPDATE", "UNIT_SPELLCAST_EMPOWER_STOP",
    "UNIT_SPELLCAST_INTERRUPTIBLE", "UNIT_SPELLCAST_NOT_INTERRUPTIBLE",
    "COMBAT_LOG_EVENT_UNFILTERED",
    "GROUP_ROSTER_UPDATE", "PARTY_MEMBERS_CHANGED", "ARENA_OPPONENT_UPDATE", "INSTANCE_ENCOUNTER_ENGAGE_UNIT",
    "UPDATE_MOUSEOVER_UNIT",
}) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(self, event, ...)
    Protected("event " .. tostring(event), OnEvent, self, event, ...)
end)

local function ReconcileVisibleNameplates()
    if not DB.enabled then
        ApplyNativeUnitFrameSetting()
        ApplyNativePlateSetting()
        return
    end
    DB.showNameplates = true
    DB.showFriendlyNameplates = true
    DB.hideBlizzardUnitFrames = true
    DB.hideBlizzardNameplateFrames = true
    EnsureNameplateVisibilityCVars()
    ApplyNativeUnitFrameSetting()

    if not C_NamePlate or type(C_NamePlate.GetNamePlates) ~= "function" then
        ApplyNativePlateSetting()
        return
    end
    local ok, plates = pcall(C_NamePlate.GetNamePlates)
    if not ok or type(plates) ~= "table" then
        ApplyNativePlateSetting()
        return
    end
    for _, plate in ipairs(plates) do
        SetNativeNameplateVisible(plate, true)
        local unit = GetNameplateUnitToken(plate)
        if unit and unit:match("^nameplate%d+$") then
            local liveGUID = SafeGUID(unit)
            local epoch = nameplateEpoch[unit] or 0
            local authorizedGUID = nameplateEventGUID[unit]
            if liveGUID and authorizedGUID and authorizedGUID ~= liveGUID then
                -- Recover if the client recycled a token without a timely add event.
                epoch = epoch + 1
                nameplateEpoch[unit] = epoch
                nameplateEventGUID[unit] = liveGUID
            elseif liveGUID and not authorizedGUID then
                nameplateEventGUID[unit] = liveGUID
            end
            local widget = nameplateWidgets[unit]
            local needsBinding = not widget or widget:GetParent() ~= plate or not widget:IsShown()
                or widget.boundEpoch ~= epoch
                or (liveGUID and widget.boundGUID ~= liveGUID)
            if needsBinding then
                Protected("nameplate recovery bind", AddNameplate, unit, liveGUID, epoch)
            else
                if widget and liveGUID and not widget.boundGUID then widget.boundGUID = liveGUID end
                if widget then
                    Protected("nameplate periodic visual refresh", UpdateUnitWidget, widget, unit, false)
                end
            end
        end
    end
end

local nameplateVisibilityTicker
if C_Timer and type(C_Timer.NewTicker) == "function" then
    local okTicker, ticker = pcall(C_Timer.NewTicker, 1.0, function()
        Protected("nameplate visibility maintenance", ReconcileVisibleNameplates)
    end)
    if okTicker then nameplateVisibilityTicker = ticker end
else
    local reconcileElapsed = 0
    events:SetScript("OnUpdate", function(_, elapsed)
        reconcileElapsed = reconcileElapsed + (elapsed or 0)
        if reconcileElapsed >= 1.0 then
            reconcileElapsed = 0
            Protected("nameplate visibility maintenance", ReconcileVisibleNameplates)
        end
    end)
end

-- Refresh every live custom plate independently. Each plate scans its own token;
-- GUID-keyed UNIT_AURA deltas and exact-GUID target/focus aliases supplement it when
-- a Firestorm NPC template exposes an incomplete nameplateN aura snapshot.
local function RefreshVisibleNameplateAuraRows()
    if not enabled or DB.showAuras == false or DB.showNameplates == false then return end
    for unit, widget in pairs(nameplateWidgets) do
        if widget and widget.isNameplate and widget.unit == unit then
            local shownOK, shown = SafeCall(widget.IsShown, widget)
            if shownOK and SafeBoolean(shown) == true then
                local currentEpoch = nameplateEpoch[unit] or 0
                local epochMatches = widget.boundEpoch == nil or widget.boundEpoch == currentEpoch
                local liveGUID = SafeGUID(unit)
                local boundMatches = not liveGUID or not widget.boundGUID or liveGUID == widget.boundGUID
                local authorizedGUID = nameplateEventGUID[unit]
                local authorizedMatches = not liveGUID or not authorizedGUID or liveGUID == authorizedGUID
                if epochMatches and boundMatches and authorizedMatches then
                    if liveGUID and not widget.boundGUID then widget.boundGUID = liveGUID end
                    Protected("per-nameplate aura poll " .. unit, RefreshAuraRows, widget, true)
                end
            end
        end
    end
end

-- Cast state is more time-sensitive than aura presentation. Reconcile only live,
-- hostile nameplates at 10 Hz so a missed START/STOP callback cannot leave a stale
-- bar or make a newly visible cast wait for an unrelated event.
_G.FirestormWaittnbleedUIRuntime.ReconcileVisibleNameplateCastBars = function()
    if not DB.enabled or not DB.showCastBars or _G.FirestormWaittnbleedUIRuntime.mapOpen then return end
    for unit, widget in pairs(nameplateWidgets) do
        if widget and widget.isNameplate and widget.castBar and IsEnemyToken(unit) == true then
            local shownOK, shown = SafeCall(widget.IsShown, widget)
            local epochMatches = widget.boundEpoch == nil or widget.boundEpoch == (nameplateEpoch[unit] or 0)
            local liveGUID = SafeGUID(unit)
            local boundMatches = not liveGUID or not widget.boundGUID or liveGUID == widget.boundGUID
            local authorizedGUID = nameplateEventGUID[unit]
            local authorizedMatches = not liveGUID or not authorizedGUID or liveGUID == authorizedGUID
            if shownOK and SafeBoolean(shown) == true and epochMatches and boundMatches and authorizedMatches then
                if liveGUID and not widget.boundGUID then widget.boundGUID = liveGUID end
                Protected("nameplate cast reconciliation " .. unit, _G.FirestormWaittnbleedUIRuntime.UpdateNameplateCastBar, widget.castBar, unit, false)
            end
        end
    end
end

-- Cast polling ticker is retained on the runtime table, not as another top-level local.
if C_Timer and type(C_Timer.NewTicker) == "function" then
    local okTicker, ticker = pcall(C_Timer.NewTicker, 0.10, function()
        Protected("visible nameplate cast polling", _G.FirestormWaittnbleedUIRuntime.ReconcileVisibleNameplateCastBars)
    end)
    if okTicker then _G.FirestormWaittnbleedUIRuntime.nameplateCastRefreshTicker = ticker end
else
    local castPollingFrame = CreateFrame("Frame")
    local castElapsed = 0
    castPollingFrame:SetScript("OnUpdate", function(_, elapsed)
        castElapsed = castElapsed + (elapsed or 0)
        if castElapsed >= 0.10 then
            castElapsed = 0
            Protected("visible nameplate cast polling", _G.FirestormWaittnbleedUIRuntime.ReconcileVisibleNameplateCastBars)
        end
    end)
end

local nameplateAuraRefreshTicker
if C_Timer and type(C_Timer.NewTicker) == "function" then
    local okTicker, ticker = pcall(C_Timer.NewTicker, NAMEPLATE_AURA_REFRESH, function()
        Protected("visible nameplate aura polling", RefreshVisibleNameplateAuraRows)
    end)
    if okTicker then nameplateAuraRefreshTicker = ticker end
else
    local auraPollingFrame = CreateFrame("Frame")
    local auraElapsed = 0
    auraPollingFrame:SetScript("OnUpdate", function(_, elapsed)
        auraElapsed = auraElapsed + (elapsed or 0)
        if auraElapsed >= NAMEPLATE_AURA_REFRESH then
            auraElapsed = 0
            Protected("visible nameplate aura polling", RefreshVisibleNameplateAuraRows)
        end
    end)
end

UpdateAllWidgets = function(forceAura)
    if _G.FirestormWaittnbleedUIRuntime.mapOpen then return end
    for unit, widget in pairs(primaryFrames) do
        UpdateUnitWidget(widget, unit, forceAura)
    end
    for unit, widget in pairs(compactFrames) do
        if widget:IsShown() then UpdateUnitWidget(widget, unit, forceAura) end
    end
    for unit, widget in pairs(nameplateWidgets) do
        if ShouldShowNameplate(unit) then
            UpdateUnitWidget(widget, unit, forceAura)
            local targetOK, isTarget = SafeCall(UnitIsUnit, unit, "target")
            local focusOK, isFocus = SafeCall(UnitIsUnit, unit, "focus")
            local targetMatch = targetOK and SafeBoolean(isTarget) == true
            local focusMatch = focusOK and SafeBoolean(isFocus) == true
            widget.targetMark:SetShown(targetMatch)
            widget.focusMark:SetShown(focusMatch and not targetMatch)
            ApplyNameplateTheme(widget, unit)
        else
            widget:Hide()
        end
    end
end

-- No global widget polling: health, power, aura, cast and target events update only
-- the affected widgets. This avoids doing a full pass across every visible nameplate.

local function ResetDatabase()
    for key in pairs(DB) do DB[key] = nil end
    CopyDefaults(DB, DEFAULTS)
end

local function PrintHelp()
    print("|cff55d7ffFirestormWaittnbleed|r v" .. VERSION)
    print("/fwpf toggle - show/hide custom visuals")
    print("/fwpf edit - drag frame handles; drag NAMEPLATE PREVIEW to shift all nameplates")
    print("/fwpf resetpos - reset saved frame/nameplate positions")
    print("Blizzard native unit frames and nameplate art are always hidden; custom visuals are used.")
    print("/fw buffs - toggle aura rows | /fw cc - toggle friendly CC alerts")
    print("/fw combo - toggle Rogue combo-point display")
    print("/fw cooldowns - toggle integrated cooldown tracking | /fw dr - toggle integrated DR tracking")
    print("/fw alerts - toggle combat alerts | /fwa status - tracker diagnostics")
    print("/fwpf reset - restore default addon settings | /fwpf errors - captured Lua errors")
end

SLASH_FIRESTORMWAITTNBLEEDUI1 = "/fw"
SLASH_FIRESTORMWAITTNBLEEDUI2 = "/fwpf"
SlashCmdList.FIRESTORMWAITTNBLEEDUI = function(message)
    Protected("slash command", function()
        local command = (message or ""):lower():match("^%s*(.-)%s*$")
        if command == "config" or command == "options" then
            if type(FirestormWaittnbleed_OpenConfig) == "function" then FirestormWaittnbleed_OpenConfig() end
        elseif command == "toggle" then
            DB.enabled = not DB.enabled
            ApplyVisibility()
            print("FWPF visuals: " .. (DB.enabled and "enabled" or "hidden"))
        elseif command == "edit" then
            SetEditMode(not editMode)
        elseif command == "resetpos" then
            ResetAllSavedPositions()
            print("FWPF positions reset in place. Current cooldown/DR observations were preserved.")
        elseif command == "cc" then
            DB.showCCAlerts = not DB.showCCAlerts
            RefreshFriendlyCCAlerts()
            print("FWPF friendly CC alerts: " .. (DB.showCCAlerts and "on" or "off"))
        elseif command == "cooldowns" or command == "cd" then
            FirestormWaittnbleedTrackerBridge = FirestormWaittnbleedTrackerBridge or nil
            if FirestormWaittnbleedTrackerBridge then
                local state = FirestormWaittnbleedTrackerBridge.ToggleCooldowns()
                print("FW integrated cooldown tracking: " .. (state and "on" or "off"))
            else
                print("FW tracker is not initialized yet.")
            end
        elseif command == "friendlycd" then
            DB.showFriendlyCooldowns = not DB.showFriendlyCooldowns
            UpdateAllWidgets(false)
            print("FWPF friendly cooldown tracking: " .. (DB.showFriendlyCooldowns and "on" or "off"))
        elseif command == "dr" then
            if FirestormWaittnbleedTrackerBridge then
                local state = FirestormWaittnbleedTrackerBridge.ToggleDR()
                print("FW integrated diminishing returns: " .. (state and "on" or "off"))
            else
                print("FW tracker is not initialized yet.")
            end
        elseif command == "alerts" then
            DB.showCombatAlerts = not DB.showCombatAlerts
            if not DB.showCombatAlerts and combatAlertPanel then combatAlertPanel:Hide() end
            print("FWPF combat alerts: " .. (DB.showCombatAlerts and "on" or "off"))
        elseif command == "nativeframes" then
            DB.hideBlizzardUnitFrames = true
            ApplyNativeUnitFrameSetting()
            print("FWPF: Blizzard native unit frames remain hidden; custom frames are active.")
        elseif command == "nativeplates" then
            DB.hideBlizzardNameplateFrames = true
            ApplyNativePlateSetting()
            print("FWPF: Blizzard native nameplate art remains hidden; custom nameplates are active.")
        elseif command == "buffs" then
            DB.showAuras = not DB.showAuras
            UpdateAllWidgets(true)
            print("FW aura rows: " .. (DB.showAuras and "shown" or "hidden"))
        elseif command == "combo" then
            DB.showComboPoints = not DB.showComboPoints
            UpdateAllWidgets(false)
            print("FW Rogue combo points: " .. (DB.showComboPoints and "shown" or "hidden"))
        elseif command == "reset" then
            ResetDatabase()
            ResetAllSavedPositions()
            SetEditMode(DB.editMode == true)
            ApplyVisibility()
            RefreshDynamicUnitFrames()
            if UpdateAllWidgets then Protected("refresh after UI reset", UpdateAllWidgets, true) end
            if FirestormWaittnbleedTrackerBridge and FirestormWaittnbleedTrackerBridge.Refresh then
                pcall(FirestormWaittnbleedTrackerBridge.Refresh)
            end
            print("FWPF UI settings reset in place. PvP CD/DR observation memory was preserved.")
        elseif command == "errors" then
            if #runtimeErrors == 0 then
                print("FWPF: no captured errors.")
            else
                print("FWPF: latest captured errors:")
                for index = math.max(1, #runtimeErrors - 9), #runtimeErrors do
                    local item = runtimeErrors[index]
                    print(string.format("%s: %s", item.where, item.message))
                end
            end
        else
            PrintHelp()
        end
    end)
end

(function() -- isolated player important-buff bar module; avoids main-chunk local register pressure
-- ============================================================================
-- Independent player important-buff bar.
-- This is presentation-only: it reads the player's HELPFUL aura snapshot and
-- does not alter cooldown, DR, nameplate, unit-frame or arena tracking state.
-- ============================================================================
local PLAYER_BUFF_BAR_WIDTH = 680
local PLAYER_BUFF_BAR_HEIGHT = 44
local PLAYER_BUFF_BAR_GAP = 4
local PLAYER_BUFF_BAR_MAX_ICONS = 16
local playerBuffBarFrame
local playerBuffBarDriver
local playerBuffBarElapsed = 0

local function PlayerBuffBarSpellName(spellID)
    spellID = SafeNumber(spellID)
    if not spellID then return "Unknown spell" end
    if C_Spell and type(C_Spell.GetSpellInfo) == "function" then
        local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
        if ok and type(info) == "table" then
            local name = SafeString(SafeField(info, "name"))
            if name and name ~= "" then return name end
        end
    end
    if type(GetSpellInfo) == "function" then
        local ok, name = pcall(GetSpellInfo, spellID)
        if ok and type(name) == "string" and name ~= "" then return name end
    end
    return "Spell " .. tostring(spellID)
end

local function PlayerBuffBarIsDefaultSpell(spellID)
    if not spellID then return false end
    return IMPORTANT_DEFENSIVES[spellID] ~= nil
        or PVP_DEFENSIVE_AURAS[spellID] == true
        or (NAMEPLATE_MAJOR_AURAS and NAMEPLATE_MAJOR_AURAS.DEFENSIVE
            and NAMEPLATE_MAJOR_AURAS.DEFENSIVE[spellID] == true)
        or (NAMEPLATE_MAJOR_AURAS and NAMEPLATE_MAJOR_AURAS.OFFENSIVE
            and NAMEPLATE_MAJOR_AURAS.OFFENSIVE[spellID] == true)
        or IMPORTANT_OFFENSIVES[spellID] ~= nil
end

local function PlayerBuffBarIsTrackedSpell(spellID)
    local config = DB.playerBuffBar
    if config.customSpellIDs and config.customSpellIDs[tostring(spellID)] == true then return true end
    return config.includeDefaults ~= false and PlayerBuffBarIsDefaultSpell(spellID)
end

local function PlayerBuffBarPriority(spellID)
    if IMPORTANT_DEFENSIVES[spellID] ~= nil then
        return SafeNumber(IMPORTANT_DEFENSIVES[spellID]) or 10
    end
    if PVP_DEFENSIVE_AURAS[spellID] == true then return 30 end
    if NAMEPLATE_MAJOR_AURAS and NAMEPLATE_MAJOR_AURAS.DEFENSIVE
        and NAMEPLATE_MAJOR_AURAS.DEFENSIVE[spellID] == true then return 35 end
    if IMPORTANT_OFFENSIVES[spellID] ~= nil then
        return 50 + (SafeNumber(IMPORTANT_OFFENSIVES[spellID]) or 0) / 1000
    end
    if NAMEPLATE_MAJOR_AURAS and NAMEPLATE_MAJOR_AURAS.OFFENSIVE
        and NAMEPLATE_MAJOR_AURAS.OFFENSIVE[spellID] == true then return 60 end
    return 100
end

local function PlayerBuffBarFormatRemaining(expirationTime, now)
    expirationTime = SafeNumber(expirationTime)
    if expirationTime == nil then return "—" end
    if expirationTime <= 0 then return "∞" end
    local remaining = expirationTime - (SafeNumber(now) or 0)
    if remaining <= 0 then return "0s" end
    local seconds = math.ceil(remaining)
    if seconds >= 3600 then
        return string.format("%d:%02d:%02d", math.floor(seconds / 3600),
            math.floor((seconds % 3600) / 60), seconds % 60)
    elseif seconds >= 60 then
        return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
    end
    return tostring(seconds) .. "s"
end

local function PlayerBuffBarCollectActive()
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local bySpell = {}
    if not C_UnitAuras or type(C_UnitAuras.GetAuraDataByIndex) ~= "function" then
        return {}, now, 0, {}
    end
    for index = 1, 120 do
        local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", index, "HELPFUL")
        if not ok or aura == nil then break end
        if type(aura) == "table" then
            local spellID = SafeNumber(SafeField(aura, "spellId") or SafeField(aura, "spellID"))
            if spellID and PlayerBuffBarIsTrackedSpell(spellID) then
                local expiration = SafeNumber(SafeField(aura, "expirationTime"))
                if expiration == nil or expiration <= 0 or expiration > now then
                    local duration = SafeNumber(SafeField(aura, "duration")) or 0
                    local texture = SafeField(aura, "icon") or SafeField(aura, "iconFileID")
                    if texture == nil then texture = GetSpellTextureSafe(spellID) end
                    local item = {
                        spellID = spellID,
                        name = PlayerBuffBarSpellName(spellID),
                        texture = texture or UNKNOWN_ICON,
                        duration = duration,
                        expirationTime = expiration,
                        priority = PlayerBuffBarPriority(spellID),
                    }
                    local previous = bySpell[spellID]
                    -- If the same buff has multiple aura instances, prefer the
                    -- instance with the latest expiry; permanent wins over timed.
                    if not previous
                        or expiration == 0
                        or (previous.expirationTime == nil and expiration ~= nil)
                        or (expiration and previous.expirationTime and previous.expirationTime > 0
                            and expiration > previous.expirationTime) then
                        bySpell[spellID] = item
                    end
                end
            end
        end
    end
    local items = {}
    for _, item in pairs(bySpell) do items[#items + 1] = item end
    table.sort(items, function(a, b)
        if a.priority ~= b.priority then return a.priority < b.priority end
        if a.expirationTime ~= b.expirationTime then
            if a.expirationTime == nil then return false end
            if b.expirationTime == nil then return true end
            if a.expirationTime <= 0 then return false end
            if b.expirationTime <= 0 then return true end
            return a.expirationTime < b.expirationTime
        end
        return a.spellID < b.spellID
    end)
    local visible = {}
    for index = 1, math.min(#items, PLAYER_BUFF_BAR_MAX_ICONS) do
        visible[index] = items[index]
    end
    return visible, now, #items, items
end

local function PlayerBuffBarCreateIcon(parent)
    local icon = CreateFrame("Frame", nil, parent)
    icon:SetSize(30, 30)
    icon.texture = icon:CreateTexture(nil, "ARTWORK")
    icon.texture:SetAllPoints(icon)
    icon.texture:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon.cooldown = CreateFrame("Cooldown", nil, icon, "CooldownFrameTemplate")
    icon.cooldown:SetAllPoints(icon)
    if icon.cooldown.SetDrawSwipe then icon.cooldown:SetDrawSwipe(true) end
    if icon.cooldown.SetHideCountdownNumbers then icon.cooldown:SetHideCountdownNumbers(true) end
    icon.timer = icon:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    icon.timer:SetPoint("BOTTOM", icon, "BOTTOM", 0, -2)
    icon.timer:SetFont("Fonts\\FRIZQT__.TTF", 11, "OUTLINE")
    icon.timer:SetTextColor(1, 1, 1, 1)
    icon.timer:SetShadowOffset(1, -1)
    icon:EnableMouse(true)
    icon:SetScript("OnEnter", function(self)
        if not GameTooltip or not self.spellID then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        if type(GameTooltip.SetSpellByID) == "function" then
            pcall(GameTooltip.SetSpellByID, GameTooltip, self.spellID)
        else
            GameTooltip:SetText(self.spellName or PlayerBuffBarSpellName(self.spellID))
        end
        local remain = PlayerBuffBarFormatRemaining(self.expirationTime, GetTime and GetTime() or 0)
        GameTooltip:AddLine("Remaining: " .. remain, 0.75, 0.90, 1)
        GameTooltip:Show()
    end)
    icon:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    icon:Hide()
    return icon
end

local function PlayerBuffBarEnsureFrame()
    if playerBuffBarFrame then return playerBuffBarFrame end
    local frame = CreateFrame("Frame", "FirestormWaittnbleedImportantBuffBar", UIParent)
    frame:SetSize(PLAYER_BUFF_BAR_WIDTH, PLAYER_BUFF_BAR_HEIGHT)
    frame:SetFrameStrata("HIGH")
    frame:SetClampedToScreen(true)
    frame.positionKey = "importantBuffBar"
    frame._fwDefaultPosition = { point = "CENTER", relativePoint = "CENTER", x = 0, y = 158 }
    frame:ClearAllPoints()
    local saved = DB.positions and DB.positions[frame.positionKey]
    if type(saved) == "table" then
        frame:SetPoint(saved.point or "CENTER", UIParent, saved.relativePoint or "CENTER", saved.x or 0, saved.y or 158)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 158)
    end
    frame.previewBG = frame:CreateTexture(nil, "BACKGROUND")
    frame.previewBG:SetAllPoints(frame)
    frame.previewBG:SetColorTexture(0.025, 0.07, 0.11, 0.28)
    frame.previewBG:Hide()
    frame.previewBorder = {}
    local function Border(point1, point2, width, height)
        local texture = frame:CreateTexture(nil, "BORDER")
        texture:SetColorTexture(0.22, 0.74, 1, 0.85)
        texture:SetPoint(point1, frame, point1, 0, 0)
        texture:SetPoint(point2, frame, point2, 0, 0)
        if width then texture:SetWidth(width) end
        if height then texture:SetHeight(height) end
        frame.previewBorder[#frame.previewBorder + 1] = texture
        texture:Hide()
    end
    Border("TOPLEFT", "TOPRIGHT", nil, 1)
    Border("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
    Border("TOPLEFT", "BOTTOMLEFT", 1, nil)
    Border("TOPRIGHT", "BOTTOMRIGHT", 1, nil)
    frame.icons = {}
    playerBuffBarFrame = frame
    playerBuffBarState.frame = frame
    SetFrameEditable(frame)
    return frame
end

local function PlayerBuffBarUpdateEditAppearance()
    local frame = playerBuffBarFrame or playerBuffBarEnsureFrame()
    if editMode then
        frame.previewBG:Show()
        for _, border in ipairs(frame.previewBorder) do border:Show() end
        if frame.dragHandle then
            frame.dragHandle.label:SetText("DRAG TO MOVE  •  MY IMPORTANT BUFFS")
            frame.dragHandle:Show()
            frame.dragHandle:EnableMouse(true)
        end
    else
        frame.previewBG:Hide()
        for _, border in ipairs(frame.previewBorder) do border:Hide() end
        if frame.dragHandle then frame.dragHandle:Hide(); frame.dragHandle:EnableMouse(false) end
    end
end

local function PlayerBuffBarRefresh()
    local frame = PlayerBuffBarEnsureFrame()
    local visibleItems, now, totalCount, allItems = PlayerBuffBarCollectActive()
    playerBuffBarState.lastActive = visibleItems
    playerBuffBarState.lastAllActive = allItems or visibleItems
    playerBuffBarState.totalActive = totalCount
    local iconSize = math.max(24, math.min(36, tonumber(DB.playerBuffBar.iconSize) or 30))
    local gap = PLAYER_BUFF_BAR_GAP
    local count = #visibleItems
    local totalWidth = count > 0 and (count * iconSize + (count - 1) * gap) or 0
    local left = (PLAYER_BUFF_BAR_WIDTH - totalWidth) / 2
    for index, item in ipairs(visibleItems) do
        local icon = frame.icons[index]
        if not icon then
            icon = PlayerBuffBarCreateIcon(frame)
            frame.icons[index] = icon
        end
        icon:SetSize(iconSize, iconSize)
        icon:ClearAllPoints()
        icon:SetPoint("LEFT", frame, "LEFT", left + (index - 1) * (iconSize + gap), 0)
        icon.spellID = item.spellID
        icon.spellName = item.name
        icon.expirationTime = item.expirationTime
        icon.texture:SetTexture(item.texture or UNKNOWN_ICON)
        local expiry = SafeNumber(item.expirationTime) or 0
        if item.duration > 0 and expiry > 0 then
            pcall(icon.cooldown.SetCooldown, icon.cooldown, expiry - item.duration, item.duration)
            icon.cooldown:Show()
        else
            pcall(icon.cooldown.SetCooldown, icon.cooldown, 0, 0)
            icon.cooldown:Hide()
        end
        icon.timer:SetText(PlayerBuffBarFormatRemaining(item.expirationTime, now))
        icon:Show()
    end
    for index = #visibleItems + 1, #frame.icons do
        frame.icons[index]:Hide()
        frame.icons[index].spellID = nil
        frame.icons[index].spellName = nil
        frame.icons[index].expirationTime = nil
    end
    PlayerBuffBarUpdateEditAppearance()
    local uiAllowed = DB.enabled ~= false and _G.FirestormWaittnbleedUIRuntime.mapOpen ~= true
    if uiAllowed and (count > 0 or editMode) then frame:Show() else frame:Hide() end
    return visibleItems
end

local function PlayerBuffBarCopySnapshot()
    local active = PlayerBuffBarRefresh()
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local activeCopy, activeAllCopy, visibleIDs = {}, {}, {}
    for index, item in ipairs(active) do
        visibleIDs[item.spellID] = true
        activeCopy[index] = {
            spellID = item.spellID, name = item.name, texture = item.texture,
            expirationTime = item.expirationTime, duration = item.duration,
            remainingText = PlayerBuffBarFormatRemaining(item.expirationTime, now),
        }
    end
    for index, item in ipairs(playerBuffBarState.lastAllActive or active) do
        activeAllCopy[index] = {
            spellID = item.spellID, name = item.name, texture = item.texture,
            expirationTime = item.expirationTime, duration = item.duration,
            remainingText = PlayerBuffBarFormatRemaining(item.expirationTime, now),
        }
    end
    local allByID = {}
    for _, item in ipairs(activeAllCopy) do allByID[item.spellID] = item end
    local custom = {}
    for key, enabled in pairs(DB.playerBuffBar.customSpellIDs or {}) do
        if enabled == true then
            local id = tonumber(key)
            if id and id > 0 then
                id = math.floor(id)
                local activeItem = allByID[id]
                local inBar = visibleIDs[id] == true
                local remaining = activeItem and activeItem.remainingText or "NOT ACTIVE"
                if activeItem and not inBar then remaining = remaining .. "  (ACTIVE — BAR LIMIT)" end
                custom[#custom + 1] = {
                    spellID = id, name = PlayerBuffBarSpellName(id),
                    active = activeItem ~= nil, visible = inBar,
                    remainingText = remaining,
                }
            end
        end
    end
    table.sort(custom, function(a, b) return a.spellID < b.spellID end)
    return {
        includeDefaults = DB.playerBuffBar.includeDefaults ~= false,
        active = activeCopy,
        activeAll = activeAllCopy,
        totalActive = playerBuffBarState.totalActive or #activeCopy,
        custom = custom,
        iconSize = DB.playerBuffBar.iconSize or 30,
    }
end

playerBuffBarState.refresh = PlayerBuffBarRefresh
playerBuffBarState.initialize = function()
    PlayerBuffBarEnsureFrame()
    SetFrameEditable(playerBuffBarFrame)
    PlayerBuffBarRefresh()
    if not playerBuffBarState.ticker and C_Timer and type(C_Timer.NewTicker) == "function" then
        local ok, ticker = pcall(C_Timer.NewTicker, 0.20, function()
            Protected("important player buff bar polling", PlayerBuffBarRefresh)
        end)
        if ok then playerBuffBarState.ticker = ticker end
    end
    if not playerBuffBarState.driver and not playerBuffBarState.ticker then
        playerBuffBarState.driver = CreateFrame("Frame")
        playerBuffBarState.driver:SetScript("OnUpdate", function(_, elapsed)
            playerBuffBarElapsed = playerBuffBarElapsed + (elapsed or 0)
            if playerBuffBarElapsed >= 0.20 then
                playerBuffBarElapsed = 0
                Protected("important player buff bar fallback", PlayerBuffBarRefresh)
            end
        end)
    end
end

_G.FirestormWaittnbleedPlayerBuffBar = {
    Refresh = function() return Protected("config important buff bar refresh", PlayerBuffBarRefresh) end,
    SetIncludeDefaults = function(value)
        DB.playerBuffBar.includeDefaults = value == true
        PlayerBuffBarRefresh()
    end,
    AddSpell = function(spellID)
        spellID = SafeNumber(spellID)
        if not spellID or spellID <= 0 then return false end
        DB.playerBuffBar.customSpellIDs[tostring(math.floor(spellID))] = true
        PlayerBuffBarRefresh()
        return true
    end,
    RemoveSpell = function(spellID)
        spellID = SafeNumber(spellID)
        if not spellID or spellID <= 0 then return false end
        DB.playerBuffBar.customSpellIDs[tostring(math.floor(spellID))] = nil
        PlayerBuffBarRefresh()
        return true
    end,
    SetIconSize = function(size)
        DB.playerBuffBar.iconSize = math.max(24, math.min(36, SafeNumber(size) or 30))
        PlayerBuffBarRefresh()
    end,
    GetSnapshot = PlayerBuffBarCopySnapshot,
}


end)()

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function()
    Protected("initialize addon", function()
        InitializePrimaryFrames()
        local partnerState = _G.FirestormWaittnbleedUIRuntime.arenaPartner
        if type(partnerState.initialize) == "function" then partnerState.initialize() end
        local thirdPartnerState = _G.FirestormWaittnbleedUIRuntime.arenaPartner3
        if type(thirdPartnerState.initialize) == "function" then thirdPartnerState.initialize() end
        local playerCastState = _G.FirestormWaittnbleedUIRuntime.playerCastBar
        if type(playerCastState.initialize) == "function" then playerCastState.initialize() end
        PrecreateSecureCompactFrames()
        RefreshDynamicUnitFrames()
        CreateTrackerPanels()
        CreateEditPanel()
        if type(playerBuffBarState.initialize) == "function" then playerBuffBarState.initialize() end
        ApplyVisibility()
        SetEditMode(DB.editMode == true)
        UpdateAllWidgets(true)
        RefreshFriendlyCCAlerts()
        print("|cff55d7ffFirestormWaittnbleed|r v" .. VERSION .. " loaded. Custom-only nameplates active. Type /fw help.")
    end)
end)


-- Public bridge used only by the bundled CD/DR tracker module below.
FirestormWaittnbleedUIBridge = {
    GetFrameForUnit = function(unit)
        return nameplateWidgets[unit] or widgetsByUnit[unit] or primaryFrames[unit] or compactFrames[unit]
    end,
    GetTargetOfTargetFrame = function() return primaryFrames.targettarget end,
    ResolveCustomIcon = function(key)
        if type(key) ~= "string" then return nil end
        return ResolveCustomIconEntry(DB.customIcons and DB.customIcons[key])
    end,
    Refresh = function()
        if RefreshDynamicUnitFrames then Protected("config refresh group frames", RefreshDynamicUnitFrames) end
        if UpdateAllWidgets then Protected("config refresh UI widgets", UpdateAllWidgets, true) end
        if RefreshFriendlyCCAlerts and ccAlertPanel then Protected("config refresh friendly CC", RefreshFriendlyCCAlerts) end
        local partnerState = _G.FirestormWaittnbleedUIRuntime.arenaPartner
        if type(partnerState.refresh) == "function" then
            Protected("config refresh arena partner", partnerState.refresh, true)
        end
        local thirdPartnerState = _G.FirestormWaittnbleedUIRuntime.arenaPartner3
        if type(thirdPartnerState.refresh) == "function" then
            Protected("config refresh third arena partner", thirdPartnerState.refresh, true)
        end
        if type(playerBuffBarState.refresh) == "function" then
            Protected("config refresh important player buffs", playerBuffBarState.refresh)
        end
    end,
    IsMapOpen = function() return _G.FirestormWaittnbleedUIRuntime.mapOpen == true end,
    IsIntegrated = true,
}
end -- UI / nameplate module scope

do -- independent CD / DR tracker module scope
-- ============================================================================
-- Integrated CD / DR tracker module (merged from FirestormWaittnbleedCDandDR)
-- ============================================================================

-- Integrated FirestormWaittnbleed CD / DR tracker module
-- Version 1.23.0 | WoW Midnight / Firestorm Interface 120007
-- Independent GUID-based PvP cooldown and DR tracker.
--
-- IMPORTANT:
-- * This addon uses Blizzard's C_NamePlate API directly and does not require BetterBlizzPlates.
-- * It adds independent PvP aura and cooldown overlays around Blizzard nameplates.
-- * Actual DR/CD tracking applies to player-controlled opponents. NPCs are not DR/CD targets;
--   use /fwa testplate to verify the visual overlay on NPC nameplates in the open world.
-- * Tracking only knows actions the client exposed to this addon. Unknown history is never
--   silently treated as ready/full DR.
-- * All event, timer, slash and OnUpdate callbacks are protected. Errors are buffered and
--   displayed only on request with /fwa errors; they are never spammed to chat.

local ADDON, NS = ...
local VERSION = "1.35.0"
local UNKNOWN_ICON = 134400

local DB = FirestormRoot.tracker
local function ClampTrackerVisual(value, low, high, fallback)
    value = tonumber(value) or fallback or low
    if value < low then return low end
    if value > high then return high end
    return value
end
local legacyVisuals = {
    cooldownIconSize = DB.cooldownIconSize,
    drIconSize = DB.drIconSize,
    activeBuffIconSize = DB.activeBuffIconSize,
    activeDebuffIconSize = DB.activeDebuffIconSize,
    cooldownTimerFontSize = DB.cooldownTimerFontSize,
    drTimerFontSize = DB.drTimerFontSize,
    activeBuffTimerFontSize = DB.activeBuffTimerFontSize,
    activeDebuffTimerFontSize = DB.activeDebuffTimerFontSize,
    oldIconSize = DB.iconSize,
    oldBuffSize = DB.activeDefensiveIconSize,
    oldDebuffSize = DB.debuffIconSize,
}

local DEFAULTS = {
    enabled = true,
    enableDR = true,
    enableCooldowns = true,
    showNameplates = true,
    showTarget = true,
    showFocus = true,
    showFriendlyNameplates = true,
    showReadyCooldowns = false,
    assumeFirstSeenFull = false,
    drResetSeconds = 16.5,
    drRowGap = 50, -- vertical gap between the cooldown row and the DR row
    knockbackResetSeconds = 10.5,
    iconSize = 18,
    cooldownIconSize = 18,
    drIconSize = 18,
    activeBuffIconSize = 22,
    activeDebuffIconSize = 18,
    cooldownTimerFontSize = 10,
    drTimerFontSize = 10,
    activeBuffTimerFontSize = 10,
    activeDebuffTimerFontSize = 10,
    iconSpacing = 2,
    nameplateYOffset = 3,
    cooldownRowGap = 1,
    activeCCIconSize = 23,
    activeDefensiveIconSize = 22,
    debuffIconSize = 16,
    maxActiveCCIcons = 2,
    maxActiveDefensiveIcons = 2,
    maxDebuffIcons = 4,
    maxCooldownIcons = 4,
    maxDRIcons = 6,
    disabledCooldowns = {},
    showActiveCC = true,
    showActiveDefensives = true,
    showAppliedDebuffs = true,
    targetYOffset = 8,
    frameRowGap = 3,
    growDirection = "RIGHT",
    showTimerText = true,
    showCooldownsOnTarget = true,
    showCooldownsOnFocus = true,
    showDROnTarget = true,
    showDROnFocus = true,
    includeTauntDR = false,
    includeKnockbackDR = false,
    customCooldowns = {},
    customDR = {},
    -- Direct DR icon overrides are mirrored here by the config UI so the live
    -- tracker renderer does not depend on a cross-module SavedVariables lookup.
    customDRIcons = {},
    -- Authoritative DR icon settings. These are separate from the legacy UI icon
    -- table so the tracker renderer always reads the same saved entry the config writes.
    drCategoryIconOverrides = {},
    drSpellIconOverrides = {},
    disabledDRCategories = {},
}

local function CopyDefaults(dst, src)
    for key, value in pairs(src) do
        if type(value) == "table" then
            if type(dst[key]) ~= "table" then dst[key] = {} end
            CopyDefaults(dst[key], value)
        elseif dst[key] == nil then
            dst[key] = value
        end
    end
end
CopyDefaults(DB, DEFAULTS)
-- Remove only the invalid historical Garrote bleed mapping; leave every other
-- user's custom DR mapping untouched.
if type(DB.customDR) == "table" then DB.customDR["703"] = nil end
-- The supplied BG recorder shows standard DR resetAt = last removal + 16.5s
-- and knockback resetAt = last removal + 10.5s. Migrate the previous stock
-- default (16s, or the older 18s value) to the measured custom-client window once;
-- preserve any other user-selected reset duration.
if DB.drResetMigrationV165 ~= true then
    local priorReset = tonumber(DB.drResetSeconds)
    if priorReset == nil or priorReset == 16 or priorReset == 18 then
        DB.drResetSeconds = 16.5
    end
    DB.drResetMigrationV165 = true
end
DB.drResetSeconds = ClampTrackerVisual(DB.drResetSeconds, 5, 60, 16.5)
DB.knockbackResetSeconds = ClampTrackerVisual(DB.knockbackResetSeconds, 5, 60, 10.5)
DB.drRowGap = ClampTrackerVisual(DB.drRowGap, 0, 120, 50)
-- Seed the new independent size controls from the old visual values exactly once.
-- Existing configured values in the new keys always win.
if legacyVisuals.cooldownIconSize == nil then DB.cooldownIconSize = legacyVisuals.oldIconSize or 18 end
if legacyVisuals.drIconSize == nil then DB.drIconSize = legacyVisuals.oldIconSize or 18 end
if legacyVisuals.activeBuffIconSize == nil then DB.activeBuffIconSize = legacyVisuals.oldBuffSize or 22 end
if legacyVisuals.activeDebuffIconSize == nil then DB.activeDebuffIconSize = legacyVisuals.oldDebuffSize or 18 end
if legacyVisuals.cooldownTimerFontSize == nil then DB.cooldownTimerFontSize = 10 end
if legacyVisuals.drTimerFontSize == nil then DB.drTimerFontSize = 10 end
if legacyVisuals.activeBuffTimerFontSize == nil then DB.activeBuffTimerFontSize = 10 end
if legacyVisuals.activeDebuffTimerFontSize == nil then DB.activeDebuffTimerFontSize = 10 end
DB.cooldownIconSize = ClampTrackerVisual(DB.cooldownIconSize, 14, 44, 18)
DB.drIconSize = ClampTrackerVisual(DB.drIconSize, 14, 44, 18)
DB.activeBuffIconSize = ClampTrackerVisual(DB.activeBuffIconSize, 14, 44, 22)
DB.activeDebuffIconSize = ClampTrackerVisual(DB.activeDebuffIconSize, 14, 44, 18)
DB.cooldownTimerFontSize = ClampTrackerVisual(DB.cooldownTimerFontSize, 7, 22, 10)
DB.drTimerFontSize = ClampTrackerVisual(DB.drTimerFontSize, 7, 22, 10)
DB.activeBuffTimerFontSize = ClampTrackerVisual(DB.activeBuffTimerFontSize, 7, 22, 10)
DB.activeDebuffTimerFontSize = ClampTrackerVisual(DB.activeDebuffTimerFontSize, 7, 22, 10)
DB.showFriendlyNameplates = true
DB.disabledCooldowns = type(DB.disabledCooldowns) == "table" and DB.disabledCooldowns or {}
DB.customDRIcons = type(DB.customDRIcons) == "table" and DB.customDRIcons or {}
DB.drCategoryIconOverrides = type(DB.drCategoryIconOverrides) == "table" and DB.drCategoryIconOverrides or {}
DB.drSpellIconOverrides = type(DB.drSpellIconOverrides) == "table" and DB.drSpellIconOverrides or {}
DB.disabledDRCategories = type(DB.disabledDRCategories) == "table" and DB.disabledDRCategories or {}
DB.customCooldowns = type(DB.customCooldowns) == "table" and DB.customCooldowns or {}
DB.customDR = type(DB.customDR) == "table" and DB.customDR or {}
if DB.compactTrackerVersion ~= 1 then
    DB.iconSize, DB.iconSpacing = 18, 2
    DB.activeCCIconSize, DB.activeDefensiveIconSize, DB.debuffIconSize = 23, 22, 16
    DB.maxActiveCCIcons, DB.maxActiveDefensiveIcons, DB.maxDebuffIcons = 2, 2, 4
    DB.maxCooldownIcons, DB.maxDRIcons = 4, 6
    DB.nameplateYOffset, DB.cooldownRowGap, DB.targetYOffset, DB.frameRowGap = 3, 1, 4, 2
    DB.compactTrackerVersion = 1
end

-- Contain every addon callback error. A faulty callback must not produce repeated UI errors.
local runtimeErrors, reportedErrors = FWRuntimeErrors, {}
local function Protected(label, fn, ...)
    local ok, a, b, c, d, e = pcall(fn, ...)
    if ok then return true, a, b, c, d, e end
    local message = tostring(a)
    local key = tostring(label) .. "|" .. message
    local now = (GetTime and GetTime()) or 0
    local where = tostring(label)
    local last = runtimeErrors[#runtimeErrors]
    if last and last.where == where and last.message == message and now - (last.time or 0) < 5 then
        last.repeats = (last.repeats or 1) + 1
        last.time = now
    else
        runtimeErrors[#runtimeErrors + 1] = { where = where, message = message, time = now, repeats = 1 }
        if #runtimeErrors > 50 then table.remove(runtimeErrors, 1) end
    end
    -- Deliberately do not print from recurring callbacks. Diagnostics are opt-in:
    -- /fwa errors prints the latest captured failures when the user requests them.
    reportedErrors[key] = true
    return false, a
end

local function SafeCall(fn, ...)
    if type(fn) ~= "function" then return false end
    local ok, a, b, c, d, e = pcall(fn, ...)
    if not ok then return false end
    return true, a, b, c, d, e
end

-- Midnight marks some API results as secret. Never compare, convert, or index them.
local function IsSecret(value)
    -- The custom Firestorm client used by this addon exposes the unit, aura and
    -- cooldown values to Lua. Do not apply retail's secret-value rejection here.
    return false
end

local function SafeField(object, key)
    if object == nil or IsSecret(object) then return nil end
    local ok, value = pcall(function() return object[key] end)
    if ok and not IsSecret(value) then return value end
    return nil
end

local function SafeString(value)
    if IsSecret(value) or type(value) ~= "string" then return nil end
    return value
end

local function SafeNumber(value)
    if IsSecret(value) then return nil end
    local ok, number = pcall(tonumber, value)
    if ok and type(number) == "number" then return number end
    return nil
end

local function SafeBoolean(value)
    if IsSecret(value) then return nil end
    local ok, result = pcall(function() return value == true end)
    if ok then return result end
    return nil
end

local function SafeAfter(delay, fn)
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(delay, function() Protected("timer", fn) end)
    else
        Protected("timer fallback", fn)
    end
end

local function Now()
    local ok, value = SafeCall(GetTime)
    if ok and type(value) == "number" then return value end
    return 0
end

local function Clamp(value, low, high)
    value = tonumber(value) or low
    if value < low then return low end
    if value > high then return high end
    return value
end

local function IsTrue(value)
    return SafeBoolean(value) == true
end

local function UnitExistsSafe(unit)
    local ok, value = SafeCall(UnitExists, unit)
    return ok and SafeBoolean(value) == true
end

local function GetGUID(unit)
    -- Do not gate UnitGUID behind UnitExists: some patched/restricted clients return
    -- a secret boolean from UnitExists while the GUID itself is readable.
    local ok, guid = SafeCall(UnitGUID, unit)
    guid = ok and SafeString(guid) or nil
    if not guid then return nil end
    local matchOK, isPlayer = pcall(string.match, guid, "^Player%-")
    if matchOK and isPlayer then return guid end
    return nil
end

local function UnitBoolean(fn, unit)
    local ok, value = SafeCall(fn, unit)
    if not ok then return nil end
    return SafeBoolean(value)
end

local function IsPlayerUnit(unit, guid)
    if not SafeString(guid) then return false end
    local matchOK, isPlayer = pcall(string.match, guid, "^Player%-")
    if not matchOK or not isPlayer then return false end
    -- A readable Player- GUID is conclusive; UnitIsPlayer can itself be secret on
    -- modified Firestorm builds, so it is deliberately not required.
    return true
end

local function IsEnemyUnit(unit)
    local ok, value = SafeCall(UnitIsEnemy, "player", unit)
    if ok then
        local result = SafeBoolean(value)
        if result ~= nil then return result end
    end
    ok, value = SafeCall(UnitCanAttack, "player", unit)
    if ok then return SafeBoolean(value) end
    return nil -- unknown is not the same as friendly
end

local function IsNameplateUnit(unit)
    return type(unit) == "string" and unit:match("^nameplate%d+$") ~= nil
end

local function GetTrackerNameplateUnitToken(plate)
    local token = SafeString(SafeField(plate, "unitToken"))
        or SafeString(SafeField(plate, "namePlateUnitToken"))
    if IsNameplateUnit(token) then return token end
    local unitFrame = SafeField(plate, "UnitFrame")
    token = unitFrame and (SafeString(SafeField(unitFrame, "unit"))
        or SafeString(SafeField(unitFrame, "displayedUnit")))
    if IsNameplateUnit(token) then return token end
    return nil
end

local spellInfoCache, spellNameCache, spellTextureCache, importantAuraCache = {}, {}, {}, {}

local function GetSpellInfoSafe(spellID)
    spellID = SafeNumber(spellID)
    if not spellID then return nil end
    local cached = spellInfoCache[spellID]
    if cached ~= nil then return cached ~= false and cached or nil end
    if C_Spell and type(C_Spell.GetSpellInfo) == "function" then
        local ok, info = SafeCall(C_Spell.GetSpellInfo, spellID)
        if ok and type(info) == "table" and not IsSecret(info) then
            spellInfoCache[spellID] = info
            return info
        end
    end
    spellInfoCache[spellID] = false
    return nil
end

local function GetSpellName(spellID)
    spellID = SafeNumber(spellID)
    if not spellID then return "Unknown spell" end
    if spellNameCache[spellID] then return spellNameCache[spellID] end
    local info = GetSpellInfoSafe(spellID)
    local name = (info and SafeString(SafeField(info, "name"))) or ("Spell " .. tostring(spellID))
    spellNameCache[spellID] = name
    return name
end

local function ResolveTrackerCustomIcon(key)
    if type(key) ~= "string" then return nil end

    local function ResolveEntry(entry)
        if type(entry) == "table" then
            local texture = entry.fileID or entry.fileId or entry.textureFileID or entry.textureFileId
                or entry.iconFileID or entry.texture or entry.iconTexture or entry.resolvedTexture
                or entry.icon
            if (type(texture) == "number" and texture > 0)
                or (type(texture) == "string" and texture ~= "") then
                return texture
            end

            local iconSpellID = SafeNumber(entry.spellID or entry.iconSpellID
                or entry.iconSpellId or entry.spellId or entry.spell or entry.iconID)
            if iconSpellID and iconSpellID > 0 then
                if C_Spell and type(C_Spell.GetSpellTexture) == "function" then
                    local ok, value = SafeCall(C_Spell.GetSpellTexture, iconSpellID)
                    if ok and value ~= nil and not IsSecret(value) and (tonumber(value) or 1) > 0
                        and tonumber(value) ~= UNKNOWN_ICON
                        and not (type(value) == "string" and value:lower():find("question", 1, true)) then
                        return value
                    end
                end
                if C_Spell and type(C_Spell.GetSpellInfo) == "function" then
                    local ok, info = SafeCall(C_Spell.GetSpellInfo, iconSpellID)
                    if ok and type(info) == "table" and not IsSecret(info) then
                        local value = SafeField(info, "iconID") or SafeField(info, "icon")
                            or SafeField(info, "originalIconID")
                        if value ~= nil and not IsSecret(value) and (tonumber(value) or 1) > 0
                            and tonumber(value) ~= UNKNOWN_ICON
                            and not (type(value) == "string" and value:lower():find("question", 1, true)) then
                            return value
                        end
                    end
                end
                if type(GetSpellInfo) == "function" then
                    local ok, first, second, third = SafeCall(GetSpellInfo, iconSpellID)
                    local value
                    if type(first) == "table" then
                        value = SafeField(first, "iconID") or SafeField(first, "icon")
                            or SafeField(first, "originalIconID")
                    else
                        value = third -- legacy GetSpellInfo tuple: name, rank, icon, ...
                    end
                    if ok and value ~= nil and not IsSecret(value) and (tonumber(value) or 1) > 0
                        and tonumber(value) ~= UNKNOWN_ICON
                        and not (type(value) == "string" and value:lower():find("question", 1, true)) then
                        return value
                    end
                end
            end
        elseif type(entry) == "number" then
            if entry > 0 then return entry end
        elseif type(entry) == "string" and entry ~= "" then
            return entry
        end
        return nil
    end

    local uiDB = FirestormRoot.ui
    local icons = uiDB and uiDB.customIcons
    local wanted = key:lower():gsub("%s+", "")
    local uiEntry = icons and (icons[key] or icons[wanted])
    if uiEntry == nil and type(icons) == "table" then
        for savedKey, savedValue in pairs(icons) do
            if type(savedKey) == "string" and savedKey:lower():gsub("%s+", "") == wanted then
                uiEntry = savedValue
                break
            end
        end
    end

    -- Try the UI SavedVariables entry first, but do not let a stale/broken legacy
    -- spellID entry mask a valid tracker-owned direct texture entry.
    local texture = ResolveEntry(uiEntry)
    if texture ~= nil then return texture end

    if type(DB.customDRIcons) == "table" then
        local trackerIcons = DB.customDRIcons
        local token = wanted:gsub("^dr_category:", "")
            :gsub("^dr_category_", ""):gsub("^dr:", ""):gsub("^dr_spell:", "")
            :gsub("^dr_spell_", "")
        local trackerCandidates = { key, wanted, token }
        local checked = {}
        for _, candidate in ipairs(trackerCandidates) do
            if candidate ~= "" and not checked[candidate] then
                checked[candidate] = true
                texture = ResolveEntry(trackerIcons[candidate])
                if texture ~= nil then return texture end
            end
        end
        for savedKey, savedValue in pairs(trackerIcons) do
            if type(savedKey) == "string" and savedKey:lower():gsub("%s+", "") == wanted then
                texture = ResolveEntry(savedValue)
                if texture ~= nil then return texture end
            end
        end
    end

    -- Compatibility with older builds that exposed the UI icon resolver.
    local bridge = FirestormWaittnbleedUIBridge
    if bridge and type(bridge.ResolveCustomIcon) == "function" then
        local ok, bridged = pcall(bridge.ResolveCustomIcon, key)
        if ok and bridged ~= nil and not IsSecret(bridged) and (tonumber(bridged) or 1) > 0
            and tonumber(bridged) ~= UNKNOWN_ICON
            and not (type(bridged) == "string" and bridged:lower():find("question", 1, true)) then
            return bridged
        end
    end
    return nil
end
local function GetSpellTexture(spellID, customKey)
    local custom = customKey and ResolveTrackerCustomIcon(customKey)
    if custom ~= nil then return custom end
    spellID = SafeNumber(spellID)
    if not spellID then return UNKNOWN_ICON end
    local cached = spellTextureCache[spellID]
    if cached ~= nil then return cached end
    local texture
    if C_Spell and type(C_Spell.GetSpellTexture) == "function" then
        local ok, value = SafeCall(C_Spell.GetSpellTexture, spellID)
        if ok and value then texture = value end
    end
    if not texture then
        local info = GetSpellInfoSafe(spellID)
        texture = info and (SafeField(info, "iconID") or SafeField(info, "icon"))
    end
    texture = texture or UNKNOWN_ICON
    spellTextureCache[spellID] = texture
    return texture
end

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
    [427773] = "disorient", -- Blind (applied aura ID in current 12.0.7 data.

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
    [203123] = "stun", [163505] = "stun",
    [5211] = "stun", [202244] = "stun", [325321] = "stun",
    [372245] = "stun", [408544] = "stun", [117526] = "stun",
    [357021] = "stun", [24394] = "stun", [389831] = "stun",
    [119381] = "stun", [458605] = "stun", [202346] = "stun",
    [853] = "stun", [255941] = "stun", [64044] = "stun",
    [200200] = "stun", [1833] = "stun", [408] = "stun", [1260833] = "stun",
    [118905] = "stun", [118345] = "stun", [305485] = "stun",
    [89766] = "stun", [171017] = "stun", [171018] = "stun",
    [30283] = "stun", [385954] = "stun", -- Shockwave is tracked by applied aura 132168, not cast-only alias 46968.
    [132168] = "stun", [145047] = "stun", [132169] = "stun",
    [105771] = "stun", -- Warbringer/Charge applied stun aura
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
    [157997] = "root", -- Ice Nova
    [370970] = "root", -- The Hunt

    -- Silence
    -- Rogue aura identities verified in the supplied BG capture: 1330 = Garrote - Silence;
    -- 703 = Garrote bleed only (not DR); 256148 = Iron Wire damage reduction (not DR).
    [47476] = "silence", [374776] = "silence", [204490] = "silence",
    [410065] = "silence", [202933] = "silence", [356727] = "silence",
    [354831] = "silence", [355596] = "silence", [217824] = "silence",
    [15487] = "silence", [1330] = "silence", [196364] = "silence",
    [81261] = "silence", -- Solar Beam applied silence aura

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
    [431620] = "knockback", [186387] = "knockback", -- Ursol's Vortex is tracked by applied aura 127797, not cast-only alias 102793.
    [236776] = "knockback", [236777] = "knockback", [462031] = "knockback",
    [157981] = "knockback", [51490] = "knockback", [368970] = "knockback",
    [357214] = "knockback",
}

local DR_CATEGORY_ORDER = { "stun", "disorient", "incapacitate", "root", "silence", "disarm", "taunt", "knockback" }
local DR_CATEGORY_NAMES = {
    stun = "Stun", disorient = "Disorient", incapacitate = "Incapacitate",
    root = "Root", silence = "Silence", disarm = "Disarm", taunt = "Taunt", knockback = "Knockback",
}
local DR_CATEGORY_ICONS = {
    stun = 853, disorient = 33786, incapacitate = 118,
    root = 339, silence = 15487, disarm = 236077,
    taunt = 355, knockback = 61391,
}
local DR_CATEGORY_SHORT = {
    stun = "ST", disorient = "DIS", incapacitate = "INC", root = "ROOT",
    silence = "SIL", disarm = "ARM", taunt = "TAUNT", knockback = "KB",
}

-- Estimated baseline cooldown seconds cross-checked against MiniCC 4.6.3 (Interface 120007). Firestorm tuning can differ.
local COOLDOWN_DB = {
[1766] = 15,       -- Kick
    [2139] = 20,       -- Counterspell
    [6552] = 15,       -- Pummel
    [57994] = 12,      -- Wind Shear
    [47528] = 15,      -- Mind Freeze
    [183752] = 15,     -- Disrupt
    [116705] = 15,     -- Spear Hand Strike
    [351338] = 20,     -- Quell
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

    -- Additional interrupt / stop / defensive cooldowns (retail baseline estimates).
    [147362] = 24,      -- Counter Shot
    [187707] = 15,      -- Muzzle
    [19647] = 24,       -- Spell Lock
    [119910] = 24,      -- Spell Lock (Grimoire)
    [20594] = 120,      -- Stoneform
    [42292] = 120,      -- PvP Trinket (legacy ID)
    [195710] = 120,     -- Honorable Medallion
    [208683] = 120,     -- Gladiator's Medallion
    [336126] = 120,     -- Gladiator's Medallion (current arena spell ID)
    [31821] = 120,      -- Aura Mastery
    [633] = 600,        -- Lay on Hands
    [184662] = 60,      -- Shield of Vengeance
    [498] = 60,         -- Divine Protection
    [6940] = 120,       -- Blessing of Sacrifice
    [47585] = 120,      -- Dispersion
    [62618] = 180,      -- Power Word: Barrier
    [108968] = 300,     -- Void Shift
    [740] = 180,        -- Tranquility
    [102342] = 90,      -- Ironbark
    [106898] = 120,     -- Stampeding Roar
    [102560] = 180,     -- Incarnation: Avatar of Ashamane (approx)
    [1966] = 15,        -- Feint
    [1856] = 120,       -- Vanish
    [110960] = 120,      -- Greater Invisibility (estimate)
    [342245] = 50,      -- Alter Time
    [414658] = 240,     -- Ice Cold (talent)
    [122278] = 90,      -- Dampen Harm
    [122783] = 90,      -- Diffuse Magic
    [116849] = 120,     -- Life Cocoon
    [116844] = 45,      -- Ring of Peace
    [115078] = 45,      -- Paralysis
    [115176] = 120,     -- Zen Meditation
    [115310] = 120,     -- Revival
    [198103] = 120,     -- Earth Elemental (not always defensive)
    [98008] = 180,      -- Spirit Link Totem
    [108280] = 180,     -- Healing Tide Totem
    [196555] = 180,     -- Netherwalk
    [187827] = 180,     -- Metamorphosis
    [51052] = 120,      -- Anti-Magic Zone
    [49576] = 25,       -- Death Grip (grip utility)
    [47568] = 120,      -- Empower Rune Weapon
    [108416] = 60,      -- Dark Pact
    [113858] = 120,     -- Dark Soul (varies)
    [18499] = 30,       -- Berserker Rage
    [118038] = 120,     -- Die by the Sword
    [1719] = 90,        -- Recklessness
    [100] = 20,         -- Charge (utility; not really defensive)
    [202168] = 25,      -- Impending Victory? (not universal)
    [370665] = 120,     -- Rescue
    [357210] = 120,     -- Deep Breath (mobility; not defensive)
    [374227] = 120,     -- Zephyr
    [363534] = 60,      -- Rewind

    -- Additional 12.0.7 player PvP cooldowns / interrupt records.
    [1260833] = 20, -- Kidney Shot (Midnight spell ID; 12.0.x baseline)
    [408] = 30, -- Kidney Shot (12.0.7 baseline; custom server may tune)
    [871] = 180, -- Shield Wall
    [19236] = 90, -- Desperate Prayer
    [31850] = 90, -- Ardent Defender
    [53480] = 120, -- Roar of Sacrifice
    [55233] = 90, -- Vampiric Blood
    [78675] = 60, -- Solar Beam (Balance Druid interrupt)
    [86659] = 180, -- Guardian of Ancient Kings
    [106839] = 15, -- Skull Bash (Druid interrupt)
    [109304] = 60, -- Exhilaration
    [122470] = 90, -- Touch of Karma cast alias
    [125174] = 90, -- Touch of Karma
    [132409] = 24, -- Spell Lock (Warlock pet; Demonology can differ)
    [184364] = 108, -- Enraged Regeneration
    [204018] = 300, -- Blessing of Spellwarding (talent variant)
    [204021] = 60, -- Fiery Brand
    [264735] = 90, -- Survival of the Fittest
    [342246] = 50, -- Alter Time
    [342247] = 50, -- Alter Time cast alias
    [357170] = 60, -- Time Dilation
    [370960] = 180, -- Emerald Communion (PvP talent)
    [414659] = 240, -- Ice Cold (canonical talent spell)
    -- Devourer Demon Hunter (Midnight 12.0.7) cooldowns. These keys are cast IDs;
    -- their applied auras are separately classified in the CC/defensive tables.
    [1234195] = 45,  -- Void Nova (2-second stun; applied aura is also 1234195)
    [217832] = 45,   -- Imprison (incapacitate; cast/aura ID)
    [207684] = 120,  -- Sigil of Misery (applied aura 207685; talent may reduce cooldown)
    [452487] = 120,  -- Sigil of Misery cast-ID variant (applied aura 207685)
    [202137] = 90,   -- Sigil of Silence (Vengeance talent; applied aura 204490)
    [1246167] = 90, -- The Hunt (Devourer talent cast ID; 1.5-minute cooldown)
    [370965] = 90,  -- The Hunt legacy/alternate cast ID (applied root aura 370970)
    [1245412] = 30, -- Voidblade (Devourer; 1 charge)
    [1241937] = 60, -- Soul Immolation (Devourer; 1 charge, self-heal)
}

-- The CC aura IDs below mirror BetterBlizzPlates 2.1.0c's active CC filters.
-- They are used only to identify currently applied CC auras; DR history is still
-- calculated separately by DR_SPELLS above.
local IMPORTANT_CC_AURAS = {
    [99] = true, [118] = true, [122] = true, [339] = true, [408] = true, [1260833] = true, [605] = true, [710] = true, [853] = true,
    [1098] = true, [1330] = true, [1513] = true, [1776] = true, [1833] = true, [2094] = true, [2637] = true, [3355] = true,
    [5211] = true, [5246] = true, [5484] = true, [6358] = true, [6770] = true, [6789] = true, [8122] = true, [9484] = true,
    [10326] = true, [15487] = true, [20066] = true, [20549] = true, [22703] = true, [24394] = true, [28271] = true, [28272] = true,
    [30283] = true, [31661] = true, [31935] = true, [32752] = true, [33395] = true, [33786] = true, [45334] = true, [47476] = true,
    [51514] = true, [61025] = true, [61305] = true, [61721] = true, [61780] = true, [64044] = true, [64695] = true, [77505] = true,
    [81261] = true, [82691] = true, [87204] = true, [89766] = true, [91797] = true, [91800] = true, [102359] = true, [105421] = true,
    [105771] = true, [107079] = true, [108194] = true, [114404] = true, [115078] = true, [115268] = true, [116706] = true, [117526] = true,
    [118345] = true, [118699] = true, [118905] = true, [119381] = true, [126819] = true, [130616] = true, [132168] = true,
    [132169] = true, [157997] = true, [161353] = true, [161354] = true, [161355] = true, [161372] = true, [163505] = true, [170855] = true,
    [179057] = true, [190925] = true, [196364] = true, [196942] = true, [197214] = true, [198121] = true, [198909] = true, [199042] = true,
    [199085] = true, [200196] = true, [200200] = true, [201787] = true, [202244] = true, [202274] = true, [202346] = true,
    [203123] = true, [203337] = true, [204085] = true, [204490] = true, [205364] = true, [205630] = true, [207167] = true, [207685] = true,
    [207777] = true, [208618] = true, [209749] = true, [210141] = true, [210873] = true, [211004] = true, [211010] = true, [211015] = true,
    [211881] = true, [212638] = true, [213491] = true, [213688] = true, [213691] = true, [214459] = true, [217824] = true, [217832] = true,
    [221527] = true, [221562] = true, [228600] = true, [233395] = true, [233759] = true, [235963] = true, [236077] = true, [236236] = true,
    [247564] = true, [255723] = true, [255941] = true, [261589] = true, [269352] = true, [277778] = true, [277784] = true, [277787] = true,
    [277792] = true, [285515] = true, [287254] = true, [287712] = true, [305485] = true, [307871] = true, [309328] = true, [316593] = true,
    [316595] = true, [321395] = true, [323996] = true, [324382] = true, [334693] = true, [353084] = true, [355689] = true, [356356] = true,
    [356727] = true, [356738] = true, [357021] = true, [358861] = true, [360806] = true, [370970] = true, [372245] = true, [374776] = true, [377048] = true, [378760] = true, [383121] = true, [385149] = true, [385954] = true, [386770] = true, [388673] = true,
    [389831] = true, [391622] = true, [392061] = true, [393456] = true, [407031] = true, [407032] = true, [410065] = true, [410201] = true,
    [427773] = true, [445134] = true, [451517] = true, [454787] = true, [460392] = true, [460614] = true,
    -- 12.0.7 parity additions: applied DR effects that were present in DR_SPELLS
    -- but missing from the explicit major-CC/nameplate list.
    [39965] = true, [55536] = true, [75148] = true, [145047] = true, [162480] = true, [171017] = true, [171018] = true, [201158] = true, [202933] = true, [268966] = true, [324263] = true, [325321] = true, [331866] = true, [332423] = true, [342375] = true, [354831] = true, [355596] = true, [357768] = true, [378441] = true, [408544] = true, [458605] = true, [460396] = true, [461489] = true, [1234195] = true,
    -- Wave of Debilitation: Void Nova follow-up slow/attack-cast-speed debuff;
    -- deliberately displayed as a major CC-related debuff, but it is NOT a DR application.
    [453263] = true,
}

-- Major active defensive aura IDs mirror BetterBlizzPlates 2.1.0c's defensive list.
-- These appear to the right of the enemy nameplate while the defensive is active.
local BIG_DEFENSIVE_AURAS = {
    [498] = true, [642] = true, [871] = true, [974] = true, [1022] = true, [5277] = true, [6940] = true, [8178] = true,
    [15286] = true, [18499] = true, [22812] = true, [22842] = true, [23920] = true, [29166] = true, [31224] = true, [31230] = true,
    [31850] = true, [33206] = true, [45182] = true, [45438] = true, [47585] = true, [47788] = true, [48707] = true, [48743] = true,
    [48792] = true, [49039] = true, [53480] = true, [61336] = true, [79206] = true, [81782] = true, [86659] = true, [97463] = true,
    [102342] = true, [102558] = true, [104773] = true, [108271] = true, [108416] = true, [113862] = true, [116849] = true, [117679] = true,
    [118038] = true, [120954] = true, [122278] = true, [122783] = true, [125174] = true, [132158] = true, [132578] = true, [145629] = true,
    [147833] = true, [161495] = true, [184364] = true, [184662] = true, [186265] = true, [196555] = true, [199450] = true, [199507] = true,
    [201633] = true, [202162] = true, [202748] = true, [204018] = true, [209426] = true, [209584] = true, [210256] = true, [210294] = true,
    [212295] = true, [212641] = true, [212704] = true, [212800] = true, [213610] = true, [213664] = true, [213871] = true, [216331] = true,
    [228050] = true, [232559] = true, [232707] = true, [232708] = true, [248519] = true, [264735] = true, [269513] = true, [289655] = true,
    [305497] = true, [317929] = true, [319454] = true, [342246] = true, [345231] = true, [353319] = true, [354610] = true, [357170] = true,
    [359816] = true, [363534] = true, [363916] = true, [370889] = true, [370960] = true, [374348] = true, [374349] = true, [377362] = true,
    [378078] = true, [378081] = true, [378441] = true, [378464] = true, [383648] = true, [384100] = true, [385391] = true, [390239] = true,
    [403876] = true, [408558] = true, [409293] = true, [410358] = true, [414658] = true, [421453] = true, [424655] = true, [432180] = true,
    [443026] = true, [443609] = true, [444741] = true, [454863] = true, [456499] = true, [462823] = true, [473909] = true, [1219209] = true,
    [1221107] = true,
    [1241937] = true, -- Soul Immolation (Devourer; 5-second self-heal / defensive window)
}

local runtime = {
    tokenGUID = {},
    nameplateGUID = {},
    visibleNameplates = {},
    nameplateEpoch = {},
    nameplateEventGUID = {},
    plateOverlays = {},
    arenaTrinkets = {},
    playerInfo = {},
    drStates = {},
    activeDRAuras = {},
    -- Aura instance IDs can differ between unit-token aliases. The DR application
    -- identity is therefore destination-GUID + applied spell/source/start-time;
    -- this index maps each alias's (unit token, auraInstanceID) to that identity.
    drAuraUnitIndex = {},
    -- Retained for the match so a late duplicate alias callback cannot count a
    -- removed application a second time.
    drSeenApplications = {},
    displayAuras = {},
    cooldowns = {},
    castDedup = {},
    errors = runtimeErrors,
    stats = { castsSeen = 0, cooldownsTracked = 0, drApplies = 0, drRemoves = 0,
        duplicateCasts = 0, duplicateAuras = 0, unknownDR = 0, platesSeen = 0,
        combatLogEvents = 0, combatLogCooldowns = 0 },
    lastRefresh = 0,
    lastTick = 0,
    previewAllNameplates = false,
    previewFrame = nil,
    targetOverlay = nil,
    focusOverlay = nil,
    -- The target/focus frames are reused for different units. Keep a strict
    -- GUID binding just like nameplate overlays so stale rows cannot follow a
    -- recycled "target" or "focus" token.
    unitFrameGUID = { target = nil, focus = nil },
    unitRebindSerial = { target = 0, focus = 0 },
    unitRebindPending = { target = false, focus = false },
    matchSessionActive = false,
    bindingsSuspended = false,
    lastNameplateReconcile = 0,
    playerDeadAt = nil,
}

local function ResetObservedSession(reason)
    -- All observation state is deliberately in memory only. It survives nameplate
    -- removal, death/rez and loading-screen transitions; a full reset is reserved
    -- for a new battleground, leaving the PvP instance, or /reload.
    for _, overlay in pairs(runtime.plateOverlays) do
        if overlay then pcall(overlay.Hide, overlay) end
    end
    if runtime.targetOverlay then pcall(runtime.targetOverlay.Hide, runtime.targetOverlay) end
    if runtime.focusOverlay then pcall(runtime.focusOverlay.Hide, runtime.focusOverlay) end

    runtime.tokenGUID = {}
    runtime.nameplateGUID = {}
    runtime.visibleNameplates = {}
    runtime.nameplateEpoch = {}
    runtime.nameplateEventGUID = {}
    runtime.plateOverlays = {}
    runtime.arenaTrinkets = {}
    runtime.playerInfo = {}
    runtime.drStates = {}
    runtime.activeDRAuras = {}
    runtime.drAuraUnitIndex = {}
    runtime.drSeenApplications = {}
    runtime.displayAuras = {}
    runtime.cooldowns = {}
    runtime.castDedup = {}
    runtime.targetOverlay = nil
    runtime.focusOverlay = nil
    runtime.unitFrameGUID = { target = nil, focus = nil }
    runtime.unitRebindPending = { target = false, focus = false }
    runtime.unitRebindSerial = runtime.unitRebindSerial or { target = 0, focus = 0 }
    runtime.unitRebindSerial.target = (runtime.unitRebindSerial.target or 0) + 1
    runtime.unitRebindSerial.focus = (runtime.unitRebindSerial.focus or 0) + 1
    runtime.lastRefresh = 0
    runtime.lastTick = 0
    runtime.lastDedupPrune = 0
    runtime.sessionResetReason = tostring(reason or "new session")
    runtime.sessionResetAt = Now()
    runtime.matchSessionActive = reason == "new battleground"
    runtime.bindingsSuspended = false
    runtime.stats = {
        castsSeen = 0, cooldownsTracked = 0, drApplies = 0, drRemoves = 0,
        duplicateCasts = 0, duplicateAuras = 0, unknownDR = 0, platesSeen = 0,
        combatLogEvents = 0, combatLogCooldowns = 0,
    }
end

-- A loading screen/nameplate teardown is not a new battleground. Hide visual
-- bindings and discard recyclable unit tokens, but preserve GUID-keyed PvP history.
local function SuspendTrackerBindings(reason)
    for _, overlay in pairs(runtime.plateOverlays) do
        if overlay then pcall(overlay.Hide, overlay) end
    end
    if runtime.targetOverlay then pcall(runtime.targetOverlay.Hide, runtime.targetOverlay) end
    if runtime.focusOverlay then pcall(runtime.focusOverlay.Hide, runtime.focusOverlay) end

    runtime.tokenGUID = {}
    runtime.nameplateGUID = {}
    runtime.visibleNameplates = {}
    runtime.nameplateEventGUID = {}
    runtime.unitFrameGUID = { target = nil, focus = nil }
    runtime.unitRebindPending = { target = false, focus = false }
    runtime.unitRebindSerial = runtime.unitRebindSerial or { target = 0, focus = 0 }
    runtime.unitRebindSerial.target = (runtime.unitRebindSerial.target or 0) + 1
    runtime.unitRebindSerial.focus = (runtime.unitRebindSerial.focus or 0) + 1
    -- Bump prior epochs so delayed callbacks from before the transition cannot bind.
    for unit, epoch in pairs(runtime.nameplateEpoch) do
        runtime.nameplateEpoch[unit] = (epoch or 0) + 1
    end
    runtime.lastRefresh = 0
    runtime.lastTick = 0
    runtime.lastNameplateReconcile = 0
    runtime.bindingsSuspended = true
    runtime.bindingSuspendReason = tostring(reason or "world transition")
    runtime.bindingSuspendedAt = Now()
end

local function GetDBCooldown(spellID, forObservation)
    local key = tostring(spellID)
    if not forObservation and DB.disabledCooldowns[key] == true then return nil end
    local custom = DB.customCooldowns[key]
    if type(custom) == "number" then return custom end
    if custom == false or custom == "OFF" then
        -- OFF is a presentation choice, not a request to discard observations.
        if forObservation then return COOLDOWN_DB[spellID] end
        return nil
    end
    return COOLDOWN_DB[spellID]
end

-- These IDs are cast markers, utility markers, or non-CC side effects in the
-- supplied 12.0.7 battleground capture. They must never enter the DR state machine,
-- even if a previous SavedVariables file contains a stale customDR entry.
local DR_HARD_EXCLUSIONS = {
    [703] = true,       -- Garrote bleed (not the Garrote silence)
    [256148] = true,    -- Iron Wire (not CC / not DR)
    [127797] = true,    -- Ursol's Vortex marker aura (zero-duration)
    [200166] = true,    -- Metamorphosis (not a stun)
    [376080] = true,    -- Champion's Spear marker (not CC / not DR)
    [46968] = true,     -- Shockwave cast ID; applied stun is 132168
    [78675] = true,     -- Solar Beam cast ID; applied silence is 81261
    [115750] = true,    -- Blinding Light cast ID; applied aura is 105421
    [207684] = true,    -- Sigil of Misery cast ID; applied aura is 207685
    [452487] = true,    -- Sigil of Misery cast ID variant; applied aura is 207685
    [132469] = true,    -- Typhoon cast ID; applied knockback aura is 61391
    [395473] = true,    -- Incapacitating Roar cast ID; applied aura is 99
    [1265384] = true,   -- Absolute Zero cast ID; applied stun aura is 377048
    [370965] = true,    -- The Hunt cast ID; applied root aura is 370970
    [102793] = true,    -- Ursol's Vortex cast ID; 127797 is only a marker
}

-- Applied-aura identities verified against the capture's cast/aura crosswalk.
-- These win over old per-spell custom mappings so prior misclassifications do not
-- silently return after upgrading from 1.9.x / an intermediate 1.10 build.
local VERIFIED_APPLIED_DR = {
    [1330] = "silence",       -- Garrote - Silence, separate from 703 bleed
    [132168] = "stun",        -- Shockwave
    [81261] = "silence",      -- Solar Beam
    [105421] = "disorient",   -- Blinding Light
    [207685] = "disorient",   -- Sigil of Misery
    [61391] = "knockback",    -- Typhoon
    [99] = "incapacitate",    -- Incapacitating Roar
    [377048] = "stun",        -- Absolute Zero
    [370970] = "root",        -- The Hunt
}

local function GetDRCategories(spellID)
    -- Applied aura ID, not the spell cast name or a cast ID, is authoritative.
    spellID = SafeNumber(spellID)
    if not spellID or DR_HARD_EXCLUSIONS[spellID] then return nil end
    local verified = VERIFIED_APPLIED_DR[spellID]
    if verified then return { verified } end
    local custom = DB.customDR[tostring(spellID)]
    if type(custom) == "string" then return { custom } end
    local value = DR_SPELLS[spellID]
    if type(value) == "string" then return { value } end
    if type(value) == "table" then return value end
end

local function CategoryEnabled(category)
    local override = DB.disabledDRCategories[category]
    if override == true then return false end
    if override == false then return true end
    if category == "taunt" and not DB.includeTauntDR then return false end
    if category == "knockback" and not DB.includeKnockbackDR then return false end
    return true
end

local function GetPlayerRecord(guid)
    local record = runtime.playerInfo[guid]
    if not record then
        record = { guid = guid, firstSeen = Now(), lastSeen = Now(), enemy = nil, visibilityLostAt = nil }
        runtime.playerInfo[guid] = record
    end
    record.lastSeen = Now()
    return record
end

local function GetDRState(guid, category)
    runtime.drStates[guid] = runtime.drStates[guid] or {}
    local state = runtime.drStates[guid][category]
    if not state then
        state = {
            category = category,
            -- history contains one record per distinct observed application in the
            -- current DR cycle. active contains only those records still applied.
            history = {},             -- distinct addedAuras applications observed this session
            baseline = {},            -- distinct auras first discovered in a snapshot, not an add event
            active = {},
            activeCount = 0,
            count = 0,                 -- history + baseline; minimum observed applications in this cycle
            known = DB.assumeFirstSeenFull == true,
            resetAt = nil,
            currentSpellID = nil,
            lastAppliedAt = nil,
            lastRemovedAt = nil,
            unverifiedApplications = 0,
        }
        runtime.drStates[guid][category] = state
    end
    state.history = type(state.history) == "table" and state.history or {}
    state.baseline = type(state.baseline) == "table" and state.baseline or {}
    state.active = type(state.active) == "table" and state.active or {}
    return state
end

local function CountActive(state)
    local count = 0
    for _ in pairs(state.active or {}) do count = count + 1 end
    state.activeCount = count
    return count
end

local function CountApplications(state)
    -- An addedAuras delta is a verified application. A snapshot-only aura is also
    -- evidence that at least one application happened in this DR cycle, but it is
    -- marked baseline/uncertain until a matching add delta promotes it to history.
    -- This prevents the next observed application from incorrectly remaining yellow
    -- merely because the first aura was already active when we first saw the player.
    local count = 0
    for _ in pairs(state.history or {}) do count = count + 1 end
    for _ in pairs(state.baseline or {}) do count = count + 1 end
    state.count = count
    return count
end

local function GetDRResetWindow(category)
    if category == "knockback" then
        return tonumber(DB.knockbackResetSeconds) or 10.5
    end
    return tonumber(DB.drResetSeconds) or 16.5
end

local function ResetDRIfExpired(state, now)
    if (state.activeCount or 0) == 0 and state.resetAt and now >= state.resetAt then
        state.history = {}
        state.baseline = {}
        state.count = 0
        state.known = true
        state.resetAt = nil
        state.unverifiedApplications = 0
        state.lastAppliedAt = nil
        state.lastRemovedAt = nil
        state.currentSpellID = nil
        state.unknownReason = nil
        return true
    end
    return false
end

-- 1.23.0 repair: this helper block is required by the active tracker pipeline.
-- 1.22.0 accidentally removed it while leaving ObserveUnit, GetAura* and
-- ScanDisplayAuras callers in HandleUnitAura / HandleCastSuccess / ScanUnitAuras.
-- Their callbacks were protected, so the nil-function errors were swallowed and
-- CD/DR collection stopped without an obvious UI error.
local function IsGUIDStillObservable(guid)
    for unit in pairs(runtime.visibleNameplates) do
        if runtime.nameplateGUID[unit] == guid and GetGUID(unit) == guid then return true end
    end
    for unit, mappedGUID in pairs(runtime.tokenGUID) do
        if mappedGUID == guid and GetGUID(unit) == guid then return true end
    end
    for _, unit in ipairs({ "target", "focus", "mouseover", "targettarget", "focustarget", "softenemy" }) do
        if GetGUID(unit) == guid then return true end
    end
    return false
end

local function MarkVisibilityLostIfNeeded(guid)
    if not guid or IsGUIDStillObservable(guid) then return end
    local record = GetPlayerRecord(guid)
    record.visibilityLostAt = Now()
end

local function ObserveUnit(unit, reason)
    local guid = GetGUID(unit)
    if not guid then return nil end
    local oldGUID = runtime.tokenGUID[unit]
    if oldGUID and oldGUID ~= guid then
        runtime.tokenGUID[unit] = nil
        if runtime.nameplateGUID[unit] == oldGUID then runtime.nameplateGUID[unit] = nil end
        MarkVisibilityLostIfNeeded(oldGUID)
    end
    runtime.tokenGUID[unit] = guid
    local record = GetPlayerRecord(guid)
    local ok, value = SafeCall(UnitName, unit)
    if ok then record.name = SafeString(value) or record.name end
    local okClass, _, classFile = SafeCall(UnitClass, unit)
    if okClass then record.class = SafeString(classFile) or record.class end
    record.enemy = IsEnemyUnit(unit)
    if record.visibilityLostAt then
        -- Preserve observed GUID history across ordinary visibility gaps. The same
        -- player may reappear later in the same BG; cooldown readyAt timestamps and
        -- each DR category's resetAt continue aging in the background.
        record.visibilityLostAt = nil
    end
    return guid
end

local function GetAuraID(aura)
    -- UpsertDisplayAura stores the instance identifier under auraID; raw API
    -- records use auraInstanceID. Accept both so a display snapshot can feed DR.
    local value = SafeField(aura, "auraInstanceID") or SafeField(aura, "auraID")
    if type(value) == "number" or type(value) == "string" then return value end
end

local function GetAuraSpellID(aura)
    return SafeNumber(SafeField(aura, "spellId") or SafeField(aura, "spellID"))
end

local function GetAuraExpiration(aura)
    local value = SafeField(aura, "expirationTime")
    value = SafeNumber(value)
    if value and value > 0 then return value end
end

local function GetAuraDuration(aura)
    local value = SafeField(aura, "duration")
    value = SafeNumber(value)
    if value and value > 0 then return value end
end

local function IsPlayerSourcedAura(aura, sourceUnit)
    if SafeBoolean(SafeField(aura, "isFromPlayerOrPlayerPet")) == true then return true end
    sourceUnit = sourceUnit or SafeString(SafeField(aura, "sourceUnit"))
    if not sourceUnit then return false end
    local okPlayer, isPlayer = SafeCall(UnitIsPlayer, sourceUnit)
    if okPlayer and SafeBoolean(isPlayer) == true then return true end
    local okControlled, controlled = SafeCall(UnitPlayerControlled, sourceUnit)
    if okControlled and SafeBoolean(controlled) == true then return true end
    return false
end

local function IsClientImportantAura(spellID)
    spellID = SafeNumber(spellID)
    if not spellID then return false end
    local cached = importantAuraCache[spellID]
    if cached ~= nil then return cached end
    if not C_Spell or type(C_Spell.IsSpellImportant) ~= "function" then
        importantAuraCache[spellID] = false
        return false
    end
    local ok, value = SafeCall(C_Spell.IsSpellImportant, spellID)
    local important = ok and SafeBoolean(value) == true
    importantAuraCache[spellID] = important
    return important
end

local function GetAuraTexture(aura, spellID)
    local texture = SafeField(aura, "icon") or SafeField(aura, "iconFileID")
    if texture ~= nil and not IsSecret(texture) then return texture end
    return GetSpellTexture(spellID)
end

local function MakeAuraKey(auraID, spellID, sourceGUID, expiration)
    if auraID ~= nil then return "A:" .. tostring(auraID) end
    -- The expiration component distinguishes a later reapplication of the same
    -- spell by the same source while remaining stable across token aliases.
    return "S:" .. tostring(spellID) .. ":" .. tostring(sourceGUID or "unknown")
        .. ":" .. tostring(expiration or "no-expiration")
end

local function UpsertDisplayAura(guid, aura, filterType)
    if not guid or type(aura) ~= "table" or IsSecret(aura) then return nil end
    local spellID = GetAuraSpellID(aura)
    if not spellID then return nil end
    local auraID = GetAuraID(aura)
    local sourceUnit = SafeString(SafeField(aura, "sourceUnit"))
    local sourceGUID = sourceUnit and GetGUID(sourceUnit) or nil
    local key = MakeAuraKey(auraID, spellID, sourceGUID, GetAuraExpiration(aura))
    local harmful = SafeBoolean(SafeField(aura, "isHarmful")) == true
    local helpful = SafeBoolean(SafeField(aura, "isHelpful")) == true
    if filterType == "HARMFUL" then harmful, helpful = true, false end
    if filterType == "HELPFUL" then helpful, harmful = true, false end
    if not harmful and not helpful then return nil end

    local expiration = GetAuraExpiration(aura)
    local duration = GetAuraDuration(aura)
    local name = SafeString(SafeField(aura, "name")) or GetSpellName(spellID)
    local entry = {
        key = key, auraID = auraID, spellID = spellID,
        texture = GetAuraTexture(aura, spellID), name = name,
        sourceUnit = sourceUnit, sourceGUID = sourceGUID,
        fromPlayer = IsPlayerSourcedAura(aura, sourceUnit),
        isHarmful = harmful, isHelpful = helpful,
        expirationTime = expiration, duration = duration,
        startAt = (expiration and duration) and (expiration - duration) or nil,
        applications = SafeNumber(SafeField(aura, "applications")) or 0,
    }
    runtime.displayAuras[guid] = runtime.displayAuras[guid] or {}
    runtime.displayAuras[guid][key] = entry
    return entry
end

local function RemoveDisplayAura(guid, auraID)
    local map = runtime.displayAuras[guid]
    if not map or auraID == nil then return end
    local wanted = tostring(auraID)
    for key, aura in pairs(map) do
        if tostring(aura.auraID) == wanted or key == wanted or key == ("A:" .. wanted) then
            map[key] = nil
        end
    end
end

local function ScanDisplayAuras(unit, guid)
    guid = guid or GetGUID(unit)
    if not guid or not C_UnitAuras or type(C_UnitAuras.GetAuraDataByIndex) ~= "function" then return end
    local snapshot = runtime.displayAuras[guid] or {}
    runtime.displayAuras[guid] = snapshot
    for _, filterType in ipairs({ "HARMFUL", "HELPFUL" }) do
        for index = 1, 80 do
            local ok, aura = SafeCall(C_UnitAuras.GetAuraDataByIndex, unit, index, filterType)
            if not ok or aura == nil then break end
            local spellID = GetAuraSpellID(aura)
            if spellID then
                local auraID = GetAuraID(aura)
                local sourceUnit = SafeString(SafeField(aura, "sourceUnit"))
                local sourceGUID = sourceUnit and GetGUID(sourceUnit) or nil
                local key = MakeAuraKey(auraID, spellID, sourceGUID, GetAuraExpiration(aura))
                local entry = UpsertDisplayAura(guid, aura, filterType)
                if entry then snapshot[key] = entry end
            end
        end
    end
    -- Do not assign a new table here: a nameplate/raid/target alias scan is only
    -- one view of this GUID and must not erase aura records learned from another.
end

local function GetDRAuraSourceGUID(aura)
    local sourceGUID = SafeString(SafeField(aura, "sourceGUID"))
    if sourceGUID then return sourceGUID end
    local sourceUnit = SafeString(SafeField(aura, "sourceUnit"))
    if sourceUnit then
        local ok, guid = SafeCall(UnitGUID, sourceUnit)
        if ok then return SafeString(guid) end
    end
    return nil
end

local function GetDRAuraIdentity(guid, aura, spellID, sourceGUID, now)
    -- The recorder shows that one destination can be observed through changing
    -- nameplate/target aliases. auraInstanceID is alias-scoped on some client paths,
    -- so it is not the primary deduplication key. Applied start-time is stable across
    -- aliases and remains stable when an aura's remaining time is refreshed.
    local auraID = GetAuraID(aura)
    local expiration = GetAuraExpiration(aura)
    local duration = GetAuraDuration(aura)
    local appliedAt
    if expiration and duration then
        appliedAt = expiration - duration
    elseif expiration then
        appliedAt = expiration
    end

    local sourceKey = sourceGUID or "?"
    if appliedAt then
        local bucket = math.floor(appliedAt * 10 + 0.5) -- 100ms alias tolerance
        return "APP:" .. tostring(spellID) .. ":" .. sourceKey .. ":" .. tostring(bucket), auraID, appliedAt
    end
    if auraID ~= nil then
        return "ID:" .. tostring(spellID) .. ":" .. sourceKey .. ":" .. tostring(auraID), auraID, now
    end
    -- Last-resort payloads have neither aura time nor instance ID. Coalesce aliases
    -- in a 500ms slice; confidence is still explicitly marked as inferred.
    local bucket = math.floor((now or 0) * 2 + 0.5)
    return "FALLBACK:" .. tostring(spellID) .. ":" .. sourceKey .. ":" .. tostring(bucket), nil, now
end

local function AddDRAura(guid, unit, aura, fromSnapshot)
    -- Authoritative model:
    --   destination GUID -> category -> application history + active applications
    -- Each application stores source GUID, spell, appliedAt, duration, expirationTime,
    -- and the aliases/aura IDs through which the client exposed it.
    if not guid or not IsPlayerUnit(unit, guid) or not aura or IsSecret(aura) then return false end
    local spellID = GetAuraSpellID(aura)
    if not spellID then return false end
    local categories = GetDRCategories(spellID)
    if not categories then return false end
    if type(categories) == "string" then categories = { categories } end

    local now = Now()
    local sourceGUID = GetDRAuraSourceGUID(aura)
    local auraID = GetAuraID(aura)
    local expiration = GetAuraExpiration(aura)
    local duration = GetAuraDuration(aura)
    if not expiration and duration then expiration = now + duration end
    local identity, identityAuraID, appliedAt = GetDRAuraIdentity(guid, aura, spellID, sourceGUID, now)
    auraID = identityAuraID or auraID
    appliedAt = appliedAt or (expiration and duration and (expiration - duration)) or now

    runtime.activeDRAuras[guid] = runtime.activeDRAuras[guid] or {}
    runtime.drAuraUnitIndex[guid] = runtime.drAuraUnitIndex[guid] or {}
    runtime.drSeenApplications[guid] = runtime.drSeenApplications[guid] or {}

    local activeMap = runtime.activeDRAuras[guid]
    local unitIndex = runtime.drAuraUnitIndex[guid]
    local seenMap = runtime.drSeenApplications[guid]
    local entry = activeMap[identity]

    -- If this path has no useful start-time, recover the active record through the
    -- exact unit-token/aura-ID pair. Do not merge different spell/source applications.
    if not entry and auraID ~= nil then
        local aliasKey = tostring(unit or "?") .. "|" .. tostring(auraID)
        local indexedIdentity = unitIndex[aliasKey]
        local indexed = indexedIdentity and activeMap[indexedIdentity]
        local noStableStart = identity:match("^ID:") or identity:match("^FALLBACK:")
        local sameKnownStart = appliedAt ~= nil and indexed and indexed.appliedAt ~= nil
            and math.abs(appliedAt - indexed.appliedAt) <= 0.11
        -- When either source identity or the clock fields are absent, the exact
        -- alias ID may bridge an otherwise identical record. If both records have
        -- reliable start times, only merge when those start times agree. A reused
        -- auraInstanceID with a different start time is a new application.
        if indexed and indexed.spellID == spellID
            and (not sourceGUID or not indexed.sourceGUID or indexed.sourceGUID == sourceGUID)
            and (noStableStart or sameKnownStart) then
            identity, entry = indexedIdentity, indexed
        end
    end

    local isAdded = fromSnapshot ~= true
    local countedApplication = false
    if entry then
        -- An existing snapshot is promoted once when the real added delta arrives.
        if isAdded and entry.applicationObserved ~= true and not seenMap[identity] then
            countedApplication = true
            entry.applicationObserved = true
            entry.applicationObservedAt = now
            seenMap[identity] = now
        elseif isAdded and not seenMap[identity] then
            -- The history can outlive the active record after an out-of-order remove.
            countedApplication = true
            seenMap[identity] = now
        end
        entry.auraID = auraID or entry.auraID
        entry.spellID = spellID
        entry.sourceGUID = sourceGUID or entry.sourceGUID
        entry.categories = categories
        entry.expirationTime = expiration or entry.expirationTime
        entry.duration = duration or entry.duration
        entry.startAt = appliedAt or entry.startAt
        entry.unit = unit or entry.unit
        entry.lastUpdatedAt = now
        entry.applicationObserved = entry.applicationObserved or isAdded
        entry.key = identity
    else
        -- A second alias callback for an already-seen application must not recreate
        -- or recount it after its first alias has already reported removal.
        local previouslySeen = seenMap[identity] ~= nil
        if isAdded and previouslySeen then return false end
        entry = {
            key = identity,
            auraID = auraID,
            spellID = spellID,
            sourceGUID = sourceGUID,
            categories = categories,
            appliedAt = appliedAt,
            startAt = appliedAt,
            duration = duration,
            expirationTime = expiration,
            unit = unit,
            firstSeenAt = now,
            lastUpdatedAt = now,
            fromSnapshot = fromSnapshot == true,
            applicationObserved = isAdded,
            applicationObservedAt = isAdded and now or nil,
            inferredIdentity = identity:match("^FALLBACK:") ~= nil,
            auraIDs = {},
            aliases = {},
        }
        activeMap[identity] = entry
        if isAdded then
            countedApplication = true
            seenMap[identity] = now
        end
    end

    entry.auraIDs = entry.auraIDs or {}
    entry.aliases = entry.aliases or {}
    if auraID ~= nil then
        entry.auraIDs[tostring(auraID)] = true
        unitIndex[tostring(unit or "?") .. "|" .. tostring(auraID)] = identity
    end
    entry.aliases[tostring(unit or "?")] = true

    for _, category in ipairs(categories) do
        local state = GetDRState(guid, category)
        state.activeCount = CountActive(state)
        ResetDRIfExpired(state, now)
        state.active[identity] = entry
        state.activeCount = CountActive(state)

        if countedApplication and not state.history[identity] then
            -- Promote an earlier snapshot-only record instead of counting it twice.
            state.baseline[identity] = nil
            state.history[identity] = {
                key = identity,
                targetGUID = guid,
                category = category,
                sourceGUID = sourceGUID,
                spellID = spellID,
                appliedAt = appliedAt or now,
                duration = duration,
                expirationTime = expiration,
                auraInstanceID = auraID,
                observedAt = now,
            }
            CountApplications(state)
            state.lastAppliedAt = appliedAt or now
            state.currentSpellID = spellID
        elseif fromSnapshot == true and not state.history[identity]
            and not state.baseline[identity] and not DB.assumeFirstSeenFull then
            state.baseline[identity] = {
                key = identity,
                targetGUID = guid,
                category = category,
                sourceGUID = sourceGUID,
                spellID = spellID,
                appliedAt = appliedAt or now,
                duration = duration,
                expirationTime = expiration,
                auraInstanceID = auraID,
                observedAt = now,
                uncertain = true,
            }
            state.known = false
            state.unknownReason = "first observed in an active-aura snapshot"
            state.unverifiedApplications = (state.unverifiedApplications or 0) + 1
            if not state.currentSpellID then state.currentSpellID = spellID end
            CountApplications(state)
        end
        if countedApplication then state.currentSpellID = spellID end
        state.resetAt = nil
    end

    if countedApplication then
        runtime.stats.drApplies = runtime.stats.drApplies + 1
    else
        runtime.stats.duplicateAuras = runtime.stats.duplicateAuras + 1
    end
    return countedApplication
end

local function RemoveDRAura(guid, auraIDOrKey, removedAura, unit)
    local activeMap = runtime.activeDRAuras[guid]
    if not activeMap then return false end

    local textID = auraIDOrKey ~= nil and tostring(auraIDOrKey) or nil
    local key
    local unitIndex = runtime.drAuraUnitIndex[guid] or {}

    -- Resolve the removal's previousAura payload first. Aura instance IDs can be
    -- recycled by the client; if a late removal reuses an ID that now belongs to a
    -- newer application, the stable spell/source/appliedAt identity must win.
    local removedSpell, removedSource, removedIdentity
    if removedAura and type(removedAura) == "table" then
        removedSpell = GetAuraSpellID(removedAura)
        removedSource = GetDRAuraSourceGUID(removedAura)
        if removedSpell then
            removedIdentity = GetDRAuraIdentity(guid, removedAura, removedSpell, removedSource, Now())
            if activeMap[removedIdentity] then key = removedIdentity end
        end
    end

    -- Tick supplies the canonical application key directly.
    if not key and textID and activeMap[textID] then
        key = textID
    end

    if not key and textID and unit then
        key = unitIndex[tostring(unit) .. "|" .. textID]
    end
    if not key and textID then
        -- Older event payloads may omit the unit token from a normalized removal.
        -- Remove only if the aura ID identifies one unambiguous active application.
        local match
        for aliasKey, identity in pairs(unitIndex) do
            if aliasKey:sub(-#textID) == textID and aliasKey:sub(-(#textID + 1), -(#textID + 1)) == "|" then
                if match and match ~= identity then match = false; break end
                match = identity
            end
        end
        if match then key = match end
    end

    if not key and textID then
        -- Compatibility with entries produced by releases 1.17-1.21.
        local legacy = textID
        if legacy:sub(1, 2) == "A:" or legacy:sub(1, 2) == "S:" then
            for candidate, entry in pairs(activeMap) do
                if entry.auraID ~= nil and tostring(entry.auraID) == legacy:gsub("^[AS]:", "") then
                    key = candidate; break
                end
            end
        end
    end
    if not key then return false end

    local entry = activeMap[key]
    if not entry then return false end
    activeMap[key] = nil

    -- Remove every alias index for this one application; other applications on
    -- the same GUID/category are untouched.
    for aliasKey, identity in pairs(unitIndex) do
        if identity == key then unitIndex[aliasKey] = nil end
    end

    local now = Now()
    local endedAt = now
    if entry.expirationTime and entry.expirationTime > 0 and entry.expirationTime < now then
        endedAt = entry.expirationTime
    end
    entry.active = false
    entry.removedAt = endedAt

    for _, category in ipairs(entry.categories or {}) do
        local state = runtime.drStates[guid] and runtime.drStates[guid][category]
        if state then
            state.active[key] = nil
            state.activeCount = CountActive(state)
            if state.activeCount == 0 then
                state.lastRemovedAt = endedAt
                state.resetAt = endedAt + GetDRResetWindow(category)
                -- Keep application history and the last spell until this category's
                -- reset time expires. The icon can show its reset sweep while inactive.
            elseif state.currentSpellID == entry.spellID then
                local newest, newestAt
                for _, activeEntry in pairs(state.active) do
                    local appliedAt = tonumber(activeEntry.appliedAt or activeEntry.startAt) or 0
                    if not newestAt or appliedAt >= newestAt then
                        newestAt, newest = appliedAt, activeEntry.spellID
                    end
                end
                state.currentSpellID = newest or state.currentSpellID
            end
        end
    end

    runtime.stats.drRemoves = runtime.stats.drRemoves + 1
    return true
end

local function UpdateDRAura(guid, unit, auraID)
    if not guid or GetGUID(unit) ~= guid then return end
    if not C_UnitAuras or type(C_UnitAuras.GetAuraDataByAuraInstanceID) ~= "function" then return end
    local ok, aura = SafeCall(C_UnitAuras.GetAuraDataByAuraInstanceID, unit, auraID)
    if not ok or type(aura) ~= "table" then return end
    -- Treat instance-ID updates as metadata only. AddDRAura(..., true) will update
    -- an existing ledger entry but cannot advance the DR application stage.
    AddDRAura(guid, unit, aura, true)
end

local function ScanUnitAuras(unit)
    local guid = GetGUID(unit)
    if not guid then return end
    local observedGUID = ObserveUnit(unit, "AURA_SCAN")
    if observedGUID ~= guid or not C_UnitAuras
        or type(C_UnitAuras.GetAuraDataByIndex) ~= "function" then return end

    -- A full scan is a baseline source, never a new application. Inspect the
    -- current HARMFUL snapshot directly; never replay stale entries retained in
    -- the presentation cache as if they were still active.
    ScanDisplayAuras(unit, guid)
    for index = 1, 80 do
        local ok, aura = SafeCall(C_UnitAuras.GetAuraDataByIndex, unit, index, "HARMFUL")
        if not ok or aura == nil then break end
        local spellID = GetAuraSpellID(aura)
        if spellID and GetDRCategories(spellID) then AddDRAura(guid, unit, aura, true) end
    end
end

local function MarkDRCategoryHistoryUnknown(category, reason)
    for _, categories in pairs(runtime.drStates) do
        local state = categories[category]
        if state then
            state.known = false
            state.count = 0
            state.active = {}
            state.activeCount = 0
            state.resetAt = nil
            state.unverifiedApplications = (state.unverifiedApplications or 0) + 1
            state.unknownReason = reason or "DR category tracking was interrupted"
        end
    end
end

local function MarkAllDRHistoryUnknown(reason)
    for _, categories in pairs(runtime.drStates) do
        for _, state in pairs(categories) do
            state.known = false
            state.count = 0
            state.active = {}
            state.activeCount = 0
            state.resetAt = nil
            state.unverifiedApplications = (state.unverifiedApplications or 0) + 1
            state.unknownReason = reason or "DR tracking was interrupted"
        end
    end
end

local function ScanKnownPlayerUnits()
    local candidates = { "player", "target", "focus", "mouseover", "targettarget", "focustarget", "softenemy" }
    for index = 1, 4 do candidates[#candidates + 1] = "party" .. index end
    for index = 1, 40 do candidates[#candidates + 1] = "raid" .. index end
    for index = 1, 5 do candidates[#candidates + 1] = "arena" .. index end
    for index = 1, 100 do candidates[#candidates + 1] = "nameplate" .. index end

    local scanned = {}
    for _, unit in ipairs(candidates) do
        local guid = GetGUID(unit)
        if guid then
            ObserveUnit(unit, "PLAYER_ROSTER_SCAN")
            if not scanned[guid] then
                scanned[guid] = true
                ScanUnitAuras(unit)
            end
        end
    end
end

local function RescanObservedUnitsForDR()
    ScanKnownPlayerUnits()
end

local RefreshAll -- forward declaration: aura events refresh the overlays immediately
local RequestRefresh -- coalesced event-driven overlay refresh

local function FirstTableField(object, fieldNames)
    if type(object) ~= "table" then return nil end
    for _, fieldName in ipairs(fieldNames) do
        local value = SafeField(object, fieldName)
        if type(value) == "table" then return value end
    end
    return nil
end

local function GetAuraRecordFromUpdateItem(item)
    if type(item) ~= "table" or IsSecret(item) then return nil end
    local data = SafeField(item, "data")
    if type(data) == "table" and not IsSecret(data) then return data end
    if GetAuraSpellID(item) then return item end
    local previous = SafeField(item, "previousAura")
    if type(previous) == "table" and GetAuraSpellID(previous) then return previous end
    return nil
end

local function GetAuraIDFromUpdateItem(item)
    if type(item) == "number" or type(item) == "string" then return item end
    if type(item) ~= "table" then return nil end
    local id = SafeField(item, "auraInstanceID") or SafeField(item, "auraID") or SafeField(item, "id")
    if id == nil then
        local previous = SafeField(item, "previousAura")
        if type(previous) == "table" then
            id = SafeField(previous, "auraInstanceID") or SafeField(previous, "auraID")
        end
    end
    if type(id) == "number" or type(id) == "string" then return id end
    return nil
end

local function FetchAuraByID(unit, auraID)
    if auraID == nil or not C_UnitAuras
        or type(C_UnitAuras.GetAuraDataByAuraInstanceID) ~= "function" then return nil end
    local ok, aura = SafeCall(C_UnitAuras.GetAuraDataByAuraInstanceID, unit, auraID)
    if ok and type(aura) == "table" then return aura end
    return nil
end

local function HandleUnitAura(unit, updateInfo)
    if type(unit) ~= "string" then return end
    local guid = GetGUID(unit)
    if not guid then return end
    local observedGUID = ObserveUnit(unit, "UNIT_AURA")
    if observedGUID ~= guid then return end

    local fullUpdate = type(updateInfo) ~= "table"
        or SafeBoolean(SafeField(updateInfo, "isFullUpdate")) == true
        or SafeBoolean(SafeField(updateInfo, "full")) == true
        or SafeBoolean(SafeField(updateInfo, "payloadReadError")) == true
    if fullUpdate then
        ScanUnitAuras(unit)
        if RequestRefresh then RequestRefresh() end
        return
    end

    local added = FirstTableField(updateInfo, { "addedAuras", "added" })
    local updated = FirstTableField(updateInfo, { "updatedAuraInstanceIDs", "updated", "updatedIDs" })
    local removed = FirstTableField(updateInfo, { "removedAuraInstanceIDs", "removed", "removedIDs" })
    local needsFullScan = false

    if added then
        for _, item in ipairs(added) do
            local aura = GetAuraRecordFromUpdateItem(item)
            local auraID = GetAuraIDFromUpdateItem(item)
            if not aura and auraID ~= nil then aura = FetchAuraByID(unit, auraID) end
            if aura then
                local displayEntry = UpsertDisplayAura(guid, aura)
                local spellID = GetAuraSpellID(aura)
                -- This is the sole application signal: addedAuras/added. The
                -- GUID+instance key deduplicates the same application reported
                -- through target, raid and nameplate aliases.
                if spellID and GetDRCategories(spellID) then AddDRAura(guid, unit, aura, false) end
                if not displayEntry then needsFullScan = true end
            else
                needsFullScan = true
            end
        end
    end

    if updated then
        for _, item in ipairs(updated) do
            local aura = GetAuraRecordFromUpdateItem(item)
            local auraID = GetAuraIDFromUpdateItem(item)
            if not aura and auraID ~= nil then aura = FetchAuraByID(unit, auraID) end
            if aura then
                local displayEntry = UpsertDisplayAura(guid, aura)
                local spellID = GetAuraSpellID(aura)
                if spellID and GetDRCategories(spellID) then
                    -- updatedAuraInstanceIDs are metadata/stack refreshes, not
                    -- applications. Never advance DR from an update callback.
                    AddDRAura(guid, unit, aura, true)
                end
                if not displayEntry then needsFullScan = true end
            else
                -- A failed lookup is transient on this client. Do not erase a
                -- still-active DR aura just because one alias could not read it.
                needsFullScan = true
            end
        end
    end

    if removed then
        for _, item in ipairs(removed) do
            local auraID = GetAuraIDFromUpdateItem(item)
            local removedAura = GetAuraRecordFromUpdateItem(item)
            if auraID ~= nil then RemoveDisplayAura(guid, auraID) end
            if auraID ~= nil or removedAura then
                RemoveDRAura(guid, auraID, removedAura, unit)
            end
        end
    end

    if needsFullScan then ScanUnitAuras(unit) end
    if RequestRefresh then RequestRefresh() elseif RefreshAll then RefreshAll() end
end
local function HandleCastSuccess(unit, castGUID, spellID)
    -- Collection is independent of whether the UI/tracker is visible. A user may
    -- hide cooldown icons without losing the cast history for this BG session.
    if type(unit) ~= "string" then return end
    spellID = SafeNumber(spellID)
    if not spellID then return end

    local guid = GetGUID(unit)
    if not guid or not IsPlayerUnit(unit, guid) then return end
    local observedGUID = ObserveUnit(unit, "UNIT_SPELLCAST_SUCCEEDED")
    if observedGUID ~= guid then return end

    runtime.stats.castsSeen = runtime.stats.castsSeen + 1
    local duration = GetDBCooldown(spellID, true)
    if not duration or duration <= 0 then return end

    local now = Now()
    local dedupeKey
    local dedupeWindow
    if castGUID ~= nil and tostring(castGUID) ~= "" then
        -- The custom recorder confirms duplicate UNIT_SPELLCAST_SUCCEEDED calls
        -- share the cast GUID across aliases such as raidN/nameplateN. Keep this
        -- dedupe key scoped to the source player GUID for the entire BG session;
        -- the capture shows unique GUID+castGUID pairs across the match.
        dedupeKey = guid .. "|CAST|" .. tostring(castGUID)
        dedupeWindow = math.huge
    else
        -- Fallback only when the client omits castGUID. Keep this short so two
        -- intentionally rapid same-spell casts are not merged into one event.
        dedupeKey = guid .. "|SPELL|" .. tostring(spellID)
        dedupeWindow = 0.35
    end
    local previousSeen = runtime.castDedup[dedupeKey]
    if previousSeen and now - previousSeen < dedupeWindow then
        runtime.stats.duplicateCasts = runtime.stats.duplicateCasts + 1
        return
    end
    runtime.castDedup[dedupeKey] = now

    -- Store cooldown observations for every player GUID, friendly or hostile.
    -- The overlay decides which side is visible; observation is never filtered
    -- by the temporary unit-token relationship.
    runtime.cooldowns[guid] = runtime.cooldowns[guid] or {}
    local previous = runtime.cooldowns[guid][spellID]
    local earlyRepeat = previous and previous.readyAt and previous.readyAt > now
    runtime.cooldowns[guid][spellID] = {
        spellID = spellID, startAt = now, duration = duration, readyAt = now + duration,
        earlyRepeat = earlyRepeat == true, ready = false, unit = unit,
        castGUID = castGUID, observedBy = unit,
    }
    runtime.stats.cooldownsTracked = runtime.stats.cooldownsTracked + 1
    if RequestRefresh then RequestRefresh() end
end

local function FindObservedUnitForGUID(guid)
    guid = SafeString(guid)
    if not guid or not guid:match("^Player%-") then return nil end
    for unit, mapped in pairs(runtime.tokenGUID) do
        if mapped == guid and GetGUID(unit) == guid then return unit end
    end
    for unit in pairs(runtime.visibleNameplates) do
        if (runtime.nameplateGUID[unit] == guid or runtime.tokenGUID[unit] == guid) and GetGUID(unit) == guid then
            return unit
        end
    end
    for _, unit in ipairs({ "target", "focus", "mouseover", "targettarget", "focustarget" }) do
        if GetGUID(unit) == guid then return unit end
    end
    return nil
end

local function GetNextDRText(state)
    local count = state.count or 0
    if count <= 0 then
        if not state.known then
            return "?", { 0.72, 0.72, 0.72, 1 },
                "Earlier DR history is uncertain; no application has been observed in this cycle"
        end
        return "100", { 0.2, 0.9, 0.25, 1 }, "Next application: 100%"
    end
    -- Even when pre-session history is incomplete, show the stage implied by the
    -- minimum number of distinct applications actually observed for this GUID.
    if count == 1 then return "50", { 0.95, 0.8, 0.15, 1 }, "Next application: 50% (at least one application observed)" end
    return "IMM", { 1, 0.15, 0.15, 1 }, "Next application: immune (at least two applications observed)"
end

local function ResolveDRIconEntry(entry)
    if entry == nil then return nil end
    if type(entry) == "number" then
        if entry > 0 then return entry end
        return nil
    end
    if type(entry) == "string" then
        if entry ~= "" then return entry end
        return nil
    end
    if type(entry) ~= "table" then return nil end

    local direct = entry.fileID or entry.fileId or entry.textureFileID or entry.textureFileId
        or entry.iconFileID or entry.texture or entry.resolvedTexture or entry.iconTexture or entry.icon
    if (type(direct) == "number" and direct > 0)
        or (type(direct) == "string" and direct ~= "") then
        return direct
    end
    local spellID = SafeNumber(entry.spellID or entry.iconSpellID or entry.iconSpellId
        or entry.spellId or entry.spell or entry.iconID)
    if spellID and spellID > 0 then
        -- This is the independent tracker module scope: the UI module's
        -- GetSpellTextureSafe is local to another do-block and is not visible here.
        -- Calling it previously raised an error and left the default DR icon in use.
        local texture = GetSpellTexture(spellID)
        if texture and tonumber(texture) ~= UNKNOWN_ICON
            and not (type(texture) == "string" and texture:lower():find("question", 1, true)) then
            return texture
        end
        if type(GetSpellInfo) == "function" then
            local ok, first, second, legacyIcon = pcall(GetSpellInfo, spellID)
            local fallback = type(first) == "table"
                and (first.iconID or first.icon or first.originalIconID) or legacyIcon
            if ok and fallback ~= nil and not IsSecret(fallback)
                and tonumber(fallback) ~= UNKNOWN_ICON
                and not (type(fallback) == "string" and fallback:lower():find("question", 1, true)) then
                return fallback
            end
        end
    end
    return nil
end

local function NormalizeDRCategoryKey(value)
    local key = tostring(value or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    key = key:gsub("^dr_category%s*:%s*", "")
    key = key:gsub("^dr_category_", "")
    key = key:gsub("^dr%s*:%s*", "")
    key = key:gsub("%s*dr$", "")
    key = key:gsub("[%s_%-]+", "")
    local aliases = {
        fear = "disorient", fears = "disorient", disorientation = "disorient",
        incap = "incapacitate", incapacitates = "incapacitate", incapacitation = "incapacitate",
        root = "root", roots = "root", silence = "silence", silences = "silence",
        stun = "stun", stuns = "stun", disarm = "disarm", disarms = "disarm",
        taunt = "taunt", knockback = "knockback",
    }
    return aliases[key] or key
end

local function FindDRCategoryOverrideEntry(tbl, categoryName)
    if type(tbl) ~= "table" then return nil end
    local directKeys = {
        categoryName, "DR:" .. categoryName, "DR_CATEGORY:" .. categoryName,
        "DR_CATEGORY_" .. categoryName, "DR: " .. categoryName,
    }
    for _, key in ipairs(directKeys) do
        local entry = tbl[key]
        if entry ~= nil and ResolveDRIconEntry(entry) ~= nil then return entry end
    end
    for savedKey, savedEntry in pairs(tbl) do
        if type(savedKey) == "string"
            and NormalizeDRCategoryKey(savedKey) == categoryName
            and ResolveDRIconEntry(savedEntry) ~= nil then
            return savedEntry
        end
    end
    return nil
end

local function ResolveDRCategoryOverrideUncached(categoryName)
    local uiDB = FirestormRoot.ui or {}

    -- Explicit ordered lookup is intentional. The canonical ui.drCategoryIcons map
    -- is the source of truth; tracker and legacy icon tables are migration fallbacks.
    -- Do not place possibly-nil tables into an ipairs array: ipairs stops at the
    -- first nil entry and silently skips later SavedVariables sources.
    local function resolveFrom(tbl)
        local entry = FindDRCategoryOverrideEntry(tbl, categoryName)
        return ResolveDRIconEntry(entry)
    end

    local texture = resolveFrom(uiDB.drCategoryIcons)
    if texture ~= nil then return texture end
    texture = resolveFrom(DB.drCategoryIconOverrides)
    if texture ~= nil then return texture end
    texture = resolveFrom(DB.customDRIcons)
    if texture ~= nil then return texture end
    texture = resolveFrom(uiDB.customIcons)
    if texture ~= nil then return texture end
    return ResolveTrackerCustomIcon("DR:" .. categoryName)
end

-- The category override is queried by many visible nameplates and arena cards.
-- Cache only the shared custom override; each display still supplies its own
-- fallback texture and keeps its own tracking/state logic.
local sharedDRCategoryTextureCache = {}
local sharedDRCategoryTextureCacheVersion = tonumber(FirestormRoot.ui.drCategoryIconVersion) or 0
local function ResolveDRCategoryOverride(category)
    local categoryName = NormalizeDRCategoryKey(category)
    if categoryName == "" then return nil end
    local version = tonumber(FirestormRoot.ui.drCategoryIconVersion) or 0
    if version ~= sharedDRCategoryTextureCacheVersion then
        sharedDRCategoryTextureCache = {}
        sharedDRCategoryTextureCacheVersion = version
    end
    local cached = sharedDRCategoryTextureCache[categoryName]
    if cached ~= nil then return cached ~= false and cached or nil end
    local texture = ResolveDRCategoryOverrideUncached(categoryName)
    sharedDRCategoryTextureCache[categoryName] = texture or false
    return texture
end

-- Public presentation resolver used by the other two independent DR displays.
-- fallbackTexture lets a caller preserve its own native/default category artwork;
-- includeDefault=false lets spell-specific icon overrides retain their precedence.
local function GetSharedDRCategoryIcon(category, fallbackTexture, includeDefault)
    local texture = ResolveDRCategoryOverride(category)
    if texture ~= nil then return texture end
    if fallbackTexture ~= nil then return fallbackTexture end
    if includeDefault ~= false then
        local categoryName = NormalizeDRCategoryKey(category)
        local fallbackSpell = DR_CATEGORY_ICONS[categoryName]
        if fallbackSpell then return GetSpellTexture(fallbackSpell) end
    end
    return nil
end

local function ResolveDRItemTexture(category, state)
    local categoryName = NormalizeDRCategoryKey(category)
    -- A category-wide custom icon is authoritative across all three visual surfaces.
    local texture = ResolveDRCategoryOverride(categoryName)
    if texture ~= nil then return texture end

    -- Spell-specific override is a secondary option when there is no category override.
    local spells, seen = {}, {}
    local function addSpell(spellID)
        spellID = SafeNumber(spellID)
        if spellID and not seen[spellID] then seen[spellID] = true; spells[#spells + 1] = spellID end
    end
    addSpell(state and state.currentSpellID)
    local activeList = {}
    for _, aura in pairs((state and state.active) or {}) do activeList[#activeList + 1] = aura end
    table.sort(activeList, function(a, b)
        return (tonumber(a.appliedAt or a.startAt) or 0) > (tonumber(b.appliedAt or b.startAt) or 0)
    end)
    for _, aura in ipairs(activeList) do addSpell(aura.spellID) end

    for _, spellID in ipairs(spells) do
        texture = ResolveDRIconEntry(DB.drSpellIconOverrides and DB.drSpellIconOverrides[tostring(spellID)])
        if texture == nil then texture = ResolveTrackerCustomIcon("DR:" .. tostring(spellID)) end
        if texture == nil then texture = ResolveTrackerCustomIcon("DR_SPELL:" .. tostring(spellID)) end
        if texture ~= nil then return texture end
    end

    return GetSpellTexture(DR_CATEGORY_ICONS[categoryName] or DR_CATEGORY_ICONS[category])
end
local function BuildDRItems(guid)
    local result = {}
    if not DB.enableDR then return result end
    local categories = runtime.drStates[guid]
    if not categories then return result end
    local now = Now()
    for _, category in ipairs(DR_CATEGORY_ORDER) do
        local state = categories[category]
        if state and CategoryEnabled(category) then
            state.activeCount = CountActive(state)
            state.count = CountApplications(state)
            ResetDRIfExpired(state, now)
            state.count = CountApplications(state)
            if state.activeCount > 0 or (state.resetAt and state.resetAt > now) then
                local expiresAt, startAt, duration
                for _, aura in pairs(state.active) do
                    if aura.expirationTime and aura.expirationTime > 0 and (not expiresAt or aura.expirationTime > expiresAt) then
                        expiresAt, startAt, duration = aura.expirationTime, aura.startAt, aura.duration
                    end
                end
                local remaining
                if state.activeCount > 0 then
                    if expiresAt then remaining = math.max(0, expiresAt - now) end
                elseif state.resetAt then
                    remaining = math.max(0, state.resetAt - now)
                    duration = GetDRResetWindow(category)
                    startAt = state.resetAt - duration
                end
                local stageLabel, color, desc = GetNextDRText(state)
                local stageBorder
                -- Count is per destination GUID/category, including a baseline aura
                -- seen in a first snapshot. First observed application = yellow;
                -- second and later = red. No unit token owns this counter.
                if (state.count or 0) == 1 then
                    stageBorder = { 1.0, 0.90, 0.02, 1 }
                elseif (state.count or 0) >= 2 then
                    stageBorder = { 1.0, 0.04, 0.02, 1 }
                end
                if not state.known then
                    desc = desc .. " | minimum observed applications: " .. tostring(state.count or 0)
                end
                local drTexture = ResolveDRItemTexture(category, state)
                local countdownLabel = remaining and remaining > 0
                    and tostring(math.max(1, math.ceil(remaining))) or stageLabel
                result[#result + 1] = {
                    kind = "DR", category = category,
                    borderColor = stageBorder, applications = state.count or 0,
                    spellID = state.currentSpellID or DR_CATEGORY_ICONS[category],
                    texture = drTexture,
                    textureFallback = drTexture == nil or tonumber(drTexture) == UNKNOWN_ICON
                        or (type(drTexture) == "string" and drTexture:lower():find("question", 1, true) ~= nil),
                    categoryShort = DR_CATEGORY_SHORT[category] or "DR",
                    label = countdownLabel, stageLabel = stageLabel, color = color, remaining = remaining,
                    startAt = startAt, duration = duration,
                    tooltip = DR_CATEGORY_NAMES[category] .. " | " .. desc,
                    unknown = not state.known,
                }
            end
        end
    end
    return result
end

local function FindUnitTokenForGUID(guid)
    if not guid then return nil end
    -- MiniCC queries arena unit tokens directly; prefer canonical arenaN tokens
    -- over temporary nameplate tokens for the C_PvP trinket-duration API.
    for index = 1, 5 do
        local unit = "arena" .. index
        if GetGUID(unit) == guid then return unit end
    end
    for unit, mappedGUID in pairs(runtime.tokenGUID) do
        if mappedGUID == guid and GetGUID(unit) == guid then return unit end
    end
    for unit in pairs(runtime.visibleNameplates) do
        if GetGUID(unit) == guid then return unit end
    end
    local candidates = { "target", "focus", "mouseover", "targettarget", "focustarget" }
    for index = 1, 4 do candidates[#candidates + 1] = "party" .. index end
    for index = 1, 40 do candidates[#candidates + 1] = "raid" .. index end
    for _, unit in ipairs(candidates) do
        if GetGUID(unit) == guid then return unit end
    end
    return nil
end

local function RefreshArenaTrinketForUnit(unit)
    if type(unit) ~= "string" or not unit:match("^arena[1-5]$") then return end
    local guid = ObserveUnit(unit, "ARENA_TRINKET_CACHE") or GetGUID(unit)
    if not guid then return end
    if not C_PvP or type(C_PvP.GetArenaCrowdControlDuration) ~= "function" then
        runtime.arenaTrinkets[guid] = nil
        return
    end
    local ok, durationObject = SafeCall(C_PvP.GetArenaCrowdControlDuration, unit)
    if ok and durationObject then
        runtime.arenaTrinkets[guid] = { durationObject = durationObject, unit = unit, updatedAt = Now() }
    else
        runtime.arenaTrinkets[guid] = nil
    end
end

local function RefreshArenaTrinketCache()
    local seen = {}
    for index = 1, 5 do
        local unit = "arena" .. index
        local guid = GetGUID(unit)
        if guid then
            seen[guid] = true
            RefreshArenaTrinketForUnit(unit)
        end
    end
    for guid in pairs(runtime.arenaTrinkets) do
        if not seen[guid] then runtime.arenaTrinkets[guid] = nil end
    end
end

local function GetArenaTrinketDuration(guid)
    local cached = guid and runtime.arenaTrinkets[guid]
    if cached then return cached.durationObject, cached.unit end
    return nil
end

local function BuildCooldownItems(guid)
    local result = {}
    -- Keep the arena trinket API path active even before a normal spellcast
    -- observation has populated this GUID's estimated-cooldown map.
    local cooldowns = runtime.cooldowns[guid] or {}
    local now = Now()
    for spellID, state in pairs(cooldowns) do
        local remaining = (state.readyAt or 0) - now
        if remaining > 0 and GetDBCooldown(spellID) then
            result[#result + 1] = {
                kind = "CD", spellID = spellID, texture = GetSpellTexture(spellID, "CD:" .. tostring(spellID)),
                label = tostring(math.ceil(remaining)), remaining = remaining,
                startAt = state.startAt, duration = state.duration,
                tooltip = GetSpellName(spellID) .. " | Estimated cooldown: " .. tostring(math.ceil(remaining)) .. "s" .. (state.earlyRepeat and " | Early repeat/reset observed" or ""),
                earlyRepeat = state.earlyRepeat,
            }
        elseif DB.showReadyCooldowns and state.ready and GetDBCooldown(spellID) then
            result[#result + 1] = { kind = "CD", spellID = spellID, texture = GetSpellTexture(spellID, "CD:" .. tostring(spellID)),
                label = "READY", remaining = 0, tooltip = GetSpellName(spellID) .. " | Ready", ready = true }
        end
    end
    -- Prefer the arena API's authoritative duration object for PvP trinkets.
    -- The ordinary spell-cast tracker remains the fallback for custom/outdoor modes.
    local trinketDuration = GetArenaTrinketDuration(guid)
    if trinketDuration and GetDBCooldown(336126) then
        result[#result + 1] = {
            kind = "CD", spellID = 336126,
            texture = GetSpellTexture(336126, "CD:336126"),
            durationObject = trinketDuration,
            remaining = 1,
            label = "",
            tooltip = "PvP Trinket / Gladiator's Medallion | Arena cooldown (C_PvP)",
        }
    end
    table.sort(result, function(a, b) return (a.remaining or 0) > (b.remaining or 0) end)
    return result
end

local function IsCurrentCCAura(spellID)
    if not spellID then return false end
    return GetDRCategories(spellID) ~= nil or IMPORTANT_CC_AURAS[spellID] == true
end

local function BuildAuraItems(guid, kind, maxCount)
    local result = {}
    local map = guid and runtime.displayAuras[guid]
    if not map then return result end
    local now = Now()
    for _, aura in pairs(map) do
        local include = false
        if kind == "CC" then
            include = DB.showActiveCC and aura.isHarmful and IsCurrentCCAura(aura.spellID)
        elseif kind == "DEF" then
            include = DB.showActiveDefensives and aura.isHelpful
                and (BIG_DEFENSIVE_AURAS[aura.spellID] == true or IsClientImportantAura(aura.spellID))
        elseif kind == "DEBUFF" then
            -- In the fallback overlay show CC / client-important harmful effects only.
            include = DB.showAppliedDebuffs and aura.isHarmful
                and (IsCurrentCCAura(aura.spellID) or IsClientImportantAura(aura.spellID))
        end

        local uiDB = FirestormRoot.ui or {}
        local filter = aura.isHarmful and "HARMFUL" or "HELPFUL"
        local filterMap = uiDB.auraFilters and uiDB.auraFilters[filter]
        local rule
        if aura.spellID and filterMap then rule = filterMap[tostring(aura.spellID)] end
        local onlySelected = uiDB.onlyShowSelectedAuras and uiDB.onlyShowSelectedAuras[filter] == true
        if rule == false or (onlySelected and rule ~= true) then include = false end
        if include and uiDB.nameplateOnlyPlayerAuras ~= false and aura.fromPlayer ~= true then include = false end
        if include and uiDB.nameplateAuraMode ~= "all" and rule ~= true and not onlySelected then
            if kind == "DEF" then
                include = BIG_DEFENSIVE_AURAS[aura.spellID] == true or IsClientImportantAura(aura.spellID)
            elseif kind == "DEBUFF" then
                include = IsCurrentCCAura(aura.spellID) or IsClientImportantAura(aura.spellID)
            end
        end

        if include then
            local remaining = aura.expirationTime and (aura.expirationTime - now) or nil
            if not remaining or remaining > 0 then
                local timerLabel = remaining and tostring(math.max(1, math.ceil(remaining))) or nil
                local tooltip = aura.name or GetSpellName(aura.spellID)
                if remaining then tooltip = tooltip .. " | " .. tostring(math.ceil(remaining)) .. "s remaining" end
                if aura.applications and aura.applications > 1 then
                    tooltip = tooltip .. " | Stacks: " .. tostring(aura.applications)
                end
                local customTexture = aura.spellID and ResolveTrackerCustomIcon(filter .. ":" .. tostring(aura.spellID))
                result[#result + 1] = {
                    kind = kind, spellID = aura.spellID,
                    texture = customTexture or aura.texture or GetSpellTexture(aura.spellID),
                    label = timerLabel, remaining = remaining,
                    startAt = aura.startAt, duration = aura.duration,
                    tooltip = tooltip,
                }
            end
        end
    end
    table.sort(result, function(a, b)
        local ar = a.remaining or 999999
        local br = b.remaining or 999999
        if ar == br then return (a.spellID or 0) < (b.spellID or 0) end
        return ar < br
    end)
    if maxCount and #result > maxCount then
        for i = #result, maxCount + 1, -1 do result[i] = nil end
    end
    return result
end

local function SetTrackerFontSize(fontString, size)
    if not fontString then return end
    size = Clamp(size, 7, 22)
    if fontString._fwFontSize == size then return end
    local ok, path, _, flags = pcall(fontString.GetFont, fontString)
    if ok and path then
        pcall(fontString.SetFont, fontString, path, size, flags)
        fontString._fwFontSize = size
    end
end

local function CreateIcon(parent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(DB.iconSize, DB.iconSize)
    button.texture = button:CreateTexture(nil, "ARTWORK")
    button.texture:SetAllPoints(button)
    button.border = button:CreateTexture(nil, "BORDER")
    button.border:SetPoint("TOPLEFT", button, "TOPLEFT", -1, 1)
    button.border:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 1, -1)
    button.border:SetColorTexture(0.15, 0.15, 0.15, 1)
    -- Four edge strips, not a full-size colored texture: the previous filled
    -- texture could cover the DR icon itself and make the tracker look empty.
    button.cooldown = CreateFrame("Cooldown", nil, button)
    button.cooldown:SetAllPoints(button)
    if button.cooldown.SetDrawEdge then button.cooldown:SetDrawEdge(false) end
    if button.cooldown.SetDrawBling then button.cooldown:SetDrawBling(false) end

    -- This frame is intentionally created after the Cooldown child and raised
    -- above it so its yellow/red DR edges cannot be hidden by a swipe texture.
    button.stageBorderLayer = CreateFrame("Frame", nil, button)
    button.stageBorderLayer:SetAllPoints(button)
    if type(button.stageBorderLayer.EnableMouse) == "function" then button.stageBorderLayer:EnableMouse(false) end
    local buttonLevelOK, buttonLevel = pcall(button.GetFrameLevel, button)
    if buttonLevelOK and buttonLevel then
        pcall(button.stageBorderLayer.SetFrameLevel, button.stageBorderLayer, buttonLevel + 10)
    end
    button.stageBorderLayer:Show()
    button.stageBorder = {}
    local borderThickness = 4
    button.stageBorder.top = button.stageBorderLayer:CreateTexture(nil, "OVERLAY", nil, 7)
    button.stageBorder.top:SetPoint("TOPLEFT", button, "TOPLEFT", 0, 0)
    button.stageBorder.top:SetPoint("TOPRIGHT", button, "TOPRIGHT", 0, 0)
    button.stageBorder.top:SetHeight(borderThickness)
    button.stageBorder.bottom = button.stageBorderLayer:CreateTexture(nil, "OVERLAY", nil, 7)
    button.stageBorder.bottom:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 0, 0)
    button.stageBorder.bottom:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 0, 0)
    button.stageBorder.bottom:SetHeight(borderThickness)
    button.stageBorder.left = button.stageBorderLayer:CreateTexture(nil, "OVERLAY", nil, 7)
    button.stageBorder.left:SetPoint("TOPLEFT", button, "TOPLEFT", 0, 0)
    button.stageBorder.left:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 0, 0)
    button.stageBorder.left:SetWidth(borderThickness)
    button.stageBorder.right = button.stageBorderLayer:CreateTexture(nil, "OVERLAY", nil, 7)
    button.stageBorder.right:SetPoint("TOPRIGHT", button, "TOPRIGHT", 0, 0)
    button.stageBorder.right:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 0, 0)
    button.stageBorder.right:SetWidth(borderThickness)
    for _, edge in pairs(button.stageBorder) do edge:Hide() end
    button.drFallbackText = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    button.drFallbackText:SetAllPoints(button)
    button.drFallbackText:SetJustifyH("CENTER")
    if button.drFallbackText.SetJustifyV then button.drFallbackText:SetJustifyV("MIDDLE") end
    button.drFallbackText:SetTextColor(1, 1, 1, 1)
    button.drFallbackText:SetShadowColor(0, 0, 0, 1)
    button.drFallbackText:SetShadowOffset(1, -1)
    button.drFallbackText:Hide()
    button.timer = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    button.timer:SetPoint("BOTTOM", button, "BOTTOM", 0, 1)
    button.timer:SetTextColor(1, 1, 1, 1)
    button.timer:SetShadowColor(0, 0, 0, 1)
    button.timer:SetShadowOffset(1, -1)
    button:SetScript("OnEnter", function(self)
        Protected("icon tooltip", function()
            if self.tooltipText and GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(self.tooltipText, 1, 1, 1, true)
                GameTooltip:Show()
            end
        end)
    end)
    button:SetScript("OnLeave", function() Protected("icon tooltip close", function() if GameTooltip then GameTooltip:Hide() end end) end)
    button:Hide()
    return button
end

local function EnsureRow(parent, key)
    if parent[key] then return parent[key] end
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(DB.iconSize + 2)
    row:SetWidth(1)
    row.icons = {}
    parent[key] = row
    return row
end

local function RenderRow(row, items, rowType, sizeOverride, maxCount, direction)
    if not row then return end
    if not DB.enabled or (rowType == "DR" and not DB.enableDR) or (rowType == "CD" and not DB.enableCooldowns) then row:Hide(); return end
    local kind = items[1] and items[1].kind
    local size, timerFontSize
    if rowType == "CD" then
        size, timerFontSize = DB.cooldownIconSize, DB.cooldownTimerFontSize
    elseif rowType == "DR" then
        size, timerFontSize = DB.drIconSize, DB.drTimerFontSize
    elseif kind == "DEF" then
        size, timerFontSize = DB.activeBuffIconSize, DB.activeBuffTimerFontSize
    else
        size, timerFontSize = DB.activeDebuffIconSize, DB.activeDebuffTimerFontSize
    end
    size = Clamp(sizeOverride or size or DB.iconSize, 14, 44)
    local gap = Clamp(DB.iconSpacing, 0, 16)
    local count = #items
    if maxCount and count > maxCount then count = maxCount end
    if count == 0 then row:Hide(); return end
    row:SetSize(count * size + (count - 1) * gap, size + 2)
    for index = 1, count do
        local item = items[index]
        local icon = row.icons[index]
        if not icon then icon = CreateIcon(row); row.icons[index] = icon end
        icon:SetSize(size, size)
        icon:ClearAllPoints()
        if (direction or DB.growDirection) == "LEFT" then
            icon:SetPoint("RIGHT", row, "RIGHT", -((index - 1) * (size + gap)), 0)
        else
            icon:SetPoint("LEFT", row, "LEFT", (index - 1) * (size + gap), 0)
        end
        local nextTexture = item.texture or UNKNOWN_ICON
        -- item.texture is authoritative: BuildDRItems has already resolved the
        -- category or active-spell custom override. Do not resolve it again here
        -- without the target GUID/state, or a spell override gets replaced by the
        -- default category icon.
        if icon._texture ~= nextTexture then
            icon.texture:SetTexture(nextTexture)
            icon._texture = nextTexture
        end
        local textureString = type(nextTexture) == "string" and nextTexture:lower() or ""
        local isQuestionMarkTexture = tonumber(nextTexture) == UNKNOWN_ICON
            or textureString:find("question", 1, true) ~= nil
        if item.kind == "DR" and (item.textureFallback or isQuestionMarkTexture) then
            icon.texture:Hide()
            -- Use a readable category tag instead of any generic question-mark icon.
            icon.drFallbackText:SetText(item.categoryShort or "DR")
            icon.drFallbackText:Show()
        else
            icon.texture:Show()
            icon.drFallbackText:Hide()
        end
        if item.borderColor and item.kind == "DR" then
            -- Keep a matching base rim as well as the thick four-sided overlay;
            -- this remains visibly colored even if a client skin changes texture strata.
            icon.border:SetColorTexture(item.borderColor[1], item.borderColor[2], item.borderColor[3], item.borderColor[4] or 1)
        elseif item.color then
            icon.border:SetColorTexture(item.color[1], item.color[2], item.color[3], item.color[4] or 1)
        elseif item.earlyRepeat then
            icon.border:SetColorTexture(1, 0.65, 0.1, 1)
        else
            icon.border:SetColorTexture(0.12, 0.12, 0.12, 1)
        end
        if item.borderColor and item.kind == "DR" then
            icon.stageBorderLayer:Show()
            for _, edge in pairs(icon.stageBorder) do
                edge:SetColorTexture(item.borderColor[1], item.borderColor[2], item.borderColor[3], item.borderColor[4] or 1)
                edge:Show()
            end
        else
            for _, edge in pairs(icon.stageBorder) do edge:Hide() end
            icon.stageBorderLayer:Hide()
        end
        icon.tooltipText = item.tooltip
        SetTrackerFontSize(icon.timer, timerFontSize)
        icon._fwTimerExpiresAt = nil
        if item.remaining and item.remaining > 0 then
            icon._fwTimerExpiresAt = Now() + item.remaining
        end
        if DB.showTimerText and item.label then
            if icon._timerLabel ~= item.label then icon.timer:SetText(item.label); icon._timerLabel = item.label end
            icon.timer:Show()
        else
            icon.timer:Hide()
        end
        local cooldownShown = false
        if item.durationObject and type(icon.cooldown.SetCooldownFromDurationObject) == "function" then
            if icon._durationObject ~= item.durationObject then
                local ok = pcall(icon.cooldown.SetCooldownFromDurationObject, icon.cooldown, item.durationObject)
                cooldownShown = ok
                icon._durationObject = ok and item.durationObject or nil
            else
                cooldownShown = true
            end
            icon._cooldownStart, icon._cooldownDuration = nil, nil
        elseif item.startAt and item.duration and item.duration > 0 and item.remaining and item.remaining > 0 then
            if icon._cooldownStart ~= item.startAt or icon._cooldownDuration ~= item.duration then
                icon.cooldown:SetCooldown(item.startAt, item.duration)
                icon._cooldownStart, icon._cooldownDuration = item.startAt, item.duration
            end
            icon._durationObject = nil
            cooldownShown = true
        else
            icon._durationObject = nil
            icon._cooldownStart, icon._cooldownDuration = nil, nil
        end
        if cooldownShown then icon.cooldown:Show() else icon.cooldown:Hide() end
        icon:SetAlpha(item.ready and 0.55 or 1)
        icon:Show()
    end
    for index = count + 1, #row.icons do row.icons[index]:Hide() end
    row:Show()
end

local function CreateOverlay(parent, anchor, mode)
    local overlay = CreateFrame("Frame", nil, parent)
    if type(overlay.EnableMouse) == "function" then overlay:EnableMouse(false) end
    overlay.mode = mode
    overlay.anchor = anchor
    overlay:SetAllPoints(parent)
    local levelOK, level = SafeCall(parent.GetFrameLevel, parent)
    if levelOK then overlay:SetFrameLevel(level + 30) end

    overlay.drRow = EnsureRow(overlay, "drRow")
    overlay.cdRow = EnsureRow(overlay, "cdRow")
    overlay.ccRow = EnsureRow(overlay, "ccRow")
    overlay.defensiveRow = EnsureRow(overlay, "defensiveRow")
    overlay.debuffRow = EnsureRow(overlay, "debuffRow")

    local y1 = mode == "NAMEPLATE" and DB.nameplateYOffset or DB.targetYOffset
    local y2 = mode == "NAMEPLATE" and DB.cooldownRowGap or DB.frameRowGap
    -- Row directly over the plate = enemy cooldown recovery; DR is the row above it.
    overlay.cdRow:SetPoint("BOTTOM", anchor, "TOP", 0, y1)
    overlay.drRow:SetPoint("BOTTOM", overlay.cdRow, "TOP", 0, DB.drRowGap or 50)

    if mode == "NAMEPLATE" then
        -- Large currently active effects flank the health bar.
        overlay.ccRow:SetPoint("RIGHT", anchor, "LEFT", -4, 0)
        overlay.defensiveRow:SetPoint("LEFT", anchor, "RIGHT", 4, 0)
        -- Ordinary harmful auras sit below the enemy plate.
        overlay.debuffRow:SetPoint("TOP", anchor, "BOTTOM", 0, -4)
    end
    overlay:Hide()
    return overlay
end

local function RenderOverlay(overlay, guid, showDR, showCD)
    if not overlay then return end
    if (overlay.mode == "UNITFRAME" or overlay.mode == "NAMEPLATE") and overlay.guid ~= guid then
        overlay:Hide()
        return
    end
    if overlay.guid and guid and overlay.guid ~= guid then
        overlay:Hide()
        return
    end
    local uiBridge = FirestormWaittnbleedUIBridge
    if not DB.enabled or (uiBridge and uiBridge.IsMapOpen and uiBridge.IsMapOpen() == true) then overlay:Hide(); return end
    local drItems = (showDR and guid) and BuildDRItems(guid) or {}
    local cdItems = (showCD and guid) and BuildCooldownItems(guid) or {}
    RenderRow(overlay.cdRow, cdItems, "CD", nil, DB.maxCooldownIcons or 4)
    RenderRow(overlay.drRow, drItems, "DR", nil, DB.maxDRIcons or 6)

    local hasExtra = false
    if overlay.mode == "NAMEPLATE" and guid and not overlay.integrated then
        local ccItems = BuildAuraItems(guid, "CC", DB.maxActiveCCIcons)
        local defensiveItems = BuildAuraItems(guid, "DEF", DB.maxActiveDefensiveIcons)
        local debuffItems = BuildAuraItems(guid, "DEBUFF", DB.maxDebuffIcons)
        RenderRow(overlay.ccRow, ccItems, "AURA", math.min(44, DB.activeDebuffIconSize * 1.35), DB.maxActiveCCIcons, "LEFT")
        RenderRow(overlay.defensiveRow, defensiveItems, "AURA", DB.activeBuffIconSize, DB.maxActiveDefensiveIcons, "RIGHT")
        RenderRow(overlay.debuffRow, debuffItems, "AURA", DB.activeDebuffIconSize, DB.maxDebuffIcons, "RIGHT")
        hasExtra = #ccItems > 0 or #defensiveItems > 0 or #debuffItems > 0
    else
        overlay.ccRow:Hide()
        overlay.defensiveRow:Hide()
        overlay.debuffRow:Hide()
    end
    if #drItems > 0 or #cdItems > 0 or hasExtra then overlay:Show() else overlay:Hide() end
end

local function GetNameplateAndUnitFrame(unit)
    local nameplate, unitFrame
    -- Always use Blizzard's canonical nameplate API; no third-party addon helper is used.
    if C_NamePlate and type(C_NamePlate.GetNamePlateForUnit) == "function" then
        local ok, plate = SafeCall(C_NamePlate.GetNamePlateForUnit, unit)
        if ok then nameplate = plate end
    end
    if nameplate then unitFrame = SafeField(nameplate, "UnitFrame") end

    if not nameplate or not unitFrame then return nil, nil end
    local forbiddenOK, forbidden = SafeCall(nameplate.IsForbidden, nameplate)
    if forbiddenOK and forbidden then return nil, nil end
    forbiddenOK, forbidden = SafeCall(unitFrame.IsForbidden, unitFrame)
    if forbiddenOK and forbidden then return nil, nil end
    return nameplate, unitFrame
end

local function GetPlateAnchor(unitFrame)
    local anchor = SafeField(unitFrame, "HealthBarsContainer") or SafeField(unitFrame, "healthBarsContainer")
    return anchor or unitFrame
end

local function CreateSampleItems()
    local dr = {
        { texture = GetSpellTexture(853), label = "100", color = { 0.2, 0.9, 0.25, 1 }, tooltip = "Stun DR | Next: 100%" },
        { texture = GetSpellTexture(33786), label = "50", color = { 0.95, 0.8, 0.15, 1 }, tooltip = "Disorient DR | Next: 50%" },
        { texture = GetSpellTexture(118), label = "", color = { 0.65, 0.65, 0.65, 1 }, tooltip = "Incapacitate DR | History not yet observed" },
    }
    local now = Now()
    local cd = {
        { texture = GetSpellTexture(2139), label = "18", remaining = 18, startAt = now, duration = 18, tooltip = "Counterspell | Preview only" },
        { texture = GetSpellTexture(642), label = "94", remaining = 94, startAt = now, duration = 94, tooltip = "Divine Shield | Preview only" },
    }
    return dr, cd
end

local function RenderPreviewOverlay(overlay)
    local dr, cd = CreateSampleItems()
    RenderRow(overlay.cdRow, cd, "CD")
    RenderRow(overlay.drRow, dr, "DR")
    if overlay.ccRow then overlay.ccRow:Hide() end
    if overlay.defensiveRow then overlay.defensiveRow:Hide() end
    if overlay.debuffRow then overlay.debuffRow:Hide() end
    overlay:Show()
end

local function SetupNameplate(unit, expectedGUID, expectedEpoch)
    if not DB.showNameplates or not DB.enabled or not IsNameplateUnit(unit) then return end
    if not runtime.visibleNameplates[unit] then return end
    if expectedEpoch and runtime.nameplateEpoch[unit] ~= expectedEpoch then return end
    local liveGUID = GetGUID(unit)
    if expectedGUID and liveGUID ~= expectedGUID then return end
    local authorizedGUID = runtime.nameplateEventGUID[unit]
    if authorizedGUID and liveGUID ~= authorizedGUID then return end
    if not authorizedGUID and liveGUID then runtime.nameplateEventGUID[unit] = liveGUID end
    if not liveGUID then
        local staleOverlay = runtime.plateOverlays[unit]
        if staleOverlay then staleOverlay:Hide() end
        return
    end
    local nameplate, unitFrame = GetNameplateAndUnitFrame(unit)
    if not nameplate or not unitFrame then return end
    if GetGUID(unit) ~= liveGUID then return end
    if expectedEpoch and runtime.nameplateEpoch[unit] ~= expectedEpoch then return end
    if runtime.nameplateEventGUID[unit] and runtime.nameplateEventGUID[unit] ~= liveGUID then return end
    local guid = liveGUID
    local isPlayer = IsPlayerUnit(unit, guid)
    local isEnemy = isPlayer and IsEnemyUnit(unit)

    local customFrame = FirestormWaittnbleedUIBridge and FirestormWaittnbleedUIBridge.GetFrameForUnit(unit)
    local overlayParent = customFrame or nameplate
    local anchor = customFrame or GetPlateAnchor(unitFrame)

    local overlay = runtime.plateOverlays[unit]
    if overlay and overlay:GetParent() ~= overlayParent then
        overlay:Hide()
        overlay = nil
        runtime.plateOverlays[unit] = nil
    end
    if overlay and overlay.guid ~= guid then
        for _, key in ipairs({ "drRow", "cdRow", "ccRow", "defensiveRow", "debuffRow" }) do
            local row = overlay[key]
            if row then
                row:Hide()
                for _, icon in ipairs(row.icons or {}) do icon:Hide() end
            end
        end
        overlay.guid = nil
    end
    if not overlay then
        overlay = CreateOverlay(overlayParent, anchor, "NAMEPLATE")
        runtime.plateOverlays[unit] = overlay
    else
        overlay:SetParent(overlayParent)
        overlay:SetAllPoints(overlayParent)
        overlay.drRow:ClearAllPoints()
        overlay.cdRow:ClearAllPoints()
        overlay.ccRow:ClearAllPoints()
        overlay.defensiveRow:ClearAllPoints()
        overlay.debuffRow:ClearAllPoints()
        overlay.anchor = anchor
        overlay.cdRow:SetPoint("BOTTOM", anchor, "TOP", 0, DB.nameplateYOffset)
        overlay.drRow:SetPoint("BOTTOM", overlay.cdRow, "TOP", 0, DB.drRowGap or 50)
        overlay.ccRow:SetPoint("RIGHT", anchor, "LEFT", -4, 0)
        overlay.defensiveRow:SetPoint("LEFT", anchor, "RIGHT", 4, 0)
        overlay.debuffRow:SetPoint("TOP", anchor, "BOTTOM", 0, -4)
    end
    overlay.integrated = customFrame ~= nil
    overlay.guid = guid
    if GetGUID(unit) ~= guid then
        overlay:Hide()
        return
    end

    if guid then
        runtime.nameplateGUID[unit] = guid
        runtime.tokenGUID[unit] = guid
        if isPlayer then
            local record = GetPlayerRecord(guid)
            record.enemy = isEnemy
            runtime.stats.platesSeen = runtime.stats.platesSeen + 1
            ScanUnitAuras(unit)
        end
    end

    if runtime.previewAllNameplates then
        RenderPreviewOverlay(overlay)
    elseif isPlayer and (isEnemy ~= false or DB.showFriendlyNameplates) then
        RenderOverlay(overlay, guid, true, true)
    else
        overlay:Hide()
    end
end

local function ReconcileTrackerNameplates(force)
    local now = Now()
    if not force and now - (runtime.lastNameplateReconcile or 0) < 1.25 then return end
    runtime.lastNameplateReconcile = now
    if not C_NamePlate or type(C_NamePlate.GetNamePlates) ~= "function" then return end
    local ok, plates = SafeCall(C_NamePlate.GetNamePlates)
    if not ok or type(plates) ~= "table" then return end

    local current = {}
    local changed = false
    for _, plate in ipairs(plates) do
        local unit = GetTrackerNameplateUnitToken(plate)
        if IsNameplateUnit(unit) then
            local guid = GetGUID(unit)
            if guid then
                current[unit] = true
                local previousGUID = runtime.nameplateEventGUID[unit]
                    or runtime.nameplateGUID[unit] or runtime.tokenGUID[unit]
                local wasVisible = runtime.visibleNameplates[unit] == true
                if not wasVisible or (previousGUID and previousGUID ~= guid) then
                    runtime.nameplateEpoch[unit] = (runtime.nameplateEpoch[unit] or 0) + 1
                    changed = true
                    local oldOverlay = runtime.plateOverlays[unit]
                    if oldOverlay and oldOverlay.guid ~= guid then oldOverlay:Hide() end
                end
                local epoch = runtime.nameplateEpoch[unit] or 0
                runtime.visibleNameplates[unit] = true
                runtime.nameplateEventGUID[unit] = guid
                runtime.nameplateGUID[unit] = guid
                runtime.tokenGUID[unit] = guid

                local overlay = runtime.plateOverlays[unit]
                local bridge = FirestormWaittnbleedUIBridge
                local expectedParent = bridge and bridge.GetFrameForUnit and bridge.GetFrameForUnit(unit)
                if not overlay or overlay.guid ~= guid or (expectedParent and overlay:GetParent() ~= expectedParent) then
                    SetupNameplate(unit, guid, epoch)
                    changed = true
                elseif IsPlayerUnit(unit, guid) then
                    -- A fresh indexed snapshot reconnects a returning player without
                    -- incrementing DR: ScanUnitAuras treats this as baseline only.
                    ScanUnitAuras(unit)
                end
            end
        end
    end

    for unit in pairs(runtime.visibleNameplates) do
        if not current[unit] then
            local oldGUID = runtime.nameplateGUID[unit] or runtime.tokenGUID[unit]
            runtime.visibleNameplates[unit] = nil
            runtime.nameplateGUID[unit] = nil
            runtime.tokenGUID[unit] = nil
            runtime.nameplateEventGUID[unit] = nil
            local overlay = runtime.plateOverlays[unit]
            if overlay then overlay:Hide() end
            if oldGUID and oldGUID:match("^Player%-") then MarkVisibilityLostIfNeeded(oldGUID) end
            changed = true
        end
    end

    for _, unit in ipairs({ "target", "focus", "mouseover" }) do
        local guid = ObserveUnit(unit, "NAMEPLATE_RECONCILE")
        if guid then ScanUnitAuras(unit) end
    end
    if changed then RequestRefresh() end
end

local function ResumeTrackerAfterTransition(reason)
    runtime.playerDeadAt = nil
    runtime.bindingsSuspended = false
    -- Nameplate tokens and unit-frame aliases repopulate asynchronously after
    -- resurrection. Rebind more than once, but never reset GUID histories here.
    for _, delay in ipairs({ 0.20, 0.75, 1.50 }) do
        SafeAfter(delay, function()
            ReconcileTrackerNameplates(true)
            ObserveUnit("target", reason or "world-resume")
            ObserveUnit("focus", reason or "world-resume")
            ObserveUnit("mouseover", reason or "world-resume")
            RescanObservedUnitsForDR()
            RefreshArenaTrinketCache()
            if RequestRefresh then RequestRefresh() else RefreshAll() end
        end)
    end
end

local function IsInPvPInstance()
    if type(IsInInstance) ~= "function" then return false end
    local ok, inInstance, instanceType = SafeCall(IsInInstance)
    return ok and SafeBoolean(inInstance) == true and SafeString(instanceType) == "pvp"
end

local function RemoveNameplate(unit, expectedGUID, expectedEpoch)
    expectedGUID = expectedGUID or runtime.nameplateEventGUID[unit]
        or runtime.nameplateGUID[unit] or runtime.tokenGUID[unit]
    local scheduledEpoch = expectedEpoch or runtime.nameplateEpoch[unit] or 0
    SafeAfter(0.10, function()
        if runtime.nameplateEpoch[unit] ~= scheduledEpoch then return end
        local liveGUID = GetGUID(unit)
        local nameplate = GetNameplateAndUnitFrame(unit)
        -- A current plate/GUID means this removal notification was stale or
        -- reordered around token reuse. Keep the new occupant and rebuild its row.
        if liveGUID and nameplate then
            runtime.visibleNameplates[unit] = true
            runtime.nameplateEventGUID[unit] = liveGUID
            runtime.nameplateGUID[unit] = liveGUID
            runtime.tokenGUID[unit] = liveGUID
            local overlay = runtime.plateOverlays[unit]
            if overlay and overlay.guid ~= liveGUID then overlay:Hide(); overlay.guid = nil end
            SetupNameplate(unit, liveGUID, scheduledEpoch)
            return
        end
        if liveGUID and expectedGUID and liveGUID ~= expectedGUID then
            -- Token already points at a new player even if its plate lookup has
            -- not completed. Do not erase that token mapping or any GUID history.
            runtime.visibleNameplates[unit] = true
            runtime.nameplateEventGUID[unit] = liveGUID
            runtime.nameplateGUID[unit] = nil
            runtime.tokenGUID[unit] = liveGUID
            return
        end
        local guid = expectedGUID or liveGUID
        runtime.visibleNameplates[unit] = nil
        runtime.nameplateGUID[unit] = nil
        runtime.tokenGUID[unit] = nil
        runtime.nameplateEventGUID[unit] = nil
        local overlay = runtime.plateOverlays[unit]
        if overlay and (not guid or not overlay.guid or overlay.guid == guid) then
            overlay:Hide()
            overlay.guid = nil
        end
        if guid and not IsGUIDStillObservable(guid) then
            local record = GetPlayerRecord(guid)
            record.visibilityLostAt = Now()
        end
    end)
end

local function ClearUnitFrameOverlayForIdentityChange(overlay)
    if not overlay then return end
    for _, key in ipairs({ "drRow", "cdRow", "ccRow", "defensiveRow", "debuffRow" }) do
        local row = overlay[key]
        if row then
            row:Hide()
            for _, icon in ipairs(row.icons or {}) do
                icon:Hide()
                if icon.cooldown then icon.cooldown:Hide() end
                if icon.timer then icon.timer:SetText(""); icon.timer:Hide() end
                if icon.drFallbackText then icon.drFallbackText:Hide() end
                if icon.stageBorder then
                    for _, edge in pairs(icon.stageBorder) do edge:Hide() end
                end
                if icon.stageBorderLayer then icon.stageBorderLayer:Hide() end
            end
        end
    end
    overlay.guid = nil
    overlay.boundGUID = nil
    overlay:Hide()
end

local function SetupUnitFrame(frameName, unit, which)
    local frame = FirestormWaittnbleedUIBridge and FirestormWaittnbleedUIBridge.GetFrameForUnit(unit)
    frame = frame or _G[frameName]
    if not frame then return end
    local guid = GetGUID(unit)
    local overlay = runtime[which .. "Overlay"]
    if overlay and overlay:GetParent() ~= frame then
        ClearUnitFrameOverlayForIdentityChange(overlay)
        overlay = nil
        runtime[which .. "Overlay"] = nil
        runtime.unitFrameGUID[which] = nil
    end
    if not overlay then
        overlay = CreateOverlay(frame, frame, "UNITFRAME")
        runtime[which .. "Overlay"] = overlay
    end

    -- A target/focus-change event can arrive just before UnitGUID has finished
    -- switching. While the identity is settling, keep the overlay blank rather
    -- than showing the previous player's cooldowns/DR on the new unit frame.
    if runtime.unitRebindPending[which] then
        ClearUnitFrameOverlayForIdentityChange(overlay)
        return
    end

    if overlay.guid ~= guid then
        ClearUnitFrameOverlayForIdentityChange(overlay)
        overlay.guid = guid
        overlay.boundGUID = guid
    end

    local overall = (which == "target" and DB.showTarget) or (which == "focus" and DB.showFocus)
    if not overall or not guid or not IsPlayerUnit(unit, guid) then
        overlay:Hide()
        runtime.unitFrameGUID[which] = guid
        return
    end

    -- Require the token to still resolve to the same player immediately before
    -- binding and again after observing it. Never fall back to a cached token GUID.
    if GetGUID(unit) ~= guid then
        ClearUnitFrameOverlayForIdentityChange(overlay)
        QueueUnitFrameIdentityRebind(which, "identity-changed-during-render")
        return
    end

    local showDR = (which == "target" and DB.showDROnTarget) or (which == "focus" and DB.showDROnFocus)
    local showCD = (which == "target" and DB.showCooldownsOnTarget) or (which == "focus" and DB.showCooldownsOnFocus)
    overlay.drRow:ClearAllPoints()
    overlay.cdRow:ClearAllPoints()
    overlay.cdRow:SetPoint("BOTTOM", frame, "TOP", 0, DB.targetYOffset)
    overlay.drRow:SetPoint("BOTTOM", overlay.cdRow, "TOP", 0, DB.drRowGap or 50)

    local observedGUID = ObserveUnit(unit, "UNITFRAME")
    if observedGUID ~= guid or GetGUID(unit) ~= guid then
        ClearUnitFrameOverlayForIdentityChange(overlay)
        QueueUnitFrameIdentityRebind(which, "identity-changed-after-observe")
        return
    end
    overlay.guid = guid
    overlay.boundGUID = guid
    runtime.unitFrameGUID[which] = guid
    RenderOverlay(overlay, guid, showDR, showCD)

    -- Aura/tracker icons are allocated lazily by RenderRow. Bind their right-click
    -- action too, so clicking an icon still opens the target's default context menu.
    if which == "target" and type(frame._fwBindTargetContextMenu) == "function" then
        local bindMenu = frame._fwBindTargetContextMenu
        for _, key in ipairs({ "ccRow", "defRow", "buffRow", "debuffRow", "trackerRow", "drRow" }) do
            local row = frame[key]
            if row then
                bindMenu(row)
                for _, icon in ipairs(row.icons or {}) do bindMenu(icon) end
            end
        end
        for _, key in ipairs({ "ccRow", "defensiveRow", "debuffRow", "drRow", "cdRow" }) do
            local row = overlay[key]
            if row then
                bindMenu(row)
                for _, icon in ipairs(row.icons or {}) do bindMenu(icon) end
            end
        end
    end
end

RefreshAll = function()
    local uiBridge = FirestormWaittnbleedUIBridge
    local mapOpen = uiBridge and uiBridge.IsMapOpen and uiBridge.IsMapOpen() == true
    if not DB.enabled or mapOpen then
        for _, overlay in pairs(runtime.plateOverlays) do if overlay then overlay:Hide() end end
        if runtime.targetOverlay then runtime.targetOverlay:Hide() end
        if runtime.focusOverlay then runtime.focusOverlay:Hide() end
        return
    end
    for unit in pairs(runtime.visibleNameplates) do
        if DB.showNameplates then
            local overlay = runtime.plateOverlays[unit]
            local liveGUID = GetGUID(unit)
            local bridge = FirestormWaittnbleedUIBridge
            local expectedParent = bridge and bridge.GetFrameForUnit and bridge.GetFrameForUnit(unit)
            if not overlay
                or (expectedParent and overlay:GetParent() ~= expectedParent)
                or (liveGUID and (runtime.nameplateGUID[unit] ~= liveGUID or overlay.guid ~= liveGUID)) then
                SetupNameplate(unit)
            elseif runtime.previewAllNameplates then
                RenderPreviewOverlay(overlay)
            elseif liveGUID then
                runtime.nameplateGUID[unit] = liveGUID
                runtime.tokenGUID[unit] = liveGUID
                -- Reapply row anchors on config refresh so DR-to-CD spacing changes
                -- take effect immediately without requiring /reload.
                local anchor = overlay.anchor or overlay:GetParent()
                if anchor then
                    overlay.cdRow:ClearAllPoints()
                    overlay.drRow:ClearAllPoints()
                    overlay.cdRow:SetPoint("BOTTOM", anchor, "TOP", 0, DB.nameplateYOffset or 3)
                    overlay.drRow:SetPoint("BOTTOM", overlay.cdRow, "TOP", 0, DB.drRowGap or 50)
                end
                RenderOverlay(overlay, liveGUID, true, true)
            else
                overlay:Hide()
            end
        else
            local overlay = runtime.plateOverlays[unit]
            if overlay then overlay:Hide() end
        end
    end
    SetupUnitFrame("TargetFrame", "target", "target")
    SetupUnitFrame("FocusFrame", "focus", "focus")
end

local refreshPending = false
RequestRefresh = function()
    if refreshPending then return end
    refreshPending = true
    SafeAfter(0.05, function()
        refreshPending = false
        if RefreshAll then RefreshAll() end
    end)
end

-- Unit tokens such as "target" and "focus" are moving pointers, not identities.
-- Hide/clear immediately on a change, then wait until UnitGUID is stable across
-- two reads before rebuilding the overlay and scanning the new player's auras.
QueueUnitFrameIdentityRebind = function(which, reason)
    if which ~= "target" and which ~= "focus" then return end
    runtime.unitRebindSerial = runtime.unitRebindSerial or { target = 0, focus = 0 }
    runtime.unitRebindPending = runtime.unitRebindPending or { target = false, focus = false }
    runtime.unitFrameGUID = runtime.unitFrameGUID or { target = nil, focus = nil }

    local oldGUID = runtime.unitFrameGUID[which]
    local currentOverlay = runtime[which .. "Overlay"]
    if currentOverlay then
        oldGUID = oldGUID or currentOverlay.guid
        ClearUnitFrameOverlayForIdentityChange(currentOverlay)
    end
    runtime.unitFrameGUID[which] = nil
    runtime.unitRebindPending[which] = true
    runtime.unitRebindSerial[which] = (runtime.unitRebindSerial[which] or 0) + 1
    local serial = runtime.unitRebindSerial[which]
    local delays = { 0.04, 0.12, 0.26, 0.48 }

    local function TryStableRead(attempt)
        SafeAfter(delays[attempt], function()
            if runtime.unitRebindSerial[which] ~= serial then return end
            local firstGUID = GetGUID(which)
            SafeAfter(0.025, function()
                if runtime.unitRebindSerial[which] ~= serial then return end
                local secondGUID = GetGUID(which)
                local stable = firstGUID ~= nil and firstGUID == secondGUID
                local changedIdentity = stable and (oldGUID == nil or secondGUID ~= oldGUID)
                local finalAttempt = attempt == #delays
                if stable and (changedIdentity or finalAttempt) then
                    runtime.unitRebindPending[which] = false
                    runtime.unitFrameGUID[which] = secondGUID
                    local observed = ObserveUnit(which, reason or "unit-frame-rebind")
                    if observed == secondGUID then ScanUnitAuras(which) end
                    if RefreshAll then RefreshAll() end
                elseif attempt < #delays then
                    TryStableRead(attempt + 1)
                end
            end)
        end)
    end
    TryStableRead(1)

    -- Do not leave an overlay disabled indefinitely if the target vanished or
    -- UnitGUID is temporarily unreadable during a loading/visibility transition.
    SafeAfter(0.72, function()
        if runtime.unitRebindSerial[which] ~= serial then return end
        if runtime.unitRebindPending[which] then
            local finalGUID = GetGUID(which)
            runtime.unitRebindPending[which] = false
            runtime.unitFrameGUID[which] = finalGUID
            if finalGUID then
                local observed = ObserveUnit(which, reason or "unit-frame-rebind-timeout")
                if observed == finalGUID then ScanUnitAuras(which) end
            end
            if RefreshAll then RefreshAll() end
        end
    end)
end

local function SetDREnabled(enabled)
    enabled = enabled == true
    if DB.enableDR == enabled then return DB.enableDR end
    DB.enableDR = enabled -- visual filter only; UNIT_AURA collection continues
    if enabled then RescanObservedUnitsForDR() end
    RefreshAll()
    return DB.enableDR
end

local function SetDRCategoryEnabled(category, enabled)
    if type(category) ~= "string" then return end
    if enabled then DB.disabledDRCategories[category] = false else DB.disabledDRCategories[category] = true end
    if category == "taunt" then DB.includeTauntDR = enabled == true end
    if category == "knockback" then DB.includeKnockbackDR = enabled == true end
    -- This is a presentation filter only. Aura additions/removals continue to
    -- update hidden categories so re-enabling one resumes its true current stage.
    RefreshAll()
end

local function SetDRIconOverride(target, entry)
    local raw = tostring(target or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if raw == "" then return false end
    local numeric = tonumber(raw)

    FirestormRoot.ui = type(FirestormRoot.ui) == "table" and FirestormRoot.ui or {}
    FirestormRoot.ui.customIcons = type(FirestormRoot.ui.customIcons) == "table"
        and FirestormRoot.ui.customIcons or {}
    FirestormRoot.tracker = type(FirestormRoot.tracker) == "table" and FirestormRoot.tracker or DB
    FirestormRoot.ui.drCategoryIcons = type(FirestormRoot.ui.drCategoryIcons) == "table"
        and FirestormRoot.ui.drCategoryIcons or {}
    DB.customDRIcons = type(DB.customDRIcons) == "table" and DB.customDRIcons or {}
    DB.drCategoryIconOverrides = type(DB.drCategoryIconOverrides) == "table"
        and DB.drCategoryIconOverrides or {}
    DB.drSpellIconOverrides = type(DB.drSpellIconOverrides) == "table"
        and DB.drSpellIconOverrides or {}

    if numeric and numeric > 0 then
        local key = tostring(math.floor(numeric))
        DB.drSpellIconOverrides[key] = entry
        DB.customDRIcons[key] = entry
        DB.customDRIcons["DR:" .. key] = entry
        if entry ~= nil then
            FirestormRoot.ui.customIcons["DR:" .. key] = entry
        else
            FirestormRoot.ui.customIcons["DR:" .. key] = nil
        end
    else
        local category = NormalizeDRCategoryKey(raw)
        local valid = false
        for _, knownCategory in ipairs(DR_CATEGORY_ORDER) do
            if knownCategory == category then valid = true; break end
        end
        if not valid and category ~= "taunt" and category ~= "knockback" then return false end

        -- Purge every legacy spelling of this category before writing the canonical
        -- key. This is important for RESET: an older alias must never reappear as a
        -- stale override after the visible category entry has been cleared.
        local function purgeCategoryAliases(tbl)
            if type(tbl) ~= "table" then return end
            for savedKey in pairs(tbl) do
                if type(savedKey) == "string" and NormalizeDRCategoryKey(savedKey) == category then
                    tbl[savedKey] = nil
                end
            end
        end
        purgeCategoryAliases(FirestormRoot.ui.drCategoryIcons)
        purgeCategoryAliases(DB.drCategoryIconOverrides)
        purgeCategoryAliases(DB.customDRIcons)
        purgeCategoryAliases(FirestormRoot.ui.customIcons)

        -- This map is the one authoritative category -> icon setting read by all
        -- three independent PvP DR displays. Other tables are synchronized only for
        -- backward compatibility with settings saved by older addon versions.
        if entry ~= nil then
            FirestormRoot.ui.drCategoryIcons[category] = entry
            DB.drCategoryIconOverrides[category] = entry
            DB.customDRIcons[category] = entry
            DB.customDRIcons["DR:" .. category] = entry
            DB.customDRIcons["DR_CATEGORY:" .. category] = entry
            local uiIcons = FirestormRoot.ui.customIcons
            uiIcons["DR:" .. category] = entry
            uiIcons["DR_CATEGORY:" .. category] = entry
            uiIcons[category] = entry
        end
    end

    -- Invalidate the shared texture cache on every save/reset, including spell
    -- entries, then refresh all visuals. The three event/state engines stay separate.
    FirestormRoot.ui.drCategoryIconVersion = (tonumber(FirestormRoot.ui.drCategoryIconVersion) or 0) + 1
    sharedDRCategoryTextureCache = {}
    sharedDRCategoryTextureCacheVersion = tonumber(FirestormRoot.ui.drCategoryIconVersion) or 0
    if RequestRefresh then RequestRefresh() else RefreshAll() end
    return true
end

FirestormWaittnbleedTrackerBridge = {
    Refresh = function() RefreshAll() end,
    GetArenaPanelData = function(unit)
        if type(unit) ~= "string" or not unit:match("^arena[1-5]$") then return nil end
        local guid = GetGUID(unit)
        if not guid then return nil end
        ObserveUnit(unit, "ARENA_ENEMY_PANEL")
        -- Take a baseline-only snapshot on first sight and periodically reconcile.
        -- This never increments DR; only UNIT_AURA added deltas do that.
        runtime.arenaPanelScanAt = runtime.arenaPanelScanAt or {}
        local now = Now()
        local lastScan = runtime.arenaPanelScanAt[guid]
        if not lastScan or (now - lastScan) >= 1.0 then
            ScanUnitAuras(unit)
            runtime.arenaPanelScanAt[guid] = now
        end
        return { guid = guid, drItems = BuildDRItems(guid) }
    end,
    ToggleCooldowns = function()
        DB.enableCooldowns = not DB.enableCooldowns
        RefreshAll()
        return DB.enableCooldowns
    end,
    ToggleDR = function() return SetDREnabled(not DB.enableDR) end,
    SetDREnabled = SetDREnabled,
    SetDRCategoryEnabled = SetDRCategoryEnabled,
    SetDRIconOverride = SetDRIconOverride,
    GetDRCategoryIcon = function(category, fallbackTexture, includeDefault)
        return GetSharedDRCategoryIcon(category, fallbackTexture, includeDefault)
    end,
    Refresh = function() RefreshAll() end,
}

local function UpdateTrackerCountdownLabels(now)
    local function UpdateRow(row)
        if not row or not row.icons then return end
        for _, icon in ipairs(row.icons) do
            local expiresAt = icon._fwTimerExpiresAt
            if expiresAt and icon:IsShown() then
                local remaining = expiresAt - now
                local label = remaining > 0 and tostring(math.max(1, math.ceil(remaining))) or ""
                if icon._timerLabel ~= label then
                    icon._timerLabel = label
                    if DB.showTimerText and label ~= "" then icon.timer:SetText(label); icon.timer:Show()
                    else icon.timer:SetText(""); icon.timer:Hide() end
                end
            end
        end
    end
    for _, overlay in pairs(runtime.plateOverlays) do
        if overlay then
            UpdateRow(overlay.cdRow); UpdateRow(overlay.drRow)
            UpdateRow(overlay.ccRow); UpdateRow(overlay.defensiveRow); UpdateRow(overlay.debuffRow)
        end
    end
    if runtime.targetOverlay then UpdateRow(runtime.targetOverlay.cdRow); UpdateRow(runtime.targetOverlay.drRow) end
    if runtime.focusOverlay then UpdateRow(runtime.focusOverlay.cdRow); UpdateRow(runtime.focusOverlay.drRow) end
    if runtime.previewFrame then UpdateRow(runtime.previewFrame.cdRow); UpdateRow(runtime.previewFrame.drRow) end
end

local function Tick()
    local now = Now()
    if now - runtime.lastTick < 0.45 then return end
    runtime.lastTick = now
    if now - (runtime.lastNameplateReconcile or 0) >= 1.25 then
        ReconcileTrackerNameplates(false)
    end
    for _, which in ipairs({ "target", "focus" }) do
        if not runtime.unitRebindPending[which] then
            local liveGUID = GetGUID(which)
            local boundGUID = runtime.unitFrameGUID[which]
            if liveGUID ~= boundGUID then
                QueueUnitFrameIdentityRebind(which, "periodic-unit-identity-reconcile")
            end
        end
    end
    local changed = false

    for _, map in pairs(runtime.displayAuras) do
        for key, aura in pairs(map) do
            if aura.expirationTime and now >= aura.expirationTime then
                map[key] = nil
                changed = true
            end
        end
    end

    local expired = {}
    for guid, map in pairs(runtime.activeDRAuras) do
        for key, aura in pairs(map) do
            if aura.expirationTime and aura.expirationTime > 0 and now >= aura.expirationTime then
                expired[#expired + 1] = { guid = guid, key = key, auraID = aura.auraID, unit = aura.unit }
            end
        end
    end
    for _, item in ipairs(expired) do
        RemoveDRAura(item.guid, item.key or item.auraID, nil, item.unit)
        changed = true
    end

    for _, categories in pairs(runtime.drStates) do
        for _, state in pairs(categories) do
            if ResetDRIfExpired(state, now) then changed = true end
        end
    end
    for _, cooldowns in pairs(runtime.cooldowns) do
        for _, state in pairs(cooldowns) do
            if state.readyAt and now >= state.readyAt and not state.ready then
                -- Retain the last observed cast/cooldown record until the session
                -- ends. showReadyCooldowns controls rendering, not data retention.
                state.ready = true
                state.readyAtObserved = now
                changed = true
            end
        end
    end
    -- Cast GUID dedup entries live for the entire match. The BG capture shows
    -- each source-GUID + castGUID pair identifies one cast, while duplicate
    -- callbacks can arrive through multiple unit aliases. ResetObservedSession
    -- clears this small map at the next match boundary.

    if changed then RequestRefresh() end
    -- Update only visible countdown text. Aura/cast/arena events and state changes
    -- request the expensive overlay rebuild; static icons are not rebuilt each second.
    if now - (runtime.lastTimerLabelUpdate or 0) >= 0.5 then
        runtime.lastTimerLabelUpdate = now
        UpdateTrackerCountdownLabels(now)
    end
end

local function ShowCenterPreview()
    if runtime.previewFrame and runtime.previewFrame:IsShown() then runtime.previewFrame:Hide(); return end
    if not runtime.previewFrame then
        local frame = CreateFrame("Frame", nil, UIParent)
        frame:SetSize(260, 72)
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 160)
        frame:SetFrameStrata("DIALOG")
        local bg = frame:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints(frame)
        bg:SetColorTexture(0, 0, 0, 0.7)
        local label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        label:SetPoint("TOP", frame, "TOP", 0, -4)
        label:SetText("FWA Preview | Drag not enabled")
        frame.drRow = EnsureRow(frame, "drRow")
        frame.cdRow = EnsureRow(frame, "cdRow")
        frame.cdRow:SetPoint("TOP", frame, "TOP", 0, -22)
        frame.drRow:SetPoint("TOP", frame.cdRow, "BOTTOM", 0, -3)
        runtime.previewFrame = frame
    end
    RenderPreviewOverlay(runtime.previewFrame)
end

local function CountKeys(map)
    local count = 0
    for _ in pairs(map or {}) do count = count + 1 end
    return count
end

-- Report Blizzard nameplate visibility and event state without changing CVars.
local function PrintNameplateStatus()
    local cvar
    if C_CVar and type(C_CVar.GetCVar) == "function" then
        local ok, value = SafeCall(C_CVar.GetCVar, "nameplateShowEnemies")
        if ok then cvar = value end
    elseif type(GetCVar) == "function" then
        local ok, value = SafeCall(GetCVar, "nameplateShowEnemies")
        if ok then cvar = value end
    end
    local plates = "unavailable"
    if C_NamePlate and type(C_NamePlate.GetNamePlates) == "function" then
        local ok, value = SafeCall(C_NamePlate.GetNamePlates)
        if ok and type(value) == "table" then plates = tostring(#value) end
    end
    print("|cff00c0ffFWA plate diagnostics|r: CVar nameplateShowEnemies=" .. tostring(cvar)
        .. " | Blizzard plate objects=" .. tostring(plates)
        .. " | UI custom widgets=" .. CountKeys(nameplateWidgets)
        .. " | tracker-visible tokens=" .. CountKeys(runtime.visibleNameplates)
        .. " | native visuals=hidden")
end

local function PrintStatus()
    print("|cff00c0ffFWA|r v" .. VERSION .. " | visible plates: " .. CountKeys(runtime.visibleNameplates)
        .. " | tracked players: " .. CountKeys(runtime.playerInfo)
        .. " | testplate: " .. tostring(runtime.previewAllNameplates))
    print("Casts: " .. runtime.stats.castsSeen .. " | cooldown starts: " .. runtime.stats.cooldownsTracked
        .. " | DR applies/removes: " .. runtime.stats.drApplies .. "/" .. runtime.stats.drRemoves)
    print("CD/DR source: UNIT_SPELLCAST_SUCCEEDED + UNIT_AURA. DR ledger: target GUID > category > unique applications + active aura records; combat log is not used.")
    print("Duplicate casts/auras: " .. runtime.stats.duplicateCasts .. "/" .. runtime.stats.duplicateAuras
        .. " | caught internal errors: " .. #runtimeErrors)
    print("Observation memory: retained across visibility gaps/death/loading transitions; match active: " .. tostring(runtime.matchSessionActive) .. "; last full reset: " .. tostring(runtime.sessionResetReason or "session start"))
    if runtime.bindingSuspendReason then print("Last token rebind: " .. tostring(runtime.bindingSuspendReason)) end
    print("Integrated layout: harmful auras left | helpful buffs right | CD then DR above. Preview: /fwa test.")
end


local function PrintErrors()
    if #runtimeErrors == 0 then print("|cff00c0ffFWA|r No internal errors have been caught."); return end
    print("|cffff5555FWA suppressed errors (latest first):|r")
    for index = #runtimeErrors, math.max(1, #runtimeErrors - 9), -1 do
        local entry = runtimeErrors[index]
        print(string.format("%s | %s%s", entry.where, entry.message, (entry.repeats and entry.repeats > 1) and (" (repeated " .. entry.repeats .. "x)") or ""))
    end
end

local function Slash(message)
    local args = {}
    for word in tostring(message or ""):gmatch("%S+") do args[#args + 1] = word end
    local command = (args[1] or ""):lower()
    if command == "" or command == "help" then
        print("|cff00c0ffFWA commands:|r /fw config (or /fwa config) | /fwa status | plates | test | testplate | errors | clearerrors | on | off | dr on/off | cd on/off | size N | cd SPELLID SECONDS|off | dr SPELLID CATEGORY | grow left|right | reset")
    elseif command == "config" or command == "options" then
        if type(FirestormWaittnbleed_OpenConfig) == "function" then FirestormWaittnbleed_OpenConfig() end
    elseif command == "status" then
        PrintStatus()
    elseif command == "plates" then
        PrintNameplateStatus()
    elseif command == "test" then
        ShowCenterPreview()
    elseif command == "testplate" then
        runtime.previewAllNameplates = not runtime.previewAllNameplates
        print("FWA nameplate visual test: " .. (runtime.previewAllNameplates and "ON (sample icons on NPCs and players)" or "OFF"))
        RefreshAll()
    elseif command == "errors" then
        PrintErrors()
    elseif command == "clearerrors" then
        for index = #runtimeErrors, 1, -1 do runtimeErrors[index] = nil end
        reportedErrors = {}
        print("FWA caught-error history cleared.")
    elseif command == "on" then
        DB.enabled = true; print("FWA enabled.")
    elseif command == "off" then
        DB.enabled = false; print("FWA disabled.")
    elseif command == "dr" and (args[2] or ""):lower() == "on" then
        SetDREnabled(true); print("FWA DR tracking enabled.")
    elseif command == "dr" and (args[2] or ""):lower() == "off" then
        SetDREnabled(false); print("FWA DR tracking disabled; active DR history will be marked unknown until a clean reset.")
    elseif command == "cd" and (args[2] or ""):lower() == "on" then
        DB.enableCooldowns = true; print("FWA cooldown tracking enabled.")
    elseif command == "cd" and (args[2] or ""):lower() == "off" then
        DB.enableCooldowns = false; print("FWA cooldown tracking disabled.")
    elseif command == "size" then
        local value = tonumber(args[2])
        if value then DB.iconSize = Clamp(value, 14, 44); print("FWA icon size: " .. DB.iconSize) else print("Usage: /fwa size 14-44") end
    elseif command == "cd" then
        local spellID, seconds = tonumber(args[2]), args[3]
        if not spellID or not seconds then print("Usage: /fwa cd SPELLID SECONDS|off"); return end
        if seconds:lower() == "off" then DB.customCooldowns[tostring(spellID)] = false
        else
            local value = tonumber(seconds)
            if not value or value <= 0 or value > 3600 then print("Cooldown must be 1-3600 seconds."); return end
            DB.customCooldowns[tostring(spellID)] = value
        end
        print("FWA custom cooldown updated for spell " .. spellID .. ".")
    elseif command == "grow" then
        local direction = (args[2] or ""):upper()
        if direction ~= "LEFT" and direction ~= "RIGHT" then print("Usage: /fwa grow left|right"); return end
        DB.growDirection = direction
    elseif command == "dr" then
        local spellID, category = tonumber(args[2]), (args[3] or ""):lower()
        local valid = { stun=true, disorient=true, incapacitate=true, root=true, silence=true, disarm=true, taunt=true, knockback=true }
        if not spellID or not valid[category] then print("Usage: /fwa dr SPELLID CATEGORY"); return end
        DB.customDR[tostring(spellID)] = category
        print("FWA DR mapping added: " .. spellID .. " -> " .. category)
    elseif command == "reset" then
        for key, value in pairs(DEFAULTS) do
            if type(value) == "table" then DB[key] = {} else DB[key] = value end
        end
        print("FWA settings reset. /reload recommended.")
    else
        print("Unknown FWA command. Type /fwa help.")
    end
    RefreshAll()
end

-- Nameplate events and core tracking events. The supplied BG recorder produced no
-- COMBAT_LOG_EVENT_UNFILTERED callbacks. DR is therefore a GUID+category ledger fed
-- only by UNIT_AURA added/removed records; cooldowns use UNIT_SPELLCAST_SUCCEEDED.
-- Aura instance IDs deduplicate aliases; scans/updates never count as applications.
local events = CreateFrame("Frame")
local function OnEvent(_, event, ...)
    if event == "LOADING_SCREEN_ENABLED" or event == "PLAYER_LEAVING_WORLD" then
        -- Death/rez and short transitions can raise these events while the BG
        -- session is still the same. Preserve GUID-keyed cooldown/DR/aura history.
        SuspendTrackerBindings(event)
    elseif event == "PLAYER_DEAD" then
        runtime.playerDeadAt = Now()
        -- Do not clear cooldown or DR histories on death. They continue to age.
    elseif event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" then
        ResumeTrackerAfterTransition(event)
    elseif event == "UNIT_HEALTH" or event == "UNIT_HEALTH_FREQUENT" then
        local unit = ...
        if unit == "player" and runtime.matchSessionActive
            and (runtime.bindingsSuspended or runtime.playerDeadAt ~= nil) then
            local deadOK, deadValue = SafeCall(UnitIsDeadOrGhost, "player")
            local healthOK, healthValue = SafeCall(UnitHealth, "player")
            local dead = deadOK and SafeBoolean(deadValue) or nil
            local health = healthOK and SafeNumber(healthValue) or nil
            if dead == false and health and health > 0 then
                ResumeTrackerAfterTransition("player-health-restored")
            end
        end
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        local unit = ...
        if IsNameplateUnit(unit) then
            runtime.nameplateEpoch[unit] = (runtime.nameplateEpoch[unit] or 0) + 1
            local epoch = runtime.nameplateEpoch[unit]
            local eventGUID = GetGUID(unit)
            runtime.nameplateEventGUID[unit] = eventGUID
            runtime.visibleNameplates[unit] = true
            local function TrySetupNameplate(attempt)
                SafeAfter(attempt == 1 and 0.06 or 0.10, function()
                    if runtime.nameplateEpoch[unit] ~= epoch or not runtime.visibleNameplates[unit] then return end
                    local liveGUID = GetGUID(unit)
                    if not liveGUID then
                        if attempt < 3 then TrySetupNameplate(attempt + 1) end
                        return
                    end
                    if eventGUID and liveGUID ~= eventGUID then return end
                    eventGUID = liveGUID
                    runtime.nameplateEventGUID[unit] = liveGUID
                    SetupNameplate(unit, liveGUID, epoch)
                end)
            end
            TrySetupNameplate(1)
        end
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        local unit = ...
        if IsNameplateUnit(unit) then
            local expectedGUID = runtime.nameplateEventGUID[unit]
                or runtime.nameplateGUID[unit] or runtime.tokenGUID[unit]
            local epoch = runtime.nameplateEpoch[unit] or 0
            RemoveNameplate(unit, expectedGUID, epoch)
        end
    elseif event == "UNIT_AURA" then
        local unit, updateInfo = ...
        if type(unit) == "string" then HandleUnitAura(unit, updateInfo) end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, castGUID, spellID = ...
        if type(unit) == "string" then HandleCastSuccess(unit, castGUID, spellID) end
    elseif event == "ARENA_COOLDOWNS_UPDATE" then
        local unit = ...
        if type(unit) == "string" then
            ObserveUnit(unit, event)
            RefreshArenaTrinketForUnit(unit)
        end
        if RequestRefresh then RequestRefresh() else RefreshAll() end
    elseif event == "ARENA_OPPONENT_UPDATE" then
        local unit = ...
        if type(unit) == "string" then
            SafeAfter(0.05, function() RefreshArenaTrinketForUnit(unit) end)
        else
            SafeAfter(0.05, RefreshArenaTrinketCache)
        end
        if RequestRefresh then RequestRefresh() else RefreshAll() end
    elseif event == "PVP_MATCH_STATE_CHANGED" or event == "GROUP_ROSTER_UPDATE" then
        SafeAfter(0.25, function()
            RefreshArenaTrinketCache()
            RescanObservedUnitsForDR()
            if RequestRefresh then RequestRefresh() else RefreshAll() end
        end)
    elseif event == "PLAYER_TARGET_CHANGED" then
        QueueUnitFrameIdentityRebind("target", event)
        if RequestRefresh then RequestRefresh() else RefreshAll() end
    elseif event == "PLAYER_FOCUS_CHANGED" then
        QueueUnitFrameIdentityRebind("focus", event)
        if RequestRefresh then RequestRefresh() else RefreshAll() end
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        ObserveUnit("mouseover", event)
    elseif event == "PLAYER_ENTERING_WORLD" then
        if IsInPvPInstance() then
            if not runtime.matchSessionActive then
                ResetObservedSession("new battleground")
                runtime.matchSessionActive = true
            end
            ResumeTrackerAfterTransition(event)
        elseif runtime.matchSessionActive then
            -- Do not infer match end from a transient non-PvP IsInInstance result.
            -- Death/rez and world-transition callbacks are not reliable match-end
            -- signals on this client. Keep GUID history until an explicit PvP match
            -- completion/inactive event arrives.
            SuspendTrackerBindings("entered non-PvP world; awaiting match-end event")
            SafeAfter(0.60, function()
                if not runtime.matchSessionActive then return end
                local deadOK, deadValue = SafeCall(UnitIsDeadOrGhost, "player")
                local dead = deadOK and SafeBoolean(deadValue) or nil
                if IsInPvPInstance() or dead == false then
                    ResumeTrackerAfterTransition("same-session-world-rebind")
                end
            end)
        else
            ResumeTrackerAfterTransition(event)
        end
    elseif event == "PVP_MATCH_COMPLETE" or event == "PVP_MATCH_INACTIVE" then
        if runtime.matchSessionActive then
            ResetObservedSession("pvp match ended")
        end
    elseif event == "PLAYER_ENTERING_BATTLEGROUND" or event == "PVP_MATCH_ACTIVE" then
        if not runtime.matchSessionActive then
            ResetObservedSession("new battleground")
            runtime.matchSessionActive = true
        end
        ResumeTrackerAfterTransition(event)
    end
end

local WATCHED_EVENTS = {
    "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "UNIT_AURA",
    "UNIT_SPELLCAST_SUCCEEDED", "ARENA_COOLDOWNS_UPDATE", "PVP_MATCH_STATE_CHANGED", "GROUP_ROSTER_UPDATE",
    "ARENA_OPPONENT_UPDATE",
    "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "UPDATE_MOUSEOVER_UNIT",
    "PLAYER_ENTERING_WORLD", "PLAYER_ENTERING_BATTLEGROUND", "PVP_MATCH_ACTIVE",
    "PVP_MATCH_COMPLETE", "PVP_MATCH_INACTIVE",
    "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "UNIT_HEALTH", "UNIT_HEALTH_FREQUENT",
    "LOADING_SCREEN_ENABLED", "PLAYER_LEAVING_WORLD",
}
for _, event in ipairs(WATCHED_EVENTS) do
    local ok = pcall(events.RegisterEvent, events, event)
    if not ok then
        runtimeErrors[#runtimeErrors + 1] = { where = "RegisterEvent", message = "Could not register " .. event, time = Now() }
    end
end

events:SetScript("OnEvent", function(self, event, ...) Protected("event " .. tostring(event), OnEvent, self, event, ...) end)
if C_Timer and type(C_Timer.NewTicker) == "function" then
    runtime.maintenanceTicker = C_Timer.NewTicker(0.5, function() Protected("maintenance ticker", Tick) end)
else
    local maintenanceElapsed = 0
    events:SetScript("OnUpdate", function(_, delta)
        maintenanceElapsed = maintenanceElapsed + delta
        if maintenanceElapsed >= 0.5 then
            maintenanceElapsed = 0
            Protected("maintenance fallback", Tick)
        end
    end)
end

SLASH_FIRESTORMWAITTNBLEED1 = "/fwa"
SLASH_FIRESTORMWAITTNBLEED2 = "/waittnbleed"
SlashCmdList = SlashCmdList or {}
SlashCmdList.FIRESTORMWAITTNBLEED = function(message) Protected("slash command", Slash, message) end

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function()
    Protected("login initialization", function()
        print("|cff00c0ffFirestormWaittnbleed|r integrated CD/DR tracker initialized.")
        print("|cff00c0ffFirestormWaittnbleed|r CD/DR module v" .. VERSION .. " ready. Legacy commands: /fwa help.")
        SafeAfter(1, function()
            RefreshArenaTrinketCache()
            if C_NamePlate and type(C_NamePlate.GetNamePlates) == "function" then
                local ok, plates = SafeCall(C_NamePlate.GetNamePlates)
                if ok and type(plates) == "table" then
                    for _, plate in ipairs(plates) do
                        local unit = GetTrackerNameplateUnitToken(plate)
                        if IsNameplateUnit(unit) then
                            runtime.visibleNameplates[unit] = true
                            SetupNameplate(unit)
                        end
                    end
                end
            end
            RefreshAll()
        end)
    end)
end)


-- ============================================================================
-- In-game configuration window. All options are stored in FirestormRoot SavedVariables.
-- Open with /fw config or /fwa config.
-- ============================================================================
local CONFIG_TABS = {
    { key = "LAYOUT", label = "Layout" },
    { key = "COOLDOWNS", label = "Cooldowns" },
    { key = "DR", label = "DR" },
    { key = "HARMFUL", label = "Debuffs" },
    { key = "HELPFUL", label = "Buffs" },
    { key = "MYBUFFS", label = "My Buffs" },
    { key = "ICONS", label = "Icons" },
}

local configFrame, configScroll, configTabButtons, configActiveTab
local configPageCounter = 0

local function ConfigUIRefreshTargets()
    if FirestormWaittnbleedUIBridge and FirestormWaittnbleedUIBridge.Refresh then
        pcall(FirestormWaittnbleedUIBridge.Refresh)
    end
    if FirestormWaittnbleedTrackerBridge and FirestormWaittnbleedTrackerBridge.Refresh then
        pcall(FirestormWaittnbleedTrackerBridge.Refresh)
    end
end

local function ConfigSpellTexture(spellID)
    local n = tonumber(spellID)
    if not n then return UNKNOWN_ICON end
    return GetSpellTexture(n)
end

local CONFIG_DR_ICON_ORDER = { "stun", "disorient", "incapacitate", "root", "silence", "disarm", "taunt", "knockback" }
local function ConfigGetDRCategoryTexture(category)
    local categoryKey = NormalizeDRCategoryKey(category)
    local customTexture = ResolveDRCategoryOverride(categoryKey)
    if customTexture ~= nil then return customTexture end
    local fallbackSpell = DR_CATEGORY_ICONS[categoryKey]
    return fallbackSpell and ConfigSpellTexture(fallbackSpell) or UNKNOWN_ICON
end

local function ConfigGetStoredDRCategoryEntry(category)
    local categoryKey = NormalizeDRCategoryKey(category)
    local function fromTable(tbl)
        return FindDRCategoryOverrideEntry(tbl, categoryKey)
    end
    return fromTable(FirestormRoot.ui and FirestormRoot.ui.drCategoryIcons)
        or fromTable(DB.drCategoryIconOverrides)
        or fromTable(DB.customDRIcons)
        or fromTable(FirestormRoot.ui and FirestormRoot.ui.customIcons)
end

local function ConfigGetDRIconEntryFields(category)
    local entry = ConfigGetStoredDRCategoryEntry(category)
    local spellText, fileText = "", ""
    if type(entry) == "table" then
        local spell = entry.spellID or entry.iconSpellID or entry.iconSpellId or entry.spellId or entry.spell
        local file = entry.fileID or entry.fileId or entry.textureFileID or entry.textureFileId
            or entry.iconFileID
        -- `texture` / `resolvedTexture` are cached results of `spellID` in entries
        -- created by this addon. Do not mirror that cache into the editable FileID
        -- field, or it would take precedence over a newly-entered spell on the next save.
        if file == nil and not spell then
            file = entry.texture or entry.resolvedTexture or entry.iconTexture or entry.icon
        end
        if spell then spellText = tostring(spell) end
        if file and (type(file) == "number" or type(file) == "string") then fileText = tostring(file) end
    elseif type(entry) == "number" then
        fileText = tostring(entry)
    elseif type(entry) == "string" then
        fileText = entry
    end
    return spellText, fileText
end

local function ConfigBuildDRIconEntry(spellText, fileText)
    local spellID = tonumber(spellText)
    local fileID = tonumber(fileText)
    if (not spellID or spellID <= 0) and (not fileID or fileID <= 0) then return nil end
    local entry = {}
    if spellID and spellID > 0 then
        entry.spellID = math.floor(spellID)
        local resolvedTexture = GetSpellTexture(entry.spellID)
        if resolvedTexture ~= nil and tonumber(resolvedTexture) ~= UNKNOWN_ICON
            and not (type(resolvedTexture) == "string" and resolvedTexture:lower():find("question", 1, true)) then
            entry.texture = resolvedTexture
            entry.resolvedTexture = resolvedTexture
        end
    end
    if fileID and fileID > 0 then entry.fileID = math.floor(fileID) end
    return entry
end

local function ConfigAddElement(parent, object)
    parent._fwConfigElements = parent._fwConfigElements or {}
    parent._fwConfigElements[#parent._fwConfigElements + 1] = object
    return object
end

local function ConfigText(parent, text, x, y, width, font)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontNormal")
    fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    if width then fs:SetWidth(width) end
    fs:SetJustifyH("LEFT")
    fs:SetText(text or "")
    return ConfigAddElement(parent, fs)
end

local function ConfigButton(parent, text, x, y, width, height, callback)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width or 110, height or 22)
    button:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    button:SetText(text)
    button:SetScript("OnClick", callback)
    return ConfigAddElement(parent, button)
end

local function ConfigEditBox(parent, label, x, y, width, defaultText, numeric)
    ConfigText(parent, label, x, y - 3, width)
    local edit = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    edit:SetSize(width, 24)
    edit:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y - 27)
    edit:SetAutoFocus(false)
    edit:SetText(defaultText or "")
    if numeric and edit.SetNumeric then edit:SetNumeric(true) end
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    return ConfigAddElement(parent, edit)
end

local function ConfigCheck(parent, label, x, y, checked, callback, width)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width or 330, 22)
    button:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    button.value = checked == true
    button.box = button:CreateTexture(nil, "ARTWORK")
    button.box:SetSize(16, 16)
    button.box:SetPoint("LEFT", button, "LEFT", 0, 0)
    button.box:SetColorTexture(0.10, 0.12, 0.16, 1)
    button.mark = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    button.mark:SetPoint("CENTER", button.box, "CENTER", 0, 0)
    button.mark:SetText("✓")
    button.mark:SetTextColor(0.35, 0.95, 0.58, 1)
    button.label = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    button.label:SetPoint("LEFT", button.box, "RIGHT", 7, 0)
    button.label:SetWidth((width or 330) - 28)
    button.label:SetJustifyH("LEFT")
    button.label:SetText(label)
    local function Paint()
        button.mark:SetShown(button.value)
        button.label:SetTextColor(button.value and 0.90 or 0.62, button.value and 0.95 or 0.66, button.value and 0.94 or 0.72, 1)
    end
    Paint()
    button:SetScript("OnClick", function(self)
        self.value = not self.value
        Paint()
        if callback then callback(self.value) end
    end)
    return ConfigAddElement(parent, button)
end

local function ConfigCreatePage(tabKey)
    configPageCounter = configPageCounter + 1
    local page = CreateFrame("Frame", nil, configScroll)
    page:SetSize(700, 100)
    page._fwConfigElements = {}
    configScroll:SetScrollChild(page)
    local y = -12
    local function Heading(text)
        ConfigText(page, text, 14, y, 660, "GameFontNormalLarge")
        y = y - 30
    end
    local function Note(text)
        ConfigText(page, text, 14, y, 660, "GameFontHighlightSmall")
        y = y - 24
    end
    local function Check(text, value, callback, x, width)
        ConfigCheck(page, text, x or 18, y, value, callback, width or 640)
        y = y - 25
    end
    local function Button(text, callback, x, width)
        ConfigButton(page, text, x or 18, y, width or 116, 22, callback)
    end
    local function Field(label, x, width, default, numeric)
        return ConfigEditBox(page, label, x, y, width, default, numeric)
    end
    local function Finish(extra)
        page:SetHeight(math.max(160, -y + (extra or 36)))
        configScroll:SetVerticalScroll(0)
        return page
    end

    if tabKey == "LAYOUT" then
        Heading("Arena mode")
        local arenaModeEnabled = FirestormRoot.ui.arenaModeEnabled ~= false
        local arenaStatus = ConfigText(page,
            "CURRENT STATUS: " .. (arenaModeEnabled and "ENABLED" or "DISABLED"),
            18, y, 300, "GameFontNormal")
        if arenaStatus and arenaStatus.SetTextColor then
            if arenaModeEnabled then
                arenaStatus:SetTextColor(0.25, 0.95, 0.45, 1)
            else
                arenaStatus:SetTextColor(1, 0.35, 0.30, 1)
            end
        end
        y = y - 27
        ConfigButton(page, arenaModeEnabled and "Disable Arena Mode" or "Enable Arena Mode",
            18, y, 190, 26, function()
                FirestormRoot.ui.arenaModeEnabled = FirestormRoot.ui.arenaModeEnabled == false
                ConfigUIRefreshTargets()
                if type(_G.FirestormWaittnbleedArenaPanelRefresh) == "function" then
                    pcall(_G.FirestormWaittnbleedArenaPanelRefresh)
                end
                if configFrame and configFrame:IsShown() then
                    FirestormWaittnbleed_OpenConfig("LAYOUT")
                end
            end)
        y = y - 36
        Note("Controls compact arena opponent frames, the arena opponent panel, and the independent draggable Arena Partner 2 / Arena Partner 3 frames. Partner 3 appears when a third teammate is present in 3v3.")

        Heading("Party and raid frames")
        Check("Show raid frames", FirestormRoot.ui.showRaidFrames ~= false, function(value)
            FirestormRoot.ui.showRaidFrames = value
            ConfigUIRefreshTargets()
            if configFrame and configFrame:IsShown() then
                FirestormWaittnbleed_OpenConfig("LAYOUT")
            end
        end)
        Note("This option affects raid-group frames only; party frames remain controlled by the existing group-frame setting.")

        Heading("Interface density")
        Note("The default is intentionally compact to reduce overlapping party frames and tracker icons.")
        ConfigText(page, "Party / raid frame style", 18, y, 260)
        y = y - 28
        local styleText = (FirestormRoot.ui.partyFrameStyle == "full") and "FULL DETAIL" or "SIMPLE" 
        ConfigButton(page, "Mode: " .. styleText, 18, y, 180, 26, function()
            FirestormRoot.ui.partyFrameStyle = (FirestormRoot.ui.partyFrameStyle == "full") and "simple" or "full"
            ConfigUIRefreshTargets()
            if configFrame and configFrame:IsShown() then FirestormWaittnbleed_OpenConfig("LAYOUT") end
        end)
        y = y - 42
        Note("Simple = name + slim health bar only. Full = detailed health/power/cast layout. Group-frame auras remain off by default.")
        Check("Show aura icons on party/raid frames (off by default)", FirestormRoot.ui.showGroupFrameAuras == true, function(value)
            FirestormRoot.ui.showGroupFrameAuras = value
            ConfigUIRefreshTargets()
            if configFrame and configFrame:IsShown() then FirestormWaittnbleed_OpenConfig("LAYOUT") end
        end)
        Heading("Target-of-target frame")
        Check("Show Target-of-Target frame (drag it with /fw edit)", FirestormRoot.ui.showTargetOfTarget ~= false, function(value)
            FirestormRoot.ui.showTargetOfTarget = value
            ConfigUIRefreshTargets()
        end)
        Note("The Target-of-Target frame has its own saved position and can be moved independently.")
        Heading("Ally crowd-control alerts")
        Note("Default: healer-only. Switch to all to include CC on every party/raid member.")
        ConfigButton(page, "Ally CC mode: " .. (FirestormRoot.ui.allyCCMode == "all" and "ALL ALLIES" or "HEALERS ONLY"), 18, y, 220, 24, function()
            FirestormRoot.ui.allyCCMode = FirestormRoot.ui.allyCCMode == "all" and "healers" or "all"
            ConfigUIRefreshTargets()
            FirestormWaittnbleed_OpenConfig("LAYOUT")
        end)
        y = y - 40
        Heading("Tracker density")
        Check("Show cooldowns on target / nameplates", DB.enableCooldowns, function(v) DB.enableCooldowns = v; ConfigUIRefreshTargets() end)
        Check("Show diminishing returns", DB.enableDR, function(v)
            if FirestormWaittnbleedTrackerBridge and FirestormWaittnbleedTrackerBridge.SetDREnabled then
                FirestormWaittnbleedTrackerBridge.SetDREnabled(v)
            else
                DB.enableDR = v
            end
            ConfigUIRefreshTargets()
        end)
        Check("Show ready cooldown icons when known", DB.showReadyCooldowns, function(v) DB.showReadyCooldowns = v; ConfigUIRefreshTargets() end)
        Check("Show active CC aura icons", DB.showActiveCC, function(v) DB.showActiveCC = v; ConfigUIRefreshTargets() end)
        Check("Show active defensive aura icons", DB.showActiveDefensives, function(v) DB.showActiveDefensives = v; ConfigUIRefreshTargets() end)
        Heading("Nameplate aura filters")
        Check("Filter player nameplates to player-applied auras (NPCs always show all auras)",
            FirestormRoot.ui.nameplateOnlyPlayerAuras ~= false, function(value)
                FirestormRoot.ui.nameplateOnlyPlayerAuras = value
                ConfigUIRefreshTargets()
            end)
        Check("Show all player auras (otherwise only CC, major defensives and important auras)",
            FirestormRoot.ui.nameplateAuraMode == "all", function(value)
                FirestormRoot.ui.nameplateAuraMode = value and "all" or "important"
                ConfigUIRefreshTargets()
            end)
        Check("Show BigDebuffs-style important aura over unit-frame portrait",
            FirestormRoot.ui.bigDebuffPortraitEnabled ~= false, function(value)
                FirestormRoot.ui.bigDebuffPortraitEnabled = value
                ConfigUIRefreshTargets()
            end)
        Heading("Aura density")
        local cap = Field("Nameplate auras per side", 18, 70, tostring(FirestormRoot.ui.nameplateBuffCount or 6), true)
        ConfigButton(page, "Apply", 102, y - 27, 80, 22, function()
            local n = math.max(1, math.min(30, tonumber(cap:GetText()) or 6))
            FirestormRoot.ui.nameplateBuffCount, FirestormRoot.ui.nameplateDebuffCount = n, n
            ConfigUIRefreshTargets()
        end)
        y = y - 60
        local size = Field("Nameplate aura icon size", 18, 70, tostring(FirestormRoot.ui.nameplateAuraSize or 21), true)
        ConfigButton(page, "Apply", 102, y - 27, 80, 22, function()
            FirestormRoot.ui.nameplateAuraSize = math.max(14, math.min(36, tonumber(size:GetText()) or 21))
            ConfigUIRefreshTargets()
        end)
        y = y - 58

        Heading("Icon and timer sizes by category")
        Note("Icon dimensions are pixels; timer sizes are font points. Values save automatically after Apply.")
        local cdIcon = Field("Cooldown icon px", 18, 145, tostring(DB.cooldownIconSize), true)
        local cdFont = Field("Cooldown timer font", 185, 145, tostring(DB.cooldownTimerFontSize), true)
        local drIcon = Field("DR icon px", 352, 145, tostring(DB.drIconSize), true)
        local drFont = Field("DR timer font", 519, 145, tostring(DB.drTimerFontSize), true)
        y = y - 56
        local buffIcon = Field("Active buff icon px", 18, 145, tostring(DB.activeBuffIconSize), true)
        local buffFont = Field("Buff timer font", 185, 145, tostring(DB.activeBuffTimerFontSize), true)
        local debuffIcon = Field("Active debuff icon px", 352, 145, tostring(DB.activeDebuffIconSize), true)
        local debuffFont = Field("Debuff timer font", 519, 145, tostring(DB.activeDebuffTimerFontSize), true)
        ConfigButton(page, "Apply category sizes", 18, y - 56, 168, 24, function()
            DB.cooldownIconSize = Clamp(tonumber(cdIcon:GetText()) or 18, 14, 44)
            DB.cooldownTimerFontSize = Clamp(tonumber(cdFont:GetText()) or 10, 7, 22)
            DB.drIconSize = Clamp(tonumber(drIcon:GetText()) or 18, 14, 44)
            DB.drTimerFontSize = Clamp(tonumber(drFont:GetText()) or 10, 7, 22)
            DB.activeBuffIconSize = Clamp(tonumber(buffIcon:GetText()) or 22, 14, 44)
            DB.activeBuffTimerFontSize = Clamp(tonumber(buffFont:GetText()) or 10, 7, 22)
            DB.activeDebuffIconSize = Clamp(tonumber(debuffIcon:GetText()) or 18, 14, 44)
            DB.activeDebuffTimerFontSize = Clamp(tonumber(debuffFont:GetText()) or 10, 7, 22)
            ConfigUIRefreshTargets()
            FirestormWaittnbleed_OpenConfig("LAYOUT")
        end)
        y = y - 100
        Heading("DR row placement and reset")
        Note("DR icons are positioned above cooldown icons. Reset timers run independently for each DR category.")
        local drGapBox = Field("DR-to-cooldown vertical gap (pixels)", 18, 170, tostring(DB.drRowGap or 50), true)
        local drResetBox = Field("DR reset window (seconds)", 218, 170, tostring(DB.drResetSeconds or 16), true)
        ConfigButton(page, "Apply DR position / timer", 408, y - 27, 180, 24, function()
            DB.drRowGap = ClampTrackerVisual(tonumber(drGapBox:GetText()) or 50, 0, 120, 50)
            local oldReset = tonumber(DB.drResetSeconds) or 16
            local newReset = ClampTrackerVisual(tonumber(drResetBox:GetText()) or 16, 5, 60, 16)
            DB.drResetSeconds = newReset
            local resetDelta = newReset - oldReset
            if resetDelta ~= 0 then
                for _, categories in pairs(runtime.drStates) do
                    for _, state in pairs(categories) do
                        if (state.activeCount or 0) == 0 and state.resetAt then
                            state.resetAt = state.resetAt + resetDelta
                        end
                    end
                end
            end
            ConfigUIRefreshTargets()
            FirestormWaittnbleed_OpenConfig("LAYOUT")
        end)
        y = y - 72
        return Finish()

    elseif tabKey == "COOLDOWNS" then
        Heading("Cooldown display selection")
        Note("Uncheck spells to hide them. Durations remain the tracker's current estimates; Arena trinkets use C_PvP when available.")
        local ids, seen = {}, {}
        for id in pairs(COOLDOWN_DB) do ids[#ids + 1] = tonumber(id); seen[tostring(id)] = true end
        for id in pairs(DB.customCooldowns) do
            local n = tonumber(id)
            if n and not seen[tostring(n)] then ids[#ids + 1] = n; seen[tostring(n)] = true end
        end
        table.sort(ids)
        local topY = y
        for index, spellID in ipairs(ids) do
            local col = (index - 1) % 2
            local row = math.floor((index - 1) / 2)
            local key = tostring(spellID)
            local cooldownKey = key
            local duration = GetDBCooldown(spellID) or DB.customCooldowns[key] or COOLDOWN_DB[spellID] or 0
            local enabled = DB.disabledCooldowns[key] ~= true and DB.customCooldowns[key] ~= false
            ConfigCheck(page, GetSpellName(spellID) .. "  ·  " .. tostring(duration) .. "s  (#" .. key .. ")",
                18 + col * 340, topY - row * 24, enabled, function(value)
                    if value then DB.disabledCooldowns[cooldownKey] = nil else DB.disabledCooldowns[cooldownKey] = true end
                    ConfigUIRefreshTargets()
                end, 330)
        end
        y = topY - math.ceil(#ids / 2) * 25 - 18
        Heading("Add / override a cooldown")
        local spellBox = Field("Spell ID", 18, 100, "", true)
        local durationBox = Field("Cooldown seconds", 136, 110, "120", true)
        ConfigButton(page, "Add / Save", 258, y - 27, 112, 22, function()
            local id, duration = tonumber(spellBox:GetText()), tonumber(durationBox:GetText())
            if id and id > 0 and duration and duration > 0 and duration <= 3600 then
                DB.customCooldowns[tostring(math.floor(id))] = duration
                DB.disabledCooldowns[tostring(math.floor(id))] = nil
                ConfigUIRefreshTargets()
                FirestormWaittnbleed_OpenConfig("COOLDOWNS")
            else
                print("FW config: enter a valid spell ID and cooldown from 1 to 3600 seconds.")
            end
        end)
        y = y - 68
        return Finish()

    elseif tabKey == "DR" then
        Heading("Diminishing-return categories")
        Note("A checked category is shown. Taunt and knockback are optional custom-client categories.")
        local categoryOrder = { "stun", "disorient", "incapacitate", "root", "silence", "disarm", "taunt", "knockback" }
        for index, category in ipairs(categoryOrder) do
            local categoryKey = category
            local enabled = CategoryEnabled(categoryKey)
            local column = (index - 1) % 2
            local row = math.floor((index - 1) / 2)
            local rowY = y - row * 25
            ConfigCheck(page, (DR_CATEGORY_NAMES[categoryKey] or categoryKey) .. " DR", 18 + column * 330,
                rowY, enabled, function(value)
                    if FirestormWaittnbleedTrackerBridge and FirestormWaittnbleedTrackerBridge.SetDRCategoryEnabled then
                        FirestormWaittnbleedTrackerBridge.SetDRCategoryEnabled(categoryKey, value)
                    else
                        if value then DB.disabledDRCategories[categoryKey] = false else DB.disabledDRCategories[categoryKey] = true end
                        if categoryKey == "taunt" then DB.includeTauntDR = value end
                        if categoryKey == "knockback" then DB.includeKnockbackDR = value end
                    end
                    ConfigUIRefreshTargets()
                end, 278)
            local preview = page:CreateTexture(nil, "ARTWORK")
            preview:SetSize(22, 22)
            preview:SetPoint("TOPLEFT", page, "TOPLEFT", 296 + column * 330, rowY - 22)
            preview:SetTexture(ConfigGetDRCategoryTexture(categoryKey))
            ConfigAddElement(page, preview)
        end
        y = y - 4 * 25 - 12
        Heading("Custom icon for each DR category")
        Note("Set an icon Spell ID or texture FileID. The selected icon is shared by MY DR, nameplate DR and arena-frame DR; their PvP tracking remains independent.")
        for index, category in ipairs(categoryOrder) do
            local categoryKey = category
            local rowY = y
            ConfigText(page, DR_CATEGORY_NAMES[categoryKey] or categoryKey, 18, rowY - 3, 105, "GameFontNormal")
            local preview = page:CreateTexture(nil, "ARTWORK")
            preview:SetSize(24, 24)
            preview:SetPoint("TOPLEFT", page, "TOPLEFT", 125, rowY - 26)
            preview:SetTexture(ConfigGetDRCategoryTexture(categoryKey))
            ConfigAddElement(page, preview)
            local oldSpell, oldFile = ConfigGetDRIconEntryFields(categoryKey)
            local spellBox = ConfigEditBox(page, "Icon Spell ID", 162, rowY, 100, oldSpell, true)
            local fileBox = ConfigEditBox(page, "Texture FileID", 276, rowY, 112, oldFile, true)
            ConfigButton(page, "Save", 410, rowY - 3, 70, 22, function()
                local entry = ConfigBuildDRIconEntry(spellBox:GetText(), fileBox:GetText())
                if not entry then
                    print("FW config: enter an icon Spell ID or texture FileID for " .. categoryKey .. ".")
                    return
                end
                if not SetDRIconOverride(categoryKey, entry) then
                    print("FW config: could not save the " .. categoryKey .. " DR icon.")
                    return
                end
                ConfigUIRefreshTargets()
                print("FW config: " .. categoryKey .. " DR icon saved for all three displays.")
                FirestormWaittnbleed_OpenConfig("DR")
            end)
            ConfigButton(page, "Reset", 488, rowY - 3, 70, 22, function()
                SetDRIconOverride(categoryKey, nil)
                ConfigUIRefreshTargets()
                FirestormWaittnbleed_OpenConfig("DR")
            end)
            y = y - 56
        end
        y = y - 8
        Heading("Add a custom DR spell mapping")
        local spellBox = Field("Spell ID", 18, 100, "", true)
        local categoryBox = Field("Category (stun/disorient/incapacitate/root/silence/disarm/taunt/knockback)", 136, 340, "stun", false)
        ConfigButton(page, "Add mapping", 490, y - 27, 116, 22, function()
            local id = tonumber(spellBox:GetText())
            local category = tostring(categoryBox:GetText() or ""):lower()
            local valid = { stun=true, disorient=true, incapacitate=true, root=true, silence=true, disarm=true, taunt=true, knockback=true }
            if id and id > 0 and valid[category] then
                DB.customDR[tostring(math.floor(id))] = category
                if category == "taunt" then DB.includeTauntDR = true; DB.disabledDRCategories.taunt = false end
                if category == "knockback" then DB.includeKnockbackDR = true; DB.disabledDRCategories.knockback = false end
                ConfigUIRefreshTargets()
            else
                print("FW config: invalid spell ID or DR category.")
            end
        end)
        y = y - 64
        return Finish()

    elseif tabKey == "HARMFUL" or tabKey == "HELPFUL" then
        local filter = tabKey
        local short = filter == "HARMFUL" and "harmful debuffs (left side)" or "helpful buffs (right side)"
        Heading("Aura filters: " .. short)
        Note(filter == "HELPFUL"
            and "Player nameplates show positive buffs from all sources; major cooldowns are enlarged. HIDE rules always win."
            or "Enemy-player debuffs default to your own player/pet effects plus important CC. Explicit SHOW rules add spells; HIDE rules always win.")
        Check("Only show selected spell IDs", FirestormRoot.ui.onlyShowSelectedAuras[filter] == true, function(value)
            FirestormRoot.ui.onlyShowSelectedAuras[filter] = value
            ConfigUIRefreshTargets()
        end)
        local spellBox = Field("Spell ID", 18, 115, "", true)
        ConfigButton(page, "Show", 148, y - 27, 72, 22, function()
            local id = tonumber(spellBox:GetText())
            if id and id > 0 then
                FirestormRoot.ui.auraFilters[filter][tostring(math.floor(id))] = true
                ConfigUIRefreshTargets()
                FirestormWaittnbleed_OpenConfig(filter)
            else print("FW config: enter a valid spell ID.") end
        end)
        ConfigButton(page, "Hide", 228, y - 27, 72, 22, function()
            local id = tonumber(spellBox:GetText())
            if id and id > 0 then
                FirestormRoot.ui.auraFilters[filter][tostring(math.floor(id))] = false
                ConfigUIRefreshTargets()
                FirestormWaittnbleed_OpenConfig(filter)
            else print("FW config: enter a valid spell ID.") end
        end)
        ConfigButton(page, "Clear rules", 308, y - 27, 98, 22, function()
            FirestormRoot.ui.auraFilters[filter] = {}
            FirestormRoot.ui.onlyShowSelectedAuras[filter] = false
            ConfigUIRefreshTargets()
            FirestormWaittnbleed_OpenConfig(filter)
        end)
        y = y - 62
        Heading("Configured spell rules")
        local ids = {}
        for id in pairs(FirestormRoot.ui.auraFilters[filter]) do ids[#ids + 1] = tonumber(id) or id end
        table.sort(ids, function(a, b) return tostring(a) < tostring(b) end)
        if #ids == 0 then Note("No per-spell rules yet. All auras are shown unless Only show selected is enabled.") end
        for _, id in ipairs(ids) do
            local key = tostring(id)
            local allowed = FirestormRoot.ui.auraFilters[filter][key] == true
            local label = GetSpellName(tonumber(id)) .. "  (#" .. key .. ")  " .. (allowed and "SHOW" or "HIDE")
            ConfigText(page, label, 20, y - 2, 455, "GameFontNormal")
            ConfigButton(page, "Toggle", 482, y, 72, 20, function()
                FirestormRoot.ui.auraFilters[filter][key] = not allowed
                ConfigUIRefreshTargets()
                FirestormWaittnbleed_OpenConfig(filter)
            end)
            ConfigButton(page, "Remove", 560, y, 76, 20, function()
                FirestormRoot.ui.auraFilters[filter][key] = nil
                ConfigUIRefreshTargets()
                FirestormWaittnbleed_OpenConfig(filter)
            end)
            y = y - 25
        end
        return Finish()

    elseif tabKey == "MYBUFFS" then
        local api = _G.FirestormWaittnbleedPlayerBuffBar
        Heading("My important active buffs")
        Note("A separate horizontal bar shows only active helpful auras selected below. Icons are 30px by default; the complete icon row is centered inside the bar's fixed width.")
        Check("Include default important offensive and defensive cooldown buffs",
            FirestormRoot.ui.playerBuffBar.includeDefaults ~= false, function(value)
                if api and api.SetIncludeDefaults then api.SetIncludeDefaults(value) end
                if configFrame and configFrame:IsShown() then FirestormWaittnbleed_OpenConfig("MYBUFFS") end
            end)
        local sizeBox = Field("Icon size (24–36 px)", 18, 100,
            tostring((FirestormRoot.ui.playerBuffBar and FirestormRoot.ui.playerBuffBar.iconSize) or 30), true)
        ConfigButton(page, "Apply size", 132, y - 27, 100, 22, function()
            local value = math.max(24, math.min(36, tonumber(sizeBox:GetText()) or 30))
            if api and api.SetIconSize then api.SetIconSize(value) end
            FirestormWaittnbleed_OpenConfig("MYBUFFS")
        end)
        y = y - 62
        local spellBox = Field("Add custom helpful-buff Spell ID", 18, 150, "", true)
        ConfigButton(page, "Add spell", 184, y - 27, 100, 22, function()
            local id = tonumber(spellBox:GetText())
            if api and api.AddSpell and id and id > 0 and api.AddSpell(id) then
                FirestormWaittnbleed_OpenConfig("MYBUFFS")
            else
                print("FW config: enter a valid positive spell ID.")
            end
        end)
        y = y - 62
        Heading("Active icons currently displayed in the bar")
        Note("This live list mirrors the visible bar, including each spell's current duration counter. It refreshes while this page is open.")
        local activeCountText = ConfigText(page,
            string.format("Showing %d of %d active selected buffs (16-icon display limit)",
                #(snapshot.active or {}), snapshot.totalActive or #(snapshot.active or {})),
            22, y, 600, "GameFontHighlight")
        y = y - 24
        local activeRows = {}
        for index = 1, 16 do
            local rowY = y - (index - 1) * 26
            local texture = page:CreateTexture(nil, "ARTWORK")
            texture:SetSize(21, 21)
            texture:SetPoint("TOPLEFT", page, "TOPLEFT", 22, rowY - 21)
            texture:Hide()
            ConfigAddElement(page, texture)
            local label = ConfigText(page, "", 52, rowY - 4, 455, "GameFontNormal")
            local timer = ConfigText(page, "", 525, rowY - 4, 100, "GameFontHighlight")
            activeRows[index] = { texture = texture, label = label, timer = timer }
        end
        local activeEmpty = ConfigText(page, "No selected buffs are active right now.", 22,
            y - 6, 560, "GameFontHighlightSmall")
        y = y - 16 * 26 - 12
        Heading("Custom spell IDs")
        local customRows = {}
        local snapshot = api and api.GetSnapshot and api.GetSnapshot() or { custom = {}, active = {} }
        if #(snapshot.custom or {}) == 0 then
            Note("No custom spells added. Turn off the default list above to display only manually selected IDs.")
        else
            for _, item in ipairs(snapshot.custom) do
                local rowY = y
                local texture = page:CreateTexture(nil, "ARTWORK")
                texture:SetSize(20, 20)
                texture:SetPoint("TOPLEFT", page, "TOPLEFT", 22, rowY - 20)
                texture:SetTexture(ConfigSpellTexture(item.spellID))
                ConfigAddElement(page, texture)
                local label = ConfigText(page, item.name .. "  (#" .. item.spellID .. ")",
                    50, rowY - 3, 400, "GameFontNormal")
                local status = ConfigText(page, item.remainingText or "NOT ACTIVE",
                    450, rowY - 3, 100, "GameFontHighlight")
                local id = item.spellID
                ConfigButton(page, "Remove", 555, rowY - 4, 82, 20, function()
                    if api and api.RemoveSpell then api.RemoveSpell(id) end
                    FirestormWaittnbleed_OpenConfig("MYBUFFS")
                end)
                customRows[#customRows + 1] = { spellID = id, label = label, status = status }
                y = y - 26
            end
        end
        Note("Only active helpful auras are displayed in the bar. Inactive custom entries remain configured but stay hidden until the buff is applied.")
        page:SetScript("OnUpdate", function(self, elapsed)
            self._fwBuffElapsed = (self._fwBuffElapsed or 0) + (elapsed or 0)
            if self._fwBuffElapsed < 0.20 then return end
            self._fwBuffElapsed = 0
            local live = _G.FirestormWaittnbleedPlayerBuffBar
            local current = live and live.GetSnapshot and live.GetSnapshot()
            if not current then return end
            activeEmpty:SetShown(#(current.active or {}) == 0)
            activeCountText:SetText(string.format("Showing %d of %d active selected buffs (16-icon display limit)",
                #(current.active or {}), current.totalActive or #(current.active or {})))
            for index, row in ipairs(activeRows) do
                local item = current.active[index]
                if item then
                    row.texture:SetTexture(item.texture or UNKNOWN_ICON)
                    row.texture:Show()
                    row.label:SetText(item.name .. "  (#" .. item.spellID .. ")")
                    row.label:Show()
                    row.timer:SetText(item.remainingText or "—")
                    row.timer:Show()
                else
                    row.texture:Hide()
                    row.label:SetText("")
                    row.timer:SetText("")
                end
            end
            local customByID = {}
            for _, item in ipairs(current.custom or {}) do customByID[item.spellID] = item end
            for _, row in ipairs(customRows) do
                local item = customByID[row.spellID]
                row.status:SetText(item and (item.remainingText or "—") or "NOT ACTIVE")
            end
        end)
        return Finish()

    elseif tabKey == "ICONS" then
        Heading("Custom in-game icons")
        Note("Choose an icon by its spell ID or by a texture FileID. A blank override restores the spell's normal icon.")
        Heading("Current DR category icons — shared by all three displays")
        Note("These are the effective icons used by MY DR, nameplate DR and arena-frame DR. Set a category override below to change all three without merging their tracking logic.")
        for index, category in ipairs(CONFIG_DR_ICON_ORDER) do
            local column = (index - 1) % 2
            local row = math.floor((index - 1) / 2)
            local x = 24 + column * 330
            local rowY = y - row * 30
            ConfigText(page, DR_CATEGORY_NAMES[category] or category, x, rowY - 3, 180, "GameFontNormal")
            local texture = page:CreateTexture(nil, "ARTWORK")
            texture:SetSize(24, 24)
            texture:SetPoint("TOPLEFT", page, "TOPLEFT", x + 188, rowY - 24)
            texture:SetTexture(ConfigGetDRCategoryTexture(category))
            ConfigAddElement(page, texture)
        end
        y = y - 4 * 30 - 12
        Heading("Set custom icon")
        local iconTypes = {
            { key = "CD", label = "Cooldown spell" },
            { key = "DR", label = "DR category / spell" },
            { key = "HARMFUL", label = "Debuff (left)" },
            { key = "HELPFUL", label = "Buff (right)" },
        }
        local selectedIndex = 1
        local selectedType = configFrame._fwIconType or "CD"
        for index, info in ipairs(iconTypes) do if info.key == selectedType then selectedIndex = index end end
        ConfigButton(page, "Icon type: " .. iconTypes[selectedIndex].label, 18, y, 210, 24, function()
            selectedIndex = selectedIndex % #iconTypes + 1
            configFrame._fwIconType = iconTypes[selectedIndex].key
            FirestormWaittnbleed_OpenConfig("ICONS")
        end)
        y = y - 42
        local targetLabel = selectedType == "DR" and "DR category or spell ID" or "Target spell ID"
        local targetBox = Field(targetLabel, 18, 150, "", selectedType ~= "DR")
        local iconSpellBox = Field("Icon spell ID (optional)", 190, 150, "", true)
        local fileBox = Field("Texture FileID (optional)", 362, 150, "", true)
        Note("If both icon fields are filled, FileID takes priority. Enter a DR category (stun, silence, root, etc.) for a category-wide icon, or an applied spell ID for a spell-specific icon.")
        ConfigButton(page, "Save icon", 18, y - 27, 100, 22, function()
            local target = tostring(targetBox:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
            local iconSpellID = tonumber(iconSpellBox:GetText())
            local fileID = tonumber(fileBox:GetText())
            if target == "" then print("FW config: enter a target spell ID or DR category."); return end
            if selectedType == "DR" then
                target = NormalizeDRCategoryKey(target)
                local valid = { stun=true, disorient=true, incapacitate=true, root=true, silence=true, disarm=true, taunt=true, knockback=true }
                if not valid[target] and not tonumber(target) then print("FW config: enter a valid DR category or spell ID."); return end
            elseif not tonumber(target) or tonumber(target) <= 0 then
                print("FW config: enter a valid spell ID."); return
            end
            if (not iconSpellID or iconSpellID <= 0) and (not fileID or fileID <= 0) then
                print("FW config: enter an icon spell ID or texture FileID."); return
            end
            local entry = {}
            if iconSpellID and iconSpellID > 0 then
                entry.spellID = math.floor(iconSpellID)
                -- Resolve the chosen icon now and persist its texture ID as well.
                -- This avoids depending on an API lookup every time a DR row renders.
                local resolvedTexture = GetSpellTexture(entry.spellID)
                if resolvedTexture ~= nil and tonumber(resolvedTexture) ~= UNKNOWN_ICON
                    and not (type(resolvedTexture) == "string" and resolvedTexture:lower():find("question", 1, true)) then
                    entry.texture = resolvedTexture
                    entry.resolvedTexture = resolvedTexture
                end
            end
            if fileID and fileID > 0 then entry.fileID = math.floor(fileID) end
            local savedKey = selectedType .. ":" .. target
            if selectedType == "DR" then
                if not SetDRIconOverride(target, entry) then
                    print("FW config: could not save the DR icon override.")
                    return
                end
            else
                FirestormRoot.ui.customIcons[savedKey] = entry
            end
            ConfigUIRefreshTargets()
            FirestormWaittnbleed_OpenConfig("ICONS")
        end)
        ConfigButton(page, "Reset target icon", 128, y - 27, 130, 22, function()
            local target = tostring(targetBox:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
            if selectedType == "DR" then target = NormalizeDRCategoryKey(target) end
            if target ~= "" then
                local savedKey = selectedType .. ":" .. target
                FirestormRoot.ui.customIcons[savedKey] = nil
                if selectedType == "DR" then
                    SetDRIconOverride(target, nil)
                end
            end
            ConfigUIRefreshTargets()
            FirestormWaittnbleed_OpenConfig("ICONS")
        end)
        y = y - 68
        Heading("Saved icon overrides")
        local keys = {}
        for key in pairs(FirestormRoot.ui.customIcons) do keys[#keys + 1] = key end
        table.sort(keys)
        if #keys == 0 then Note("No custom icon overrides are saved.") end
        for _, key in ipairs(keys) do
            ConfigText(page, key, 20, y - 2, 420, "GameFontNormal")
            local previewTexture
            if type(key) == "string" then
                local normalized = NormalizeDRCategoryKey(key)
                local validCategories = { stun=true, disorient=true, incapacitate=true, root=true,
                    silence=true, disarm=true, taunt=true, knockback=true }
                if validCategories[normalized] then
                    previewTexture = ConfigGetDRCategoryTexture(normalized)
                else
                    previewTexture = ResolveDRIconEntry(FirestormRoot.ui.customIcons[key])
                end
            end
            local preview = page:CreateTexture(nil, "ARTWORK")
            preview:SetSize(20, 20)
            preview:SetPoint("TOPLEFT", page, "TOPLEFT", 454, y - 20)
            preview:SetTexture(previewTexture or UNKNOWN_ICON)
            ConfigAddElement(page, preview)
            ConfigButton(page, "Remove", 500, y, 88, 20, function()
                FirestormRoot.ui.customIcons[key] = nil
                local normalizedCategory = type(key) == "string" and NormalizeDRCategoryKey(key) or nil
                local validDRCategories = { stun=true, disorient=true, incapacitate=true, root=true,
                    silence=true, disarm=true, taunt=true, knockback=true }
                if normalizedCategory and validDRCategories[normalizedCategory]
                    and FirestormWaittnbleedTrackerBridge and FirestormWaittnbleedTrackerBridge.SetDRIconOverride then
                    FirestormWaittnbleedTrackerBridge.SetDRIconOverride(normalizedCategory, nil)
                elseif type(key) == "string" and key:lower():match("^dr:")
                    and type(FirestormRoot.tracker) == "table"
                    and type(FirestormRoot.tracker.customDRIcons) == "table" then
                    local token = key:sub(4):lower()
                    FirestormRoot.tracker.customDRIcons[token] = nil
                    FirestormRoot.tracker.customDRIcons[key] = nil
                    if tonumber(token) and type(FirestormRoot.tracker.drSpellIconOverrides) == "table" then
                        FirestormRoot.tracker.drSpellIconOverrides[tostring(math.floor(tonumber(token)))] = nil
                    elseif type(FirestormRoot.tracker.drCategoryIconOverrides) == "table" then
                        FirestormRoot.tracker.drCategoryIconOverrides[token:lower()] = nil
                    end
                    if FirestormWaittnbleedTrackerBridge and FirestormWaittnbleedTrackerBridge.SetDRIconOverride then
                        FirestormWaittnbleedTrackerBridge.SetDRIconOverride(token, nil)
                    end
                end
                ConfigUIRefreshTargets()
                FirestormWaittnbleed_OpenConfig("ICONS")
            end)
            y = y - 25
        end
        return Finish()
    end
    return Finish()
end

local function EnsureConfigWindow()
    if configFrame then return end
    configFrame = CreateFrame("Frame", "FirestormWaittnbleedConfigFrame", UIParent, "BackdropTemplate")
    configFrame:SetSize(780, 570)
    configFrame:SetPoint("CENTER")
    configFrame:SetFrameStrata("DIALOG")
    configFrame:SetMovable(true)
    configFrame:EnableMouse(true)
    configFrame:RegisterForDrag("LeftButton")
    configFrame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    configFrame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    configFrame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    local title = configFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 20, -16)
    title:SetText("FirestormWaittnbleed 1.52.0  |  Configuration")
    title:SetTextColor(0.35, 0.82, 1, 1)
    local subtitle = configFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -5)
    subtitle:SetText("Changes save automatically in SavedVariables. Use /fw config to reopen.")
    local close = CreateFrame("Button", nil, configFrame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", configFrame, "TOPRIGHT", -5, -5)

    configTabButtons = {}
    for index, tab in ipairs(CONFIG_TABS) do
        local button = CreateFrame("Button", nil, configFrame, "UIPanelButtonTemplate")
        button:SetSize(100, 24)
        button:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 18 + (index - 1) * 106, -53)
        button:SetText(tab.label)
        button:SetScript("OnClick", function() FirestormWaittnbleed_OpenConfig(tab.key) end)
        configTabButtons[tab.key] = button
    end
    configScroll = CreateFrame("ScrollFrame", nil, configFrame, "UIPanelScrollFrameTemplate")
    configScroll:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 16, -84)
    configScroll:SetPoint("BOTTOMRIGHT", configFrame, "BOTTOMRIGHT", -32, 16)
    configScroll:EnableMouseWheel(true)
    configScroll:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll() or 0
        local maximum = math.max(0, (self:GetScrollChild() and self:GetScrollChild():GetHeight() or 0) - self:GetHeight())
        self:SetVerticalScroll(math.max(0, math.min(maximum, current - delta * 36)))
    end)
    configFrame:Hide()
end

function FirestormWaittnbleed_OpenConfig(tabKey)
    if not CreateFrame then return end
    EnsureConfigWindow()
    tabKey = tabKey or configActiveTab or "LAYOUT"
    local valid = false
    for _, tab in ipairs(CONFIG_TABS) do if tab.key == tabKey then valid = true end end
    if not valid then tabKey = "LAYOUT" end
    configActiveTab = tabKey
    for key, button in pairs(configTabButtons) do
        button:SetAlpha(key == tabKey and 1 or 0.72)
    end
    if configScroll._fwOldPage then
        configScroll._fwOldPage:Hide()
        configScroll._fwOldPage:SetParent(nil)
        configScroll._fwOldPage = nil
    end
    local page = ConfigCreatePage(tabKey)
    page:Show()
    configScroll._fwOldPage = page
    configFrame:Show()
    configFrame:Raise()
end

end -- CD / DR tracker module scope

do -- Independent arena-enemy panel (separate from existing BG frames/tracker)
-- This panel is intentionally arena-only. It reads opponent identity/health/casts
-- from arena unit APIs, trinket state from C_PvP, and DR category/countdown state from
-- C_SpellDiminish + arena-token UNIT_AURA events. Its private DR ledger is not shared
-- with or written into the existing battleground tracker, nameplate or unit-frame logic.

local UI_DB = FirestormRoot.ui or {}
local PANEL_DEFAULT = { point = "TOP", relativePoint = "TOP", x = 0, y = -64 }
-- Large, high-contrast sArena-inspired arrangement: identity/health in the middle,
-- a full-size trinket widget at right, a readable castbar below, and large DR tiles
-- along the bottom. Only occupied opponent rows are shown outside edit mode.
local PANEL_WIDTH, PANEL_HEIGHT = 416, 28
local CARD_WIDTH, CARD_HEIGHT, CARD_GAP = 404, 122, 8
local DR_ICON_SIZE, DR_ICON_GAP = 30, 5
local PANEL_TICK = 0.08
local panel
local cards = {}
local dimCategories = {}
-- Arena-only native state. These tables are private to this panel and never
-- feed or modify the existing battleground tracker.
local arenaNativeDRState = {}       -- [playerGUID][categoryKey] = SpellDiminishTrackerInfo
local arenaDRLedger = {}            -- private arena-only DR applications observed on arenaN UNIT_AURA
local arenaDRAuraRecords = {}       -- [playerGUID][applicationKey] = per-aura data
local arenaTrinketSpellIDs = {}     -- [playerGUID] = spellID from ARENA_CROWD_CONTROL_SPELL_UPDATE
local editMode = (_G.FirestormWaittnbleedUIRuntime and _G.FirestormWaittnbleedUIRuntime.editMode) == true
local ticker
local arenaMatchFinished = false
local RefreshPanel
local DR_DISPLAY_ORDER = { "root", "taunt", "stun", "knockback", "incapacitate", "disorient", "silence", "disarm" }

-- Private 12.0.7 spell-to-category map: arena tracking does not call the BG tracker bridge.
local ARENA_DR_SPELLS = {
-- Disorient (fear, blind, cyclone, etc.)
    [207167] = "disorient", [207685] = "disorient", [33786] = "disorient",
    [360806] = "disorient", [1513] = "disorient", [31661] = "disorient",
    [353084] = "disorient", [202274] = "disorient", [105421] = "disorient",
    [10326] = "disorient", [205364] = "disorient", [605] = "disorient",
    [8122] = "disorient", [2094] = "disorient", [118699] = "disorient",
    [130616] = "disorient", [5484] = "disorient", [261589] = "disorient",
    [6358] = "disorient", [5246] = "disorient", [316593] = "disorient",
    [316595] = "disorient", [331866] = "disorient", [324263] = "disorient",
    [427773] = "disorient", -- Blind (applied aura ID in current 12.0.7 data.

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
    [203123] = "stun", [163505] = "stun",
    [5211] = "stun", [202244] = "stun", [325321] = "stun",
    [372245] = "stun", [408544] = "stun", [117526] = "stun",
    [357021] = "stun", [24394] = "stun", [389831] = "stun",
    [119381] = "stun", [458605] = "stun", [202346] = "stun",
    [853] = "stun", [255941] = "stun", [64044] = "stun",
    [200200] = "stun", [1833] = "stun", [408] = "stun", [1260833] = "stun",
    [118905] = "stun", [118345] = "stun", [305485] = "stun",
    [89766] = "stun", [171017] = "stun", [171018] = "stun",
    [30283] = "stun", [385954] = "stun", -- Shockwave is tracked by applied aura 132168, not cast-only alias 46968.
    [132168] = "stun", [145047] = "stun", [132169] = "stun",
    [105771] = "stun", -- Warbringer/Charge applied stun aura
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
    [157997] = "root", -- Ice Nova
    [370970] = "root", -- The Hunt

    -- Silence
    -- Rogue aura identities verified in the supplied BG capture: 1330 = Garrote - Silence;
    -- 703 = Garrote bleed only (not DR); 256148 = Iron Wire damage reduction (not DR).
    [47476] = "silence", [374776] = "silence", [204490] = "silence",
    [410065] = "silence", [202933] = "silence", [356727] = "silence",
    [354831] = "silence", [355596] = "silence", [217824] = "silence",
    [15487] = "silence", [1330] = "silence", [196364] = "silence",
    [81261] = "silence", -- Solar Beam applied silence aura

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
    [431620] = "knockback", [186387] = "knockback", -- Ursol's Vortex is tracked by applied aura 127797, not cast-only alias 102793.
    [236776] = "knockback", [236777] = "knockback", [462031] = "knockback",
    [157981] = "knockback", [51490] = "knockback", [368970] = "knockback",
    [357214] = "knockback",
}
local ARENA_DR_RESET_SECONDS = 16.0 -- Firestorm client target: 12.0.7 PvP DR reset window.
local ARENA_DR_CATEGORY_ICONS = {
    root = 339, taunt = 355, stun = 853, knockback = 61391,
    incapacitate = 118, disorient = 33786, silence = 15487, disarm = 236077,
}

local unpackArenaValues = unpack or (table and table.unpack)
local function PackArenaValues(...)
    return { n = select("#", ...), ... }
end

local function Safe(fn, ...)
    if type(fn) ~= "function" then return false end
    local values = PackArenaValues(pcall(fn, ...))
    if values[1] then
        return true, unpackArenaValues(values, 2, values.n)
    end
    return false
end

local function IsSecretArenaValue(value)
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, value)
        if ok and secret == true then return true end
    end
    return false
end

local function ReadArenaField(object, key)
    if object == nil or IsSecretArenaValue(object) then return nil end
    local ok, value = pcall(function() return object[key] end)
    if not ok or IsSecretArenaValue(value) then return nil end
    return value
end

local function SafeNumber(value)
    if value == nil or IsSecretArenaValue(value) then return nil end
    local ok, n = pcall(tonumber, value)
    if ok and type(n) == "number" and not IsSecretArenaValue(n) then return n end
    return nil
end

local function SafeBoolean(value)
    if value == nil or IsSecretArenaValue(value) then return nil end
    local ok, result = pcall(function() return value == true end)
    if ok and type(result) == "boolean" then return result end
    return nil
end

local function SafeUnitExists(unit)
    local ok, exists = Safe(UnitExists, unit)
    return ok and SafeBoolean(exists) == true
end

local function SafeUnitGUID(unit)
    local ok, guid = Safe(UnitGUID, unit)
    if ok and type(guid) == "string" and not IsSecretArenaValue(guid) then
        local readable, nonempty = pcall(function() return guid ~= "" end)
        if readable and nonempty then return guid end
    end
    return nil
end

local function SafeUnitName(unit)
    if type(unit) ~= "string" then return nil end

    local function ReadName(fn, ...)
        if type(fn) ~= "function" then return nil end
        local ok, name, realm = Safe(fn, ...)
        if not ok or type(name) ~= "string" or IsSecretArenaValue(name) then return nil end
        local readable, nonempty = pcall(function() return name ~= "" end)
        if not readable or not nonempty then return nil end
        if type(realm) == "string" and not IsSecretArenaValue(realm) then
            local realmReadable, realmNonempty = pcall(function() return realm ~= "" end)
            if realmReadable and realmNonempty then return name .. "-" .. realm end
        end
        return name
    end

    -- The Firestorm arena unit path may expose the complete name through
    -- UnitFullName even when UnitName has not finished resolving the arena token.
    return ReadName(UnitFullName, unit)
        or ReadName(GetUnitName, unit, true)
        or ReadName(UnitName, unit)
end

local function SetTexture(texture, fileID)
    if not texture or fileID == nil then return false end
    local ok = pcall(texture.SetTexture, texture, fileID)
    return ok
end

local function GetSharedArenaDRCategoryIcon(category, fallbackTexture)
    local bridge = _G.FirestormWaittnbleedTrackerBridge
    if bridge and type(bridge.GetDRCategoryIcon) == "function" then
        local ok, texture = pcall(bridge.GetDRCategoryIcon, category, fallbackTexture, false)
        if ok and texture ~= nil then return texture end
    end
    return fallbackTexture
end

local function MakeText(parent, layer, template, point, relative, relPoint, x, y)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY", template or "GameFontNormalSmall")
    fs:SetPoint(point, relative or parent, relPoint or point, x or 0, y or 0)
    return fs
end

local function NormalizeCategoryName(name)
    if type(name) ~= "string" then return nil end
    local key = name:lower():gsub("[^%a]", "")
    if key == "aoeknockback" or key == "knockback" then return "knockback" end
    if key == "root" then return "root" end
    if key == "taunt" then return "taunt" end
    if key == "stun" then return "stun" end
    if key == "incapacitate" then return "incapacitate" end
    if key == "disorient" then return "disorient" end
    if key == "silence" then return "silence" end
    if key == "disarm" then return "disarm" end
    return nil
end

local ENUM_CATEGORY_NAMES = {
    [0] = "root", [1] = "taunt", [2] = "stun", [3] = "knockback",
    [4] = "incapacitate", [5] = "disorient", [6] = "silence", [7] = "disarm",
}

local function GetPvPRuleset()
    if Enum and Enum.SpellDiminishRuleset and Enum.SpellDiminishRuleset.PvP ~= nil then
        return Enum.SpellDiminishRuleset.PvP
    end
    return 2 -- PvP ruleset enum value from the 12.0 SpellDiminish API.
end

local ARENA_DR_FALLBACK_SPELLS = {
    root = 339, taunt = 355, stun = 853, knockback = 61391,
    incapacitate = 118, disorient = 33786, silence = 15487, disarm = 236077,
}
local ARENA_DR_LABELS = {
    root = "Root", taunt = "Taunt", stun = "Stun", knockback = "Knockback",
    incapacitate = "Incapacitate", disorient = "Disorient", silence = "Silence", disarm = "Disarm",
}
local ARENA_CLASS_LABELS = {
    DEATHKNIGHT = "Death Knight", DEMONHUNTER = "Demon Hunter", DRUID = "Druid",
    EVOKER = "Evoker", HUNTER = "Hunter", MAGE = "Mage", MONK = "Monk",
    PALADIN = "Paladin", PRIEST = "Priest", ROGUE = "Rogue", SHAMAN = "Shaman",
    WARLOCK = "Warlock", WARRIOR = "Warrior",
}

local function IsArenaTexture(value)
    if IsSecretArenaValue(value) then return false end
    if type(value) == "string" then return value:find("[/\\]") ~= nil end
    if type(value) == "number" then return value > 1000 end
    return false
end

local function GetArenaSpellTexture(spellID)
    spellID = SafeNumber(spellID)
    if not spellID then return nil end
    if C_Spell and type(C_Spell.GetSpellTexture) == "function" then
        local ok, texture = Safe(C_Spell.GetSpellTexture, spellID)
        if ok and IsArenaTexture(texture) then return texture end
    end
    if type(GetSpellTexture) == "function" then
        local ok, texture = Safe(GetSpellTexture, spellID)
        if ok and IsArenaTexture(texture) then return texture end
    end
    return nil
end

local function RefreshDiminishCategoryCatalog()
    dimCategories = {}

    -- Always seed all eight categories from the same fallback spell icons used
    -- by the existing tracker. The arena panel must remain legible even on client
    -- builds that do not expose C_SpellDiminish or its icon field.
    for enumValue = 0, 7 do
        local key = ENUM_CATEGORY_NAMES[enumValue]
        if key then
            dimCategories[key] = {
                enum = enumValue,
                name = ARENA_DR_LABELS[key] or key,
                icon = GetArenaSpellTexture(ARENA_DR_FALLBACK_SPELLS[key]),
            }
        end
    end

    if not C_SpellDiminish then return end
    local ruleset = GetPvPRuleset()
    local listed = {}
    if type(C_SpellDiminish.IsSystemSupported) == "function" then
        local okSupported, supported = Safe(C_SpellDiminish.IsSystemSupported)
        if okSupported and SafeBoolean(supported) == false then return end
    end
    if type(C_SpellDiminish.GetAllSpellDiminishCategories) == "function" then
        local ok, categories = Safe(C_SpellDiminish.GetAllSpellDiminishCategories, ruleset)
        if ok and type(categories) == "table" then
            for _, item in ipairs(categories) do
                if type(item) == "table" then
                    local categoryValue = SafeNumber(ReadArenaField(item, "category"))
                    local key = (categoryValue ~= nil and ENUM_CATEGORY_NAMES[categoryValue])
                        or NormalizeCategoryName(ReadArenaField(item, "name"))
                    if key then listed[key] = true end
                end
            end
        end
    end

    for enumValue = 0, 7 do
        local key = ENUM_CATEGORY_NAMES[enumValue]
        local info
        if type(C_SpellDiminish.GetSpellDiminishCategoryInfo) == "function" then
            local ok, value = Safe(C_SpellDiminish.GetSpellDiminishCategoryInfo, enumValue)
            if ok and type(value) == "table" then info = value end
        end
        local categoryValue = info and SafeNumber(ReadArenaField(info, "category")) or enumValue
        key = ENUM_CATEGORY_NAMES[categoryValue] or key
        if key and (next(listed) == nil or listed[key]) then
            local tracked = true
            if type(C_SpellDiminish.ShouldTrackSpellDiminishCategory) == "function" then
                local okTracked, value = Safe(C_SpellDiminish.ShouldTrackSpellDiminishCategory, categoryValue, ruleset)
                local readable = okTracked and SafeBoolean(value)
                if readable ~= nil then tracked = readable end
            end
            if tracked then
                local apiIcon = info and (ReadArenaField(info, "iconFileID") or ReadArenaField(info, "icon"))
                local fallbackIcon = GetArenaSpellTexture(ARENA_DR_FALLBACK_SPELLS[key])
                local current = dimCategories[key] or {}
                dimCategories[key] = {
                    enum = categoryValue,
                    name = (info and ReadArenaField(info, "name")) or current.name or ARENA_DR_LABELS[key] or key,
                    icon = (IsArenaTexture(apiIcon) and apiIcon) or current.icon or fallbackIcon,
                }
            else
                dimCategories[key] = nil
            end
        end
    end
end
local function IsPlayerGUID(guid)
    if type(guid) ~= "string" or IsSecretArenaValue(guid) then return false end
    local ok, matched = pcall(string.match, guid, "^Player%-")
    return ok and matched ~= nil
end

local function GetArenaDRAuraSpellID(aura)
    return SafeNumber(ReadArenaField(aura, "spellId") or ReadArenaField(aura, "spellID"))
end

local function GetArenaDRAuraCategories(spellID)
    local value = ARENA_DR_SPELLS[SafeNumber(spellID)]
    if type(value) == "string" then return { value } end
    if type(value) == "table" then return value end
    return nil
end

local function GetArenaDRCategoryState(guid, category)
    arenaDRLedger[guid] = arenaDRLedger[guid] or {}
    local state = arenaDRLedger[guid][category]
    if not state then
        state = { applications = 0, known = true, active = {}, activeCount = 0, resetAt = nil }
        arenaDRLedger[guid][category] = state
    end
    return state
end

local function GetArenaDRAuraKey(aura, spellID, now)
    local sourceGUID
    local sourceUnit = ReadArenaField(aura, "sourceUnit")
    if type(sourceUnit) == "string" then sourceGUID = SafeUnitGUID(sourceUnit) end
    local auraID = ReadArenaField(aura, "auraInstanceID") or ReadArenaField(aura, "auraID")
    local duration = SafeNumber(ReadArenaField(aura, "duration"))
    local expiration = SafeNumber(ReadArenaField(aura, "expirationTime"))
    if expiration and duration and duration > 0 then
        local appliedAt = expiration - duration
        local bucket = math.floor(appliedAt * 10 + 0.5)
        return "APP:" .. tostring(spellID) .. ":" .. tostring(sourceGUID or "?") .. ":" .. tostring(bucket), auraID, sourceGUID, appliedAt, duration, expiration
    end
    if auraID ~= nil then
        return "ID:" .. tostring(spellID) .. ":" .. tostring(sourceGUID or "?") .. ":" .. tostring(auraID), auraID, sourceGUID, now, duration, expiration
    end
    local bucket = math.floor((now or 0) * 2 + 0.5)
    return "FALLBACK:" .. tostring(spellID) .. ":" .. tostring(sourceGUID or "?") .. ":" .. tostring(bucket), nil, sourceGUID, now, duration, expiration
end

local function CountArenaDRActive(state)
    local count = 0
    for _ in pairs(state.active or {}) do count = count + 1 end
    state.activeCount = count
    return count
end

local function ResetArenaDRIfExpired(state, now)
    if state and state.resetAt and now >= state.resetAt and (state.activeCount or 0) == 0 then
        state.applications = 0
        state.known = true
        state.resetAt = nil
        state.unknownReason = nil
    end
end

local function RemoveArenaDRAura(guid, key, now)
    local records = arenaDRAuraRecords[guid]
    local record = records and records[key]
    if not record then return false end
    records[key] = nil
    now = now or ((type(GetTime) == "function" and GetTime()) or 0)
    for _, category in ipairs(record.categories or {}) do
        local state = GetArenaDRCategoryState(guid, category)
        state.active[key] = nil
        if CountArenaDRActive(state) == 0 then
            local endedAt = record.expirationTime and math.min(record.expirationTime, now) or now
            state.resetAt = endedAt + ARENA_DR_RESET_SECONDS
        end
    end
    return true
end

local function AddArenaDRAura(guid, aura, fromSnapshot)
    if not IsPlayerGUID(guid) or type(aura) ~= "table" or IsSecretArenaValue(aura) then return false end
    local spellID = GetArenaDRAuraSpellID(aura)
    local categories = spellID and GetArenaDRAuraCategories(spellID)
    if not categories then return false end

    local now = (type(GetTime) == "function" and GetTime()) or 0
    local key, auraID, sourceGUID, appliedAt, duration, expiration = GetArenaDRAuraKey(aura, spellID, now)
    arenaDRAuraRecords[guid] = arenaDRAuraRecords[guid] or {}
    local records = arenaDRAuraRecords[guid]
    if records[key] then return false end

    local record = {
        key = key, auraID = auraID, spellID = spellID, sourceGUID = sourceGUID,
        appliedAt = appliedAt, duration = duration, expirationTime = expiration,
        categories = categories,
    }
    records[key] = record

    for _, category in ipairs(categories) do
        local nativeState = arenaNativeDRState[guid] and arenaNativeDRState[guid][category]
        if nativeState then nativeState.isImmune = false end
        local state = GetArenaDRCategoryState(guid, category)
        ResetArenaDRIfExpired(state, now)
        -- Full snapshots are baselines, never applications. If the addon first sees
        -- an already-active CC, show the icon/timer but do not guess its DR stage.
        if fromSnapshot then
            if state.applications == 0 and not state.resetAt then
                state.known = false
                state.unknownReason = "Active when arena tracking began"
            end
        elseif state.known then
            state.applications = (state.applications or 0) + 1
            state.lastApplicationAt = now
        end
        state.active[key] = record
        state.activeCount = CountArenaDRActive(state)
        state.resetAt = nil
    end
    return true
end

local function ScanArenaDRAuras(unit, guid)
    if not C_UnitAuras or type(C_UnitAuras.GetAuraDataByIndex) ~= "function" then return end
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local seen = {}
    for index = 1, 80 do
        local ok, aura = Safe(C_UnitAuras.GetAuraDataByIndex, unit, index, "HARMFUL")
        if not ok or aura == nil then break end
        local spellID = GetArenaDRAuraSpellID(aura)
        if spellID and GetArenaDRAuraCategories(spellID) then
            local key = GetArenaDRAuraKey(aura, spellID, now)
            seen[key] = true
            AddArenaDRAura(guid, aura, true)
        end
    end
    local records = arenaDRAuraRecords[guid] or {}
    local stale = {}
    for key in pairs(records) do if not seen[key] then stale[#stale + 1] = key end end
    for _, key in ipairs(stale) do RemoveArenaDRAura(guid, key, now) end
end

local function GetArenaAuraFromUpdateItem(item)
    if type(item) ~= "table" or IsSecretArenaValue(item) then return nil end
    local data = ReadArenaField(item, "data")
    if type(data) == "table" and GetArenaDRAuraSpellID(data) then return data end
    if GetArenaDRAuraSpellID(item) then return item end
    local previous = ReadArenaField(item, "previousAura")
    if type(previous) == "table" and GetArenaDRAuraSpellID(previous) then return previous end
    return nil
end

local function HasArenaOpponentTokens()
    for index = 1, 5 do
        local unit = "arena" .. index
        local guid = SafeUnitGUID(unit)
        if IsPlayerGUID(guid) or SafeUnitExists(unit) then return true end
    end
    return false
end

local function IsArenaContext()
    -- Arena unit tokens are authoritative on this client. UnitExists can be false
    -- transiently (or for stealth/early-frame transitions) while UnitGUID is valid.
    if HasArenaOpponentTokens() then return true end

    -- Do not return early on a false C_PvP.IsArena result: some custom client builds
    -- return false before the instance context has finished updating.
    if type(IsInInstance) == "function" then
        local ok, inside, instanceType = Safe(IsInInstance)
        if ok and inside == true and instanceType == "arena" then return true end
    end

    if C_PvP and type(C_PvP.IsArena) == "function" then
        local ok, value = Safe(C_PvP.IsArena)
        if ok and SafeBoolean(value) == true then return true end
    end
    return false
end

local function HasReadableArenaIdentity(unit)
    if type(unit) ~= "string" then return false end
    local name = SafeUnitName(unit)
    local classOK, _, classFile = Safe(UnitClass, unit)
    return name ~= nil or (classOK and type(classFile) == "string" and classFile ~= "")
end

local function ResolveArenaReadUnit(unit, guid)
    -- Prefer arenaN when it exposes identity. If one of its identity/health properties
    -- is temporarily unavailable, use another token with the exact same GUID. The
    -- supplied recorder confirms arena1/arena2 aliases also appear as nameplateN,
    -- target and mouseover at different points in the match.
    if guid and SafeUnitGUID(unit) == guid and HasReadableArenaIdentity(unit) then
        return unit
    end
    local candidates = { "target", "focus", "mouseover", "softenemy", "softfriend" }
    for index = 1, 5 do candidates[#candidates + 1] = "party" .. index end
    for index = 1, 40 do candidates[#candidates + 1] = "raid" .. index end
    for index = 1, 40 do candidates[#candidates + 1] = "nameplate" .. index end
    for _, candidate in ipairs(candidates) do
        if SafeUnitGUID(candidate) == guid and HasReadableArenaIdentity(candidate) then
            return candidate
        end
    end
    return unit
end

local function SavePanelPosition()
    if not panel then return end
    local cx, cy = panel:GetCenter()
    local ux, uy = UIParent:GetCenter()
    if cx and cy and ux and uy then
        UI_DB.arenaEnemyPanelPosition = {
            point = "CENTER", relativePoint = "CENTER", x = cx - ux, y = cy - uy,
        }
    end
    panel:ClearAllPoints()
    local p = UI_DB.arenaEnemyPanelPosition or PANEL_DEFAULT
    panel:SetPoint(p.point or "CENTER", UIParent, p.relativePoint or "CENTER", p.x or 0, p.y or 0)
end

local function ResetPanelPosition()
    UI_DB.arenaEnemyPanelPosition = nil
    if panel then
        panel:ClearAllPoints()
        panel:SetPoint(PANEL_DEFAULT.point, UIParent, PANEL_DEFAULT.relativePoint,
            PANEL_DEFAULT.x, PANEL_DEFAULT.y)
    end
end
_G.FirestormWaittnbleedArenaPanel_ResetPosition = ResetPanelPosition

local function SetPanelEditMode(enabled)
    editMode = enabled == true
    if not panel then return end
    if panel.header then
        panel.header:EnableMouse(editMode)
        if editMode then
            panel.header:Show()
            panel.header.label:SetText("ARENA ENEMIES  •  DRAG TO MOVE")
        else
            panel.header.label:SetText("ARENA ENEMIES")
            panel.header:Hide()
        end
    end
    if editMode then
        panel:SetFrameStrata("DIALOG")
        panel:Show()
    else
        panel:SetFrameStrata("HIGH")
    end
end
_G.FirestormWaittnbleedArenaPanel_SetEditMode = SetPanelEditMode

local function CreateBorder(icon)
    local thickness = 2
    local color = { 0.18, 0.23, 0.31, 1 }
    icon.borderTop = icon:CreateTexture(nil, "OVERLAY")
    icon.borderTop:SetColorTexture(unpack(color))
    icon.borderTop:SetPoint("TOPLEFT", icon, "TOPLEFT", -thickness, thickness)
    icon.borderTop:SetPoint("TOPRIGHT", icon, "TOPRIGHT", thickness, thickness)
    icon.borderTop:SetHeight(thickness)
    icon.borderBottom = icon:CreateTexture(nil, "OVERLAY")
    icon.borderBottom:SetColorTexture(unpack(color))
    icon.borderBottom:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", -thickness, -thickness)
    icon.borderBottom:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", thickness, -thickness)
    icon.borderBottom:SetHeight(thickness)
    icon.borderLeft = icon:CreateTexture(nil, "OVERLAY")
    icon.borderLeft:SetColorTexture(unpack(color))
    icon.borderLeft:SetPoint("TOPLEFT", icon, "TOPLEFT", -thickness, thickness)
    icon.borderLeft:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", -thickness, -thickness)
    icon.borderLeft:SetWidth(thickness)
    icon.borderRight = icon:CreateTexture(nil, "OVERLAY")
    icon.borderRight:SetColorTexture(unpack(color))
    icon.borderRight:SetPoint("TOPRIGHT", icon, "TOPRIGHT", thickness, thickness)
    icon.borderRight:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", thickness, -thickness)
    icon.borderRight:SetWidth(thickness)
    icon.SetBorderColor = function(self, r, g, b, a)
        for _, edge in ipairs({ self.borderTop, self.borderBottom, self.borderLeft, self.borderRight }) do
            edge:SetColorTexture(r, g, b, a or 1)
        end
    end
end

local function CreateArenaCard(index)
    local card = CreateFrame("Frame", nil, panel)
    card:SetSize(CARD_WIDTH, CARD_HEIGHT)
    card:SetPoint("TOPLEFT", panel, "TOPLEFT", 6, -4 - (index - 1) * (CARD_HEIGHT + CARD_GAP))
    card.bg = card:CreateTexture(nil, "BACKGROUND")
    card.bg:SetAllPoints(card)
    card.bg:SetColorTexture(0.012, 0.018, 0.030, 0.97)
    card.edgeTop = card:CreateTexture(nil, "BORDER")
    card.edgeTop:SetPoint("TOPLEFT", card, "TOPLEFT")
    card.edgeTop:SetPoint("TOPRIGHT", card, "TOPRIGHT")
    card.edgeTop:SetHeight(2)
    card.edgeTop:SetColorTexture(0.20, 0.40, 0.58, 1)
    card.edgeBottom = card:CreateTexture(nil, "BORDER")
    card.edgeBottom:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT")
    card.edgeBottom:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT")
    card.edgeBottom:SetHeight(1)
    card.edgeBottom:SetColorTexture(0.10, 0.14, 0.20, 1)

    card.classIcon = card:CreateTexture(nil, "ARTWORK")
    card.classIcon:SetSize(32, 32)
    card.classIcon:SetPoint("TOPLEFT", card, "TOPLEFT", 8, -6)
    card.classIcon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")

    card.name = MakeText(card, "OVERLAY", "GameFontNormal", "TOPLEFT", card, "TOPLEFT", 48, -7)
    card.name:SetWidth(270)
    card.name:SetJustifyH("LEFT")
    card.name:SetText("ARENA " .. index)
    card.spec = MakeText(card, "OVERLAY", "GameFontHighlightSmall", "TOPLEFT", card, "TOPLEFT", 48, -24)
    card.spec:SetWidth(270)
    card.spec:SetJustifyH("LEFT")
    card.spec:SetTextColor(0.76, 0.82, 0.90, 1)

    card.healthBG = card:CreateTexture(nil, "BACKGROUND")
    card.healthBG:SetPoint("TOPLEFT", card, "TOPLEFT", 8, -42)
    card.healthBG:SetSize(324, 20)
    card.healthBG:SetColorTexture(0.002, 0.003, 0.006, 1)
    card.health = CreateFrame("StatusBar", nil, card)
    card.health:SetPoint("TOPLEFT", card.healthBG, "TOPLEFT", 1, -1)
    card.health:SetSize(322, 18)
    card.health:SetMinMaxValues(0, 1)
    card.health:SetValue(0)
    card.health:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    card.health:SetStatusBarColor(0.55, 0.17, 0.17, 1)
    card.healthText = MakeText(card, "OVERLAY", "GameFontNormal", "CENTER", card.health, "CENTER", 0, 0)
    card.healthText:SetTextColor(1, 1, 1, 1)
    card.healthText:SetShadowColor(0, 0, 0, 1)
    card.healthText:SetShadowOffset(1, -1)

    -- Large medallion/trinket widget to the right of the health frame.
    card.trinket = CreateFrame("Frame", nil, card)
    card.trinket:SetSize(52, 52)
    card.trinket:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -6)
    card.trinket.texture = card.trinket:CreateTexture(nil, "ARTWORK")
    card.trinket.texture:SetAllPoints(card.trinket)
    card.trinket.texture:SetTexture(336126)
    card.trinket.cooldown = CreateFrame("Cooldown", nil, card.trinket, "CooldownFrameTemplate")
    card.trinket.cooldown:SetAllPoints(card.trinket)
    card.trinket.cooldown:SetDrawEdge(false)
    card.trinket.cooldown:SetDrawBling(false)
    CreateBorder(card.trinket)
    card.trinket.timer = MakeText(card.trinket, "OVERLAY", "GameFontNormalLarge", "CENTER", card.trinket, "CENTER", 0, 0)
    card.trinket.timer:SetTextColor(1, 1, 1, 1)
    card.trinket.timer:SetShadowColor(0, 0, 0, 1)
    card.trinket.timer:SetShadowOffset(1, -1)
    card.trinket.timer:SetText("")
    card.trinket.status = "Waiting for arena trinket data"
    card.trinket:EnableMouse(true)
    card.trinket:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("PvP Trinket")
        GameTooltip:AddLine(self.status or "Arena cooldown state unavailable", 0.7, 0.8, 1, true)
        GameTooltip:Show()
    end)
    card.trinket:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    -- Prominent live castbar, using the arena unit's UnitCastingInfo / UnitChannelInfo.
    card.castBar = CreateFrame("Frame", nil, card)
    card.castBar:SetPoint("TOPLEFT", card, "TOPLEFT", 8, -65)
    card.castBar:SetSize(CARD_WIDTH - 16, 22)
    card.castBar.bg = card.castBar:CreateTexture(nil, "BACKGROUND")
    card.castBar.bg:SetAllPoints(card.castBar)
    card.castBar.bg:SetColorTexture(0.015, 0.020, 0.030, 1)
    card.castBar.bar = CreateFrame("StatusBar", nil, card.castBar)
    card.castBar.bar:SetAllPoints(card.castBar)
    card.castBar.bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    card.castBar.bar:SetMinMaxValues(0, 1)
    card.castBar.bar:SetValue(0)
    card.castBar.bar:SetStatusBarColor(0.92, 0.62, 0.12, 0.95)
    card.castBar.icon = card.castBar:CreateTexture(nil, "ARTWORK")
    card.castBar.icon:SetSize(20, 20)
    card.castBar.icon:SetPoint("LEFT", card.castBar, "LEFT", 1, 0)
    card.castBar.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
    card.castBar.text = MakeText(card.castBar, "OVERLAY", "GameFontNormal", "LEFT", card.castBar, "LEFT", 25, 0)
    card.castBar.text:SetWidth(CARD_WIDTH - 78)
    card.castBar.text:SetJustifyH("LEFT")
    card.castBar.text:SetTextColor(1, 1, 1, 1)
    card.castBar.text:SetShadowColor(0, 0, 0, 1)
    card.castBar.text:SetShadowOffset(1, -1)
    card.castBar.timer = MakeText(card.castBar, "OVERLAY", "GameFontNormal", "RIGHT", card.castBar, "RIGHT", -6, 0)
    card.castBar.timer:SetTextColor(1, 1, 1, 1)
    card.castBar.timer:SetShadowColor(0, 0, 0, 1)
    card.castBar.timer:SetShadowOffset(1, -1)
    card.castBar.shield = card.castBar:CreateTexture(nil, "OVERLAY")
    card.castBar.shield:SetSize(14, 14)
    card.castBar.shield:SetPoint("RIGHT", card.castBar, "RIGHT", -38, 0)
    card.castBar.shield:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    card.castBar.shield:Hide()
    CreateBorder(card.castBar)
    card.castBar:Hide()

    card.drStatus = MakeText(card, "OVERLAY", "GameFontNormalSmall", "BOTTOMLEFT", card, "BOTTOMLEFT", 8, 5)
    card.drStatus:SetText("DR")
    card.drStatus:SetTextColor(0.52, 0.76, 0.94, 1)
    card.drIcons = {}
    for slot = 1, 8 do
        local icon = CreateFrame("Frame", nil, card)
        icon:SetSize(DR_ICON_SIZE, DR_ICON_SIZE)
        icon:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 34 + (slot - 1) * (DR_ICON_SIZE + DR_ICON_GAP), 4)
        icon.texture = icon:CreateTexture(nil, "ARTWORK")
        icon.texture:SetAllPoints(icon)
        icon.texture:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        icon.cooldown = CreateFrame("Cooldown", nil, icon, "CooldownFrameTemplate")
        icon.cooldown:SetAllPoints(icon)
        icon.cooldown:SetDrawEdge(false)
        icon.cooldown:SetDrawBling(false)
        CreateBorder(icon)
        icon.timer = MakeText(icon, "OVERLAY", "GameFontNormalLarge", "CENTER", icon, "CENTER", 0, 0)
        icon.timer:SetTextColor(1, 1, 1, 1)
        icon.timer:SetShadowColor(0, 0, 0, 1)
        icon.timer:SetShadowOffset(1, -1)
        icon.timer:SetText("")
        icon:EnableMouse(true)
        icon:SetScript("OnEnter", function(self)
            if not GameTooltip or not self.tooltip then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self.tooltip)
            GameTooltip:Show()
        end)
        icon:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
        icon:Hide()
        card.drIcons[slot] = icon
    end

    card.empty = MakeText(card, "OVERLAY", "GameFontNormalSmall", "CENTER", card, "CENTER", 0, 0)
    card.empty:SetText("Waiting for opponent")
    card.empty:SetTextColor(0.55, 0.60, 0.68, 1)

    -- Each arena card represents a fixed arena slot. Bind its secure unit action
    -- once during UI creation (before combat), so clicking the card always targets
    -- the enemy assigned to this slot, even while combat lockdown is active.
    -- The secure layer sits above the card visuals; its hover handler forwards the
    -- existing trinket and DR tooltips instead of hiding those useful details.
    card._fwArenaTargetUnit = "arena" .. index
    card._fwSecureTargetButton = _G.FirestormWaittnbleedUIRuntime.CreateSecureTargetClickLayer(
        card, card._fwArenaTargetUnit, 35)
    if card._fwSecureTargetButton then
        local clickButton = card._fwSecureTargetButton
        clickButton:SetScript("OnEnter", function(self)
            if not GameTooltip then return end
            Protected("arena enemy secure target tooltip", function()
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()

                local overTrinket = false
                if card.trinket and type(card.trinket.IsMouseOver) == "function" then
                    local ok, value = pcall(card.trinket.IsMouseOver, card.trinket)
                    overTrinket = ok and SafeBoolean(value) == true
                end
                if overTrinket then
                    GameTooltip:SetText("PvP Trinket")
                    GameTooltip:AddLine(card.trinket.status or "Arena cooldown state unavailable", 0.7, 0.8, 1, true)
                else
                    local overDR = false
                    for _, icon in ipairs(card.drIcons or {}) do
                        if icon and type(icon.IsMouseOver) == "function" then
                            local ok, value = pcall(icon.IsMouseOver, icon)
                            if ok and SafeBoolean(value) == true and type(icon.tooltip) == "string" then
                                GameTooltip:SetText(icon.tooltip)
                                overDR = true
                                break
                            end
                        end
                    end
                    if not overDR then
                        local tooltipUnit = card.tooltipUnit or card._fwArenaTargetUnit
                        if type(GameTooltip.SetUnit) == "function" then
                            GameTooltip:SetUnit(tooltipUnit)
                        else
                            GameTooltip:Hide()
                            return
                        end
                    end
                end
                GameTooltip:Show()
            end)
        end)
        clickButton:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        -- The edit-mode preview is not a real opponent and must not target an
        -- arena token. RefreshPanel enables this layer only for a live opponent.
        if type(clickButton.EnableMouse) == "function" then
            pcall(clickButton.EnableMouse, clickButton, false)
        end
    end

    card:Hide()
    return card
end

local function EnsurePanel()
    if panel then return end
    panel = CreateFrame("Frame", "FirestormWaittnbleedArenaEnemyPanel", UIParent)
    panel:SetSize(PANEL_WIDTH, PANEL_HEIGHT)
    panel:SetFrameStrata("HIGH")
    panel:SetFrameLevel(420)
    panel:SetClampedToScreen(true)
    panel:SetMovable(true)
    panel:EnableMouse(false)
    panel.bg = panel:CreateTexture(nil, "BACKGROUND")
    panel.bg:SetAllPoints(panel)
    panel.bg:SetColorTexture(0.012, 0.018, 0.028, 0.95)
    panel.borderTop = panel:CreateTexture(nil, "BORDER")
    panel.borderTop:SetPoint("TOPLEFT", panel, "TOPLEFT")
    panel.borderTop:SetPoint("TOPRIGHT", panel, "TOPRIGHT")
    panel.borderTop:SetHeight(2)
    panel.borderTop:SetColorTexture(0.22, 0.62, 0.92, 1)

    panel.header = CreateFrame("Button", nil, panel)
    panel.header:SetHeight(18)
    panel.header:SetPoint("TOPLEFT", panel, "TOPLEFT", 2, -2)
    panel.header:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -2, -2)
    panel.header:RegisterForDrag("LeftButton")
    panel.header.label = MakeText(panel.header, "OVERLAY", "GameFontNormalSmall", "CENTER", panel.header, "CENTER", 0, 0)
    panel.header.label:SetText("ARENA ENEMIES")
    panel.header.label:SetTextColor(0.52, 0.82, 1, 1)
    panel.header:SetScript("OnDragStart", function()
        if not editMode or not panel then return end
        panel:SetMovable(true)
        panel:StartMoving()
    end)
    panel.header:SetScript("OnDragStop", function()
        if not panel then return end
        panel:StopMovingOrSizing()
        SavePanelPosition()
    end)
    panel.header:SetScript("OnEnter", function(self)
        if editMode and GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Drag to reposition the arena enemy panel")
            GameTooltip:Show()
        end
    end)
    panel.header:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    local saved = UI_DB.arenaEnemyPanelPosition
    if type(saved) ~= "table" then saved = PANEL_DEFAULT end
    panel:ClearAllPoints()
    panel:SetPoint(saved.point or PANEL_DEFAULT.point, UIParent,
        saved.relativePoint or PANEL_DEFAULT.relativePoint,
        SafeNumber(saved.x) or PANEL_DEFAULT.x, SafeNumber(saved.y) or PANEL_DEFAULT.y)

    for index = 1, 5 do cards[index] = CreateArenaCard(index) end
    SetPanelEditMode(editMode)
end

local ARENA_CLASS_ICON_FILEIDS = {
    DRUID = 625999, HUNTER = 135495, MAGE = 135150, MONK = 626002,
    PALADIN = 626003, PRIEST = 626004, ROGUE = 626005, SHAMAN = 626006,
    WARLOCK = 626007, WARRIOR = 135328, DEATHKNIGHT = 135771,
    DEMONHUNTER = 1260827, EVOKER = 4574311,
}

local function SetClassIcon(card, classFile, specIcon)
    local fileID = classFile and ARENA_CLASS_ICON_FILEIDS[classFile]
    local coords = classFile and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[classFile]
    if fileID then
        -- Use the same retail/Midnight class-icon FileIDs as the sArena reference;
        -- CLASS_ICON_TCOORDS is not consistently populated on custom client builds.
        card.classIcon:SetTexture(fileID)
        card.classIcon:SetTexCoord(0, 1, 0, 1)
    elseif coords then
        card.classIcon:SetTexture("Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES")
        card.classIcon:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
    elseif IsArenaTexture(specIcon) then
        card.classIcon:SetTexture(specIcon)
        card.classIcon:SetTexCoord(0, 1, 0, 1)
    else
        card.classIcon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        card.classIcon:SetTexCoord(0, 1, 0, 1)
    end
    card.classIcon:Show()
end

local function ClearCardRuntime(card)
    if not card then return end
    if card.trinket and card.trinket.cooldown then card.trinket.cooldown:Clear() end
    if card.trinket then
        card.trinket.status = "Waiting for arena trinket data"
        card.trinket.durationObject = nil
        card.trinket.cooldownEnd = nil
        card.trinket.cooldownActive = false
        card.trinket.cooldownMode = nil
        card.trinket.cooldownSignature = nil
        if card.trinket.timer then card.trinket.timer:SetText(""); card.trinket.timer:Hide() end
    end
    if card.castBar then
        card.castBar:Hide()
        card.castBar.currentKey = nil
        if card.castBar.text then card.castBar.text:SetText("") end
        if card.castBar.timer then card.castBar.timer:SetText("") end
    end
    if card.drStatus then card.drStatus:SetText("DR"); card.drStatus:Show() end
    for _, slot in ipairs(card.drIcons or {}) do
        slot:Hide()
        slot.cooldown:Clear()
        slot.timer:SetText("")
        slot.timer:Hide()
        slot.tooltip = nil
    end
end

local function GetArenaOpponentSpecID(index)
    if type(GetArenaOpponentSpec) ~= "function" then return nil end
    local okSpec, value = Safe(GetArenaOpponentSpec, index)
    local specID = okSpec and SafeNumber(value) or nil
    if specID and specID > 0 then return specID end
    return nil
end

local function GetArenaOpponentSpecInfo(index)
    local specID = GetArenaOpponentSpecID(index)
    if not specID then return nil end

    local specName, specIcon, classFile, className
    if type(GetSpecializationInfoByID) == "function" then
        -- API tuple: id, specName, description, specIcon, role,
        -- classToken, localizedClassName, ...
        -- Keep these positions aligned: 1.26 accidentally displayed the returned
        -- numeric id as the spec name and read description as the icon.
        local okInfo, returnedID, returnedName, description, returnedIcon,
            role, returnedClass, returnedClassLocal = Safe(GetSpecializationInfoByID, specID)
        if okInfo then
            if type(returnedName) == "string" and returnedName ~= "" then specName = returnedName end
            if IsArenaTexture(returnedIcon) then specIcon = returnedIcon end
            if type(returnedClass) == "string" and returnedClass ~= "" then
                classFile = returnedClass
                if not (RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]) then
                    local normalized = returnedClass:upper():gsub("[^A-Z]", "")
                    if ARENA_CLASS_LABELS[normalized] then classFile = normalized end
                end
            end
            if type(returnedClassLocal) == "string" and returnedClassLocal ~= "" then className = returnedClassLocal end
        end
    end
    return specID, specName, specIcon, classFile, className
end

local function UpdateCardIdentity(card, unit, index, readUnit)
    local guid = SafeUnitGUID(unit)
    local sourceUnit = readUnit or unit
    if not IsPlayerGUID(guid) or SafeUnitGUID(sourceUnit) ~= guid then sourceUnit = unit end
    local name = SafeUnitName(sourceUnit) or SafeUnitName(unit)

    local className, classFile
    local okClass, cName, _, cFile = Safe(UnitClass, sourceUnit)
    if not okClass or not cFile then okClass, cName, _, cFile = Safe(UnitClass, unit) end
    if okClass then
        if type(cName) == "string" and cName ~= "" then className = cName end
        if type(cFile) == "string" and cFile ~= "" then classFile = cFile end
    end

    local specID, specName, specIcon, specClassFile, specClassName = GetArenaOpponentSpecInfo(index)
    if not classFile then classFile = specClassFile end
    if not className then className = specClassName end
    if not className and type(classFile) == "string" then
        className = ARENA_CLASS_LABELS[classFile] or classFile
    end

    card.name:SetText(name or ("ARENA " .. index))
    if className and specName then
        card.spec:SetText(className .. "  •  " .. specName)
    elseif specName then
        card.spec:SetText(specName)
    elseif className then
        card.spec:SetText(className .. "  •  spec unknown")
    else
        card.spec:SetText("Class/spec unavailable")
    end
    SetClassIcon(card, classFile, specIcon)

    if IsPlayerGUID(guid) and card.boundGUID ~= guid then
        -- Card state belongs to the current GUID. Trinket observations remain in
        -- the GUID-keyed table for this match; no arena-slot cache can leak another
        -- opponent's spell identity into a reused arenaN slot.
        ClearCardRuntime(card)
        card.boundGUID = guid
        card.requestedCrowdControl = false
    end

    -- Request once after the arena slot has a confirmed player GUID. A request
    -- issued before identity publication could return an event with no safe owner.
    if IsPlayerGUID(guid) and not card.requestedCrowdControl
        and C_PvP and type(C_PvP.RequestCrowdControlSpell) == "function" then
        local requested = pcall(C_PvP.RequestCrowdControlSpell, unit)
        if requested then card.requestedCrowdControl = true end
    end

    local color = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    if color then
        card.name:SetTextColor(color.r or 1, color.g or 1, color.b or 1, 1)
    else
        card.name:SetTextColor(1, 1, 1, 1)
    end
    return specIcon, classFile, sourceUnit
end

local function SetArenaHealthUnavailable(card)
    card.health:SetMinMaxValues(0, 1)
    card.health:SetValue(0)
    card.healthText:SetText("—")
    card.healthText:Show()
end

local function ReadArenaDeadFlag(unit, expectedGUID)
    if type(unit) ~= "string" or not IsPlayerGUID(expectedGUID) or SafeUnitGUID(unit) ~= expectedGUID then
        return nil
    end
    if type(UnitIsDeadOrGhost) == "function" then
        local ok, value = Safe(UnitIsDeadOrGhost, unit)
        if ok then
            local result = SafeBoolean(value)
            if result ~= nil then return result end
        end
    end
    local dead, ghost
    if type(UnitIsDead) == "function" then
        local ok, value = Safe(UnitIsDead, unit)
        if ok then dead = SafeBoolean(value) end
    end
    if type(UnitIsGhost) == "function" then
        local ok, value = Safe(UnitIsGhost, unit)
        if ok then ghost = SafeBoolean(value) end
    end
    if dead == true or ghost == true then return true end
    if dead == false or ghost == false then return false end
    return nil
end

local function ReadArenaHealth(unit, expectedGUID)
    if type(unit) ~= "string" or not IsPlayerGUID(expectedGUID) or SafeUnitGUID(unit) ~= expectedGUID then
        return nil, nil
    end
    local hpOK, hp = Safe(UnitHealth, unit)
    local maxOK, maxHP = Safe(UnitHealthMax, unit)
    hp = hpOK and SafeNumber(hp) or nil
    maxHP = maxOK and SafeNumber(maxHP) or nil
    if not hp or not maxHP or maxHP <= 0 then return nil, nil end
    return hp, maxHP
end

local function UpdateHealth(card, unit, classFile, readUnit, expectedGUID)
    -- Arena tokens are the authoritative identity/death source. A resolved alias
    -- (for example nameplate3) may provide health only while it still maps to the
    -- same GUID. The supplied capture contains moments where alias dead flags differ.
    if not IsPlayerGUID(expectedGUID) or SafeUnitGUID(unit) ~= expectedGUID then
        SetArenaHealthUnavailable(card)
    else
        local dead = ReadArenaDeadFlag(unit, expectedGUID)
        if dead == nil and readUnit ~= unit then
            dead = ReadArenaDeadFlag(readUnit, expectedGUID)
        end
        local hp, maxHP = ReadArenaHealth(readUnit, expectedGUID)
        if (not hp or not maxHP) and readUnit ~= unit then
            hp, maxHP = ReadArenaHealth(unit, expectedGUID)
        end
        if dead == true then
            maxHP = maxHP and maxHP > 0 and maxHP or 1
            hp = 0
            card.health:SetMinMaxValues(0, maxHP)
            card.health:SetValue(0)
            card.healthText:SetText("DEAD")
            card.healthText:Show()
        elseif hp and maxHP and maxHP > 0 then
            card.health:SetMinMaxValues(0, maxHP)
            card.health:SetValue(math.max(0, math.min(maxHP, hp)))
            local pct = math.floor((hp / maxHP) * 100 + 0.5)
            card.healthText:SetText(pct .. "%")
            card.healthText:Show()
        else
            -- Never preserve the last sampled health when the live unit data is
            -- unavailable; a stale 100% value is more misleading than an em dash.
            SetArenaHealthUnavailable(card)
        end
    end
    local color = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    if color then card.health:SetStatusBarColor(color.r or 0.5, color.g or 0.5, color.b or 0.5, 1)
    else card.health:SetStatusBarColor(0.55, 0.16, 0.16, 1) end
end


local function UpdateCastBar(card, unit, readUnit, expectedGUID)
    local castName, displayName, textureID, startMS, endMS, notInterruptible, spellID
    local isChannel = false
    if not IsPlayerGUID(expectedGUID) or SafeUnitGUID(unit) ~= expectedGUID then
        card.castBar:Hide()
        card.castBar.currentKey = nil
        return
    end

    local candidates = {}
    if type(readUnit) == "string" and readUnit ~= unit and SafeUnitGUID(readUnit) == expectedGUID then
        candidates[#candidates + 1] = readUnit
    end
    candidates[#candidates + 1] = unit
    for _, sourceUnit in ipairs(candidates) do
        if type(UnitCastingInfo) == "function" then
            local ok, name, display, texture, startTime, endTime, _, _, notInt, id = Safe(UnitCastingInfo, sourceUnit)
            if ok and type(name) == "string" and name ~= "" and not IsSecretArenaValue(name) then
                castName, displayName, textureID = name, display, texture
                startMS, endMS, notInterruptible, spellID = SafeNumber(startTime), SafeNumber(endTime), SafeBoolean(notInt), SafeNumber(id)
            end
        end
        if not castName and type(UnitChannelInfo) == "function" then
            local ok, name, display, texture, startTime, endTime, _, notInt, id = Safe(UnitChannelInfo, sourceUnit)
            if ok and type(name) == "string" and name ~= "" and not IsSecretArenaValue(name) then
                castName, displayName, textureID = name, display, texture
                startMS, endMS, notInterruptible, spellID = SafeNumber(startTime), SafeNumber(endTime), SafeBoolean(notInt), SafeNumber(id)
                isChannel = true
            end
        end
        if castName then break end
    end

    if not castName or not startMS or not endMS or endMS <= startMS then
        card.castBar:Hide()
        card.castBar.currentKey = nil
        return
    end

    local nowMS = ((type(GetTime) == "function" and GetTime()) or 0) * 1000
    local durationMS = endMS - startMS
    local elapsedMS = math.max(0, math.min(durationMS, nowMS - startMS))
    local remaining = math.max(0, (endMS - nowMS) / 1000)
    card.castBar.bar:SetMinMaxValues(0, durationMS)
    card.castBar.bar:SetValue(elapsedMS)
    card.castBar.text:SetText(castName or displayName or "Casting")
    card.castBar.timer:SetText(string.format("%.1f", remaining))
    if textureID and IsArenaTexture(textureID) then
        SetTexture(card.castBar.icon, textureID)
        card.castBar.icon:Show()
    elseif spellID then
        SetTexture(card.castBar.icon, GetArenaSpellTexture(spellID) or "Interface\\Icons\\INV_Misc_QuestionMark")
        card.castBar.icon:Show()
    else
        card.castBar.icon:Hide()
    end
    if notInterruptible then
        card.castBar.bar:SetStatusBarColor(0.35, 0.55, 0.86, 1)
        card.castBar.shield:Show()
        card.castBar:SetBorderColor(0.35, 0.58, 0.90, 1)
    else
        card.castBar.bar:SetStatusBarColor(isChannel and 0.28 or 0.92, isChannel and 0.72 or 0.62, isChannel and 0.98 or 0.12, 1)
        card.castBar.shield:Hide()
        card.castBar:SetBorderColor(0.88, 0.62, 0.18, 1)
    end
    card.castBar.currentKey = tostring(spellID or castName) .. ":" .. tostring(startMS)
    card.castBar:Show()
end

local function GetArenaDurationRemaining(durationObject)
    if durationObject == nil or IsSecretArenaValue(durationObject) then return nil end
    local getter = ReadArenaField(durationObject, "GetRemainingDuration")
    if type(getter) ~= "function" then
        local ok, value = pcall(function() return durationObject:GetRemainingDuration() end)
        if ok then return SafeNumber(value) end
        return nil
    end
    local ok, value = Safe(getter, durationObject)
    if ok then return SafeNumber(value) end
    return nil
end

local function GetArenaTrinketIcon(unit, readUnit)
    local faction
    local source = readUnit or unit
    if type(source) == "string" then
        local ok, value = Safe(UnitFactionGroup, source)
        if ok then faction = value end
    end
    if faction == "Alliance" then return 133452 end
    if faction == "Horde" then return 133453 end
    -- The fallback is the generic PvP trinket artwork, not an arbitrary spell icon.
    return 336126
end

local function UpdateTrinket(card, unit, readUnit)
    local api = C_PvP
    local guid = SafeUnitGUID(unit)
    if not IsPlayerGUID(guid) then
        card.trinket.status = "Waiting for opponent identity"
        card.trinket:SetBorderColor(0.48, 0.52, 0.60, 1)
        card.trinket.texture:SetDesaturated(true)
        card.trinket.timer:SetText("")
        card.trinket.timer:Hide()
        if card.trinket.cooldownActive then card.trinket.cooldown:Clear() end
        card.trinket.cooldownActive = false
        card.trinket.cooldownMode = nil
        card.trinket.cooldownSignature = nil
        return
    end

    -- A spellID returned by the crowd-control update is useful as evidence that
    -- the opponent's trinket spell was identified, but it is not the trinket icon.
    -- Using faction trinket artwork keeps all arena cards visually consistent.
    local reportedSpellID = SafeNumber(arenaTrinketSpellIDs[guid])
    local textureID = GetArenaTrinketIcon(unit, readUnit)
    SetTexture(card.trinket.texture, textureID or "Interface\\Icons\\INV_Misc_QuestionMark")

    local durationObject, startTime, duration
    if api and type(api.GetArenaCrowdControlDuration) == "function" then
        local ok, value = Safe(api.GetArenaCrowdControlDuration, unit)
        if ok and value ~= nil and not IsSecretArenaValue(value) then durationObject = value end
    end
    if api and type(api.GetArenaCrowdControlInfo) == "function" then
        local ok, _, start, dur = Safe(api.GetArenaCrowdControlInfo, unit)
        if ok then startTime, duration = SafeNumber(start), SafeNumber(dur) end
    end

    local now = (type(GetTime) == "function" and GetTime()) or 0
    local remaining, cooldownActive, cooldownMode, cooldownSignature = nil, false, nil, nil
    if durationObject and type(card.trinket.cooldown.SetCooldownFromDurationObject) == "function" then
        remaining = GetArenaDurationRemaining(durationObject)
        cooldownActive = remaining == nil or remaining > 0
        cooldownMode = "duration"
        if cooldownActive then
            -- Do not Clear() every 80 ms: the native duration object owns its own
            -- progress and remains attached until the API reports the cooldown done.
            if not card.trinket.cooldownActive or card.trinket.cooldownMode ~= "duration" then
                pcall(card.trinket.cooldown.SetCooldownFromDurationObject, card.trinket.cooldown, durationObject)
            end
        end
    elseif startTime and duration and startTime > 0 and duration > 0 then
        local startSeconds, durationSeconds = startTime / 1000, duration / 1000
        remaining = (startSeconds + durationSeconds) - now
        cooldownActive = remaining > 0
        cooldownMode = "numeric"
        cooldownSignature = tostring(startTime) .. ":" .. tostring(duration)
        if cooldownActive and (not card.trinket.cooldownActive
            or card.trinket.cooldownMode ~= "numeric"
            or card.trinket.cooldownSignature ~= cooldownSignature) then
            pcall(card.trinket.cooldown.SetCooldown, card.trinket.cooldown, startSeconds, durationSeconds)
        end
    end

    if not cooldownActive and card.trinket.cooldownActive then
        card.trinket.cooldown:Clear()
    elseif not cooldownActive and not card.trinket.cooldownActive and card.trinket.cooldownMode then
        card.trinket.cooldown:Clear()
    end

    card.trinket.durationObject = durationObject
    card.trinket.cooldownEnd = (startTime and duration and startTime > 0 and duration > 0)
        and ((startTime + duration) / 1000) or nil
    card.trinket.cooldownActive = cooldownActive
    card.trinket.cooldownMode = cooldownActive and cooldownMode or nil
    card.trinket.cooldownSignature = cooldownActive and cooldownSignature or nil
    card.trinket.texture:SetDesaturated(not cooldownActive and (reportedSpellID == nil or reportedSpellID == 0))
    if cooldownActive then
        card.trinket:SetBorderColor(1.0, 0.35, 0.06, 1)
        if remaining and remaining > 0 then
            card.trinket.timer:SetText(tostring(math.max(1, math.ceil(remaining))))
        else
            card.trinket.timer:SetText("CD")
        end
        card.trinket.timer:Show()
        card.trinket.status = "Trinket cooldown active"
    elseif reportedSpellID and reportedSpellID > 0 then
        card.trinket:SetBorderColor(0.28, 0.82, 0.40, 1)
        card.trinket.timer:SetText("")
        card.trinket.timer:Hide()
        card.trinket.status = "CC-break spell identified; no cooldown reported"
    elseif reportedSpellID == 0 then
        card.trinket:SetBorderColor(0.48, 0.52, 0.60, 1)
        card.trinket.timer:SetText("")
        card.trinket.timer:Hide()
        card.trinket.status = "No CC-break spell reported for this opponent"
    else
        card.trinket:SetBorderColor(0.48, 0.52, 0.60, 1)
        card.trinket.timer:SetText("")
        card.trinket.timer:Hide()
        card.trinket.status = "Waiting for arena trinket spell update"
    end
end

local function UpdateDR(card, unit)
    local guid = SafeUnitGUID(unit)
    if not IsPlayerGUID(guid) then
        for _, slot in ipairs(card.drIcons) do
            slot:Hide(); slot.cooldown:Clear(); slot.timer:SetText(""); slot.timer:Hide(); slot.tooltip = nil
        end
        if card.drStatus then card.drStatus:SetText("DR ?"); card.drStatus:Show() end
        return
    end

    local now = (type(GetTime) == "function" and GetTime()) or 0
    local native = arenaNativeDRState[guid] or {}
    local private = arenaDRLedger[guid] or {}
    local usedSlots = {}

    for _, category in ipairs(DR_DISPLAY_ORDER) do
        local categoryInfo = dimCategories[category]
        local nativeState = native[category]
        local localState = private[category]
        if localState then ResetArenaDRIfExpired(localState, now) end

        local nativeRemaining, nativeStart, nativeDuration, nativeWindowRemaining
        if nativeState and nativeState.startAt and nativeState.duration and nativeState.duration > 0 then
            nativeWindowRemaining = nativeState.startAt + nativeState.duration - now
            nativeStart, nativeDuration = nativeState.startAt, nativeState.duration
            if nativeWindowRemaining <= 0 then
                nativeWindowRemaining = nil
                nativeStart, nativeDuration = nil, nil
            elseif nativeState.showCountdown == true then
                nativeRemaining = nativeWindowRemaining
            else
                -- showCountdown=false is metadata, not an instruction to keep a
                -- tile/swipe alive without a visible countdown.
                nativeWindowRemaining = nil
                nativeStart, nativeDuration = nil, nil
            end
        end

        local localRemaining
        if localState and localState.resetAt and localState.resetAt > now then
            localRemaining = localState.resetAt - now
        end
        local isActive = localState and (localState.activeCount or 0) > 0
        local activeRemaining, activeStart, activeDuration
        if isActive then
            for _, activeAura in pairs(localState.active or {}) do
                local expiration = SafeNumber(activeAura.expirationTime)
                local auraDuration = SafeNumber(activeAura.duration)
                local appliedAt = SafeNumber(activeAura.appliedAt)
                if expiration and expiration > now then
                    local candidate = expiration - now
                    if not activeRemaining or candidate > activeRemaining then
                        activeRemaining = candidate
                        activeStart = appliedAt
                        activeDuration = auraDuration
                    end
                end
            end
        end
        local isImmune = nativeState and nativeState.isImmune == true
        -- SpellDiminish's isImmune flag is a category-state marker, not an aura
        -- to display indefinitely. Hide a category when
        -- the immune flag is the only remaining signal; never render an IMM tile.
        local hideImmuneOnly = isImmune and not isActive
        local showNative = nativeWindowRemaining ~= nil
        local showLocal = localState ~= nil and (isActive or localRemaining ~= nil)
        if hideImmuneOnly then showNative, showLocal = false, false end

        if categoryInfo and (showNative or showLocal) then
            local slotIndex = #usedSlots + 1
            local slot = card.drIcons[slotIndex]
            if slot then
                usedSlots[#usedSlots + 1] = slotIndex
                local defaultTexture = categoryInfo.icon
                    or GetArenaSpellTexture(ARENA_DR_CATEGORY_ICONS[category])
                local iconTexture = GetSharedArenaDRCategoryIcon(category, defaultTexture)
                SetTexture(slot.texture, iconTexture or "Interface\\Icons\\INV_Misc_QuestionMark")
                slot:Show()

                local applications = localState and localState.known and SafeNumber(localState.applications) or nil
                if nativeState then
                    local apiCount = SafeNumber(nativeState.applications)
                        or SafeNumber(nativeState.drLevel) or SafeNumber(nativeState.level)
                    if apiCount and apiCount > 0 then applications = apiCount end
                end
                if isImmune or (applications and applications >= 2) then
                    -- Immune/third-and-later DR stage is red, never purple.
                    slot:SetBorderColor(1.0, 0.04, 0.02, 1)
                elseif applications == 1 then
                    slot:SetBorderColor(1.0, 0.90, 0.02, 1)
                else
                    slot:SetBorderColor(0.60, 0.68, 0.78, 1)
                end

                -- Prefer the server DR-category countdown. When it is not exposed,
                -- show the active CC aura's remaining time, then the private 16s DR reset.
                local remaining = nativeRemaining or activeRemaining or localRemaining
                local startAt, duration = nativeStart, nativeDuration
                if not startAt and activeRemaining then
                    startAt, duration = activeStart, activeDuration
                end
                if not startAt and localRemaining then
                    duration = ARENA_DR_RESET_SECONDS
                    startAt = localState.resetAt - duration
                end
                slot.cooldown:Clear()
                if startAt and duration and duration > 0 then
                    pcall(slot.cooldown.SetCooldown, slot.cooldown, startAt, duration)
                end
                if remaining and remaining > 0 then
                    slot.timer:SetText(tostring(math.max(1, math.ceil(remaining))))
                    slot.timer:Show()
                else
                    slot.timer:SetText("")
                    slot.timer:Hide()
                end

                local stageText = applications and (" | applications: " .. tostring(applications)) or " | stage not observed yet"
                local tip = (categoryInfo.name or ARENA_DR_LABELS[category] or category) .. " DR" .. stageText
                if isActive then tip = tip .. " | CC aura currently active" end
                if isImmune then tip = tip .. " | immune-stage state (tile hidden when no CC aura is active)" end
                if nativeState then tip = tip .. " | Arena SpellDiminish API" end
                slot.tooltip = tip
            end
        end
    end

    for index, slot in ipairs(card.drIcons) do
        local shouldShow = false
        for _, used in ipairs(usedSlots) do if used == index then shouldShow = true; break end end
        if not shouldShow then
            slot:Hide()
            slot.tooltip = nil
            slot.cooldown:Clear()
            slot.timer:SetText("")
            slot.timer:Hide()
        end
    end
    if card.drStatus then
        if #usedSlots == 0 then card.drStatus:SetText("DR"); card.drStatus:Show()
        else card.drStatus:SetText("DR"); card.drStatus:Show() end
    end
end

local function HandleArenaUnitAura(unit, updateInfo)
    if type(unit) ~= "string" or not unit:match("^arena[1-5]$") then return end
    local guid = SafeUnitGUID(unit)
    if not IsPlayerGUID(guid) then return end
    if type(updateInfo) ~= "table" or IsSecretArenaValue(updateInfo)
        or SafeBoolean(ReadArenaField(updateInfo, "isFullUpdate")) == true
        or SafeBoolean(ReadArenaField(updateInfo, "full")) == true
        or SafeBoolean(ReadArenaField(updateInfo, "payloadReadError")) == true then
        ScanArenaDRAuras(unit, guid)
        return
    end

    local added = ReadArenaField(updateInfo, "addedAuras") or ReadArenaField(updateInfo, "added")
    local removed = ReadArenaField(updateInfo, "removedAuraInstanceIDs") or ReadArenaField(updateInfo, "removed")
    if type(added) == "table" then
        for _, item in ipairs(added) do
            local aura = GetArenaAuraFromUpdateItem(item)
            if not aura and type(item) == "table" then
                local auraID = ReadArenaField(item, "auraInstanceID") or ReadArenaField(item, "auraID")
                if auraID ~= nil and C_UnitAuras and type(C_UnitAuras.GetAuraDataByAuraInstanceID) == "function" then
                    local ok, value = Safe(C_UnitAuras.GetAuraDataByAuraInstanceID, unit, auraID)
                    if ok and type(value) == "table" then aura = value end
                end
            end
            if aura then AddArenaDRAura(guid, aura, false) end
        end
    end
    if type(removed) == "table" then
        local records = arenaDRAuraRecords[guid] or {}
        for _, item in ipairs(removed) do
            local auraID = type(item) == "table"
                and (ReadArenaField(item, "auraInstanceID") or ReadArenaField(item, "auraID")) or item
            if auraID ~= nil then
                local matches = {}
                for key, record in pairs(records) do if record.auraID == auraID then matches[#matches + 1] = key end end
                for _, key in ipairs(matches) do RemoveArenaDRAura(guid, key) end
            end
        end
    end
end

local function FindArenaOpponentGUID(guid)
    if not guid then return false end
    for index = 1, 5 do
        if SafeUnitGUID("arena" .. index) == guid then return true end
    end
    return false
end

local function OnNativeDiminishState(unitTarget, trackerInfo)
    if not IsArenaContext() or type(unitTarget) ~= "string" then return end
    local guid = IsPlayerGUID(unitTarget) and unitTarget or SafeUnitGUID(unitTarget)
    if not guid or not FindArenaOpponentGUID(guid) then return end

    local categoryValue = SafeNumber(ReadArenaField(trackerInfo, "category"))
    local category = categoryValue ~= nil and ENUM_CATEGORY_NAMES[categoryValue] or nil
    if not category then return end
    if not dimCategories[category] then RefreshDiminishCategoryCatalog() end
    if not dimCategories[category] then return end

    local startAt = SafeNumber(ReadArenaField(trackerInfo, "startTime"))
    local duration = SafeNumber(ReadArenaField(trackerInfo, "duration"))
    local showCountdown = SafeBoolean(ReadArenaField(trackerInfo, "showCountdown"))
    local isImmune = SafeBoolean(ReadArenaField(trackerInfo, "isImmune"))
    local applications = SafeNumber(ReadArenaField(trackerInfo, "applications"))
        or SafeNumber(ReadArenaField(trackerInfo, "drLevel"))
        or SafeNumber(ReadArenaField(trackerInfo, "level"))

    arenaNativeDRState[guid] = arenaNativeDRState[guid] or {}
    local previous = arenaNativeDRState[guid][category] or {}
    if startAt == nil then startAt = previous.startAt end
    if duration == nil then duration = previous.duration end
    if showCountdown == nil then showCountdown = previous.showCountdown end
    if isImmune == nil then isImmune = previous.isImmune end
    if applications == nil then applications = previous.applications end
    arenaNativeDRState[guid][category] = {
        category = category,
        startAt = startAt,
        duration = duration,
        showCountdown = showCountdown,
        isImmune = isImmune,
        applications = applications,
        updatedAt = (type(GetTime) == "function" and GetTime()) or 0,
    }
    if RefreshPanel then RefreshPanel() end
end

local function OnArenaTrinketSpellUpdate(unitTarget, spellID)
    if not IsArenaContext() or type(unitTarget) ~= "string" then return end
    local guid = IsPlayerGUID(unitTarget) and unitTarget or SafeUnitGUID(unitTarget)
    -- Never associate an arena slot event without a confirmed player GUID. This
    -- prevents an early event for arena1 from being inherited by a later opponent.
    if not IsPlayerGUID(guid) or not FindArenaOpponentGUID(guid) then return end

    local resolvedSpellID = SafeNumber(spellID)
    if resolvedSpellID == nil then return end
    arenaTrinketSpellIDs[guid] = resolvedSpellID
    if RefreshPanel then RefreshPanel() end
end

local function ResetUnboundArenaCard(card, index)
    if card.boundGUID ~= nil or card.requestedCrowdControl then
        -- Keep GUID-keyed observations for this match, but never leave them on a
        -- card whose arena slot currently has no verified player identity.
        ClearCardRuntime(card)
    end
    card.boundGUID = nil
    card.requestedCrowdControl = false
    card.tooltipUnit = nil
    card.name:SetText("ARENA " .. index)
    card.name:SetTextColor(0.70, 0.82, 0.95, 1)
    local _, specName, specIcon, classFile, className = GetArenaOpponentSpecInfo(index)
    if className and specName then
        card.spec:SetText(className .. "  •  " .. specName)
    elseif specName then
        card.spec:SetText(specName)
    elseif className then
        card.spec:SetText(className .. "  •  spec unknown")
    else
        card.spec:SetText("Waiting for opponent identity")
    end
    SetClassIcon(card, classFile, specIcon)
    SetArenaHealthUnavailable(card)
    card.trinket.texture:SetTexture(336126)
    card.trinket.texture:SetDesaturated(true)
    card.trinket:SetBorderColor(0.48, 0.52, 0.60, 1)
    card.trinket.status = "Waiting for opponent identity"
    card.trinket.timer:SetText("")
    card.trinket.timer:Hide()
    card.trinket:Show()
    card.castBar:Hide()
    card.drStatus:SetText("DR")
    card.drStatus:Show()
    for _, slot in ipairs(card.drIcons or {}) do
        slot:Hide()
        slot.cooldown:Clear()
        slot.timer:SetText("")
        slot.timer:Hide()
        slot.tooltip = nil
    end
end

RefreshPanel = function()
    EnsurePanel()
    local uiRuntime = _G.FirestormWaittnbleedUIRuntime or {}
    local isEdit = UI_DB.editMode == true or uiRuntime.editMode == true or editMode
    editMode = isEdit
    local uiEnabled = UI_DB.enabled ~= false
    local arenaModeEnabled = UI_DB.arenaModeEnabled ~= false
    local hiddenByMap = uiRuntime.mapOpen == true
    local inArena = IsArenaContext()

    if not uiEnabled or not arenaModeEnabled or hiddenByMap or arenaMatchFinished
        or (not inArena and not isEdit) then
        panel:Hide()
        return
    end

    local visibleRows = 0
    local anyOpponent = false
    local topPad = isEdit and 22 or 4
    for index = 1, 5 do
        local card = cards[index]
        local unit = "arena" .. index
        local guid = SafeUnitGUID(unit)
        -- Do not gate on UnitExists: the client can publish a valid arena GUID while
        -- UnitExists is still false during opponent discovery/stealth transitions.
        local specID = GetArenaOpponentSpecID(index)
        local hasOpponent = IsPlayerGUID(guid) or SafeUnitExists(unit) or specID ~= nil

        if hasOpponent then
            anyOpponent = true
            visibleRows = visibleRows + 1
            card:ClearAllPoints()
            card:SetPoint("TOPLEFT", panel, "TOPLEFT", 6,
                -topPad - (visibleRows - 1) * (CARD_HEIGHT + CARD_GAP))
            card:Show()
            if IsPlayerGUID(guid) then
                local readUnit = ResolveArenaReadUnit(unit, guid)
                card.tooltipUnit = readUnit
                if card._fwSecureTargetButton and type(card._fwSecureTargetButton.EnableMouse) == "function" then
                    -- The secure action itself is statically bound to arenaN. Only
                    -- receive clicks once this slot is a verified live opponent.
                    pcall(card._fwSecureTargetButton.EnableMouse, card._fwSecureTargetButton, not isEdit)
                end
                local _, classFile = UpdateCardIdentity(card, unit, index, readUnit)
                UpdateHealth(card, unit, classFile, readUnit, guid)
                UpdateTrinket(card, unit, readUnit)
                UpdateCastBar(card, unit, readUnit, guid)
                UpdateDR(card, unit)
            else
                if card._fwSecureTargetButton and type(card._fwSecureTargetButton.EnableMouse) == "function" then
                    pcall(card._fwSecureTargetButton.EnableMouse, card._fwSecureTargetButton, false)
                end
                ResetUnboundArenaCard(card, index)
            end
            card.empty:Hide()
        elseif isEdit then
            visibleRows = visibleRows + 1
            card:ClearAllPoints()
            card:SetPoint("TOPLEFT", panel, "TOPLEFT", 6,
                -topPad - (visibleRows - 1) * (CARD_HEIGHT + CARD_GAP))
            card:Show()
            card.boundGUID = nil
            card.tooltipUnit = nil
            card.requestedCrowdControl = false
            if card._fwSecureTargetButton and type(card._fwSecureTargetButton.EnableMouse) == "function" then
                pcall(card._fwSecureTargetButton.EnableMouse, card._fwSecureTargetButton, false)
            end
            card.name:SetText("ARENA " .. index)
            card.name:SetTextColor(0.70, 0.82, 0.95, 1)
            card.spec:SetText("Opponent preview")
            card.classIcon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
            card.classIcon:SetTexCoord(0, 1, 0, 1)
            card.health:SetMinMaxValues(0, 1)
            card.health:SetValue(0)
            card.healthText:SetText("—")
            card.healthText:Show()
            card.drStatus:SetText("DR preview")
            card.drStatus:Show()
            card.trinket.cooldown:Clear()
            card.trinket.texture:SetTexture(336126)
            card.trinket.texture:SetDesaturated(false)
            card.trinket.timer:SetText("")
            card.trinket.timer:Hide()
            ClearCardRuntime(card)
            card.castBar.text:SetText("Example cast bar • spell name")
            card.castBar.timer:SetText("2.4")
            card.castBar.bar:SetMinMaxValues(0, 1)
            card.castBar.bar:SetValue(0.55)
            card.castBar:Show()
            for slotIndex = 1, 3 do
                local drSlot = card.drIcons[slotIndex]
                local previewCategory = ({"stun", "disorient", "silence"})[slotIndex]
                local previewDefault = GetArenaSpellTexture(ARENA_DR_CATEGORY_ICONS[previewCategory])
                drSlot.texture:SetTexture(GetSharedArenaDRCategoryIcon(previewCategory, previewDefault)
                    or "Interface\\Icons\\INV_Misc_QuestionMark")
                drSlot:SetBorderColor(slotIndex == 1 and 1 or 1, slotIndex == 1 and 0.88 or 0.08, 0.02, 1)
                drSlot.timer:SetText(slotIndex == 1 and "16" or "8")
                drSlot.timer:Show()
                drSlot:Show()
            end
            card.empty:Hide()
        else
            if card._fwSecureTargetButton and type(card._fwSecureTargetButton.EnableMouse) == "function" then
                pcall(card._fwSecureTargetButton.EnableMouse, card._fwSecureTargetButton, false)
            end
            card.tooltipUnit = nil
            card:Hide()
            -- Clear the card binding when its token goes away. Its GUID-keyed tracker
            -- history remains owned by the existing tracker; only this visual slot resets.
            if card.boundGUID ~= nil or card.requestedCrowdControl then
                ClearCardRuntime(card)
                card.boundGUID = nil
                card.requestedCrowdControl = false
            end
        end
    end

    if inArena and not anyOpponent and not isEdit then
        -- Keep a small visible status row while Midnight/Firestorm is still publishing
        -- arena1..arena5. This also makes a missing unit-token feed obvious to diagnose.
        local card = cards[1]
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", panel, "TOPLEFT", 6, -topPad)
        card:Show()
        if card._fwSecureTargetButton and type(card._fwSecureTargetButton.EnableMouse) == "function" then
            pcall(card._fwSecureTargetButton.EnableMouse, card._fwSecureTargetButton, false)
        end
        card.tooltipUnit = nil
        card.classIcon:Hide()
        card.name:SetText("ARENA OPPONENTS")
        card.name:SetTextColor(0.70, 0.82, 0.95, 1)
        card.spec:SetText("Waiting for opponent data...")
        card.health:SetMinMaxValues(0, 1)
        card.health:SetValue(0)
        card.healthText:SetText("")
        card.trinket:Hide()
        card.castBar:Hide()
        card.drStatus:SetText("")
        for _, slot in ipairs(card.drIcons) do slot:Hide(); slot.cooldown:Clear(); slot.timer:SetText(""); slot.timer:Hide() end
        card.empty:SetText("Waiting for opponents")
        card.empty:Hide()
        visibleRows = 1
    else
        -- Restore child visibility after the temporary no-token state.
        for index = 1, 5 do
            local card = cards[index]
            if card and (IsPlayerGUID(SafeUnitGUID("arena" .. index)) or isEdit) then
                card.classIcon:Show()
                card.trinket:Show()
            end
        end
    end

    panel:SetWidth(PANEL_WIDTH)
    panel:SetHeight(math.max(28, topPad + visibleRows * (CARD_HEIGHT + CARD_GAP) + 3))
    panel:Show()
    SetPanelEditMode(isEdit)
end

EnsurePanel()
RefreshDiminishCategoryCatalog()
RefreshPanel()
_G.FirestormWaittnbleedArenaPanelRefresh = function()
    if RefreshPanel then pcall(RefreshPanel) end
end

local eventFrame = CreateFrame("Frame")
local panelEvents = {
    "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_ENTERING_BATTLEGROUND", "PLAYER_LEAVING_WORLD",
    "ZONE_CHANGED_NEW_AREA", "ARENA_PREP_OPPONENT_SPECIALIZATIONS", "ARENA_OPPONENT_UPDATE",
    "ARENA_COOLDOWNS_UPDATE", "ARENA_CROWD_CONTROL_SPELL_UPDATE",
    "UNIT_SPELL_DIMINISH_CATEGORY_STATE_UPDATED", "UNIT_AURA", "UNIT_NAME_UPDATE",
    "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_CHANNEL_STOP",
    "UNIT_SPELLCAST_INTERRUPTIBLE", "UNIT_SPELLCAST_NOT_INTERRUPTIBLE",
    "UNIT_HEALTH", "UNIT_HEALTH_FREQUENT", "UNIT_MAXHEALTH", "UNIT_FLAGS", "UNIT_FACTION",
    "PVP_MATCH_ACTIVE", "PVP_MATCH_STATE_CHANGED", "PVP_MATCH_COMPLETE", "PVP_MATCH_INACTIVE",
    "PLAYER_TARGET_CHANGED", "GROUP_ROSTER_UPDATE", "SPELLS_CHANGED", "LOADING_SCREEN_ENABLED",
}
for _, event in ipairs(panelEvents) do pcall(eventFrame.RegisterEvent, eventFrame, event) end
local function ScheduleArenaRefreshes()
    if C_Timer and type(C_Timer.After) == "function" then
        for _, delay in ipairs({ 0.05, 0.20, 0.45, 0.90, 1.50 }) do
            C_Timer.After(delay, function() pcall(RefreshPanel) end)
        end
    else
        pcall(RefreshPanel)
    end
end

eventFrame:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "PLAYER_LOGIN" or event == "SPELLS_CHANGED" then
        RefreshDiminishCategoryCatalog()
        ScheduleArenaRefreshes()
    elseif event == "UNIT_SPELL_DIMINISH_CATEGORY_STATE_UPDATED" then
        -- Arena-only native DR event. Its payload may be restricted; readable fields
        -- augment only this panel's state. Existing BG tracking does not consume it.
        OnNativeDiminishState(arg1, arg2)
    elseif event == "ARENA_CROWD_CONTROL_SPELL_UPDATE" then
        OnArenaTrinketSpellUpdate(arg1, arg2)
    elseif event == "UNIT_AURA" then
        HandleArenaUnitAura(arg1, arg2)
        RefreshPanel()
    elseif event:find("^UNIT_SPELLCAST_") then
        if type(arg1) == "string" and arg1:match("^arena[1-5]$") then RefreshPanel() end
    elseif event == "PVP_MATCH_ACTIVE" then
        arenaNativeDRState = {}
        arenaDRLedger = {}
        arenaDRAuraRecords = {}
        arenaTrinketSpellIDs = {}
        arenaMatchFinished = false
        for _, card in ipairs(cards) do ClearCardRuntime(card); card.boundGUID = nil; card.requestedCrowdControl = false end
        ScheduleArenaRefreshes()
    elseif event == "PVP_MATCH_STATE_CHANGED" or event == "ARENA_PREP_OPPONENT_SPECIALIZATIONS"
        or event == "ARENA_OPPONENT_UPDATE" or event == "PLAYER_ENTERING_BATTLEGROUND"
        or event == "ZONE_CHANGED_NEW_AREA" then
        -- Re-request the per-slot trinket spell identity when opponent data changes;
        -- the first request can race the server's initial arena-token publication.
        if event == "ARENA_PREP_OPPONENT_SPECIALIZATIONS" then
            arenaMatchFinished = false
            for _, card in ipairs(cards) do card.requestedCrowdControl = false end
        elseif event == "ARENA_OPPONENT_UPDATE" and type(arg1) == "string" then
            local changedIndex = tonumber(arg1:match("^arena([1-5])$"))
            if changedIndex and cards[changedIndex] then cards[changedIndex].requestedCrowdControl = false end
        end
        -- Midnight publishes opponent unit tokens after the match-state event. Retry
        -- discovery instead of requiring the first event to already have arena GUIDs.
        RefreshPanel()
        ScheduleArenaRefreshes()
    elseif event == "PLAYER_ENTERING_WORLD" then
        if not IsArenaContext() then
            arenaNativeDRState = {}
            arenaDRLedger = {}
            arenaDRAuraRecords = {}
            arenaTrinketSpellIDs = {}
            arenaMatchFinished = false
            for _, card in ipairs(cards) do ClearCardRuntime(card); card.boundGUID = nil; card.requestedCrowdControl = false end
        end
        ScheduleArenaRefreshes()
    elseif event == "PVP_MATCH_COMPLETE" or event == "PVP_MATCH_INACTIVE" then
        arenaNativeDRState = {}
        arenaDRLedger = {}
        arenaDRAuraRecords = {}
        arenaTrinketSpellIDs = {}
        arenaMatchFinished = true
        for _, card in ipairs(cards) do ClearCardRuntime(card); card.boundGUID = nil; card.requestedCrowdControl = false end
        RefreshPanel()
    elseif event == "PLAYER_LEAVING_WORLD" or event == "LOADING_SCREEN_ENABLED" then
        RefreshPanel()
        ScheduleArenaRefreshes()
    else
        -- Health, aura, target and identity changes refresh only the arena panel.
        RefreshPanel()
    end
end)

if C_Timer and type(C_Timer.NewTicker) == "function" then
    ticker = C_Timer.NewTicker(PANEL_TICK, function() pcall(RefreshPanel) end)
else
    local elapsed = 0
    eventFrame:SetScript("OnUpdate", function(_, delta)
        elapsed = elapsed + (delta or 0)
        if elapsed >= PANEL_TICK then elapsed = 0; pcall(RefreshPanel) end
    end)
end
end -- Independent arena-enemy panel


-- ============================================================================
-- Independent MY DR tracker (FirestormWaittnbleed 1.53.0)
-- Tracks PvP diminishing returns applied to the local player only. It owns its
-- aura ledger, category states, frame and events; it does not read or mutate the
-- existing BG tracker or the arena-opponent DR state.
-- ============================================================================
do
local ROOT = type(_G.FirestormWaittnbleed) == "table" and _G.FirestormWaittnbleed or {}
local UI_DB = type(ROOT.ui) == "table" and ROOT.ui or {}
ROOT.ui = UI_DB
UI_DB.positions = type(UI_DB.positions) == "table" and UI_DB.positions or {}

local SELF_DR_ORDER = { "root", "taunt", "stun", "knockback", "incapacitate", "disorient", "silence", "disarm" }
local SELF_DR_LABELS = {
    root = "Root", taunt = "Taunt", stun = "Stun", knockback = "Knockback",
    incapacitate = "Incapacitate", disorient = "Disorient", silence = "Silence", disarm = "Disarm",
}
local SELF_DR_ICONS = {
    root = 339, taunt = 355, stun = 853, knockback = 61391,
    incapacitate = 118, disorient = 33786, silence = 15487, disarm = 236077,
}
local SELF_DR_ENUM = {
    [0] = "root", [1] = "taunt", [2] = "stun", [3] = "knockback",
    [4] = "incapacitate", [5] = "disorient", [6] = "silence", [7] = "disarm",
}

local SELF_DR_HARD_EXCLUSIONS = {
    [703] = true, [256148] = true, [127797] = true, [200166] = true,
    [376080] = true, [46968] = true, [78675] = true, [115750] = true,
    [207684] = true, [452487] = true, [132469] = true, [395473] = true,
    [1265384] = true, [370965] = true, [102793] = true,
}
local SELF_DR_VERIFIED = {
    [1330] = "silence", [132168] = "stun", [81261] = "silence",
    [105421] = "disorient", [207685] = "disorient", [61391] = "knockback",
    [99] = "incapacitate", [377048] = "stun", [370970] = "root",
}

local SELF_DR_SPELLS = {
-- Disorient (fear, blind, cyclone, etc.)
    [207167] = "disorient", [207685] = "disorient", [33786] = "disorient",
    [360806] = "disorient", [1513] = "disorient", [31661] = "disorient",
    [353084] = "disorient", [202274] = "disorient", [105421] = "disorient",
    [10326] = "disorient", [205364] = "disorient", [605] = "disorient",
    [8122] = "disorient", [2094] = "disorient", [118699] = "disorient",
    [130616] = "disorient", [5484] = "disorient", [261589] = "disorient",
    [6358] = "disorient", [5246] = "disorient", [316593] = "disorient",
    [316595] = "disorient", [331866] = "disorient", [324263] = "disorient",
    [427773] = "disorient", -- Blind (applied aura ID in current 12.0.7 data.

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
    [203123] = "stun", [163505] = "stun",
    [5211] = "stun", [202244] = "stun", [325321] = "stun",
    [372245] = "stun", [408544] = "stun", [117526] = "stun",
    [357021] = "stun", [24394] = "stun", [389831] = "stun",
    [119381] = "stun", [458605] = "stun", [202346] = "stun",
    [853] = "stun", [255941] = "stun", [64044] = "stun",
    [200200] = "stun", [1833] = "stun", [408] = "stun", [1260833] = "stun",
    [118905] = "stun", [118345] = "stun", [305485] = "stun",
    [89766] = "stun", [171017] = "stun", [171018] = "stun",
    [30283] = "stun", [385954] = "stun", -- Shockwave is tracked by applied aura 132168, not cast-only alias 46968.
    [132168] = "stun", [145047] = "stun", [132169] = "stun",
    [105771] = "stun", -- Warbringer/Charge applied stun aura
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
    [157997] = "root", -- Ice Nova
    [370970] = "root", -- The Hunt

    -- Silence
    -- Rogue aura identities verified in the supplied BG capture: 1330 = Garrote - Silence;
    -- 703 = Garrote bleed only (not DR); 256148 = Iron Wire damage reduction (not DR).
    [47476] = "silence", [374776] = "silence", [204490] = "silence",
    [410065] = "silence", [202933] = "silence", [356727] = "silence",
    [354831] = "silence", [355596] = "silence", [217824] = "silence",
    [15487] = "silence", [1330] = "silence", [196364] = "silence",
    [81261] = "silence", -- Solar Beam applied silence aura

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
    [431620] = "knockback", [186387] = "knockback", -- Ursol's Vortex is tracked by applied aura 127797, not cast-only alias 102793.
    [236776] = "knockback", [236777] = "knockback", [462031] = "knockback",
    [157981] = "knockback", [51490] = "knockback", [368970] = "knockback",
    [357214] = "knockback",
}

local SELF_DR_RESET_DEFAULT = 16.5
local SELF_DR_KNOCKBACK_RESET_DEFAULT = 10.5
local ICON_SIZE, ICON_GAP = 34, 5
local PANEL_WIDTH = 8 * ICON_SIZE + 7 * ICON_GAP + 16
local PANEL_HEIGHT = 58
local DEFAULT_POSITION = { point = "CENTER", relativePoint = "CENTER", x = 0, y = -165 }
local GREEN = { 0.12, 0.88, 0.22, 1 }
local YELLOW = { 1.00, 0.82, 0.08, 1 }
local RED = { 0.96, 0.12, 0.12, 1 }
local UNKNOWN = { 0.58, 0.62, 0.68, 1 }

local function SafeField(object, key)
    if object == nil then return nil end
    local ok, value = pcall(function() return object[key] end)
    if ok then return value end
    return nil
end
local function SafeNumber(value)
    if value == nil then return nil end
    local ok, number = pcall(tonumber, value)
    if ok and type(number) == "number" then return number end
    return nil
end
local function SafeCall(fn, ...)
    if type(fn) ~= "function" then return false end
    return pcall(fn, ...)
end
local function Now()
    local ok, value = SafeCall(GetTime)
    return ok and SafeNumber(value) or 0
end
local function GetAuraSpellID(aura)
    return SafeNumber(SafeField(aura, "spellId") or SafeField(aura, "spellID"))
end
local function GetSelfDRCategories(spellID)
    spellID = SafeNumber(spellID)
    if not spellID or SELF_DR_HARD_EXCLUSIONS[spellID] then return nil end
    local verified = SELF_DR_VERIFIED[spellID]
    if verified then return { verified } end
    local value = SELF_DR_SPELLS[spellID]
    if type(value) == "string" then return { value } end
    if type(value) == "table" then return value end
    return nil
end
local function IsEnemyAuraSource(aura)
    -- The player's own spells and friendly-source effects must not advance the
    -- self DR ledger. isFromPlayerOrPlayerPet is deliberately not an exclusion:
    -- it can also be true for hostile player/pet casters. Prefer sourceUnit
    -- hostility when that token is available; otherwise use the harmful DR aura ID.
    local sourceUnit = SafeField(aura, "sourceUnit")
    if type(sourceUnit) == "string" and sourceUnit ~= "" then
        local isPlayer = false
        if type(UnitIsUnit) == "function" then
            local ok, same = SafeCall(UnitIsUnit, sourceUnit, "player")
            isPlayer = ok and same == true
        end
        if isPlayer or sourceUnit == "player" or sourceUnit == "pet" or sourceUnit == "vehicle" then
            return false
        end
        local sourceExists = false
        if type(UnitExists) == "function" then
            local ok, exists = SafeCall(UnitExists, sourceUnit)
            sourceExists = ok and exists == true
        end
        if type(UnitIsEnemy) == "function" then
            local ok, enemy = SafeCall(UnitIsEnemy, "player", sourceUnit)
            if ok and enemy == true then return true end
            if ok and enemy == false and sourceExists then return false end
        end
        if type(UnitIsFriend) == "function" then
            local ok, friend = SafeCall(UnitIsFriend, "player", sourceUnit)
            if ok and friend == true then return false end
        end
    end
    return true
end
local function GetSourceGUID(aura)
    local sourceUnit = SafeField(aura, "sourceUnit")
    if type(sourceUnit) == "string" and type(UnitGUID) == "function" then
        local ok, guid = SafeCall(UnitGUID, sourceUnit)
        if ok and type(guid) == "string" and guid ~= "" then return guid end
    end
    return nil
end
local function GetAuraIdentity(aura, spellID, now)
    local auraID = SafeField(aura, "auraInstanceID") or SafeField(aura, "auraID")
    local sourceGUID = GetSourceGUID(aura)
    local duration = SafeNumber(SafeField(aura, "duration"))
    local expiration = SafeNumber(SafeField(aura, "expirationTime"))
    if auraID ~= nil then
        return "ID:" .. tostring(auraID), auraID, sourceGUID, duration, expiration
    end
    if expiration and duration and duration > 0 then
        local appliedAt = expiration - duration
        return "APP:" .. tostring(spellID) .. ":" .. tostring(sourceGUID or "?") .. ":" .. tostring(math.floor(appliedAt * 10 + 0.5)),
            nil, sourceGUID, duration, expiration
    end
    return "SPELL:" .. tostring(spellID) .. ":" .. tostring(sourceGUID or "?"),
        nil, sourceGUID, duration, expiration
end
local function GetResetWindow(category)
    local configured
    if category == "knockback" then
        configured = SafeNumber(ROOT.tracker and ROOT.tracker.knockbackResetSeconds)
    else
        configured = SafeNumber(ROOT.tracker and ROOT.tracker.drResetSeconds)
    end
    if configured and configured >= 5 and configured <= 60 then return configured end
    return category == "knockback" and SELF_DR_KNOCKBACK_RESET_DEFAULT or SELF_DR_RESET_DEFAULT
end

local states, activeRecords = {}, {}
for _, category in ipairs(SELF_DR_ORDER) do
    states[category] = {
        count = 0, known = true, active = {}, activeCount = 0,
        resetAt = nil, nativeResetAt = nil,
        immuneLocked = false, immuneDeadline = nil,
    }
end
local function CountActive(state)
    local total = 0
    for _ in pairs(state.active) do total = total + 1 end
    state.activeCount = total
    return total
end
local function ResetIfExpired(state, category, now)
    -- Once the second application has been observed, the category is immune and
    -- its reset clock must run to completion. No later aura/native event may
    -- postpone this deadline. Only this expiry path unlocks the category again.
    local deadline = state.immuneDeadline or state.nativeResetAt or state.resetAt
    if state.activeCount == 0 and deadline and now >= deadline then
        state.count = 0
        state.known = true
        state.resetAt = nil
        state.nativeResetAt = nil
        state.nativeCount = nil
        state.immuneLocked = false
        state.immuneDeadline = nil
    end
end
local function RemoveRecord(key, now)
    local record = activeRecords[key]
    if not record then return false end
    activeRecords[key] = nil
    now = now or Now()
    for _, category in ipairs(record.categories) do
        local state = states[category]
        if state then
            state.active[key] = nil
            if CountActive(state) == 0 then
                local endedAt = record.expirationTime and record.expirationTime > 0
                    and math.min(record.expirationTime, now) or now
                if state.immuneLocked then
                    -- Start the immune reset only when the second application
                    -- has ended. Preserve the first established deadline so a
                    -- later aura/event cannot restart or extend the red timer.
                    if not state.immuneDeadline then
                        state.immuneDeadline = endedAt + GetResetWindow(category)
                    end
                    state.resetAt = state.immuneDeadline
                    state.nativeResetAt = nil
                else
                    state.resetAt = endedAt + GetResetWindow(category)
                    state.nativeResetAt = nil
                end
            end
        end
    end
    return true
end
local function AddRecord(aura, fromSnapshot)
    if type(aura) ~= "table" then return false end
    local isHarmful = SafeField(aura, "isHarmful")
    if isHarmful == false or not IsEnemyAuraSource(aura) then return false end
    local spellID = GetAuraSpellID(aura)
    local categories = spellID and GetSelfDRCategories(spellID)
    if not categories then return false end
    local now = Now()
    local key, auraID, sourceGUID, duration, expiration = GetAuraIdentity(aura, spellID, now)
    if activeRecords[key] then
        local existing = activeRecords[key]
        existing.duration = duration or existing.duration
        existing.expirationTime = expiration or existing.expirationTime
        return false
    end

    -- A spell can map to more than one DR category. Keep only the categories
    -- that are still accepting applications; a red/immune category is omitted
    -- from this aura record entirely, so its removal cannot touch that timer.
    local acceptedCategories = {}
    for _, category in ipairs(categories) do
        local state = states[category]
        if state then
            ResetIfExpired(state, category, now)
            local knownCount = math.max(state.count or 0, state.nativeCount or 0)

            if not state.immuneLocked and knownCount < 2 then
                acceptedCategories[#acceptedCategories + 1] = category
                if fromSnapshot then
                    if knownCount == 0 and state.resetAt == nil and state.nativeResetAt == nil then
                        state.known = false -- Active when the module first observed the player.
                    end
                else
                    -- Carry a count provided by the native tracker forward before
                    -- dropping that optional field, then cap the custom PvP stage
                    -- at two applications: green -> yellow -> red/immune.
                    if state.known then
                        local previousCount = math.max(state.count or 0, state.nativeCount or 0)
                        state.count = math.min(2, previousCount + 1)
                    end
                    state.nativeCount = nil
                    if state.known and state.count >= 2 then
                        state.count = 2
                        state.immuneLocked = true
                        state.immuneDeadline = nil
                        state.resetAt = nil
                        state.nativeResetAt = nil
                    end
                end

                state.active[key] = true
                CountActive(state)
                state.resetAt = nil
                state.nativeResetAt = nil
            end
        end
    end

    if #acceptedCategories == 0 then
        -- The category is already red/immune. Ignore this application entirely;
        -- in particular, do not register a removable aura that could restart the
        -- immune countdown when it disappears.
        return false
    end
    activeRecords[key] = {
        key = key, auraID = auraID, spellID = spellID, sourceGUID = sourceGUID,
        duration = duration, expirationTime = expiration, categories = acceptedCategories,
    }
    return true
end
local function GetAuraFromItem(item, unit, auraID)
    if type(item) == "table" then
        local data = SafeField(item, "data")
        if type(data) == "table" and GetAuraSpellID(data) then return data end
        if GetAuraSpellID(item) then return item end
        local previous = SafeField(item, "previousAura")
        if type(previous) == "table" and GetAuraSpellID(previous) then return previous end
        auraID = SafeField(item, "auraInstanceID") or SafeField(item, "auraID") or auraID
    end
    if auraID ~= nil and C_UnitAuras and type(C_UnitAuras.GetAuraDataByAuraInstanceID) == "function" then
        local ok, aura = SafeCall(C_UnitAuras.GetAuraDataByAuraInstanceID, unit or "player", auraID)
        if ok and type(aura) == "table" then return aura end
    end
    return nil
end
local function RemoveByAuraID(auraID, now)
    if auraID == nil then return false end
    local keys = {}
    for key, record in pairs(activeRecords) do
        if record.auraID == auraID then keys[#keys + 1] = key end
    end
    local removed = false
    for _, key in ipairs(keys) do removed = RemoveRecord(key, now) or removed end
    return removed
end
local function ScanPlayerAuras()
    if not C_UnitAuras or type(C_UnitAuras.GetAuraDataByIndex) ~= "function" then return false end
    local seen = {}
    local now = Now()
    for index = 1, 80 do
        local ok, aura = SafeCall(C_UnitAuras.GetAuraDataByIndex, "player", index, "HARMFUL")
        if not ok or aura == nil then break end
        local spellID = GetAuraSpellID(aura)
        if spellID and GetSelfDRCategories(spellID) and IsEnemyAuraSource(aura) then
            local key = GetAuraIdentity(aura, spellID, now)
            seen[key] = true
            AddRecord(aura, true) -- Snapshot only establishes an unknown baseline; it never increments.
        end
    end
    local stale = {}
    for key in pairs(activeRecords) do if not seen[key] then stale[#stale + 1] = key end end
    for _, key in ipairs(stale) do RemoveRecord(key, now) end
    return true
end
local function HandlePlayerAuraUpdate(updateInfo)
    if type(updateInfo) ~= "table" then ScanPlayerAuras(); return end
    if SafeField(updateInfo, "isFullUpdate") == true or SafeField(updateInfo, "full") == true
        or SafeField(updateInfo, "payloadReadError") == true then
        ScanPlayerAuras()
        return
    end
    local added = SafeField(updateInfo, "addedAuras") or SafeField(updateInfo, "added")
    local updated = SafeField(updateInfo, "updatedAuraInstanceIDs") or SafeField(updateInfo, "updated") or SafeField(updateInfo, "updatedIDs")
    local removed = SafeField(updateInfo, "removedAuraInstanceIDs") or SafeField(updateInfo, "removed") or SafeField(updateInfo, "removedIDs")
    local needsScan = false
    if type(added) == "table" then
        for _, item in ipairs(added) do
            local aura = GetAuraFromItem(item, "player")
            if aura then AddRecord(aura, false) else needsScan = true end
        end
    end
    if type(updated) == "table" then
        for _, item in ipairs(updated) do
            local auraID = type(item) == "table" and (SafeField(item, "auraInstanceID") or SafeField(item, "auraID")) or item
            local aura = GetAuraFromItem(item, "player", auraID)
            if aura then AddRecord(aura, true) else needsScan = true end
        end
    end
    if type(removed) == "table" then
        for _, item in ipairs(removed) do
            local auraID = type(item) == "table" and (SafeField(item, "auraInstanceID") or SafeField(item, "auraID")) or item
            if not RemoveByAuraID(auraID) then needsScan = true end
        end
    end
    if needsScan then ScanPlayerAuras() end
end

local function CategoryFromNativeEvent(trackerInfo)
    local value = SafeNumber(SafeField(trackerInfo, "category"))
    if value ~= nil then return SELF_DR_ENUM[value] end
    local name = SafeField(trackerInfo, "name")
    if type(name) == "string" then
        local normalized = name:lower():gsub("[^%a]", "")
        for _, category in ipairs(SELF_DR_ORDER) do
            if normalized == category or (category == "knockback" and normalized == "aoeknockback") then return category end
        end
    end
    return nil
end
local function IsPlayerTarget(unitTarget)
    if unitTarget == "player" then return true end
    if type(unitTarget) ~= "string" then return false end
    local playerGUID
    if type(UnitGUID) == "function" then
        local ok, guid = SafeCall(UnitGUID, "player")
        if ok and type(guid) == "string" then playerGUID = guid end
    end
    if playerGUID and unitTarget == playerGUID then return true end
    if type(UnitGUID) == "function" then
        local ok, guid = SafeCall(UnitGUID, unitTarget)
        return ok and playerGUID ~= nil and guid == playerGUID
    end
    return false
end
local function HandleNativeDRState(unitTarget, trackerInfo)
    if not IsPlayerTarget(unitTarget) or type(trackerInfo) ~= "table" then return end
    local category = CategoryFromNativeEvent(trackerInfo)
    if not category then return end
    local state = states[category]

    -- Once red/immune is reached, later native state notifications must not
    -- restart the clock or change the capped application stage. The reset timer
    -- is finalized from the second aura's end (or the first valid native expiry).
    if state.immuneLocked then return end

    local showCountdown = SafeField(trackerInfo, "showCountdown") == true
    local startAt = SafeNumber(SafeField(trackerInfo, "startTime"))
    local duration = SafeNumber(SafeField(trackerInfo, "duration"))
    local eventDeadline
    if showCountdown and startAt and duration and duration > 0 then
        eventDeadline = startAt + duration
        state.nativeResetAt = eventDeadline
        if state.count == 0 and state.nativeCount == nil then
            state.known = false -- Native countdown without a matching aura delta: do not guess its stage.
        end
    else
        state.nativeResetAt = nil
    end

    -- Some Firestorm builds expose extra count fields beyond the public tracker
    -- payload. Clamp and merge them with observed aura additions, never allowing
    -- the displayed custom PvP stage to exceed the second (immune) application.
    local count = SafeNumber(SafeField(trackerInfo, "applications"))
        or SafeNumber(SafeField(trackerInfo, "drLevel"))
        or SafeNumber(SafeField(trackerInfo, "level"))
    if count ~= nil then
        local observed = math.min(2, math.max(state.count or 0, math.max(0, count)))
        state.count = observed
        state.nativeCount = observed
        state.known = true
        if observed >= 2 then
            state.count = 2
            state.immuneLocked = true
            -- Accept a native reset deadline only if no CC aura is active. If the
            -- second aura is still active, RemoveRecord starts the clock later.
            if state.activeCount == 0 then
                state.immuneDeadline = eventDeadline or state.nativeResetAt or (Now() + GetResetWindow(category))
                state.resetAt = state.immuneDeadline
            else
                state.immuneDeadline = nil
                state.resetAt = nil
            end
            state.nativeResetAt = nil
        end
    end
end

-- UI: all eight category icons are permanently present; only their border and
-- countdown/stage overlay change as the local player's DR state changes.
local panel = CreateFrame("Frame", "FirestormWaittnbleedSelfDRFrame", UIParent)
panel:SetSize(PANEL_WIDTH, PANEL_HEIGHT)
panel:SetFrameStrata("HIGH")
panel:SetFrameLevel(30)
panel:SetMovable(true)
panel:EnableMouse(true)
panel:RegisterForDrag("LeftButton")
panel:SetClampedToScreen(true)
local bg = panel:CreateTexture(nil, "BACKGROUND")
bg:SetAllPoints(panel)
bg:SetColorTexture(0.012, 0.018, 0.028, 0.94)
local edgeColor = { 0.22, 0.30, 0.40, 0.95 }
local function MakeEdge(point, relativePoint, x, y, width, height)
    local edge = panel:CreateTexture(nil, "BORDER")
    edge:SetPoint(point, panel, relativePoint, x, y)
    if width then edge:SetWidth(width) end
    if height then edge:SetHeight(height) end
    edge:SetColorTexture(edgeColor[1], edgeColor[2], edgeColor[3], edgeColor[4])
end
MakeEdge("TOPLEFT", "TOPLEFT", 0, 0, nil, 1)
MakeEdge("BOTTOMLEFT", "BOTTOMLEFT", 0, 0, nil, 1)
MakeEdge("TOPLEFT", "TOPLEFT", 0, 0, 1, nil)
MakeEdge("TOPRIGHT", "TOPRIGHT", 0, 0, 1, nil)
local header = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
header:SetPoint("TOPLEFT", panel, "TOPLEFT", 7, -3)
header:SetText("MY DR")
header:SetTextColor(0.72, 0.82, 0.94, 1)
local icons = {}
local function GetCategoryTexture(spellID)
    if C_Spell and type(C_Spell.GetSpellTexture) == "function" then
        local ok, texture = SafeCall(C_Spell.GetSpellTexture, spellID)
        if ok and texture ~= nil then return texture end
    end
    if type(GetSpellTexture) == "function" then
        local ok, texture = SafeCall(GetSpellTexture, spellID)
        if ok and texture ~= nil then return texture end
    end
    if type(GetSpellInfo) == "function" then
        local ok, _, _, texture = SafeCall(GetSpellInfo, spellID)
        if ok and texture ~= nil then return texture end
    end
    return "Interface\\Icons\\INV_Misc_QuestionMark"
end
local function GetSharedSelfDRCategoryTexture(category)
    local fallback = GetCategoryTexture(SELF_DR_ICONS[category])
    local bridge = _G.FirestormWaittnbleedTrackerBridge
    if bridge and type(bridge.GetDRCategoryIcon) == "function" then
        local ok, texture = pcall(bridge.GetDRCategoryIcon, category, fallback, false)
        if ok and texture ~= nil then return texture end
    end
    return fallback
end

local function SetBorder(icon, color)
    for _, edge in ipairs(icon.edges) do edge:SetColorTexture(color[1], color[2], color[3], color[4]) end
end
for index, category in ipairs(SELF_DR_ORDER) do
    local icon = CreateFrame("Frame", nil, panel)
    icon:SetSize(ICON_SIZE, ICON_SIZE)
    icon:SetPoint("TOPLEFT", panel, "TOPLEFT", 8 + (index - 1) * (ICON_SIZE + ICON_GAP), -17)
    icon:EnableMouse(true)
    icon.texture = icon:CreateTexture(nil, "ARTWORK")
    icon.texture:SetAllPoints(icon)
    icon._fwCategoryTexture = GetSharedSelfDRCategoryTexture(category)
    icon.texture:SetTexture(icon._fwCategoryTexture)
    icon.texture:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    -- Four full-length rectangular edges form a true square border around the
    -- icon. The previous implementation anchored each tiny texture at only one
    -- corner, so those 2px textures rendered as small corner marks instead of a
    -- visible frame. Keep the border inside the icon bounds so neighboring icons
    -- retain their existing 5px spacing.
    icon.edges = {}
    local thickness = 5
    local function CreateBorderEdge()
        local texture = icon:CreateTexture(nil, "OVERLAY")
        if type(texture.SetDrawLayer) == "function" then
            pcall(texture.SetDrawLayer, texture, "OVERLAY", 5)
        end
        icon.edges[#icon.edges + 1] = texture
        return texture
    end

    local topEdge = CreateBorderEdge()
    topEdge:SetPoint("TOPLEFT", icon, "TOPLEFT", 0, 0)
    topEdge:SetPoint("TOPRIGHT", icon, "TOPRIGHT", 0, 0)
    topEdge:SetHeight(thickness)

    local bottomEdge = CreateBorderEdge()
    bottomEdge:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", 0, 0)
    bottomEdge:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 0, 0)
    bottomEdge:SetHeight(thickness)

    local leftEdge = CreateBorderEdge()
    leftEdge:SetPoint("TOPLEFT", icon, "TOPLEFT", 0, 0)
    leftEdge:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", 0, 0)
    leftEdge:SetWidth(thickness)

    local rightEdge = CreateBorderEdge()
    rightEdge:SetPoint("TOPRIGHT", icon, "TOPRIGHT", 0, 0)
    rightEdge:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 0, 0)
    rightEdge:SetWidth(thickness)
    icon.timer = icon:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    icon.timer:SetPoint("CENTER", icon, "CENTER", 0, 0)
    icon.timer:SetTextColor(1, 1, 1, 1)
    icon.timer:SetShadowColor(0, 0, 0, 1)
    icon.timer:SetShadowOffset(1, -1)
    if icon.timer.SetFont then
        local ok, path = SafeCall(icon.timer.GetFont, icon.timer)
        if ok and path then pcall(icon.timer.SetFont, icon.timer, path, 14, "THICKOUTLINE") end
    end
    icon.stage = icon:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    icon.stage:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 1, -1)
    icon.stage:SetTextColor(1, 1, 1, 1)
    icon.stage:SetShadowColor(0, 0, 0, 1)
    icon.stage:SetShadowOffset(1, -1)
    icon.category = category
    icon:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        local state = states[self.category]
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(SELF_DR_LABELS[self.category] .. " DR", 1, 1, 1)
        if state.known then
            GameTooltip:AddLine("Applications observed: " .. tostring(state.nativeCount or state.count or 0), 0.85, 0.85, 0.85)
        else
            GameTooltip:AddLine("DR stage unknown (effect was already active when tracking began)", 1, 0.75, 0.25, true)
        end
        if state.activeCount > 0 then
            GameTooltip:AddLine("CC currently active", 1, 0.55, 0.35)
        else
            local untilTime = state.nativeResetAt or state.resetAt
            local remaining = untilTime and math.max(0, untilTime - Now()) or nil
            if remaining and remaining > 0 then
                GameTooltip:AddLine("DR resets in " .. tostring(math.ceil(remaining)) .. "s", 1, 0.82, 0.20)
            elseif (state.nativeCount or state.count or 0) > 0 then
                GameTooltip:AddLine("DR stage retained; reset timer not currently reported", 0.85, 0.85, 0.85)
            else
                GameTooltip:AddLine("No DR applications observed", 0.25, 1, 0.35)
            end
        end
        GameTooltip:Show()
    end)
    icon:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    icons[category] = icon
    SetBorder(icon, GREEN)
end

local function ApplyPosition()
    local position = UI_DB.positions and UI_DB.positions.myDRFrame
    panel:ClearAllPoints()
    if type(position) == "table" then
        panel:SetPoint(position.point or "CENTER", UIParent, position.relativePoint or "CENTER",
            SafeNumber(position.x) or 0, SafeNumber(position.y) or 0)
    else
        panel:SetPoint(DEFAULT_POSITION.point, UIParent, DEFAULT_POSITION.relativePoint,
            DEFAULT_POSITION.x, DEFAULT_POSITION.y)
    end
end
local function PositionSignature()
    local position = UI_DB.positions and UI_DB.positions.myDRFrame
    if type(position) ~= "table" then return "DEFAULT" end
    return table.concat({ tostring(position.point), tostring(position.relativePoint),
        tostring(position.x), tostring(position.y) }, "|")
end
local lastPositionSignature = nil
ApplyPosition()
lastPositionSignature = PositionSignature()
local function StartSelfDRDrag()
    if UI_DB.editMode == true then panel:StartMoving() end
end
local function StopSelfDRDrag()
    panel:StopMovingOrSizing()
    local x, y = panel:GetCenter()
    local ux, uy = UIParent:GetCenter()
    if x and y and ux and uy then
        UI_DB.positions = type(UI_DB.positions) == "table" and UI_DB.positions or {}
        UI_DB.positions.myDRFrame = { point = "CENTER", relativePoint = "CENTER", x = x - ux, y = y - uy }
        lastPositionSignature = PositionSignature()
    end
end
panel:SetScript("OnDragStart", StartSelfDRDrag)
panel:SetScript("OnDragStop", StopSelfDRDrag)
for _, icon in pairs(icons) do
    icon:RegisterForDrag("LeftButton")
    icon:SetScript("OnDragStart", StartSelfDRDrag)
    icon:SetScript("OnDragStop", StopSelfDRDrag)
end

local function ResetSession()
    activeRecords = {}
    for _, category in ipairs(SELF_DR_ORDER) do
        states[category] = {
            count = 0, known = true, active = {}, activeCount = 0,
            resetAt = nil, nativeResetAt = nil,
            immuneLocked = false, immuneDeadline = nil,
        }
    end
end
local sessionActive = false
local function StartSession()
    if sessionActive then return end
    sessionActive = true
    ResetSession()
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(0.25, ScanPlayerAuras)
    else
        ScanPlayerAuras()
    end
end
local function EndSession()
    sessionActive = false
    ResetSession()
end

local events = CreateFrame("Frame")
for _, event in ipairs({
    "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_ENTERING_BATTLEGROUND", "PLAYER_LEAVING_WORLD",
    "PVP_MATCH_ACTIVE", "PVP_MATCH_COMPLETE", "PVP_MATCH_INACTIVE", "UNIT_AURA",
    "UNIT_SPELL_DIMINISH_CATEGORY_STATE_UPDATED", "ZONE_CHANGED_NEW_AREA",
}) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "UNIT_AURA" then
        if arg1 == "player" then HandlePlayerAuraUpdate(arg2) end
    elseif event == "UNIT_SPELL_DIMINISH_CATEGORY_STATE_UPDATED" then
        HandleNativeDRState(arg1, arg2)
    elseif event == "PLAYER_ENTERING_BATTLEGROUND" or event == "PVP_MATCH_ACTIVE" then
        StartSession()
    elseif event == "PVP_MATCH_COMPLETE" or event == "PVP_MATCH_INACTIVE" then
        EndSession()
    elseif event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
        if ScanPlayerAuras then
            if C_Timer and type(C_Timer.After) == "function" then C_Timer.After(0.25, ScanPlayerAuras) else ScanPlayerAuras() end
        end
    elseif event == "PLAYER_LEAVING_WORLD" then
        -- Keep observed DR history across transient world/loading transitions; only
        -- clear unit-bound auras if a later scan proves the debuffs have gone.
        ScanPlayerAuras()
    end
end)

-- Hide MY DR from view while the map is open without calling Hide(): this
-- preserves OnUpdate so expired DR resets are processed at their normal time.
panel._fwMapHidden = nil
panel._fwSetMapHidden = function(hidden)
    hidden = hidden == true
    panel._fwMapHidden = hidden
    panel:SetAlpha(hidden and 0 or 1)
    panel:EnableMouse(not hidden)
    for _, icon in pairs(icons) do
        icon:EnableMouse(not hidden)
    end
end

local elapsed = 0
panel:SetScript("OnUpdate", function(self, delta)
    -- Also cover initialization/reload while the world map is already open.
    local mapHidden = _G.FirestormWaittnbleedUIRuntime
        and _G.FirestormWaittnbleedUIRuntime.mapOpen == true or false
    if self._fwMapHidden ~= mapHidden then
        self._fwSetMapHidden(mapHidden)
    end
    local now = Now()
    elapsed = elapsed + (delta or 0)
    if elapsed >= 0.08 then
        elapsed = 0
        local signature = PositionSignature()
        if signature ~= lastPositionSignature then
            ApplyPosition()
            lastPositionSignature = signature
        end
        local editing = UI_DB.editMode == true
        if editing then
            header:SetText("MY DR  •  DRAG TO MOVE")
            header:SetTextColor(1, 0.82, 0.25, 1)
            self:SetFrameStrata("DIALOG")
        else
            header:SetText("MY DR")
            header:SetTextColor(0.72, 0.82, 0.94, 1)
            self:SetFrameStrata("HIGH")
        end
        self:Show()
        for _, category in ipairs(SELF_DR_ORDER) do
            local state, icon = states[category], icons[category]
            local categoryTexture = GetSharedSelfDRCategoryTexture(category)
            if categoryTexture ~= nil and icon._fwCategoryTexture ~= categoryTexture then
                icon.texture:SetTexture(categoryTexture)
                icon._fwCategoryTexture = categoryTexture
            end
            ResetIfExpired(state, category, now)
            local count = state.nativeCount ~= nil and state.nativeCount or state.count or 0
            local deadline = state.nativeResetAt or state.resetAt
            local remaining = deadline and math.max(0, deadline - now) or nil
            local color = state.known and (count >= 2 and RED or (count == 1 and YELLOW or GREEN)) or UNKNOWN
            SetBorder(icon, color)
            if remaining and remaining > 0 and state.activeCount == 0 then
                icon.timer:SetText(tostring(math.ceil(remaining)))
            else
                icon.timer:SetText("")
            end
            if not state.known then
                icon.stage:SetText("?")
            elseif count > 0 then
                icon.stage:SetText(tostring(math.min(9, count)))
            else
                icon.stage:SetText("")
            end
        end
    end
end)

-- Initial scan occurs after SavedVariables and the player unit token are ready.
if C_Timer and type(C_Timer.After) == "function" then C_Timer.After(0.35, ScanPlayerAuras) else ScanPlayerAuras() end
_G.FirestormWaittnbleedSelfDRFrame = panel
_G.FirestormWaittnbleedSelfDRReset = ResetSession
end -- Independent self-DR tracker
