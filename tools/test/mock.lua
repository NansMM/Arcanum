-- Simulated game for testing Arcanum (Lua 5.1): a WoW Forever mage, with the secret-value rules.
--
-- In combat (M.combat), as in the real client:
--   * auras can no longer be read (GetPlayerAuraBySpellID returns nothing);
--   * cooldowns and mana come back as secret values: comparing them or doing arithmetic with them
--     raises an error, only widgets accept them;
--   * spell costs, spells cast and action-button glows stay readable.
-- The simulator is strict: calling a widget method that does not exist raises an error.
local M = {
  now = 1000, combat = false, events = {}, unitEvents = {}, updaters = {}, errors = {},
  auras = {},        -- [name] = { spellId, applications, duration, expirationTime }
  cooldowns = {},    -- [id] = { start, duration }
  overlays = {},
  neverSecret = {},  -- [aura name] = true: readable even in combat
  class = "MAGE", level = 60,
  mana = 5000,
  costAware = true,  -- does the announced cost follow charges and procs?
  frames = {},       -- every frame created
  chat = {},         -- every line the addon prints to the chat window
}
Mock = M

-- ------------------------------------------------------------------ secret values
local SECRET = setmetatable({}, { __mode = "k" })
function M.secret(real)
  local v = newproxy(false)
  SECRET[v] = real == nil and true or real
  return v
end
function issecretvalue(v) return SECRET[v] ~= nil end
function issecrettable(t) return false end
local function restricted() return M.combat end

-- ------------------------------------------------------------------ spells
-- French names, as in a frFR client: the addon must not depend on any English name.
M.spells = {
  [400574] = { name = "Déflagration des Arcanes", cost = 100, cast = 1500, known = true },
  [5143] = { name = "Projectiles des Arcanes", cost = 85, cast = 0, rank = 1, known = true },
  [5144] = { name = "Projectiles des Arcanes", cost = 140, cast = 0, rank = 2, known = true },
  [25345] = { name = "Projectiles des Arcanes", cost = 655, cast = 0, rank = 8, known = true },
  [1326079] = { name = "Courroux des Arcanes", cost = 300, cast = 3500, known = true, cd = 6 },
  [400588] = { name = "Barrage de projectiles", passive = true, known = true },
  [12536] = { name = "Idées claires" },
  [11213] = { name = "Concentration des Arcanes", passive = true, known = true },
  [12042] = { name = "Pouvoir des Arcanes", cost = 0, known = true, cd = 180 },
  [12043] = { name = "Présence spirituelle", cost = 0, known = true, cd = 180 },
  [12051] = { name = "Évocation", cost = 0, known = true, cd = 480 },
  [11366] = { name = "Explosion pyrotechnique", cost = 125, cast = 6000, known = false },
  [2136] = { name = "Trait de feu", cost = 40, cast = 0, known = true, cd = 8 },
  [400624] = { name = "Échauffement" },
  [2139] = { name = "Contresort", cost = 100, known = true, cd = 30 },
  [1953] = { name = "Transfert", cost = 120, known = true, cd = 15 },
  [122] = { name = "Nova de givre", cost = 55, known = true, cd = 25 },
  [11958] = { name = "Bloc de glace", known = false },
  [1259817] = { name = "Eurêka !", known = true, cd = 120 },
  [5019] = { name = "Tir", known = true },
  [20554] = { name = "Berserker", known = false },
  [20572] = { name = "Fureur sanguinaire", known = false },
  [133] = { name = "Boule de feu", cost = 30, cast = 1500, rank = 1, known = true },
  [116] = { name = "Éclair de givre", cost = 25, cast = 1500, rank = 1, known = true },
  [8400] = { name = "Boule de feu", cost = 140, cast = 3000, rank = 5, known = true },
  [8406] = { name = "Éclair de givre", cost = 100, cast = 3000, rank = 5, known = true },
  [1459] = { name = "Intelligence des Arcanes", cost = 60, known = true },
  [6117] = { name = "Armure du mage", cost = 80, known = true },
  [7302] = { name = "Armure de glace", cost = 80, known = true },
  [10] = { name = "Blizzard", cost = 320, known = true },
  [401502] = { name = "Éclair de givrefeu", known = false },
  [1449] = { name = "Explosion des Arcanes", cost = 75, known = true },
  [2948] = { name = "Brûlure", known = false },
  [2120] = { name = "Choc de flammes", cost = 330, cast = 3000, known = true },
  [120] = { name = "Cône de froid", known = false },
  [118] = { name = "Métamorphose", cost = 60, cast = 1500, known = true },
  [10054] = { name = "Invocation d'un rubis de mana", known = true },
  [5504] = { name = "Invocation d'eau", cost = 60, known = true },
  [587] = { name = "Invocation de nourriture", cost = 60, known = true },
  [430] = { name = "Boisson" },
  [433] = { name = "Nourriture" },
}
M.items = { [8008] = 1, [8079] = 20, [8076] = 20 }   -- in the bags: a mana gem, conjured water and conjured food
M.resting = false   -- resting in a city

local function auraOf(name) return M.auras[name] end

