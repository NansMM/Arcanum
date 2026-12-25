-- Arcanum — core: namespace, events, settings, careful reading of "secret" values.
--
-- WoW Forever applies Midnight's addon rules: in combat, the game makes most data "secret"
-- (auras, cooldowns, mana). An addon can display them in a widget, but can neither
-- compare them nor compute with them. So Arcanum never reads a value without checking that it is readable.
local ADDON, ns = ...

ns.L = setmetatable({}, { __index = function(_, key) return key end })

local GetMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
ns.VERSION = (GetMeta and GetMeta(ADDON, "Version")) or "2.5.0"

local pcall, type, pairs, ipairs = pcall, type, pairs, ipairs

-- ------------------------------------------------------------------ errors
local function report(err)
  ns.errorCount = (ns.errorCount or 0) + 1
  ns.lastError = tostring(err)
  local handler = geterrorhandler and geterrorhandler()
  if handler then handler(err) else print(err) end
end
ns.Report = report

-- ------------------------------------------------------------------ secret values
local S = {}
ns.Secret = S

function S.Is(v)
  return issecretvalue ~= nil and issecretvalue(v) == true
end

function S.IsTable(t)
  return issecrettable ~= nil and issecrettable(t) == true
end

-- The value if it is readable, otherwise nil.
function S.Plain(v)
  if S.Is(v) or v == nil then return nil end   -- order matters: comparing a secret raises an error
  return v
end

-- A readable number, otherwise nil.
function S.Num(v)
  if S.Is(v) or type(v) ~= "number" then return nil end
  return v
end

-- Protected call: guarded functions raise an error or return nothing when the data is secret.
function S.Call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d = pcall(fn, ...)
  if not ok then return nil end
  return a, b, c, d
end

-- Does the game have the secret values system?
S.RESTRICTED = issecretvalue ~= nil

-- ------------------------------------------------------------------ events
local eventFrame = CreateFrame("Frame")
local handlers = {}

-- Returns false if the event does not exist in this client (registering it would raise an error).
function ns:RegisterEvent(event, fn)
  local list = handlers[event]
  if not list then
    if not pcall(eventFrame.RegisterEvent, eventFrame, event) then return false end
    list = {}
    handlers[event] = list
  end
  list[#list + 1] = fn
  return true
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if not list then return end
  for i = 1, #list do
    local ok, err = pcall(list[i], event, ...)
    if not ok then report(err) end
  end
end)

-- Event limited to one unit (avoids being woken up by the auras of the whole raid).
function ns:RegisterUnitEvent(event, unit, fn)
  local f = CreateFrame("Frame")
  if not (f.RegisterUnitEvent and pcall(f.RegisterUnitEvent, f, event, unit)) then
    return ns:RegisterEvent(event, fn)
  end
  f:SetScript("OnEvent", function(_, ev, ...)
    local ok, err = pcall(fn, ev, ...)
    if not ok then report(err) end
  end)
  return true
end

-- ------------------------------------------------------------------ internal bus
local listeners = {}

