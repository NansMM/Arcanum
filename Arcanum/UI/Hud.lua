-- Arcanum — the HUD: four zones around the character.
--
-- The HUD is centered on the character, and each piece of information has its own side:
--   * left: Clearcasting; right: Missile Barrage. A rune arc in the proc's color, which empties as the proc
--     runs out, with the seconds left inside its curve (see Arc.lua). No proc: nothing.
--   * top, only while there are Arcane Blast charges: one crystal per charge, and below them the
--     bar of the 18 seconds of their window;
--   * above the charges, while active: Presence of Mind, Eureka and Arcane Power;
--   * bottom: Heating Up, one fire crystal per stack in an arc that empties the same way;
--   * bottom, out of combat: what is missing before pulling (Arcane Intellect, armor, water, food
--     and a mana gem to conjure).
-- The zones move away from the character with the "spread" setting. Each has its own settings (db.zones): its
-- size, what it shows and, for the procs, their form: the arc, the spell's icon, or both.
--
-- Everything is animated by hand in a single OnUpdate (easing towards a target): no animation
-- groups to keep in sync, and rendering stays smooth whatever the frame rate.
local ADDON, ns = ...
local UI, State, Spells, Arc = ns.UI, ns.State, ns.Spells, ns.Arc
local C = UI.C
local L = ns.L

local Hud = {}
ns.Hud = Hud

local sin, min, max, ceil, floor = math.sin, math.min, math.max, math.ceil, math.floor

local MAX_CHARGES = 4                 -- maximum Arcane Blast charges
local MAX_HEAT = 3                    -- maximum Heating Up stacks for Pyroblast
local PROC = 64                       -- proc icons, left and right
local CR_W, CR_H, CR_GAP = 26, 34, 32 -- charge crystals, and the gap between two crystals
local BAR_W, BAR_H = 124, 4           -- charge window bar
local HEAT_W, HEAT_H, HEAT_GAP = 22, 28, 28   -- Heating Up fire crystals (bottom)
local HEAT_BAR_W, HEAT_BAR_H = 96, 4          -- Heating Up window bar
local PYRO_ICON = 46                          -- Pyroblast icon shown above the fire crystals at 3 stacks
local POM, POM_GAP = 46, 10           -- active buff icons (Presence of Mind, Eureka), and their gap
local REMIND, REMIND_GAP = 30, 38     -- pre-combat reminders

-- Procs shown; side: -1 left of the character, 1 right; spell: the spell the proc improves, whose icon is used
-- if the game does not provide the proc's; native: its arc keeps the colors painted by Blizzard (purple).
local PROCS = {
  { key = "clear", color = C.clear, spell = "blast", side = -1 },
  { key = "barrage", color = C.barrage, spell = "missiles", side = 1, native = true },
}
-- Buffs shown above the charges while they are active; timed: with the time left.
local BUFFS = {
  { key = "pom", color = C.pom },
  { key = "eureka", color = C.gold, timed = true },
  { key = "power", color = C.arcane, timed = true },
}
local BESIDE = 48                     -- form "both": distance from the icon to its arc, on the outer side
-- Heating Up, vertically, from the center of its zone. In an arc: the crystals and the seconds sit in its curve.
local HEAT_ARC, HEAT_ARC_CRYSTALS, HEAT_ARC_ICON = -20, 6, 53
local HEAT_BAR, HEAT_ICON = -HEAT_H / 2 - 10, HEAT_H / 2 + PYRO_ICON / 2 + 10   -- without the arc

-- The sounds are game sounds ("kit": their id; "alt": the one played if this client does not know the
-- first). The player can pick others (settings, or /arc sound barrage 888), or drop their own files
-- into Sounds ("file"). "say": the word spoken when they chose the game voice.
local PROC_SOUND = {
  barrage = { kit = 3333, alt = 3175, file = "barrage", say = "Missile Barrage" },      -- Arcane Missiles, else the minimap ping
  clear = { kit = 4874, alt = 18019, file = "clear", say = "Clearcasting" },   -- Clearcasting (the spell), else the Battle.net notification
  heat = { kit = 3077, alt = 1507, file = "heat", say = "Heating Up" },        -- Flamestrike, else Fireball impact
}
-- Game sounds offered by name in the settings. An id this client does not play is skipped.
local SOUNDS = {
  { 18019, "Battle.net notification" },
  { 3175, "Minimap ping" },
  { 3081, "Whisper" },
  { 878, "Quest complete" },
  { 888, "Level up" },
  { 8960, "Ready check" },
  { 8959, "Raid warning" },
  { 8459, "PvP queue ready" },
  { 12889, "Alarm clock" },
  { 3071, "Recklessness" },
  { 4874, "Clearcasting (the spell)" },
  { 3333, "Arcane Missiles" },
  { 3227, "Counterspell" },
  { 1642, "Arcane Intellect" },
  { 3077, "Flamestrike" },
  { 1507, "Fireball" },
  { 5636, "Fire Nova" },
  { 3074, "Fire Ward" },
}

local root, mover, fight, prep, bar, barText, heatBar, heatBarText, heatArc, pyroIcon
local procs, buffs, crystals, heatCrystals, reminders, halos, ghosts = {}, {}, {}, {}, {}, {}, {}
local fightAlpha, prepAlpha = 0, 0
local fightHidden = true                               -- the combat group is fully transparent
local resting = false                                  -- resting in a city (read on each state pass, not each frame)
local shownFight, shownPrep = -1, -1                   -- last opacities given to the two groups
local hotBlend, heatHotBlend = 0, 0
local crystalsFor, crystalsStill = -1, false           -- crystal state at the last draw
local crystalsShown = -1                               -- number of crystals shown
local heatFor, heatStill, heatShown = -1, false, -1    -- Heating Up crystal state
local barOn, barSeconds = false, nil
local heatBarOn, heatBarSeconds = false, nil
local previewUntil = {}                                -- [zone] = shown as a preview from the settings, until this time

-- ------------------------------------------------------------------ geometry
-- Everything is placed from the center of the HUD, which is the character.
local function spread()
  return ns.db.spread or 150
end

local function topY()
  return spread() * 0.9
