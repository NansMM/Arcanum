-- Arcanum — settings window and /arc commands.
--
-- On the left, a picture of the HUD, drawn with its own pieces: click a zone to set it up, or the character for
-- the whole HUD. On the right, the settings of that zone; the picture follows them.
local ADDON, ns = ...
local UI, State, Spells, Arc = ns.UI, ns.State, ns.Spells, ns.Arc
local C = UI.C
local L = ns.L

local Options = {}
ns.Options = Options

local W, STAGE, BODY, FOOT = 620, 290, 330, 50   -- the settings, the picture (width), their height, the bottom row
local PAGE = W - STAGE
local frame
local editors = {}   -- the settings, built up to twice: Arcanum's window, and the game's Options > AddOns list

local function hover(f, onEnter, onLeave)
  f:EnableMouse(true)
  f:SetScript("OnEnter", onEnter)
  f:SetScript("OnLeave", onLeave)
end

-- ------------------------------------------------------------------ building blocks
-- Each one registers in `refreshers` the function that shows the current value. `set` goes through ns.Set or
-- ns.SetZone, which refresh the settings.

-- Toggle: a clickable row, label on the left, pill switch on the right.
local function toggle(parent, refreshers, label, x, y, width, get, set)
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(width, 28)
  row:SetPoint("TOPLEFT", x, y)
  local bg = UI.Tex(row, "BACKGROUND", nil, { 1, 1, 1 }, 0)
  bg:SetAllPoints()
  local text = UI.Text(row, 13, C.text)
  text:SetPoint("LEFT", 8, 0)
  text:SetText(label)
  local sw = CreateFrame("Frame", nil, row)
  sw:SetSize(34, 18)
  sw:SetPoint("RIGHT", -8, 0)
  local track = UI.Pill(sw, C.socket, 1)
  local knob = UI.Tex(sw, "ARTWORK", "circle", C.text, 1)
  knob:SetSize(14, 14)
  row:SetScript("OnClick", function() set(not get()) end)
  hover(row, function() bg:SetVertexColor(1, 1, 1, 0.05) end, function() bg:SetVertexColor(1, 1, 1, 0) end)
  refreshers[#refreshers + 1] = function()
    local on = get() and true or false
    for _, t in ipairs(track) do UI.Color(t, on and C.arcane or C.socket, 1) end
    knob:ClearAllPoints()
    knob:SetPoint(on and "RIGHT" or "LEFT", on and -2 or 2, 0)
    UI.Color(knob, on and { 1, 1, 1 } or C.muted, 1)
  end
  return row
end

local function pillButton(parent, text, width, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(width, 28)
  local parts = UI.Pill(b, C.panelHi, 1)
  local fs = UI.Text(b, 12, C.text, UI.FONT.title)
  fs:SetPoint("CENTER", 0, 0)
  fs:SetText(text)
  b.label = fs
  b.SetAccent = function(_, on)
    for _, t in ipairs(parts) do UI.Color(t, on and C.arcane or C.panelHi, 1) end
    local c = on and C.ink or C.text
    fs:SetTextColor(c[1], c[2], c[3], 1)
    fs:SetShadowColor(0, 0, 0, on and 0 or 0.85)
  end
  hover(b, function() b:SetAlpha(0.85) end, function() b:SetAlpha(1) end)
  b:SetScript("OnClick", onClick)
  return b
end

-- ------------------------------------------------------------------ the picture of the HUD
-- In the HUD's own units, from the character. A zone: its center, and half its width and height.
local SCALE, MIDDLE = 0.54, 13
local RUNES, CHARGES, BUFFS, HEAT, REMIND = 158, 135, 187, -150, -247
local AREAS = {
  { key = "all", x = 0, y = 2, w = 74, h = 90 },
  { key = "clear", x = -181, y = 0, w = 83, h = 134 },
  { key = "barrage", x = 181, y = 0, w = 83, h = 134 },
  { key = "buffs", x = 0, y = BUFFS, w = 96, h = 28 },
  { key = "charges", x = 0, y = 126, w = 96, h = 30 },
  { key = "heat", x = 0, y = -157, w = 96, h = 64 },
  { key = "remind", x = 0, y = REMIND, w = 104, h = 22 },
}
local REMINDERS = { "intellect", "armor", "water", "food", "gem" }
local REMINDER_ICON = { armor = "magearmor", gem = "gemspell" }

local function put(f, parent, size, x, y)
  f:SetScale(size)
  f:ClearAllPoints()
  f:SetPoint("CENTER", parent, "CENTER", x / size, y / size)
end

-- A piece of the picture is always there, faint when it is turned off.
local function lit(f, on)
  f:SetAlpha(on and 1 or 0.15)
end

-- Returns two functions: redraw it from the settings, and play the light wave of a proc on it (the window covers
-- the real HUD).
local function drawPicture(stage)
  local Parts = ns.Hud.Parts
  local hud = CreateFrame("Frame", nil, stage)
  hud:SetSize(10, 10)
  hud:SetScale(SCALE)
  hud:SetPoint("CENTER", 0, MIDDLE / SCALE)
  local mage = UI.Tex(hud, "BACKGROUND", "mage", C.edge, 0.9)
  mage:SetSize(84, 168)
  mage:SetPoint("CENTER", 4, 0)

  local procs, buffs, charges, fire, remind = {}, {}, {}, {}, {}
  for i, def in ipairs(Parts.PROCS) do
    local f = Parts.Proc(hud, def)
    f:SetAlpha(1)
    f:Show()
    f.round.icon:SetTexture(Spells.Icon(def.key) or Spells.Icon(def.spell) or 134400)
    procs[i] = f
  end
  for i, def in ipairs(Parts.BUFFS) do
    local f = Parts.Round(hud, 46)
    f.icon:SetTexture(Spells.Icon(def.key) or 134400)
    f.ring:SetVertexColor(def.color[1], def.color[2], def.color[3], 1)
    f.def, buffs[i] = def, f
  end
  local function row(list, n, look, color)
    for i = 1, n do
      list[i] = Parts.Crystal(hud, look)
      list[i].level = 1
      Parts.DrawCrystal(list[i], color[1], color[2], color[3], 1)
      list[i]:Show()
    end
  end
  row(charges, 4, Parts.ARCANE, C.hot)
  row(fire, 3, Parts.FIRE, C.fireHi)
  local function bar(width, color)
    local b = Parts.Bar(hud)
    b:SetSize(width, 4)
    b:SetValue(0.65)
    if b.fill then b.fill:SetVertexColor(color[1], color[2], color[3], 1) end
    return b
  end
  local chargeBar, heatBar = bar(124, C.hot), bar(96, C.fireHi)
  local heatArc = Arc.New(hud, "below", C.fireHi)
  local pyro = Parts.Round(hud, 46)
  pyro.icon:SetTexture(Spells.Icon("pyro") or 134400)
  pyro.ring:SetVertexColor(C.fireHi[1], C.fireHi[2], C.fireHi[3], 1)
  for i, key in ipairs(REMINDERS) do
    local f = Parts.Round(hud, 30)
    local known = REMINDER_ICON[key] or key
    f.icon:SetTexture((known == "gemspell" and Spells.IconOf(Spells.GemSpell()) or Spells.Icon(known)) or 134400)
    f.ring:SetVertexColor(C.amber[1], C.amber[2], C.amber[3], 1)
    remind[i] = f
  end

  local arcs = { heat = heatArc }
  for _, f in ipairs(procs) do arcs[f.def.key] = f.arc end
  stage:SetScript("OnUpdate", function()   -- (only runs while the settings are open)
    local now = GetTime()
    for _, a in pairs(arcs) do Arc.Animate(a, now, 0) end
  end)

  local function play(key)
    if not (key and arcs[key]) then return end
    if ns.db.zones[key].wave then Arc.Wave(arcs[key], GetTime()) else Arc.StopWave(arcs[key]) end
  end

  return function()
    local db = ns.db
    local zones = db.zones
    hud:SetAlpha(db.enabled and 1 or 0.25)
    for _, f in ipairs(procs) do
      local z = zones[f.def.key]
      put(f, hud, z.size, f.def.side * RUNES, 0)
      Parts.ShapeProc(f, z.form)
      local left = f.def.key == "clear" and 9 or 12
      Arc.Draw(f.arc, left / 15, left)
      lit(f, z.show)
    end
    local z = zones.buffs
    for i, f in ipairs(buffs) do
      put(f, hud, z.size, (i - 2) * 56 * z.size, BUFFS)
      lit(f, z[f.def.key])
    end
    z = zones.charges
    for i, f in ipairs(charges) do
      put(f, hud, z.size, (i - 2.5) * 32 * z.size, CHARGES)
      lit(f, z.show)
    end
    put(chargeBar, hud, z.size, 0, CHARGES - 27 * z.size)
    lit(chargeBar, z.show and z.bar)
    z = zones.heat
    local at = Parts.HEAT
    local icon = z.form == "icon"
    for i, f in ipairs(fire) do
      put(f, hud, z.size, (i - 2) * 28 * z.size, HEAT + (icon and 0 or at.crystals) * z.size)
      lit(f, z.show)
    end
    put(heatBar, hud, z.size, 0, HEAT + at.bar * z.size)
    put(heatArc, hud, z.size, 0, HEAT + at.arc * z.size)
    put(pyro, hud, z.size, 0, HEAT + (icon and at.icon or at.arcIcon) * z.size)
    heatArc.numbers = z.form == "arc"
    Arc.Draw(heatArc, 14 / 20, 14)
    lit(heatBar, z.show); lit(heatArc, z.show); lit(pyro, z.show)
    heatBar:SetShown(icon)
    heatArc:SetShown(not icon)
    pyro:SetShown(z.form ~= "arc")
    z = zones.remind
    for i, f in ipairs(remind) do
      put(f, hud, z.size, (i - 3) * 38 * z.size, REMIND)
      lit(f, z[REMINDERS[i]])
    end
  end, play
end

-- A zone of the picture: a button, outlined; brighter when it is the one being set up.
local function areaButton(stage, area, onClick)
  local b = CreateFrame("Button", nil, stage)
  b:SetSize(area.w * 2 * SCALE, area.h * 2 * SCALE)
  b:SetPoint("CENTER", area.x * SCALE, area.y * SCALE + MIDDLE)
  b:SetFrameLevel(stage:GetFrameLevel() + 20)
  local fill = UI.Tex(b, "BACKGROUND", nil, C.arcane, 0)
  fill:SetAllPoints()
  local lines = {}
  for i, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
    local line = UI.Tex(b, "BORDER", nil, C.muted, 0.3)
    if i <= 2 then
      line:SetPoint(side .. "LEFT")
      line:SetPoint(side .. "RIGHT")
      line:SetHeight(1)
    else
      line:SetPoint("TOP" .. side)
      line:SetPoint("BOTTOM" .. side)
      line:SetWidth(1)
    end
    lines[i] = line
  end
  local over = false
  local function draw()
    local alpha = b.selected and 0.16 or over and 0.08 or 0
    fill:SetVertexColor(C.arcane[1], C.arcane[2], C.arcane[3], alpha)
    for _, line in ipairs(lines) do
      UI.Color(line, b.selected and C.arcaneHi or C.muted, b.selected and 0.95 or over and 0.7 or 0.3)
    end
  end
  hover(b, function() over = true; draw() end, function() over = false; draw() end)
  b:SetScript("OnClick", onClick)
  b.Select = function(_, on) b.selected = on; draw() end
  return b
end

-- ------------------------------------------------------------------ the settings of a zone
local function percent(v)
  return string.format("%d %%", v * 100 + 0.5)
end

-- The rows of a page, one under the other.
local Rows = {}
Rows.__index = Rows

function Rows:Toggle(label, get, set)
  toggle(self.page, self.refreshers, label, 12, self.y, PAGE - 24, get, set)
  self.y = self.y - 30
end

function Rows:Label(label)
  local text = UI.Text(self.page, 13, C.text)
  text:SetPoint("TOPLEFT", 20, self.y - 7)
  text:SetText(label)
end

-- A few lines of text under the settings. get: the text, and true when it calls for attention.
function Rows:Note(get)
  local text = UI.Text(self.page, 12, C.muted)
  text:SetPoint("TOPLEFT", 20, self.y - 16)
  text:SetWidth(PAGE - 40)
  text:SetJustifyH("LEFT")
  self.note = text
  self.refreshers[#self.refreshers + 1] = function()
    local message, warn = get()
    local c = warn and C.gold or C.muted
    text:SetText(message or "")
    text:SetTextColor(c[1], c[2], c[3], 1)
  end
end

-- Stepped setting: label, "- value +".
function Rows:Stepper(label, lo, hi, step, fmt, get, set)
  self:Label(label)
  local value = UI.Text(self.page, 13, C.arcaneHi)
  local function bump(delta)
    local v = math.floor((get() + delta) / step + 0.5) * step
    if v < lo then v = lo elseif v > hi then v = hi end
    set(v)
  end
  local plus = pillButton(self.page, "+", 28, function() bump(step) end)
  plus:SetPoint("TOPRIGHT", -18, self.y)
  value:SetPoint("RIGHT", plus, "LEFT", -10, 0)
  value:SetWidth(48)
  value:SetJustifyH("CENTER")
  local minus = pillButton(self.page, "-", 28, function() bump(-step) end)
  minus:SetPoint("RIGHT", value, "LEFT", -10, 0)
  self.refreshers[#self.refreshers + 1] = function() value:SetText(fmt(get())) end
  self.y = self.y - 34
end

-- A choice between a few words, side by side: { { value, label }, … }
function Rows:Choice(label, choices, get, set)
  self:Label(label)
  local buttons = {}
  for i = #choices, 1, -1 do
    local value = choices[i][1]
    local b = pillButton(self.page, choices[i][2], 62, function() set(value) end)
    if buttons[i + 1] then b:SetPoint("RIGHT", buttons[i + 1], "LEFT", -4, 0) else b:SetPoint("TOPRIGHT", -18, self.y) end
    buttons[i] = b
  end
  self.refreshers[#self.refreshers + 1] = function()
    for i, b in ipairs(buttons) do b:SetAccent(choices[i][1] == get()) end
  end
  self.y = self.y - 34
end

-- Sound picker: "< name >". The arrows move to the next sound and play it; clicking the name replays it.
function Rows:Sound(label, key)
  self:Label(label)
  local after = pillButton(self.page, ">", 28, function() ns.Hud.CycleSound(key, 1); Options.Refresh() end)
  after:SetPoint("TOPRIGHT", -18, self.y)
  local name = pillButton(self.page, "", 150, function() ns.Hud.PreviewSound(key) end)
  name.label:SetFont(UI.FONT.body, 12, "")
  name:SetPoint("RIGHT", after, "LEFT", -4, 0)
  local before = pillButton(self.page, "<", 28, function() ns.Hud.CycleSound(key, -1); Options.Refresh() end)
  before:SetPoint("RIGHT", name, "LEFT", -4, 0)
  self.refreshers[#self.refreshers + 1] = function() name.label:SetText(ns.Hud.SoundName(key)) end
  self.y = self.y - 34
end

-- The same rows, for a setting of the zone the page is about.
function Rows:ZoneToggle(label, key)
  local zone = self.zone
  self:Toggle(label, function() return ns.db.zones[zone][key] end, function(v) ns.SetZone(zone, key, v) end)
end

function Rows:ZoneSize()
  local zone = self.zone
  self:Stepper(L["Size"], 0.6, 1.8, 0.1, percent, function() return ns.db.zones[zone].size end,
    function(v) ns.SetZone(zone, "size", v) end)
end

local function procPage(rows)
  local zone = rows.zone
  rows:ZoneToggle(L["Show"], "show")
  rows:ZoneToggle(L["Light wave"], "wave")
  rows:Choice(L["Shape"], { { "arc", L["Arc"] }, { "both", L["Both"] }, { "icon", L["Icon"] } },
    function() return ns.db.zones[zone].form end, function(v) ns.SetZone(zone, "form", v) end)
  rows:ZoneSize()
  rows:Sound(L["Sound"], zone)
end

-- title, where the zone is, and its rows
-- ------------------------------------------------------------------ Blizzard's Cooldown Manager
-- Is the game's own tracker there for Arcanum to follow? The text says it, and where to change it, with the names
-- the game gives its own menus. Second value: true if something is worth changing.
local FOLLOWED_LABEL = { heat = "Heating Up", barrage = "Missile Barrage", clear = "Clearcasting", blast = "Arcane Blast charges" }
local function path(...)
  return table.concat({ ... }, " > ")
end
function Options.ManagerText()
  local status, missing = State.Manager()
  if status == "on" then
    return L["Blizzard's Cooldown Manager is on: in combat, Arcanum follows your procs and stacks through it."]
  elseif status == "off" then
    -- (the page of the game's options exists only if the game has registered it; the command always works)
    local page = Settings and Settings.ADVANCED_OPTIONS_CATEGORY_ID and ADVANCED_OPTIONS_LABEL and ENABLE_COOLDOWN_VIEWER
    return string.format(L["Blizzard's Cooldown Manager is off: in combat, procs and stacks are tracked less reliably. To turn it on: %s."],
      page and path(OPTIONS or "Options", ADVANCED_OPTIONS_LABEL, ENABLE_COOLDOWN_VIEWER) or "/console cooldownViewerEnabled 1"), true
  elseif status == "hidden" then
    return string.format(L["Blizzard's Cooldown Manager is hidden: in combat, procs and stacks are tracked less reliably. To show it: %s."],
      path(HUD_EDIT_MODE_MENU or "Edit Mode", HUD_EDIT_MODE_SYSTEM_TRACKED_BUFFS or "Tracked Buffs",
        HUD_EDIT_MODE_SETTING_COOLDOWN_VIEWER_VISIBLE_SETTING or "Visibility")), true
  elseif status == "partial" then
    local names = {}
    for i, key in ipairs(missing) do names[i] = L[FOLLOWED_LABEL[key]] end
    return string.format(L["Blizzard's Cooldown Manager does not track: %s. In combat, Arcanum tracks them less reliably. To add them: %s."],
      table.concat(names, ", "),
      path(SLASH_COOLDOWNMANAGER1 or "/cdm", HUD_EDIT_MODE_SYSTEM_TRACKED_BUFFS or "Tracked Buffs")), true
  end
  return nil   -- (no Cooldown Manager here: nothing to say)
end

-- Said once in the chat, during a fight, when it stops being there; not again until it has worked in between.
ns:On("MANAGER", function(status, missing)
  local told = status ~= "on" and status and (status .. (missing and ":" .. table.concat(missing, ",") or "")) or nil
  if told and told ~= ns.db.managerTold then ns.Print((Options.ManagerText())) end
  if status then ns.db.managerTold = told end
end)

local PAGES = {
  all = { L["The whole HUD"], L["Click an area of the HUD to set it up."], function(rows)
    rows:Stepper(L["Size"], 0.6, 1.8, 0.05, percent, function() return ns.db.scale end, function(v) ns.Set("scale", v) end)
    rows:Stepper(L["Spread"], 80, 320, 10, function(v) return string.format("%d", v) end,
      function() return ns.db.spread end, function(v) ns.Set("spread", v) end)
    rows:Toggle(L["Sound when a proc fires"], function() return ns.db.sound end, function(v) ns.Set("sound", v) end)
    rows:Note(Options.ManagerText)
  end },
  clear = { L["Clearcasting"], L["Left of the character"], procPage },
  barrage = { L["Missile Barrage"], L["Right of the character"], procPage },
  heat = { L["Heating Up"], L["Below the character"], procPage },
  charges = { L["Arcane Blast charges"], L["Above the character"], function(rows)
    rows:ZoneToggle(L["Show"], "show")
    rows:ZoneToggle(L["Bar of the 18 seconds"], "bar")
    rows:ZoneSize()
  end },
  buffs = { L["Active buffs"], L["Above the charges"], function(rows)
    rows:ZoneToggle(L["Presence of Mind"], "pom")
    rows:ZoneToggle(L["Eureka"], "eureka")
    rows:ZoneToggle(L["Arcane Power"], "power")
    rows:ZoneToggle(L["Light wave"], "wave")
    rows:ZoneSize()
  end },
  remind = { L["Reminders before combat"], L["Below the character, out of combat"], function(rows)
    rows:ZoneToggle(L["Arcane Intellect"], "intellect")
    rows:ZoneToggle(L["Armor"], "armor")
    rows:ZoneToggle(L["Conjured water"], "water")
    rows:ZoneToggle(L["Conjured food"], "food")
    rows:ZoneToggle(L["Mana gem"], "gem")
    rows:ZoneSize()
  end },
}

local function buildPage(parent, key)
  local def = PAGES[key]
  local page = CreateFrame("Frame", nil, parent)
  page:SetSize(PAGE, BODY)
  page:SetPoint("TOPLEFT", STAGE, 0)
  local title = UI.Text(page, 16, C.text, UI.FONT.title)
  title:SetPoint("TOPLEFT", 20, -14)
  title:SetText(def[1])
  local where = UI.Text(page, 12, C.muted)
  where:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
  where:SetText(def[2])
  local rows = setmetatable({ page = page, zone = key, refreshers = {}, y = -58 }, Rows)
  def[3](rows)
  page.rows = rows
  return page
end

-- ------------------------------------------------------------------ the settings
-- The picture, the settings of the selected zone and the bottom row, in a frame W wide.
local function buildEditor(parent)
  local e = CreateFrame("Frame", nil, parent)
  e:SetSize(W, BODY + FOOT)
  local stage = CreateFrame("Frame", nil, e)
  stage:SetSize(STAGE, BODY)
  stage:SetPoint("TOPLEFT", 0, 0)
  if stage.SetClipsChildren then stage:SetClipsChildren(true) end   -- (a zone at 180 % may overflow)
  local back = UI.Tex(stage, "BACKGROUND", nil, C.panel, 1, nil, -8)
  back:SetAllPoints()
  local drawHud, play = drawPicture(stage)
  e.Play = play
  local pages, buttons, refreshers = {}, {}, {}
  e.pages, e.buttons, e.selected = pages, buttons, "all"

  function e.Select(key)
    e.selected = key
    e.Refresh()
  end
  function e.Refresh()
    local key = e.selected
    if not pages[key] then pages[key] = buildPage(e, key) end   -- (built the first time it is asked for)
    for k, page in pairs(pages) do page:SetShown(k == key) end
    for k, b in pairs(buttons) do b:Select(k == key) end
    for _, fn in ipairs(pages[key].rows.refreshers) do fn() end
    for _, fn in ipairs(refreshers) do fn() end
    drawHud()
  end
  for _, area in ipairs(AREAS) do
    buttons[area.key] = areaButton(stage, area, function() e.Select(area.key) end)
  end

  local line = UI.Tex(e, "ARTWORK", nil, C.edge, 0.3)
  line:SetSize(W, 1)
  line:SetPoint("TOPLEFT", 0, -BODY)
  toggle(e, refreshers, L["Enable the HUD"], 12, -BODY - 11, 200, function() return ns.db.enabled end,
    function(v) ns.Set("enabled", v) end)
  local diag = pillButton(e, L["Diagnostics"], 108, function() ns.Diag.Show() end)
  diag:SetPoint("TOPRIGHT", -18, -BODY - 11)
  local demo = pillButton(e, "", 108, function()
    State.SetDemo(not State.demo)
    Options.Refresh()
  end)
  demo:SetPoint("RIGHT", diag, "LEFT", -8, 0)
  local move = pillButton(e, "", 108, function() ns.Set("locked", not ns.db.locked) end)
  move:SetPoint("RIGHT", demo, "LEFT", -8, 0)
  refreshers[#refreshers + 1] = function()
    move.label:SetText(ns.db.locked and L["Move"] or L["Lock"])
    move:SetAccent(not ns.db.locked)
    demo.label:SetText(State.demo and L["Stop demo"] or L["Demo"])
    demo:SetAccent(State.demo)
  end
  editors[#editors + 1] = e
  return e
end

-- ------------------------------------------------------------------ window
function Options.Build()
  if frame then return frame end
  local f = CreateFrame("Frame", "ArcanumOptions", UIParent)
  f:SetFrameStrata("DIALOG")
  f:SetToplevel(true)
  f:SetClampedToScreen(true)
  f:SetPoint("CENTER", 0, 40)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:Hide()
  tinsert(UISpecialFrames, "ArcanumOptions")

  local glow = UI.Tex(f, "BACKGROUND", "glow", C.arcane, 0.16, "ADD", -8)
  glow:SetPoint("TOPLEFT", -90, 90)
  glow:SetPoint("BOTTOMRIGHT", 90, -90)
  UI.Panel(f, C.edge, 0.55, "BACKGROUND", -2, -1)
  UI.Panel(f, C.ink, 0.97, "BACKGROUND", -1, 0)

  local logo = UI.Tex(f, "ARTWORK", "logo")
  logo:SetSize(30, 30)
  logo:SetPoint("TOPLEFT", 20, -14)
  local title = UI.Text(f, 18, C.text, UI.FONT.title)
  title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, -1)
  title:SetText("Arcanum")
  local sub = UI.Text(f, 11, C.muted)
  sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
  sub:SetText(L["Arcane Mage HUD"] .. "  ·  v" .. ns.VERSION)

  local close = CreateFrame("Button", nil, f)
  close:SetSize(26, 26)
  close:SetPoint("TOPRIGHT", -14, -14)
  local cross = UI.Text(close, 18, C.muted, UI.FONT.body)
  cross:SetPoint("CENTER", 0, 0)
  cross:SetText("×")
  hover(close, function() cross:SetTextColor(1, 1, 1, 1) end,
    function() cross:SetTextColor(C.muted[1], C.muted[2], C.muted[3], 1) end)
  close:SetScript("OnClick", function() f:Hide() end)

  f:SetSize(W, 58 + BODY + FOOT)
  f.editor = buildEditor(f)
  f.editor:SetPoint("TOPLEFT", 0, -58)
  frame = f
  return f
end

function Options.Refresh()
  if not ns.db then return end
  for _, e in ipairs(editors) do e.Refresh() end
end
-- a change made here, by a command such as /arc scale, or by a reset
ns:On("SETTINGS", function(_, zone)
  Options.Refresh()
  for _, e in ipairs(editors) do e.Play(zone) end
end)

function Options.Toggle()
  local f = Options.Build()
  if f:IsShown() then
    f:Hide()
  else
    Options.Refresh()
    f:Show()
    f:Raise()
  end
end

-- ------------------------------------------------------------------ the game's Options > AddOns list
-- The same settings, as a panel in the game's own options, for players who look for an addon's settings
-- there. /arc keeps opening Arcanum's window, which also works when the game's options cannot be opened.
-- A client without this part of the interface simply gets no panel.
local function registerInGame()
  if Options.category or not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then
    return
  end
  local panel = CreateFrame("Frame", "ArcanumOptionsPanel")
  panel:Hide()
  local title = UI.Text(panel, 18, C.text, UI.FONT.title)
  title:SetPoint("TOPLEFT", 22, -16)
  title:SetText("Arcanum")
  local sub = UI.Text(panel, 11, C.muted)
  sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
  sub:SetText(L["Arcane Mage HUD"] .. "  ·  v" .. ns.VERSION)
  local hint = UI.Text(panel, 11, C.faint)
  hint:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", 0, -3)
  hint:SetText(L["/arc opens these settings anywhere, even in combat."])
  panel:SetScript("OnShow", function()
    if not panel.editor then   -- (built the first time the panel is opened)
      panel.editor = buildEditor(panel)
      panel.editor:SetPoint("TOPLEFT", 0, -78)
    end
    Options.Refresh()
  end)
  local ok, category = pcall(Settings.RegisterCanvasLayoutCategory, panel, "Arcanum")
  if not ok or not category then return end
  pcall(Settings.RegisterAddOnCategory, category)
  Options.category, Options.panel = category, panel
end
ns:On("START", function()
  local ok, err = pcall(registerInGame)
  if not ok then ns.Report(err) end
end)

-- ------------------------------------------------------------------ burst macro
-- Creates (or updates) the Eureka + Presence of Mind + Arcane Wrath macro with the exact names the game
-- gives the spells. Typing them by hand fails easily: in French, "Eurêka !" contains a non-breaking space
-- before the exclamation mark.
local MACRO_NAME = "ArcBurst"

local function makeMacro()
  local Spells = ns.Spells
  if InCombatLockdown and InCombatLockdown() then
    ns.Print(L["macros cannot be edited in combat. Try again out of combat."])
    return false
  end
  if not (CreateMacro and EditMacro and GetMacroIndexByName) then
    ns.Print(L["this client does not let addons create macros."])
    return false
  end
  local wrath = Spells.Known("wrath") and Spells.Name("wrath")
  if not wrath then
    ns.Print(L["your character does not know Arcane Wrath yet."])
    return false
  end
  -- After an instant spell, the game refuses the next spell of the same key press ("another action is in
  -- progress"). /stopcasting between two spells lifts that block: the classic Presence of Mind + spell macro.
  local lines, used = { "#showtooltip " .. wrath }, {}
  for _, key in ipairs({ "eureka", "pom" }) do
    local name = Spells.Known(key) and Spells.Name(key)
    if name then
      lines[#lines + 1] = "/cast " .. name
      lines[#lines + 1] = "/stopcasting"
      used[#used + 1] = name
    end
  end
  lines[#lines + 1] = "/cast " .. wrath
  used[#used + 1] = wrath
  local body = table.concat(lines, "\n")
  local okIndex, index = pcall(GetMacroIndexByName, MACRO_NAME)
  local ok
  if okIndex and type(index) == "number" and index > 0 then
    ok = pcall(EditMacro, index, MACRO_NAME, nil, body)
  else
    local id
    ok, id = pcall(CreateMacro, MACRO_NAME, 134400, body, true)
    ok = ok and id ~= nil
  end
  if not ok then
    ns.Print(L["could not create the macro (no room left in your character macros?)."])
    return false
  end
  ns.Print(string.format(L["macro \"%s\" ready: %s. Open /macro, your character's tab, and drag it to your bar."],
    MACRO_NAME, table.concat(used, " + ")))
  return true
end
Options.MakeMacro = makeMacro

-- ------------------------------------------------------------------ sounds
-- /arc sounds                : play the sound of each proc
-- /arc sound 3071            : play a game sound, by its id
-- /arc sound barrage 3071    : play that game sound when Missile Barrage fires (or "clear": Clearcasting, "heat": Heating Up)
-- /arc sound barrage voice   : have the game voice say the proc's name
-- /arc sound barrage none    : no sound for that proc
-- /arc sound barrage         : back to the default sound
local SOUND_KEYS = {
  clear = "clear", clearcasting = "clear", claires = "clear",
  barrage = "barrage",
  heat = "heat", pyro = "heat", rechauffement = "heat", ["réchauffement"] = "heat",
  echauffement = "heat", ["échauffement"] = "heat",
}
local SOUND_LABEL = { clear = "Clearcasting", barrage = "Missile Barrage", heat = "Heating Up" }

local function soundCommand(arg)
  local a, b = arg:match("^(%S*)%s*(%S*)")
  if a == "" then
    ns.Hud.TestSounds()
    return
  end
  local id = tonumber(a)
  if id then
    ns.Print(string.format(ns.Hud.PlayKit(id) and L["game sound %d."] or L["the game plays nothing for sound %d."], id))
    return
  end
  local key = SOUND_KEYS[a]
  if not key then
    ns.Print(L["/arc sound 3071 plays a game sound; /arc sound barrage 3071 picks it (clear, barrage or heat); /arc sound barrage goes back to the default."])
    return
  end
  if type(ns.db.soundKit) ~= "table" then ns.db.soundKit = {} end
  id = tonumber(b)
  if b == "voice" or b == "voix" then
    if ns.Hud.CanSpeak() then
      ns.db.soundKit[key] = "voice"
      ns.Hud.PreviewSound(key)
      ns.Print(string.format(L["%s: game voice."], L[SOUND_LABEL[key]]))
    else
      ns.Print(L["this client has no text-to-speech voice installed: nothing changed."])
    end
  elseif b == "none" or b == "aucun" then
    ns.db.soundKit[key] = "none"
    ns.Print(string.format(L["%s: no sound."], L[SOUND_LABEL[key]]))
  elseif not id or id <= 0 then
    ns.db.soundKit[key] = nil
    ns.Print(string.format(L["%s: default sound."], L[SOUND_LABEL[key]]))
  elseif ns.Hud.PlayKit(id) then
    ns.db.soundKit[key] = id
    ns.Print(string.format(L["%s: game sound %d."], L[SOUND_LABEL[key]], id))
  else
    ns.Print(string.format(L["the game plays nothing for sound %d: nothing changed."], id))
  end
end

-- ------------------------------------------------------------------ commands
-- English commands, with their French aliases.
local HELP = {
  "/arc: open the settings",
  "/arc demo: watch the HUD play a full cycle",
  "/arc lock: move the HUD, then lock it in place",
  "/arc scale 120: HUD size, in percent",
  "/arc spread 150: distance between your character and the zones (80 to 320)",
  "/arc decor: switch the procs between rune arcs and spell icons",
  "/arc sounds: play the sound of each proc",
  "/arc sound 3071: play a game sound; /arc sound barrage 3071: pick it (clear, barrage or heat)",
  "/arc sound barrage voice: have the game voice say the proc's name (none: no sound); sounds can also be picked in the settings",
  "/arc macro: create the burst macro (Eureka + Presence of Mind + Arcane Wrath) with the exact spell names",
  "/arc diag: a report to copy (spells found, signals read in combat)",
  "/arc reset: restore the default settings",
}

local ALIAS = {
  [""] = "options", options = "options", config = "options",
  demo = "demo",
  lock = "lock", unlock = "lock", move = "lock", verrou = "lock", deplacer = "lock",
  scale = "scale", size = "scale", taille = "scale",
  spread = "spread", ecart = "spread", ["écart"] = "spread",
  decor = "decor", ["décor"] = "decor",
  sounds = "sound", sound = "sound", sons = "sound", son = "sound",
  macro = "macro",
  diag = "diag", report = "diag", rapport = "diag",
  reset = "reset",
}

SLASH_ARCANUM1 = "/arc"
SLASH_ARCANUM2 = "/arcanum"
SlashCmdList.ARCANUM = function(msg)
  if not ns.db then ns.InitDB() end
  msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  local word, arg = msg:match("^(%S*)%s*(.-)$")
  local cmd = ALIAS[word]
  if not ns.started then
    if not ns.isMage and cmd ~= "demo" then
      ns.Print(L["is made for mages. Type /arc demo to see the HUD anyway."])
      return
    end
    ns.Start()
  end
  if cmd == "options" then
    Options.Toggle()
  elseif cmd == "demo" then
    State.SetDemo(not State.demo)
    ns.Print(State.demo and L["demo started (/arc demo to stop it)."] or L["demo stopped."])
    Options.Refresh()
  elseif cmd == "lock" then
    ns.Set("locked", not ns.db.locked)
    ns.Print(ns.db.locked and L["HUD locked."] or L["HUD unlocked: drag it, then /arc lock."])
  elseif cmd == "scale" then
    local v = tonumber(arg)
    if v and v >= 60 and v <= 180 then
      ns.Set("scale", v / 100)
    else
      ns.Print(L["size between 60 and 180, for example /arc scale 120."])
    end
  elseif cmd == "decor" then
    local zones, arcs = ns.db.zones, false
    for _, key in ipairs({ "clear", "barrage", "heat" }) do arcs = arcs or zones[key].form ~= "icon" end
    for _, key in ipairs({ "clear", "barrage", "heat" }) do ns.SetZone(key, "form", arcs and "icon" or "arc") end
    ns.Print(arcs and L["procs shown as spell icons."] or L["procs shown as rune arcs."])
  elseif cmd == "spread" then
    local v = tonumber(arg)
    if v and v >= 80 and v <= 320 then
      ns.Set("spread", v)
    else
      ns.Print(L["spread between 80 and 320, for example /arc spread 150."])
    end
  elseif cmd == "sound" then
    soundCommand(arg)
    Options.Refresh()
  elseif cmd == "macro" then
    makeMacro()
  elseif cmd == "diag" then
    ns.Diag.Show()
  elseif cmd == "reset" then
    ns.ResetDB()
    ns.Print(L["default settings restored."])
  else
    for _, line in ipairs(HELP) do ns.Print(L[line]) end
  end
end