function ns:On(message, fn)
  local list = listeners[message]
  if not list then list = {}; listeners[message] = list end
  list[#list + 1] = fn
end

function ns:Fire(message, ...)
  local list = listeners[message]
  if not list then return end
  for i = 1, #list do
    local ok, err = pcall(list[i], ...)
    if not ok then report(err) end
  end
end

-- ------------------------------------------------------------------ settings
ns.DEFAULTS = {
  enabled = true,
  locked = true,
  scale = 1.0,
  point = { "CENTER", "CENTER", 0, 0 },      -- anchor, screen anchor, x, y: the HUD is centered on the character
  spread = 150,           -- spread: distance between the character and the zones (procs, charges, reminders)
  sound = true,           -- the sounds, all of them
  soundKit = {},          -- sounds chosen in place of the original ones: [clear|barrage|heat] = ID, "voice" or "none"
  -- Each zone of the HUD has its own settings. show: shown at all; form: "arc" (the rune arc is the timer),
  -- "icon" (the spell's icon) or "both"; wave: light wave when it arrives; size: 1 = the size of the HUD.
  zones = {
    clear = { show = true, form = "arc", wave = true, size = 1 },      -- Clearcasting, on the left
    barrage = { show = true, form = "arc", wave = true, size = 1 },    -- Missile Barrage, on the right
    heat = { show = true, form = "arc", wave = true, size = 1 },       -- Heating Up, below the character
    charges = { show = true, bar = true, size = 1 },                   -- Arcane Blast charges, above; bar: their 18 seconds
    buffs = { pom = true, eureka = true, power = true, wave = true, size = 1 },   -- active buffs, above the charges
    remind = { intellect = true, armor = true, water = true, food = true, gem = true, size = 1 },   -- before combat
  },
}
ns.FORMS = { "arc", "both", "icon" }

-- Settings from previous versions, which no longer exist (next-spell advice, burst, old decorations; since 2.5,
-- what is shown is set zone by zone).
local RETIRED = { "wrathStacks", "thrifty", "spin", "showNext", "showMana", "showCooldowns", "soonSeconds", "chargeArt",
  "burstRemind", "showIdle", "idleAlpha", "fillerRank", "burstOne", "cutForClear", "openWrath", "adviseBurst", "anticipate", "targetStacks",
  "decor", "flash", "showCharges", "showHeat", "showProcs", "showReminders" }

-- What the addon learns in game when data is readable (out of combat): real durations and costs.
local LEARN_DEFAULTS = {
  dur = {},        -- [aura key] = duration in seconds
  abRef = nil,     -- cost of Arcane Blast with no charge, relative to that of Frostbolt
  abStep = nil,    -- extra cost per charge, relative to that base (1.75 = +175%)
  costTracks = false,  -- does the cost really follow the charges? (checked once out of combat)
  pyroRef = nil,   -- cast time of Pyroblast with no Heating Up stack, relative to a reference spell
  pyroRefKey = nil,  -- which reference spell pyroRef was measured against
  pyroStep = nil,  -- cast time reduction per Heating Up stack (0.25 = -25%)
  castTracks = false,  -- does Pyroblast's cast time follow Heating Up stacks? (checked once out of combat)
}

local function copyDefaults(dst, src)
  for k, v in pairs(src) do
    if dst[k] == nil then
      if type(v) == "table" then
        local t = {}
        copyDefaults(t, v)
        dst[k] = t
      else
        dst[k] = v
      end
    end
  end
end

-- Zone settings: missing ones filled in, unreadable ones put back to their default.
local function checkZones(db)
  if type(db.zones) ~= "table" then db.zones = {} end
  for key, def in pairs(ns.DEFAULTS.zones) do
    if type(db.zones[key]) ~= "table" then db.zones[key] = {} end
    local z = db.zones[key]
    copyDefaults(z, def)
    if type(z.size) ~= "number" or z.size < 0.6 or z.size > 1.8 then z.size = 1 end
    if def.form and z.form ~= "arc" and z.form ~= "both" and z.form ~= "icon" then z.form = def.form end
  end
end

-- 2.5: from settings for the whole HUD to settings per zone. What was hidden stays hidden. A player who had
-- hidden the rune arcs keeps the icons.
local function splitZones(db)
  local z = db.zones
  if db.decor == false or db.decor == "aucun" then   -- ("aucun", none: the decoration's name before 1.4)
    z.clear.form, z.barrage.form, z.heat.form = "icon", "icon", "icon"
  end
  if db.flash == false then
    z.clear.wave, z.barrage.wave, z.heat.wave, z.buffs.wave = false, false, false, false
  end
  if db.showCharges == false then z.charges.show = false end
  if db.showHeat == false then z.heat.show = false end
  if db.showProcs == false then
    z.clear.show, z.barrage.show = false, false
    z.buffs.pom, z.buffs.eureka, z.buffs.power = false, false, false
  end
  if db.showReminders == false then
    for key, v in pairs(z.remind) do
      if v == true then z.remind[key] = false end
    end
  end
end

function ns.InitDB()
  if type(ArcanumDB) ~= "table" then ArcanumDB = {} end
  local db = ArcanumDB
  checkZones(db)
  copyDefaults(db, ns.DEFAULTS)
  if type(db.learn) ~= "table" then db.learn = {} end
  copyDefaults(db.learn, LEARN_DEFAULTS)
  if type(db.point) ~= "table" or #db.point < 4 then db.point = { "CENTER", "CENTER", 0, 0 } end
  local saved = db.version or 1   -- version of the saved settings, before upgrade
  if saved < 10 then splitZones(db) end
  for _, key in ipairs(RETIRED) do db[key] = nil end
  db.learn.cd = nil
  if type(db.learn.dur) == "table" then db.learn.dur.blast = nil end   -- replaced by abWindow (18 s window)
  if type(db.soundKit) ~= "table" then db.soundKit = {} end
  db.soundKit.burst = nil
  for key, value in pairs(db.soundKit) do
    if value == "voix" then db.soundKit[key] = "voice" end   -- 2.0: values saved in English
  end
  if saved < 5 then db.point = { "CENTER", "CENTER", 0, 0 } end   -- 1.0: the HUD is re-centered on the character
  if saved < 9 then
    -- 2.4.3: pyroRef/pyroStep could be learned from a lagged cast time right after Heating Up changed out of combat:
    -- drop them so they are learned again cleanly.
    db.learn.pyroRef, db.learn.pyroRefKey, db.learn.pyroStep, db.learn.castTracks = nil, nil, nil, false
  end
  if saved < 8 then
    -- 2.2.1: whether a later Arcane Blast extends the window could be learned wrong after a fight in 2.2.0
    -- (the charge timer then ran too long): learned again.
    db.learn.abRefresh = nil
  end
  if saved < 7 then
    -- 2.2: the charges are read from Arcane Blast's cost relative to Frostbolt's, and only learned from a
    -- cost that had time to follow the aura. Values learned the old way are dropped (learned again at the
    -- first Arcane Blast out of combat).
    db.learn.abBase, db.learn.abStep, db.learn.costTracks, db.learn.abRefresh = nil, nil, false, nil
  end
  if saved < 6 then
    -- 2.0: the position is saved in screen units (it was in the HUD's own scaled units)
    local scale, p = type(db.scale) == "number" and db.scale or 1, db.point
    if type(p[3]) == "number" and type(p[4]) == "number" then p[3], p[4] = p[3] * scale, p[4] * scale end
    if type(db.learn.checks) == "table" then   -- observations of the removed burst macro check
      db.learn.checks.burstGap, db.learn.checks.pomChannel = nil, nil
    end
  end
  if type(db.spread) ~= "number" or db.spread < 80 or db.spread > 320 then db.spread = 150 end
  db.version = 10
  ns.db = db
  return db
end

function ns.ResetDB()
  ArcanumDB = nil
  ns.InitDB()
  ns:Fire("SETTINGS")
end

function ns.Set(key, value)
  if not ns.db then return end
  ns.db[key] = value
  ns:Fire("SETTINGS", key)
end

-- The same, for a setting of one zone of the HUD.
function ns.SetZone(zone, key, value)
  if not ns.db then return end
  ns.db.zones[zone][key] = value
  ns:Fire("SETTINGS", key, zone)
end

-- ------------------------------------------------------------------ misc
function ns.Print(msg)
  print("|cffb07cffArcanum|r " .. tostring(msg))
end

function ns.IsMage()
  local _, class = UnitClass("player")
  return class == "MAGE"
end

-- ------------------------------------------------------------------ startup
ns:RegisterEvent("ADDON_LOADED", function(_, name)
  if name ~= ADDON then return end
  ns.InitDB()
end)

-- Starts the engine and the HUD (once only).
function ns.Start()
  if ns.started then return end
  ns.started = true
  ns:Fire("START")
end

ns:RegisterEvent("PLAYER_LOGIN", function()
  if not ns.db then ns.InitDB() end
  ns.isMage = ns.IsMage()
  if not ns.isMage then return end   -- the addon stays dormant on other classes
  ns.Start()
end)