-- The cost the game announces, charges and procs included (when costAware).
-- M.costMod: a cost multiplier from a source the addon does not know (Power Infusion, a trinket…).
-- M.costLag: the game updates the announced cost that many seconds after an Arcane Blast or the end of its
-- window (the cost read in between is still the previous one).
M.costMod = 1
M.costLag = 0
M.hasteMod = 1
M.castAware = true
local liveCastTime
local function currentCastTime(id)
  local f = M.frozenCasts
  if f and M.now < f.untilT then return f.casts[id] end
  return liveCastTime(id)
end
local function freezeCasts(lag)
  if (lag or 0) <= 0 then return end
  local casts = {}
  for id in pairs(M.spells) do casts[id] = liveCastTime(id) end
  M.frozenCasts = { untilT = M.now + lag, casts = casts }
end
M.freezeCasts = freezeCasts
liveCastTime = function(id)
  local sp = M.spells[id]
  if not sp or sp.cast == nil then return nil end
  if sp.cast == 0 then return 0 end
  local ct = sp.cast * (M.hasteMod or 1)
  if M.castAware then
    if auraOf("Présence spirituelle") then return 0 end
    if sp.name == "Explosion pyrotechnique" then
      local a = auraOf("Échauffement")
      if a and a.applications and a.applications > 0 then
        local mult = 1 - 0.25 * math.min(3, a.applications)
        ct = ct * math.max(0, mult)
      end
    end
  end
  return ct
end
local liveCost
local function currentCost(id)
  local f = M.frozenCosts
  if f and M.now < f.untilT then return f.costs[id] end
  return liveCost(id)
end
local function freezeCosts()
  if (M.costLag or 0) <= 0 then return end
  local costs = {}
  for id in pairs(M.spells) do costs[id] = liveCost(id) end
  M.frozenCosts = { untilT = M.now + M.costLag, costs = costs }
end
M.freezeCosts = freezeCosts
liveCost = function(id)
  local sp = M.spells[id]
  if not sp or not sp.cost then return nil end
  local cost = sp.cost * (M.costMod or 1)
  if not M.costAware then return cost end
  if auraOf("Idées claires") then return 0 end
  if sp.name == "Projectiles des Arcanes" and auraOf("Barrage de projectiles") then return 0 end
  if sp.name == "Déflagration des Arcanes" then
    local a = auraOf("Déflagration des Arcanes")
    if a then cost = cost * (1 + a.applications) end   -- +100 % per charge (measured in game)
  end
  if auraOf("Pouvoir des Arcanes") then cost = cost * 0.7 end
  if auraOf("Eurêka !") then cost = cost * 0.9 end
  return cost
end

C_Spell = {}
function C_Spell.GetSpellName(id) local sp = M.spells[id]; return sp and sp.name or nil end
function C_Spell.GetSpellInfo(id)
  local sp = M.spells[id]
  if not sp then return nil end
  return { name = sp.name, iconID = 130000 + id % 1000, castTime = currentCastTime(id), spellID = id }
end
function C_Spell.GetSpellSubtext(id) local sp = M.spells[id]; return sp and sp.rank and ("Rang " .. sp.rank) or "" end
function C_Spell.GetSpellTexture(id) return M.spells[id] and (130000 + id % 1000) or nil end
function C_Spell.GetSpellPowerCost(id)
  local cost = currentCost(id)
  if cost == nil then return nil end
  if cost == 0 and M.freeMeansNil then return nil end
  return { { type = 0, cost = cost, minCost = cost, name = "MANA" } }
end
function C_Spell.IsSpellUsable(id)   -- readable in combat: usable, not enough mana
  local cost = currentCost(id) or 0
  local enough = M.mana >= cost
  return enough, not enough
end
function C_Spell.GetSpellCooldown(id)
  if not M.spells[id] then return nil end
  local cd = M.cooldowns[id] or { start = 0, duration = 0 }
  if restricted() then
    return { startTime = M.secret(cd.start), duration = M.secret(cd.duration), isEnabled = M.secret(true), modRate = M.secret(1) }
  end
  return { startTime = cd.start, duration = cd.duration, isEnabled = true, modRate = 1 }
end