end

local function bottomY()
  return -spread()
end

-- The settings of a zone.
local function zone(key)
  return ns.db.zones[key]
end

-- Places a piece of a zone at (x, y) from the character, at the size of its zone. (A frame's anchor offsets are
-- in its own scaled units.)
local function place(f, size, x, y)
  f:SetScale(size)
  f:ClearAllPoints()
  f:SetPoint("CENTER", root, "CENTER", x / size, y / size)
end

local function previewing(key)   -- (a fight ends it at once: a made-up proc would be believed)
  return not State.combat and GetTime() < (previewUntil[key] or -1)
end

-- ------------------------------------------------------------------ halos (wave when a signal arrives)
local function spawnHalo(anchor, color, from, to, life)
  if not root or not anchor then return end
  local h
  for _, x in ipairs(halos) do
    if not x.t0 then h = x; break end
  end
  if not h then
    if #halos >= 4 then return end
    h = { tex = UI.Tex(fight, "BACKGROUND", "halo", color, 1, "ADD", -3) }
    h.tex:SetAlpha(0)
    halos[#halos + 1] = h
  end
  h.tex:ClearAllPoints()
  h.tex:SetPoint("CENTER", anchor, "CENTER", 0, 0)
  h.t0, h.life, h.from, h.to, h.color = GetTime(), life, from, to, color
end

local function animateHalos(now)
  for _, h in ipairs(halos) do
    if h.t0 then
      local t = (now - h.t0) / h.life
      if t >= 1 then
        h.t0 = nil
        h.tex:SetAlpha(0)
      else
        local e = 1 - (1 - t) * (1 - t)   -- slows down at the end of its course
        local size = h.from + (h.to - h.from) * e
        h.tex:SetSize(size, size)
        h.tex:SetVertexColor(h.color[1], h.color[2], h.color[3])
        h.tex:SetAlpha((1 - t) * 0.75)   -- the wave fades as it widens
      end
    end
  end
end

-- ------------------------------------------------------------------ charge crystals
-- look: w, h (size), color, edge (its border when off), edgeOn (when lit), spark (its size).
local ARCANE = { w = CR_W, h = CR_H, color = C.arcane, edge = C.edge, edgeOn = C.arcaneHi, spark = 20 }
local FIRE = { w = HEAT_W, h = HEAT_H, color = C.fire, edge = C.fireEdge, edgeOn = C.fireHi, spark = 16 }

local function makeCrystal(parent, look)
  local f = CreateFrame("Frame", nil, parent)
  f.look = look
  f:SetSize(look.w, look.h)
  f.glow = UI.Tex(f, "BACKGROUND", "glow", look.color, 0, "ADD", -1)
  f.glow:SetPoint("CENTER")
  f.glow:SetSize(look.w * 3, look.h * 2.6)
  f.socket = UI.Tex(f, "BORDER", "diamond", C.socket, 0.95)
  f.socket:SetAllPoints()
  f.fill = UI.Tex(f, "ARTWORK", "diamond", look.color, 0)
  f.fill:SetPoint("CENTER")
  f.fill:SetSize(look.w, look.h)
  f.edge = UI.Tex(f, "OVERLAY", "diamond-edge", look.edge, 0.45)
  f.edge:SetAllPoints()
  f.spark = UI.Tex(f, "OVERLAY", "spark", look.edgeOn, 0, "ADD", 2)
  f.spark:SetSize(look.spark, look.spark)
  f.spark:SetPoint("CENTER", -look.spark / 4, look.spark / 3)
  f.level, f.pop = 0, 0
  f:Hide()
  return f
end

-- r, g, b: the color of the crystals; hot (0 to 1): how close they are to their maximum brightness.
local function drawCrystal(f, r, g, b, hot)
  local look = f.look
  local scale = 1 + f.pop * 0.6
  f.fill:SetSize(look.w * scale, look.h * scale)
  f.fill:SetVertexColor(r, g, b, f.level)
  local gs = 1 + f.pop * 0.45
  f.glow:SetSize(look.w * 3 * gs, look.h * 2.6 * gs)
  f.glow:SetVertexColor(r, g, b, min(1, f.level * (0.40 + 0.25 * hot) + f.pop * 0.55))
  local er, eg, eb = UI.Mix(look.edge, look.edgeOn, f.level)
  f.edge:SetVertexColor(er, eg, eb, 0.45 + 0.55 * f.level)
  f.spark:SetVertexColor(1, 1, 1, f.level * (0.50 + 0.35 * hot))
end

-- Eases a row of crystals towards its first n lit; true once nothing moves any more.
local function easeCrystals(list, n, dt, r, g, b, hot)
  local still = true
  for i, f in ipairs(list) do
    local on = i <= n
    f.level = UI.Approach(f.level, on and 1 or 0, dt, on and 18 or 9)
    f.pop = UI.Approach(f.pop, 0, dt, 7)
    local settled = f.pop == 0 and f.level == (on and 1 or 0)
    if not settled then still = false end
    -- a crystal that is off and at rest is already drawn. Target reached: the crystals brighten and
    -- stay still; continuous pulsing is reserved for what calls for an action (the procs).
    if not (settled and not on and f.drawnOff) then
      drawCrystal(f, r, g, b, hot)
      f.drawnOff = settled and not on
    end
  end
  return still
end

-- Number of crystals to show: one per charge, none without a charge.
local function crystalCount()
  return min(MAX_CHARGES, max(0, State.stacks))
end

-- Lines up `shown` crystals, centered above the character; the others are hidden.
local function layoutCrystals(shown)
  crystalsShown = shown
  local z = zone("charges")
  for i, f in ipairs(crystals) do
    if i <= shown and z.show then
      place(f, z.size, (i - (shown + 1) / 2) * CR_GAP * z.size, topY())
      f:Show()
    else
      f:Hide()
    end
  end
end

local function animateCrystals(dt)
  local n = State.stacks
  local full = n >= MAX_CHARGES   -- at maximum charges, the crystals brighten
  local shown = crystalCount()
  if shown ~= crystalsShown then layoutCrystals(shown) end
  local blend = UI.Approach(hotBlend, full and 1 or 0, dt, 6)
  -- at rest (nothing moves, nothing changes): no texture is touched
  if blend == hotBlend and n == crystalsFor and crystalsStill then return end
  hotBlend, crystalsFor = blend, n
  local r, g, b = UI.Mix(C.arcane, C.hot, hotBlend)
  crystalsStill = easeCrystals(crystals, n, dt, r, g, b, hotBlend)
end

-- ------------------------------------------------------------------ charge window
-- Under the crystals, a bar that drains over the 18 seconds of the window, and the seconds left.
local function makeBar(parent)
  local b = CreateFrame("StatusBar", nil, parent)
  b:SetSize(BAR_W, BAR_H)
  b:SetStatusBarTexture(UI.WHITE)
  b.fill = b:GetStatusBarTexture()
  b:SetMinMaxValues(0, 1)
  b:SetValue(1)
  local bg = UI.Tex(b, "BACKGROUND", nil, C.socket, 0.90)
  bg:SetPoint("TOPLEFT", -1, 1)
  bg:SetPoint("BOTTOMRIGHT", 1, -1)
  b:SetAlpha(0)
  return b
end

local function drawBarText(now)
  local expire = State.stacksExpire
  local text = ""
  if expire then
    local v, unit = UI.GameTime(expire - now)
    text = string.format("%d %s", v, unit)
  end
  if text ~= barSeconds then
    barSeconds = text
    barText:SetText(text)
  end
end

local function refreshBar(now)
  local z = zone("charges")
  local on = z.show and z.bar and State.stacks > 0
  if on ~= barOn then
    barOn = on
    bar:SetAlpha(on and 1 or 0)
    if not on then
      barSeconds = nil
      barText:SetText("")
    end
  end
  if not on then return end
  drawBarText(now)
end

local function animateBar(now)
  if not barOn then return end
  drawBarText(now)
  local r, g, b = UI.Mix(C.arcane, C.hot, hotBlend)
  local frac = 1   -- end unknown: full bar
  local expire, total = State.stacksExpire, State.stacksDur or State.Duration("blast")
  if expire and total and total > 0 then
    frac = min(1, max(0, (expire - now) / total))
    if frac < 0.25 then r, g, b = UI.MixTo(C.bad, r, g, b, frac / 0.25) end   -- the window is about to close
  end
  if frac ~= bar.frac then
    bar.frac = frac
    bar:SetValue(frac)
  end
  if bar.fill then bar.fill:SetVertexColor(r, g, b, 1) end
end

-- ------------------------------------------------------------------ round icons
-- A round icon: background, icon masked to a circle, cooldown swipe, colored edge, halo.
local function makeRound(parent, size, numbers, reverse)
  local b = CreateFrame("Frame", nil, parent)
  b:SetSize(size, size)
  b.size, b.pop = size, 0
  b.glow = UI.Tex(b, "BACKGROUND", "glow", C.arcane, 0, "ADD", -2)
  b.glow:SetPoint("CENTER")
  b.glow:SetSize(size * 2.0, size * 2.0)
  b.back = UI.Tex(b, "BACKGROUND", "circle", C.ink, 0.96, nil, 0)
  b.back:SetPoint("TOPLEFT", -2, 2)
  b.back:SetPoint("BOTTOMRIGHT", 2, -2)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints()
  b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  if b.CreateMaskTexture then
    local mask = b:CreateMaskTexture()
    mask:SetTexture(UI.Media("circle"), "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(b.icon)
    b.icon:AddMaskTexture(mask)
  end
  local ok, cd = pcall(CreateFrame, "Cooldown", nil, b, "CooldownFrameTemplate")
  if not ok or not cd then cd = CreateFrame("Cooldown", nil, b) end
  cd:SetAllPoints()
  if cd.SetSwipeTexture then pcall(cd.SetSwipeTexture, cd, UI.Media("circle"), 0.02, 0.01, 0.06, 0.76) end
  if cd.SetSwipeColor then pcall(cd.SetSwipeColor, cd, 0.02, 0.01, 0.06, 0.76) end
  if cd.SetDrawEdge then pcall(cd.SetDrawEdge, cd, false) end
  if cd.SetDrawBling then pcall(cd.SetDrawBling, cd, false) end
  -- (the swipe's own numbers round differently from the buff frame: the time left is written by drawTime)
  if cd.SetHideCountdownNumbers then pcall(cd.SetHideCountdownNumbers, cd, true) end
  if reverse and cd.SetReverse then pcall(cd.SetReverse, cd, true) end
  b.cd = cd
  b.over = CreateFrame("Frame", nil, b)
  b.over:SetAllPoints()
  b.over:SetFrameLevel(cd:GetFrameLevel() + 2)
  if numbers then
    b.time = UI.Text(b.over, max(12, floor(size * 0.28 + 0.5)), { 1, 1, 1 }, UI.FONT.body, "OUTLINE")
    b.time:SetPoint("CENTER")
  end
  b.ring = UI.Tex(b.over, "OVERLAY", "circle-edge", C.edge, 0.9)
  b.ring:SetPoint("TOPLEFT", -2, 2)
  b.ring:SetPoint("BOTTOMRIGHT", 2, -2)
  return b
end

local function setCooldown(b, start, duration)
  if b._s == start and b._d == duration then return end
  b._s, b._d = start, duration
  b._end = duration > 0 and start + duration or nil
  pcall(b.cd.SetCooldown, b.cd, start, duration, 1)
end

-- The time left on a round icon, in digits (see UI.GameTime); nothing when the duration is unknown.
local function drawTime(b, now)
  if not b.time then return end
  local text = ""
  if b.on and b._end and b._end > now then
    local v, unit = UI.GameTime(b._end - now)
    text = unit == "m" and (v .. "m") or tostring(v)
  end
  if text ~= b._text then
    b._text = text
    b.time:SetText(text)
  end
end

-- ------------------------------------------------------------------ Heating Up (bottom)
-- 1 to 3 fire crystals below the character. As an arc: they lie in its curve, and it empties over the time left.
-- As an icon: a bar shows the time left, and a glowing Pyroblast icon comes above them at 3 stacks. As both: the
-- arc, and the icon at 3 stacks.
-- What the zone shows: stacks, end, duration (made up during a preview from the settings).
local function heatNow()
  local n = min(MAX_HEAT, max(0, State.heat or 0))
  if n == 0 and previewing("heat") then return MAX_HEAT, previewUntil.heat + 8, 20 end
  return n, State.heatExpire, State.heatDur or State.Duration("heat")
end

local function layoutHeatCrystals(shown)
  heatShown = shown
  local z = zone("heat")
  local y = bottomY() + (z.form == "icon" and 0 or HEAT_ARC_CRYSTALS) * z.size
  for i, f in ipairs(heatCrystals) do
    if i <= shown and z.show then
      place(f, z.size, (i - (shown + 1) / 2) * HEAT_GAP * z.size, y)
      f:Show()
    else
      f:Hide()
    end
  end
end

local function drawHeatBarText(now, expire)
  local text = ""
  if expire then
    local v, unit = UI.GameTime(expire - now)
    text = string.format("%d %s", v, unit)
  end
  if text ~= heatBarSeconds then
    heatBarSeconds = text
    heatBarText:SetText(text)
  end
end

-- Turns on or off a piece that fades in and out; true if that is a change. Once shown, its opacity is never
-- exactly 0: that is how fade() knows it still has to hide it, even if it is turned off before the next frame.
local function turn(f, on)
  if on == f.on then return false end
  f.on = on
  if on then
    f.pop = 1
    f.vis = max(f.vis, 0.01)
    f:Show()
  end
  return true
end

local function refreshHeat(now)
  local z = zone("heat")
  local n, expire, total = heatNow()
  if not z.show then n = 0 end
  local barOnNow = n > 0 and z.form == "icon"
  if barOnNow ~= heatBarOn then
    heatBarOn = barOnNow
    heatBar:SetAlpha(barOnNow and 1 or 0)
    if not barOnNow then
      heatBarSeconds = nil
      heatBarText:SetText("")
    end
  end
  if barOnNow then drawHeatBarText(now, expire) end

  local full = n >= MAX_HEAT
  turn(heatArc, n > 0 and z.form ~= "icon")
  if heatArc.on then
    heatArc.expire, heatArc.total = expire, total
    heatArc.numbers = not (full and z.form == "both")   -- (the icon then has the seconds)
  end

  local pyroOn = full and z.form ~= "arc"
  if turn(pyroIcon, pyroOn) and pyroOn then pyroIcon.icon:SetTexture(Spells.Icon("pyro") or 134400) end
  if pyroOn then
    if expire and total and total > 0 then
      setCooldown(pyroIcon, expire - total, total)
    else
      setCooldown(pyroIcon, 0, 0)
    end
  end
end

-- Eases the opacity of a piece that comes and goes; false once it is hidden.
local function fade(f, dt, up, down)
  if not f.on and f.vis <= 0 then return false end
  f.vis = UI.Approach(f.vis, f.on and 1 or 0, dt, f.on and up or down)
  f.pop = UI.Approach(f.pop, 0, dt, 7)
  if f.vis ~= f.shown then
    f.shown = f.vis
    f:SetAlpha(f.vis)
  end
  if f.vis <= 0 and not f.on then
    f:Hide()
    return false
  end
  return true
end

-- Straight to hidden, without the fade (see settleHidden).
local function hideNow(f)
  if f.on or f.vis <= 0 then return end
  f.vis, f.shown = 0, 0
  f:SetAlpha(0)
  f:Hide()
end

local function animateHeat(dt, now)
  local n, expire, total = heatNow()
  if not zone("heat").show then n = 0 end
  local full = n >= MAX_HEAT
  if n ~= heatShown then layoutHeatCrystals(n) end
  local blend = UI.Approach(heatHotBlend, full and 1 or 0, dt, 6)
  if blend ~= heatHotBlend or n ~= heatFor or not heatStill then
    heatHotBlend, heatFor = blend, n
    local r, g, b = UI.Mix(C.fire, C.fireHi, heatHotBlend)
    heatStill = easeCrystals(heatCrystals, n, dt, r, g, b, heatHotBlend)
    if n > 0 then Arc.Tint(heatArc, r, g, b) end   -- (the arc keeps its color while it goes out)
  end

  if heatBarOn then
    drawHeatBarText(now, expire)
    local r, g, b = UI.Mix(C.fire, C.fireHi, heatHotBlend)
    local frac = 1
    if expire and total and total > 0 then
      frac = min(1, max(0, (expire - now) / total))
      if frac < 0.25 then r, g, b = UI.MixTo(C.bad, r, g, b, frac / 0.25) end
    end
    if frac ~= heatBar.frac then
      heatBar.frac = frac
      heatBar:SetValue(frac)
    end
    if heatBar.fill then heatBar.fill:SetVertexColor(r, g, b, 1) end
  end

  if fade(heatArc, dt, 14, 10) then
    if heatArc.on then Arc.Tick(heatArc, now, heatArc.expire, heatArc.total) end
    Arc.Animate(heatArc, now, heatArc.pop)
  end
  if fade(pyroIcon, dt, 14, 10) then
    drawTime(pyroIcon, now)
    local pulse = 0.5 + 0.5 * sin(now * 4.4)
    pyroIcon.glow:SetVertexColor(C.fireHi[1], C.fireHi[2], C.fireHi[3], min(1, 0.35 + 0.20 * pulse + pyroIcon.pop * 0.45))
    if pyroIcon.pop ~= pyroIcon.popDrawn then
      pyroIcon.popDrawn = pyroIcon.pop
      local s = PYRO_ICON * (2.0 + pyroIcon.pop * 0.8)
      pyroIcon.glow:SetSize(s, s)
    end
  end
end

-- ------------------------------------------------------------------ procs, left and right
local function makeProc(parent, def)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(PROC, PROC)
  f.def, f.vis, f.pop, f.on = def, 0, 0, false
  f.arc = Arc.New(f, def.side < 0 and "left" or "right", def.color, def.native)
  f.round = makeRound(f, PROC, true, true)   -- reversed swipe: it grows as the proc runs out
  f.round:SetPoint("CENTER")
  f.round.ring:SetVertexColor(def.color[1], def.color[2], def.color[3], 1)
  f:SetAlpha(0)
  f:Hide()
  return f
end

-- The form of a proc: "arc", "icon" or "both". Without the icon, the arc takes its place, closer to the character.
local function shapeProc(f, form)
  f.form = form
  f.round:SetShown(form ~= "arc")
  f.arc:SetShown(form ~= "icon")
  f.arc:ClearAllPoints()
  f.arc:SetPoint("CENTER", form == "both" and f.def.side * BESIDE or 0, 0)
  f.arc.numbers = form == "arc"   -- (the icon has its own)
end

local function wave(f, now)
  if zone(f.def.key).wave and f.form ~= "icon" then Arc.Wave(f.arc, now) end
end

-- The round wave of a proc shown as an icon.
local function ring(key)
  local z, f, color, size = zone(key), pyroIcon, C.fireHi, PYRO_ICON
  for _, p in ipairs(procs) do
    if p.def.key == key then f, color, size = p, p.def.color, PROC end
  end
  spawnHalo(f, color, size * z.size, size * z.size + 80, 0.45)
end

local function refreshProcs(now)
  for _, f in ipairs(procs) do
    local key = f.def.key
    local p = State[key]
    local preview = previewing(key) and not p.active
    local active = zone(key).show and (p.active or preview) and true or false
    if turn(f, active) and active then
      f.round.icon:SetTexture(Spells.Icon(key) or Spells.Icon(f.def.spell) or 134400)
      wave(f, now)
    end
    if active then
      local expire, total = p.expire, p.duration
      if preview then expire, total = previewUntil[key] + 5, 15 end
      if not (expire and total and total > 0) then expire, total = nil, nil end   -- unknown: whole, without a number
      f.expire, f.total = expire, total
      f.round.on = true
      if expire then setCooldown(f.round, expire - total, total) else setCooldown(f.round, 0, 0) end
    end
  end
end

local function animateProcs(dt, now)
  for _, f in ipairs(procs) do
    if fade(f, dt, 14, 10) then
      if f.form ~= "icon" then
        if f.on then Arc.Tick(f.arc, now, f.expire, f.total) end   -- (it stays as it was while it goes out)
        Arc.Animate(f.arc, now, f.pop)
      end
      if f.form ~= "arc" then
        local b, c = f.round, f.def.color
        drawTime(b, now)
        local pulse = 0.5 + 0.5 * sin(now * 4.4)
        b.glow:SetVertexColor(c[1], c[2], c[3], min(1, 0.30 + 0.16 * pulse + f.pop * 0.5))
        if f.pop ~= b.popDrawn then   -- sizes only move while the icon pops
          b.popDrawn = f.pop
          local s = PROC * (1.9 + f.pop * 0.7)   -- (no SetScale: it would move the icon)
          b.glow:SetSize(s, s)
        end
      end
    end
  end
end

-- ------------------------------------------------------------------ active buffs, above the charges
-- Presence of Mind (the next spell will be instant) and Eureka (with its time left): their icon
-- stays shown while the buff is active. Only one: centered; both: side by side.
local function layoutBuffs()
  local size = zone("buffs").size
  local y = topY() + CR_H / 2 * zone("charges").size + 12 + POM / 2 * size
  local n, i = 0, 0
  for _, f in ipairs(buffs) do
    if f.on then n = n + 1 end
  end
  for _, f in ipairs(buffs) do
    if f.on then
      i = i + 1
      place(f, size, (i - (n + 1) / 2) * (POM + POM_GAP) * size, y)
    end
  end
end

local function refreshBuffs()
  local z = zone("buffs")
  local changed = false
  for _, f in ipairs(buffs) do
    local p = State[f.def.key]
    local on = z[f.def.key] and p.active and true or false
    if turn(f, on) then
      changed = true
      if on then f.icon:SetTexture(Spells.Icon(f.def.key) or 134400) end
    end
    if on then
      if p.expire and p.duration and p.duration > 0 then
        setCooldown(f, p.expire - p.duration, p.duration)
      else
        setCooldown(f, 0, 0)   -- no duration (Presence of Mind): full icon
      end
    end
  end
  if not changed then return end
  layoutBuffs()
  if z.wave then
    for _, f in ipairs(buffs) do
      if f.on and f.pop == 1 then spawnHalo(f, f.def.color, POM * z.size, POM * z.size + 80, 0.45) end   -- the one that just arrived
    end
  end
end

local function animateBuffs(dt, now)
  local pulse = 0.5 + 0.5 * sin(now * 4.4)
  for _, f in ipairs(buffs) do
    if fade(f, dt, 12, 12) then
      drawTime(f, now)
      local c = f.def.color
      f.glow:SetVertexColor(c[1], c[2], c[3], min(1, 0.32 + 0.18 * pulse + f.pop * 0.4))
      if f.pop ~= f.popDrawn then
        f.popDrawn = f.pop
        local s = POM * (2.0 + f.pop * 0.8)
        f.glow:SetSize(s, s)
      end
    end
  end
end

-- ------------------------------------------------------------------ pre-combat reminders, at the bottom
local remindersShown = 0
local function refreshReminders(force)
  local list = State.reminders
  local n = #list
  local changed = force or n ~= remindersShown
  for i, f in ipairs(reminders) do
    if f.key ~= list[i] then changed = true end
  end
  if not changed then return end   -- the list has not changed: nothing to reposition
  remindersShown = n
  local size = zone("remind").size
  for i, f in ipairs(reminders) do
    local key = list[i]
    f.key = key
    if key then
      f.icon:SetTexture((key == "gemspell" and Spells.IconOf(Spells.GemSpell()) or Spells.Icon(key)) or 134400)
      place(f, size, (i - (n + 1) / 2) * REMIND_GAP * size, bottomY())
      f:Show()
    else
      f:Hide()
    end
  end
end

local function animateReminders(now)
  local pulse = 0.5 + 0.5 * sin(now * 3.0)
  for _, f in ipairs(reminders) do
    if f.key then f.glow:SetVertexColor(C.amber[1], C.amber[2], C.amber[3], 0.30 + 0.30 * pulse) end
  end
end

-- ------------------------------------------------------------------ preview
-- From the settings, out of combat: a proc shows on the HUD for a few seconds, with a made-up time left.
function Hud.Preview(key)
  if not root or not PROC_SOUND[key] or State.combat then return end   -- (in combat, it would pass for a real proc)
  local now = GetTime()
  previewUntil[key] = now + 4
  Hud.Refresh()
  -- (it may already be shown by the previous preview: the wave restarts anyway)
  for _, f in ipairs(procs) do
    if f.def.key == key and f.on then
      f.pop = 1
      wave(f, now)
    end
  end
  if key == "heat" and heatArc.on then
    heatArc.pop = 1
    if zone("heat").wave then Arc.Wave(heatArc, now) end
  end
  local z = zone(key)
  if z.show and z.wave and z.form == "icon" then ring(key) end
end

-- ------------------------------------------------------------------ layout
function Hud.Layout()
  if not root then return end
  local sp = spread()
  root:SetSize(2 * sp + PROC + 24, 2 * sp + 2 * POM + 60)
  for _, f in ipairs(procs) do
    local z = zone(f.def.key)
    place(f, z.size, f.def.side * sp, 0)
    shapeProc(f, z.form)
    if not z.wave then Arc.StopWave(f.arc) end
  end
  layoutCrystals(crystalCount())
  local charges, heat = zone("charges"), zone("heat")
  place(bar, charges.size, 0, topY() - (CR_H / 2 + 10) * charges.size)
  layoutBuffs()
  layoutHeatCrystals((heatNow()))
  place(heatBar, heat.size, 0, bottomY() + HEAT_BAR * heat.size)
  place(heatArc, heat.size, 0, bottomY() + HEAT_ARC * heat.size)
  if not heat.wave then Arc.StopWave(heatArc) end
  place(pyroIcon, heat.size, 0, bottomY() + (heat.form == "both" and HEAT_ARC_ICON or HEAT_ICON) * heat.size)
  refreshReminders(true)
  -- markers shown when the HUD is unlocked: where each zone will land
  local spots = { { -sp, 0, PROC }, { sp, 0, PROC }, { 0, topY(), CR_H }, { 0, bottomY(), REMIND } }
  for i, g in ipairs(ghosts) do
    g:ClearAllPoints()
    g:SetPoint("CENTER", root, "CENTER", spots[i][1], spots[i][2])
    g:SetSize(spots[i][3], spots[i][3])
  end
end

-- ------------------------------------------------------------------ position, locking
-- The position is saved in screen units. A frame's anchor offsets are in its own scaled units, hence the
-- division: without it, changing the size would move a HUD that has been dragged.
local function applyPosition()
  local p, scale = ns.db.point, ns.db.scale or 1
  root:SetScale(scale)
  root:ClearAllPoints()
  root:SetPoint(p[1], UIParent, p[2], p[3] / scale, p[4] / scale)
end

local function applyLock()
  local unlocked = not ns.db.locked
  root:EnableMouse(unlocked)
  mover:SetShown(unlocked)
end

local function makeMover()
  mover = CreateFrame("Frame", nil, root)
  mover:SetAllPoints()
  mover:SetFrameLevel(root:GetFrameLevel() + 20)
  UI.Panel(mover, C.arcane, 0.10, "BACKGROUND", 0)
  local text = UI.Text(mover, 11, C.arcaneHi, UI.FONT.title)
  text:SetPoint("CENTER", 0, 0)
  text:SetText(L["Drag me · /arc lock"])
  local tints = { C.clear, C.barrage, C.arcane, C.amber }
  for i = 1, 4 do
    ghosts[i] = UI.Tex(mover, "ARTWORK", "circle", tints[i], 0.35)
  end
  mover:Hide()
  root:SetMovable(true)
  root:SetClampedToScreen(true)
  root:RegisterForDrag("LeftButton")
  root:SetScript("OnDragStart", function(self)
    if not ns.db.locked and not (InCombatLockdown and InCombatLockdown()) then self:StartMoving() end
  end)
  root:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, rel, x, y = self:GetPoint(1)
    local scale = ns.db.scale or 1
    if point and x and y then ns.db.point = { point, rel or point, x * scale, y * scale } end
  end)
end

-- ------------------------------------------------------------------ sounds
-- Plays a game sound by its id; false if the game plays nothing (id unknown to this client).
local function playKit(id)
  local ok, played = pcall(PlaySound, id, "Master")
  return ok and played and true or false
end
Hud.PlayKit = playKit

-- The game voice (text-to-speech): it says the word instead of playing a sound. Returns the id of the
-- voice set in the game, else of the first one installed; nil if this client has none.
local function voiceID()
  if not (C_VoiceChat and C_VoiceChat.SpeakText and C_VoiceChat.GetTtsVoices) then return nil end
  local ok, voices = pcall(C_VoiceChat.GetTtsVoices)
  if not ok or type(voices) ~= "table" or not voices[1] then return nil end
  local wanted
  if C_TTSSettings and C_TTSSettings.GetVoiceOptionID then
    local okW, id = pcall(C_TTSSettings.GetVoiceOptionID, 0)
    if okW and type(id) == "number" then wanted = id end
  end
  local first
  for _, v in ipairs(voices) do
    if type(v) == "table" and type(v.voiceID) == "number" then
      if v.voiceID == wanted then return wanted end
      first = first or v.voiceID
    end
  end
  return first
end

local function speak(text)
  local id = voiceID()
  if not id then return false end
  return (pcall(C_VoiceChat.SpeakText, id, text, 0, 100)) and true or false
end

function Hud.CanSpeak()
  return voiceID() ~= nil
end

-- In order: the player's choice (a game sound, or the voice); else their file dropped into Sounds;
-- else the original sound, then its fallback. Returns the id played, "voice", "file", or nil.
local function playSound(def, always)
  if not (always or ns.db.sound) then return nil end
  local chosen = type(ns.db.soundKit) == "table" and ns.db.soundKit[def.file]
  if chosen == "none" then return nil end
  if chosen == "voice" then
    if speak(L[def.say]) then return "voice" end
  elseif chosen and playKit(chosen) then
    return chosen
  end
  local ok, played = pcall(PlaySoundFile, "Interface\\AddOns\\" .. ADDON .. "\\Sounds\\" .. def.file .. ".ogg", "Master")
  if ok and played then return "file" end
  if playKit(def.kit) then return def.kit end
  if def.alt and playKit(def.alt) then return def.alt end
  return nil
end

-- The name of the sound chosen for a proc ("clear", "barrage" or "heat"), for the settings.
function Hud.SoundName(key)
  local v = type(ns.db.soundKit) == "table" and ns.db.soundKit[key]
  if not v then return L["Default"] end
  if v == "none" then return L["No sound"] end
  if v == "voice" then return L["Game voice"] end
  for _, s in ipairs(SOUNDS) do
    if s[1] == v then return L[s[2]] end
  end
  return string.format(L["Sound #%d"], v)
end

function Hud.PreviewSound(key)
  local def = PROC_SOUND[key]
  return def and playSound(def, true) or nil
end

-- Moves to the next choice (dir = 1) or the previous one (-1) and plays it. The choices: the default
-- sound, no sound, the named sounds, the game voice if this client has one, and the number typed with
-- /arc sound if it is not in the list. A sound the game does not play is skipped.
function Hud.CycleSound(key, dir)
  local def = PROC_SOUND[key]
  if not def then return end
  if type(ns.db.soundKit) ~= "table" then ns.db.soundKit = {} end
  local cur = ns.db.soundKit[key] or false
  local list, at, listed = { false, "none" }, 1, cur == false
  for _, s in ipairs(SOUNDS) do list[#list + 1] = s[1] end
  if Hud.CanSpeak() then list[#list + 1] = "voice" end
  for i, v in ipairs(list) do
    if v == cur then at, listed = i, true end
  end
  if not listed then
    list[#list + 1] = cur
    at = #list
  end
  for step = 1, #list do
    local v = list[(at - 1 + dir * step) % #list + 1]
    if v == false then
      ns.db.soundKit[key] = nil
      playSound(def, true)
      return
    elseif v == "none" then
      ns.db.soundKit[key] = v
      return
    elseif v == "voice" then
      if speak(L[def.say]) then
        ns.db.soundKit[key] = v
        return
      end
    elseif playKit(v) then
      ns.db.soundKit[key] = v
      return
    end
  end
end

-- /arc sounds: plays the sounds of the procs, one after the other, and says which one is played.
function Hud.TestSounds()
  local list = {
    { PROC_SOUND.clear, L["Clearcasting"] },
    { PROC_SOUND.barrage, L["Missile Barrage"] },
  }
  if Spells.Known("pyro") then list[#list + 1] = { PROC_SOUND.heat, L["Heating Up"] } end
  for i, item in ipairs(list) do
    local function play()
      local what = playSound(item[1], true)
      local text = what == "file" and L["your file"] or what == "voice" and L["game voice"]
        or what and string.format(L["game sound %d"], what) or L["no sound"]
      ns.Print(string.format(L["%s: %s."], item[2], text))
    end
    if i > 1 and C_Timer and C_Timer.After then C_Timer.After((i - 1) * 1.5, play) else play() end
  end
end

-- ------------------------------------------------------------------ display loop
-- The procs, the charges and the active buffs: visible as soon as there is something to track, while the
-- HUD is unlocked, and during a preview.
local function wantedFight()
  local db = ns.db
  if not db.enabled then return 0 end
  local preview = previewing("clear") or previewing("barrage") or previewing("heat")
  return (not db.locked or State.live or preview) and 1 or 0
end

-- The group has just become invisible, or something ended while it was: icons that are no longer wanted go
-- straight to their hidden state. Their fade only runs while the group is visible, so without this they
-- would flash at the start of the next fight.
local function settleHidden()
  for _, f in ipairs(procs) do
    hideNow(f)
    if not f.on then Arc.StopWave(f.arc) end
  end
  for _, f in ipairs(buffs) do hideNow(f) end
  hideNow(heatArc)
  if not heatArc.on then Arc.StopWave(heatArc) end
  hideNow(pyroIcon)
  for _, h in ipairs(halos) do
    if h.t0 then
      h.t0 = nil
      h.tex:SetAlpha(0)
    end
  end
end

-- The reminders: visible out of combat as soon as something is missing, except while Heating Up shows in their
-- place, and when resting in town (there they come back when a hostile target is selected).
local function wantedPrep()
  local db = ns.db
  if not db.enabled or #State.reminders == 0 or (db.zones.heat.show and heatNow() > 0) then return 0 end
  return (State.live or not resting) and 1 or 0
end

local function onUpdate(_, dt)
  local now = GetTime()
  fightAlpha = UI.Approach(fightAlpha, wantedFight(), dt, 9)
  if fightAlpha ~= shownFight then
    shownFight = fightAlpha
    fight:SetAlpha(fightAlpha)
  end
  prepAlpha = UI.Approach(prepAlpha, wantedPrep(), dt, 9)
  if prepAlpha ~= shownPrep then
    shownPrep = prepAlpha
    prep:SetAlpha(prepAlpha)
  end
  if prepAlpha > 0 then animateReminders(now) end
  if fightAlpha <= 0 then   -- nothing to track: nothing else to do this frame
    if not fightHidden then
      fightHidden = true
      settleHidden()
    end
    return
  end
  fightHidden = false
  if zone("charges").show then
    animateCrystals(dt)
    animateBar(now)
  end
  animateHeat(dt, now)
  animateProcs(dt, now)
  animateBuffs(dt, now)
  animateHalos(now)
end

function Hud.Refresh()
  if not root then return end
  local now = GetTime()
  refreshBar(now)
  refreshHeat(now)
  refreshProcs(now)
  refreshBuffs()
  refreshReminders()
  if #State.reminders > 0 then resting = IsResting and IsResting() and true or false end
  if fightHidden then settleHidden() end
end

function Hud.Build()
  if root then return root end
  root = CreateFrame("Frame", "ArcanumHUD", UIParent)
  root:SetSize(400, 400)
  root:SetFrameStrata("MEDIUM")

  -- Two groups, each with its own opacity: combat (procs, charges, active buffs) and preparation
  -- (reminders).
  fight = CreateFrame("Frame", nil, root)
  fight:SetAllPoints()
  fight:SetAlpha(0)
  prep = CreateFrame("Frame", nil, root)
  prep:SetAllPoints()
  prep:SetAlpha(0)
  local level = root:GetFrameLevel()

  for i, def in ipairs(PROCS) do
    procs[i] = makeProc(fight, def)
    procs[i]:SetFrameLevel(level + 4)
  end

  for i = 1, MAX_CHARGES do
    crystals[i] = makeCrystal(fight, ARCANE)
    crystals[i]:SetFrameLevel(level + 5)
  end
  bar = makeBar(fight)
  barText = UI.Text(bar, 12, C.muted, UI.FONT.body, "OUTLINE")
  barText:SetPoint("LEFT", bar, "RIGHT", 8, 0)

  for i = 1, MAX_HEAT do
    heatCrystals[i] = makeCrystal(fight, FIRE)
    heatCrystals[i]:SetFrameLevel(level + 5)
  end
  heatBar = makeBar(fight)
  heatBar:SetSize(HEAT_BAR_W, HEAT_BAR_H)
  heatBarText = UI.Text(heatBar, 12, C.muted, UI.FONT.body, "OUTLINE")
  heatBarText:SetPoint("LEFT", heatBar, "RIGHT", 8, 0)
  heatArc = Arc.New(fight, "below", C.fire)
  heatArc.on, heatArc.vis = false, 0
  heatArc:SetFrameLevel(level + 4)
  heatArc:SetAlpha(0)
  heatArc:Hide()
  pyroIcon = makeRound(fight, PYRO_ICON, true, true)
  pyroIcon.on, pyroIcon.vis = false, 0
  pyroIcon:SetFrameLevel(level + 5)
  pyroIcon.icon:SetTexture(134400)
  pyroIcon.ring:SetVertexColor(C.fireHi[1], C.fireHi[2], C.fireHi[3], 1)
  pyroIcon:SetAlpha(0)
  pyroIcon:Hide()

  for i, def in ipairs(BUFFS) do
    local f = makeRound(fight, POM, def.timed, def.timed)   -- (Eureka: time left in digits, growing swipe)
    f.def, f.vis, f.on = def, 0, false
    f:SetFrameLevel(level + 5)
    f.icon:SetTexture(134400)
    f.ring:SetVertexColor(def.color[1], def.color[2], def.color[3], 1)
    f:SetPoint("CENTER", root, "CENTER", 0, 0)
    f:SetAlpha(0)
    buffs[i] = f
  end

  for i = 1, 5 do
    local f = makeRound(prep, REMIND, false)
    f.ring:SetVertexColor(C.amber[1], C.amber[2], C.amber[3], 1)
    f:Hide()
    reminders[i] = f
  end

  makeMover()
  applyPosition()
  applyLock()
  Hud.Layout()

  local driver = CreateFrame("Frame")
  driver:SetScript("OnUpdate", function(self, dt)
    local ok, err = pcall(onUpdate, self, dt)
    if not ok then ns.Report(err) end
  end)
  Hud.root, Hud.fight, Hud.prep = root, fight, prep
  Hud.procs, Hud.crystals, Hud.reminders, Hud.bar, Hud.barText = procs, crystals, reminders, bar, barText
  Hud.heatCrystals, Hud.heatBar, Hud.heatBarText = heatCrystals, heatBar, heatBarText
  Hud.heatArc, Hud.pyroIcon = heatArc, pyroIcon
  Hud.buffs, Hud.pomIcon, Hud.eurekaIcon, Hud.powerIcon = buffs, buffs[1], buffs[2], buffs[3]
  return root
end

-- What the settings need to draw their picture of the HUD.
Hud.Parts = {
  PROCS = PROCS, BUFFS = BUFFS, ARCANE = ARCANE, FIRE = FIRE,
  Proc = makeProc, ShapeProc = shapeProc, Round = makeRound, Crystal = makeCrystal, DrawCrystal = drawCrystal, Bar = makeBar,
  HEAT = { arc = HEAT_ARC, crystals = HEAT_ARC_CRYSTALS, arcIcon = HEAT_ARC_ICON, bar = HEAT_BAR, icon = HEAT_ICON },
}

-- ------------------------------------------------------------------ wiring
ns:On("START", function() Hud.Build() end)

ns:On("STATE", Hud.Refresh)
ns:On("SPELLS", function() Hud.Layout() end)
ns:On("DEMO", function() Hud.Layout() end)

ns:On("SETTINGS", function(key, changed)
  if not root then return end
  applyPosition()
  applyLock()
  Hud.Layout()
  Hud.Refresh()
  -- the look of a proc was just changed: show it
  if PROC_SOUND[changed] and zone(changed).show then Hud.Preview(changed) end
end)

ns:On("STACKS", function(n, old)
  if not root then return end
  for i = (old or 0) + 1, n do
    if crystals[i] then crystals[i].pop = 1 end   -- the crystal pops: no need for a wave on top
  end
end)

ns:On("HEAT", function(n, old)
  if not root then return end
  for i = (old or 0) + 1, n do
    if heatCrystals[i] then heatCrystals[i].pop = 1 end
  end
end)

-- A proc arrives: its sound plays. As an icon, a round wave leaves it; as an arc, the wave is an echo of the arc
-- (see refreshProcs for the procs on the sides).
ns:On("PROC", function(key)
  if not root then return end
  local def = PROC_SOUND[key]
  if not def or not ns.db.enabled then return end
  -- found again after a loading screen: already announced (the demo, which starts with a reset, plays its own)
  if not State.demo and GetTime() < (State.quietUntil or 0) then return end
  local z = zone(key)
  if z.show and z.wave then
    if z.form == "icon" then
      ring(key)
    elseif key == "heat" then
      heatArc.pop = 1
      Arc.Wave(heatArc, GetTime())
    end
  end
  playSound(def)   -- (in the demo as well: it shows what a proc sounds like)
end)