Enum = { SpellBookSpellBank = { Player = 0, Pet = 1 } }
C_SpellBook = {}
local function book()
  local list = {}
  for id, sp in pairs(M.spells) do
    if sp.known then list[#list + 1] = { spellID = id, name = sp.name, isPassive = sp.passive or false, subName = sp.rank and ("Rang " .. sp.rank) or "" } end
  end
  table.sort(list, function(a, b) return a.spellID < b.spellID end)
  return list
end
function C_SpellBook.GetNumSpellBookSkillLines() return 1 end
function C_SpellBook.GetSpellBookSkillLineInfo(i) return { name = "Arcanes", itemIndexOffset = 0, numSpellBookItems = #book() } end
function C_SpellBook.GetSpellBookItemInfo(i, bank) return book()[i] end
function C_SpellBook.IsSpellKnown(id, bank) local sp = M.spells[id]; return sp ~= nil and sp.known == true end

C_SpellActivationOverlay = {}
function C_SpellActivationOverlay.IsSpellOverlayed(id) return M.overlays[id] == true end

-- ------------------------------------------------------------------ auras
C_UnitAuras = {}
local function auraData(name)
  local a = M.auras[name]
  if not a then return nil end
  if restricted() and not M.neverSecret[name] then return nil end   -- RequiresNonSecretAura: returns nothing
  return { spellId = a.spellId, name = name, applications = a.applications or 0, duration = a.duration or 0,
    expirationTime = a.expirationTime or 0, auraInstanceID = 1 }
end
function C_UnitAuras.GetPlayerAuraBySpellID(id)
  local sp = M.spells[id]
  if not sp then return nil end
  local a = M.auras[sp.name]
  if a and a.spellId == id then return auraData(sp.name) end
  return nil
end
function C_UnitAuras.GetAuraDataBySpellName(unit, name, filter)
  if unit ~= "player" then error("unexpected unit", 2) end
  return auraData(name)
end

C_Secrets = {}
function C_Secrets.ShouldAurasBeSecret() return restricted() end
function C_Secrets.ShouldSpellAuraBeSecret(id)   -- per spell: a "never secret" aura stays readable
  local sp = M.spells[id]
  if sp and M.neverSecret[sp.name] then return false end
  return restricted()
end
function C_Secrets.GetSpellAuraSecrecy(id)   -- 0: never secret; 2: depends on context (the usual case)
  local sp = M.spells[id]
  if sp and M.neverSecret[sp.name] then return 0 end
  return 2
end

-- ------------------------------------------------------------------ units
function UnitClass(unit) return "Mage", M.class end
function UnitLevel(unit) return M.level end
function UnitPower(unit, kind) if restricted() then return M.secret(M.mana) end return M.mana end
function UnitExists(unit) return M.target == true end
function UnitCanAttack(a, b) return M.target == true end
function UnitIsDead(unit) return false end
function InCombatLockdown() return M.combat end
function GetTime() return M.now end
function GetBuildInfo() return "1.60.1", "70888", "Nov 10 2026", 16001 end
function GetLocale() return M.locale or "frFR" end   -- a French client by default; Mock.locale = "enUS" for an English one
-- The chat window: what the addon prints is kept in M.chat, where the tests read it.
function print(...)
  local parts = {}
  for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
  M.chat[#M.chat + 1] = table.concat(parts, " ")
end
function PlaySound(id, channel)
  M.lastKit = id
  if id == 999999 then return nil end   -- unknown id: the game plays nothing
  return true
end
-- Text-to-speech: one voice installed out of the box; Mock.voices = {} for a client without any.
M.voices = { { voiceID = 7, name = "Hortense" } }
M.spoken = {}
C_VoiceChat = {}
function C_VoiceChat.GetTtsVoices() return M.voices end
function C_VoiceChat.SpeakText(voiceID, text, rate, volume, overlap)
  if type(voiceID) ~= "number" or type(text) ~= "string" or type(rate) ~= "number" or type(volume) ~= "number" then
    error("SpeakText: invalid arguments", 2)
  end
  M.spoken[#M.spoken + 1] = text
end
C_TTSSettings = {}
function C_TTSSettings.GetVoiceOptionID(kind) return 7 end
-- (the file "does not play": the addon then falls back on PlaySound, which the tests read in M.lastKit)
function PlaySoundFile(path, channel)
  M.soundFiles = M.soundFiles or {}
  M.soundFiles[#M.soundFiles + 1] = path
  return false
end
function geterrorhandler() return function(err) M.errors[#M.errors + 1] = tostring(err) end end
function tinsert(t, v) table.insert(t, v) end
UISpecialFrames = {}
-- the player's macros: { name, icon, body, perCharacter }
M.macros = {}
function GetMacroIndexByName(name)
  for i, m in ipairs(M.macros) do if m.name == name then return i end end
  return 0
end
function CreateMacro(name, icon, body, perCharacter)
  if M.combat then error("action protected in combat", 2) end
  if #name > 16 then error("macro name too long", 2) end
  if #body > 255 then error("macro too long", 2) end
  M.macros[#M.macros + 1] = { name = name, icon = icon, body = body, perCharacter = perCharacter }
  return #M.macros
end
function EditMacro(index, name, icon, body)
  if M.combat then error("action protected in combat", 2) end
  local m = M.macros[index]
  if not m then error("unknown macro", 2) end
  m.name, m.body = name or m.name, body or m.body
  return index
end
SlashCmdList = {}
-- The game's own options window: addons register a panel in its AddOns list. A test models a client
-- without it by setting `Settings = nil` before the addon loads.
M.settingsCategories = {}
Settings = {}
function Settings.RegisterCanvasLayoutCategory(frame, name)
  if type(frame) ~= "table" or type(name) ~= "string" then error("RegisterCanvasLayoutCategory: bad arguments", 2) end
  return { frame = frame, name = name }
end
function Settings.RegisterAddOnCategory(category)
  if type(category) ~= "table" or not category.frame then error("RegisterAddOnCategory: bad category", 2) end
  M.settingsCategories[#M.settingsCategories + 1] = category
end
C_AddOns = { GetAddOnMetadata = function(addon, field) return M.meta and M.meta[field] end }
C_Item = {
  GetItemCount = function(id) return M.items[id] or 0 end,
}
function IsResting() return M.resting == true end

-- ------------------------------------------------------------------ widgets (strict)
local function num(v, what)
  if SECRET[v] ~= nil then error("secret value refused for " .. what, 3) end
  if type(v) ~= "number" or v ~= v then error("number expected for " .. what .. ", got " .. tostring(v), 3) end
end
local function numOrSecret(v, what)   -- display widgets accept secrets
  if SECRET[v] ~= nil then return end
  if type(v) ~= "number" or v ~= v then error("number expected for " .. what .. ", got " .. tostring(v), 3) end
end
local POINTS = { TOPLEFT = 1, TOP = 1, TOPRIGHT = 1, LEFT = 1, CENTER = 1, RIGHT = 1, BOTTOMLEFT = 1, BOTTOM = 1, BOTTOMRIGHT = 1 }
local LAYERS = { BACKGROUND = 1, BORDER = 1, ARTWORK = 1, OVERLAY = 1, HIGHLIGHT = 1 }
local STRATA = { BACKGROUND = 1, LOW = 1, MEDIUM = 1, HIGH = 1, DIALOG = 1, FULLSCREEN = 1, TOOLTIP = 1 }

local Region = {}
function Region:SetPoint(point, a, b, c, d)
  if not POINTS[point] then error("invalid anchor: " .. tostring(point), 2) end
  local rel, relPoint, x, y = a, b, c, d
  if type(a) == "number" then rel, relPoint, x, y = nil, point, a, b end
  if type(rel) == "string" then rel, relPoint, x, y = nil, rel, b, c end
  if relPoint ~= nil and not POINTS[relPoint] then error("invalid relative anchor: " .. tostring(relPoint), 2) end
  if x ~= nil then num(x, "x") end
  if y ~= nil then num(y, "y") end
  self._points = self._points or {}
  self._points[#self._points + 1] = { point, rel, relPoint or point, x or 0, y or 0 }
end
function Region:ClearAllPoints() self._points = {} end
function Region:SetAllPoints(rel) self._points = { { "TOPLEFT", rel, "TOPLEFT", 0, 0 } } end
function Region:GetPoint(i) local p = self._points and self._points[i or 1]; if p then return p[1], p[2], p[3], p[4], p[5] end end
function Region:SetSize(w, h) num(w, "width"); num(h, "height"); self._w, self._h = w, h end
function Region:SetWidth(w) num(w, "width"); self._w = w end
function Region:SetHeight(h) num(h, "height"); self._h = h end
function Region:GetWidth() return self._w or 0 end
function Region:GetHeight() return self._h or 0 end
function Region:Show() self._shown = true end
function Region:Hide() self._shown = false end
function Region:SetShown(v) self._shown = v and true or false end
function Region:IsShown() return self._shown ~= false end
function Region:IsVisible()   -- shown, and everything it sits in as well
  local r = self
  while r do
    if rawget(r, "_shown") == false then return false end
    r = rawget(r, "_parent")
  end
  return true
end
function Region:SetAlpha(a) numOrSecret(a, "alpha"); self._alpha = a end
function Region:GetAlpha() return self._alpha or 1 end
function Region:GetParent() return self._parent end

local function class(...)
  local c = {}
  for _, base in ipairs({ ... }) do for k, v in pairs(base) do c[k] = v end end
  return c
end

local Texture = class(Region)
function Texture:SetTexture(t, wrapH, wrapV)
  if t ~= nil and type(t) ~= "string" and type(t) ~= "number" then error("invalid texture: " .. tostring(t), 2) end
  self._tex = t
end
function Texture:SetTexCoord(...) for i = 1, select("#", ...) do num((select(i, ...)), "texture coordinate") end end
function Texture:SetVertexColor(r, g, b, a)
  numOrSecret(r, "r"); numOrSecret(g, "g"); numOrSecret(b, "b"); if a ~= nil then numOrSecret(a, "a") end
  self._color = { r, g, b, a }
  if a ~= nil then self._alpha = a end   -- as in game: the opacity given here is the one SetAlpha sets
end
function Texture:SetBlendMode(m) if m ~= "ADD" and m ~= "BLEND" then error("invalid blend mode", 2) end end
function Texture:SetDesaturated(v) self._desat = v end
function Texture:AddMaskTexture(mask) if not mask or mask._type ~= "MaskTexture" then error("invalid mask", 2) end end
function Texture:SetTextureSliceMargins(l, t, r, b) num(l, "margin") end
function Texture:SetTextureSliceMode(mode) end

local Font = class(Region)
function Font:SetFont(path, size, flags)
  if type(path) ~= "string" then error("invalid font", 2) end
  num(size, "size")
  self._size = size
  if flags ~= nil and type(flags) ~= "string" then error("invalid font flags", 2) end
end
function Font:SetText(t)
  if t ~= nil and type(t) ~= "string" and type(t) ~= "number" then error("invalid text: " .. tostring(t), 2) end
  self._text = t ~= nil and tostring(t) or ""
end
function Font:GetText() return self._text end
function Font:SetTextColor(r, g, b, a) num(r, "r"); num(g, "g"); num(b, "b") end
function Font:SetShadowOffset(x, y) num(x, "x"); num(y, "y") end
function Font:SetShadowColor(r, g, b, a) num(r, "r") end
function Font:SetJustifyH(j) if j ~= "LEFT" and j ~= "CENTER" and j ~= "RIGHT" then error("invalid justification", 2) end end
function Font:GetStringWidth() return #(self._text or "") * 6 end

local function region(kind, parent, methods)
  return setmetatable({ _type = kind, _parent = parent }, {
    __index = function(_, k)
      local v = methods[k]
      -- a game method starts with a capital letter: calling one that does not exist is a mistake
      if v == nil and type(k) == "string" and k:find("^[A-Z]") then
        error("unknown method: " .. kind .. ":" .. k, 2)
      end
      if v ~= nil then M.ops = (M.ops or 0) + 1 end   -- every widget method call is counted
      return v
    end,
  })
end

local Frame = class(Region)
function Frame:CreateTexture(name, layer, template, sub)
  if layer ~= nil and not LAYERS[layer] then error("invalid layer: " .. tostring(layer), 2) end
  if sub ~= nil then num(sub, "sublayer"); if sub < -8 or sub > 7 then error("sublayer out of range", 2) end end
  return region("Texture", self, Texture)
end
function Frame:CreateMaskTexture() return region("MaskTexture", self, Texture) end
function Frame:CreateFontString(name, layer) return region("FontString", self, Font) end
function Frame:SetScript(h, fn)
  if fn ~= nil and type(fn) ~= "function" then error("invalid script for " .. tostring(h), 2) end
  self._scripts[h] = fn
  if h == "OnUpdate" then M.updaters[self] = fn end
end
function Frame:GetScript(h) return self._scripts[h] end
function Frame:RegisterEvent(e)
  if not M.knownEvents[e] then error("unknown event: " .. tostring(e), 2) end
  M.events[e] = M.events[e] or {}
  M.events[e][self] = true
end
function Frame:RegisterUnitEvent(e, unit)
  if not M.knownEvents[e] then error("unknown event: " .. tostring(e), 2) end
  M.unitEvents[e] = M.unitEvents[e] or {}
  M.unitEvents[e][self] = unit
end
function Frame:SetFrameStrata(s) if not STRATA[s] then error("invalid strata", 2) end end
function Frame:SetFrameLevel(l) num(l, "level"); self._level = l end
function Frame:GetFrameLevel() return self._level or 1 end
function Frame:SetToplevel(v) end
function Frame:SetClampedToScreen(v) end
function Frame:EnableMouse(v) self._mouse = v end
function Frame:SetMovable(v) end
function Frame:RegisterForDrag(b) end
function Frame:StartMoving() end
function Frame:StopMovingOrSizing() end
function Frame:SetScale(s) num(s, "scale"); if s <= 0 then error("scale must be positive", 2) end; self._scale = s end
function Frame:SetClipsChildren(v) end
function Frame:Raise() end

local Cooldown = class(Frame)
function Cooldown:SetCooldown(start, duration, modRate)
  num(start, "start"); num(duration, "duration")   -- addon code: secrets are refused here
  self._cd = { start, duration }
end
function Cooldown:SetSwipeTexture(t, r, g, b, a) end
function Cooldown:SetSwipeColor(r, g, b, a) num(r, "r") end
function Cooldown:SetDrawEdge(v) end
function Cooldown:SetDrawBling(v) end
function Cooldown:SetHideCountdownNumbers(v) end
function Cooldown:SetReverse(v) end
function Cooldown:SetDrawSwipe(v) end
function Cooldown:GetCountdownFontString() return region("FontString", self, Font) end

local StatusBar = class(Frame)
function StatusBar:SetStatusBarTexture(t) self._bar = region("Texture", self, Texture) end
function StatusBar:GetStatusBarTexture() return self._bar end
function StatusBar:SetMinMaxValues(lo, hi) numOrSecret(lo, "min"); numOrSecret(hi, "max") end
function StatusBar:SetValue(v) numOrSecret(v, "value"); self._value = v end

local EditBox = class(Frame, Font)
function EditBox:SetMultiLine(v) end
function EditBox:SetAutoFocus(v) end
function EditBox:SetMaxLetters(n) end
function EditBox:SetFocus() end
function EditBox:HighlightText() end

local Button = class(Frame)

local KINDS = { Frame = Frame, Button = Button, Cooldown = Cooldown, StatusBar = StatusBar, EditBox = EditBox }
UIParent = nil
function CreateFrame(kind, name, parent, template)
  local methods = KINDS[kind]
  if not methods then error("unknown frame type: " .. tostring(kind), 2) end
  if template ~= nil and template ~= "CooldownFrameTemplate" then error("unknown template: " .. tostring(template), 2) end
  local f = region(kind, parent, methods)
  rawset(f, "_scripts", {})
  M.frames[f] = true
  if name then
    _G[name] = f
    M.named = M.named or {}
    M.named[name] = f
  end
  return f
end
UIParent = CreateFrame("Frame", "UIParent")

M.knownEvents = {}
for _, e in ipairs({
  "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
  "PLAYER_DEAD", "UNIT_AURA", "PLAYER_TARGET_CHANGED", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_CHANNEL_START",
  "SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_CHARGES", "SPELL_UPDATE_USABLE", "BAG_UPDATE_COOLDOWN", "BAG_UPDATE_DELAYED",
  "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", "SPELLS_CHANGED",
  "TRAIT_CONFIG_UPDATED", "PLAYER_LEVEL_UP", "UNIT_POWER_FREQUENT", "UNIT_MAXPOWER",
  "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
  "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_DELAYED",
  -- PLAYER_TALENT_UPDATE does not exist in this client: registering it raises an error, as in game
}) do M.knownEvents[e] = true end

-- ------------------------------------------------------------------ Cooldown Manager
-- (the game's own names for its menus, as in a French client)
OPTIONS, ADVANCED_OPTIONS_LABEL, ENABLE_COOLDOWN_VIEWER = "Options", "Avancées", "Activer le gestionnaire de temps de recharge"
HUD_EDIT_MODE_MENU, HUD_EDIT_MODE_SYSTEM_TRACKED_BUFFS = "Mode Édition", "Bonus suivis"
HUD_EDIT_MODE_SETTING_COOLDOWN_VIEWER_VISIBLE_SETTING, SLASH_COOLDOWNMANAGER1 = "Visibilité", "/cdm"
-- Blizzard's "Tracked Buffs" icons: they answer IsActive() in plain values, even in combat.
C_CooldownViewer = {}
function C_CooldownViewer.GetCooldownViewerCooldownInfo(cooldownID)
  local spell = M.cdmSpells and M.cdmSpells[cooldownID]
  return spell and { spellID = spell, linkedSpellIDs = {} } or nil
end
function M.trackBuff(cooldownID, spellID, auraName)
  M.cdmSpells = M.cdmSpells or {}
  M.cdmSpells[cooldownID] = spellID
  local viewer = _G.BuffIconCooldownViewer
  if not viewer then
    viewer = { items = {} }
    function viewer:GetChildren() return unpack(self.items) end
    _G.BuffIconCooldownViewer = viewer
  end
  viewer.items[#viewer.items + 1] = {
    cooldownID = cooldownID,
    IsActive = function() return M.auras[auraName] ~= nil end,
    auraInstanceID = M.secret(7),
  }
end

-- The whole manager, as Blizzard's code runs it (Blizzard_CooldownViewer, 1.60.1): its icons are kept up to date by
-- UNIT_AURA as long as it is on screen, and it calls their methods in this order: removed (alert, then refresh),
-- updated, added (refresh, then alert). While it is hidden, nothing moves. A full update makes the icons again,
-- in another order, without calling anything.
-- M.manager(icons): icons = { { cooldownID, spellID, aura name }, … }, the ones it tracks.
--   M.managerLast: the addon hears UNIT_AURA before the manager does; M.managerTwice: the player targets themselves;
--   M.managerDeaf: the methods are never called (a client where this does not work).
function hooksecurefunc(t, name, fn)
  local original = t[name]
  if type(original) ~= "function" then error("hooksecurefunc: no function " .. tostring(name), 2) end
  M.hooks = (M.hooks or 0) + 1
  t[name] = function(...)
    original(...)
    fn(...)
  end
end
local manager
local function snapshot(name)
  local a = M.auras[name]
  return a and { a.applications, a.expirationTime, a.instance } or nil
end
local function makeIcon()
  local item = {}
  -- an addon that writes in Blizzard's icons would break them: any new field is refused
  local fields = { cooldownID = true, isActive = true, spell = true, aura = true }
  setmetatable(item, { __newindex = function(t, k, v)
    if not fields[k] then error("an icon of the manager was written to: " .. tostring(k), 2) end
    rawset(t, k, v)
  end })
  for _, m in ipairs({ "TriggerAuraAppliedAlert", "TriggerAuraRemovedAlert" }) do rawset(item, m, function() end) end
  rawset(item, "RefreshData", function(self) self.isActive = self.aura ~= nil and M.auras[self.aura] ~= nil end)
  rawset(item, "OnUnitAuraUpdatedEvent", function(self) self:RefreshData() end)
  rawset(item, "OnUnitAuraRemovedEvent", function(self) self:RefreshData() end)
  rawset(item, "IsActive", function(self) return self.isActive end)
  return item
end
local function layoutManager(turn)
  local n = #manager.icons
  for i, item in ipairs(manager.items) do
    local def = manager.icons[(i - 1 + (turn or 0)) % n + 1]
    item.cooldownID, item.aura = def[1], def[3]
    item:RefreshData()
    manager.known[def[3]] = snapshot(def[3])
  end
end
function M.manager(icons)
  C_CooldownViewer.IsCooldownViewerAvailable = function() return true, "" end
  C_CooldownViewer.GetCooldownViewerCategorySet = function(category, unlearned)
    local ids = {}
    if category == 2 then for _, id in ipairs(M.managerIDs or { 199184, 199270, 199273, 199342 }) do ids[#ids + 1] = id end end
    return ids
  end
  C_CVar = { GetCVarBool = function(name) if name == "cooldownViewerEnabled" then return M.managerOn ~= false end end }
  M.cdmSpells = { [199184] = 400624, [199270] = 11213, [199273] = 400588, [199342] = 400573, [199233] = 12043, [199234] = 12042 }
  manager = { icons = icons, items = {}, known = {}, shown = true, turn = 0 }
  for i = 1, #icons do manager.items[i] = makeIcon() end
  local viewer = { visibleSetting = 0 }
  function viewer:GetChildren() return unpack(manager.items) end
  function viewer:IsVisible() return manager.shown end
  BuffIconCooldownViewer = viewer
  layoutManager()
end
M.MAGE_ICONS = { { 199184, 400624, "Échauffement" }, { 199270, 11213, "Idées claires" },
  { 199273, 400588, "Barrage de projectiles" }, { 199342, 400573, "Déflagration des Arcanes" } }
function M.showManager(on)
  manager.shown = on
  if on then layoutManager() end
end
function M.rebuildManager()   -- a full update (isFullUpdate): the icons change places
  manager.turn = manager.turn + 1
  layoutManager(manager.turn)
end
local function managerHears()
  if not (manager and manager.shown) then return end
  local gone, changed, new = {}, {}, {}
  for _, item in ipairs(manager.items) do
    local was, is = manager.known[item.aura], snapshot(item.aura)
    if was and (not is or is[3] ~= was[3]) then gone[#gone + 1] = item end
    if is and (not was or is[3] ~= was[3]) then new[#new + 1] = item end
    if was and is and is[3] == was[3] and (is[1] ~= was[1] or is[2] ~= was[2]) then changed[#changed + 1] = item end
  end
  for _, item in ipairs(manager.items) do manager.known[item.aura] = snapshot(item.aura) end
  local function call(item, method) if not M.managerDeaf then item[method](item) end end
  for _, item in ipairs(gone) do call(item, "TriggerAuraRemovedAlert") end
  for _, item in ipairs(gone) do item.isActive = false; if not M.managerDeaf then item:OnUnitAuraRemovedEvent() end end
  for _ = 1, M.managerTwice and 2 or 1 do for _, item in ipairs(changed) do call(item, "OnUnitAuraUpdatedEvent") end end
  for _, item in ipairs(new) do item:RefreshData() end
  for _ = 1, M.managerTwice and 2 or 1 do for _, item in ipairs(new) do call(item, "TriggerAuraAppliedAlert") end end
end

-- Heating Up in the simulated game: n more stacks, landing together (3 at most); every one restarts the 20 s.
function M.heatUp(n)
  local a = M.auras["Échauffement"]
  local count = math.min(3, (a and a.applications or 0) + (n or 1))
  M.auras["Échauffement"] = { spellId = 400624, applications = count, duration = 20, expirationTime = M.now + 20 }
  M.fire("UNIT_AURA", "player", {})
end

-- ------------------------------------------------------------------ driving the test
function M.fire(event, ...)
  local heard = event == "UNIT_AURA" and ... == "player"
  if heard and not M.managerLast then managerHears() end
  M.dispatch(event, ...)
  if heard and M.managerLast then managerHears() end
end
function M.dispatch(event, ...)
  local list = M.events[event]
  if list then
    for f in pairs(list) do
      local fn = f._scripts.OnEvent
      if fn then fn(f, event, ...) end
    end
  end
  local units = M.unitEvents[event]
  if units then
    local unit = ...
    for f, want in pairs(units) do
      local fn = f._scripts.OnEvent
      if fn and unit == want then fn(f, event, ...) end
    end
  end
end

function M.advance(seconds, step)
  step = step or 0.05
  local n = math.floor(seconds / step + 0.5)
  for _ = 1, n do
    M.now = M.now + step
    for f, fn in pairs(M.updaters) do fn(f, step) end
  end
end

-- The player casts a spell: the game applies its effects, then tells the addon.
function M.cast(id)
  local sp = M.spells[id]
  local name = sp.name
  freezeCosts()
  if name == "Déflagration des Arcanes" then
    -- measured in game: the first Arcane Blast opens an 18 s window, the next ones add a charge without
    -- extending it (the aura then announces the time left), and no other spell consumes the charges
    local a = M.auras[name]
    if a then
      a.applications = math.min(4, a.applications + 1)
      if M.blastRefresh then   -- (a client where each cast extends the window)
        a.expirationTime, a.duration = M.now + 18, 18
      else
        a.duration = a.expirationTime - M.now
      end
    else
      M.auras[name] = { spellId = 400574, applications = 1, duration = 18, expirationTime = M.now + 18 }
    end
    if M.newAuraEachCast then   -- (a game that replaces the aura by a new one instead of changing it)
      M.instances = (M.instances or 0) + 1
      M.auras[name].instance = M.instances
    end
  end
  if name == "Projectiles des Arcanes" then M.auras["Barrage de projectiles"] = nil; M.overlays[id] = nil end
  if sp.cost and sp.cost > 0 then M.auras["Idées claires"] = nil end
  if name == "Pouvoir des Arcanes" then
    M.auras[name] = { spellId = 12042, applications = 0, duration = 15, expirationTime = M.now + 15 }
  end
  if name == "Eurêka !" then
    M.auras[name] = { spellId = 1259817, applications = 0, duration = 8, expirationTime = M.now + 8 }
  end
  if name == "Présence spirituelle" then M.auras[name] = { spellId = 12043, applications = 0, duration = 0, expirationTime = 0 } end
  if sp.cast and sp.cast > 0 then M.auras["Présence spirituelle"] = nil end
  if sp.cd then M.cooldowns[id] = { start = M.now, duration = sp.cd } end
  if M.auraFirst then M.fire("UNIT_AURA", "player", {}) end   -- (the order of the two is not guaranteed)
  M.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3-0", id)
  if not M.auraFirst then M.fire("UNIT_AURA", "player", {}) end
  M.fire("SPELL_UPDATE_COOLDOWN")
end

-- A channel, as in the real game: one UNIT_SPELLCAST_SUCCEEDED per volley.
function M.channel(id, ticks, interval)
  M.cast(id)
  for _ = 2, ticks do
    M.advance(interval)
    M.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3-0", id)
  end
end

function M.proc(name, id, duration)
  M.auras[name] = { spellId = id, applications = 0, duration = duration or 15, expirationTime = M.now + (duration or 15) }
  M.fire("UNIT_AURA", "player", {})
end

function M.expire()   -- the game removes the auras that have run out, and says so
  local gone = false
  local blast = M.auras["Déflagration des Arcanes"]
  if blast and blast.expirationTime <= M.now then freezeCosts() end
  for name, a in pairs(M.auras) do
    if a.expirationTime and a.expirationTime > 0 and a.expirationTime <= M.now then M.auras[name] = nil; gone = true end
  end
  if gone then M.fire("UNIT_AURA", "player", {}) end
end

function M.setCombat(on)
  M.combat = on
  M.fire(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
end

-- ------------------------------------------------------------------ game-call counter
-- Every game function the addon calls is counted: the test bench measures what one second of combat
-- costs, and checks that the addon stays frugal.
M.calls = {}
function M.resetCalls() M.calls = {} end
function M.totalCalls()
  local n = 0
  for _, v in pairs(M.calls) do n = n + v end
  return n
end
local function counted(space, tbl)
  for name, fn in pairs(tbl) do
    if type(fn) == "function" then
      local label = space .. name
      tbl[name] = function(...)
        M.calls[label] = (M.calls[label] or 0) + 1
        return fn(...)
      end
    end
  end
end
counted("C_Spell.", C_Spell)
counted("C_UnitAuras.", C_UnitAuras)
counted("C_Secrets.", C_Secrets)
counted("C_SpellBook.", C_SpellBook)
counted("C_Item.", C_Item)
counted("C_SpellActivationOverlay.", C_SpellActivationOverlay)
for _, name in ipairs({ "UnitPower", "UnitExists", "UnitCanAttack", "UnitIsDead" }) do
  local fn = _G[name]
  _G[name] = function(...)
    M.calls[name] = (M.calls[name] or 0) + 1
    return fn(...)
  end
end

-- ------------------------------------------------------------------ global variables
-- An addon must leave nothing lying around in the global namespace, apart from what it declares (saved
-- variables, slash commands, named frames). Any other global write is recorded.
M.leaks = {}
local ALLOWED = { ArcanumDB = true, SLASH_ARCANUM1 = true, SLASH_ARCANUM2 = true,
  ArcanumHUD = true, ArcanumOptions = true, ArcanumOptionsPanel = true, ArcanumDiag = true,
  BuffIconCooldownViewer = true, BuffBarCooldownViewer = true, C_CVar = true }
function M.watchGlobals()
  setmetatable(_G, { __newindex = function(t, k, v)
    if not ALLOWED[k] then M.leaks[#M.leaks + 1] = tostring(k) end
    rawset(t, k, v)
  end })
end

-- ------------------------------------------------------------------ loading the addon
M.meta = {}
function M.load(dir, toc, addon)
  M.ns = {}
  M.watchGlobals()
  local files = {}
  for line in io.lines(dir .. "/" .. toc) do
    line = line:gsub("\r", "")
    local k, v = line:match("^## ([%w]+): (.+)$")
    if k then M.meta[k] = v elseif line ~= "" and not line:find("^#") then files[#files + 1] = line end
  end
  for _, line in ipairs(files) do
    local chunk, err = loadfile(dir .. "/" .. line:gsub("\\", "/"))
    if not chunk then error("syntax: " .. err) end
    chunk(addon, M.ns)
  end
  return M.ns
end
