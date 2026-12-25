-- Arcanum — the rune arc: a proc's timer.
--
-- It is the proc alert artwork painted by Blizzard for Arcane Missiles, read from the game files (FILE: its
-- id): a large arc engraved with runes, twice as tall as it is wide. The arc empties as the proc runs out:
-- the lit part is a crop of the image, laid over the same image, dimmed. In the last seconds the whole arc
-- turns white and beats faster: what is left of the lit part is then too thin to be noticed.
--
-- An arc stands on the left or the right of the character and empties from top to bottom, or lies below it
-- (the same image, turned a quarter) and empties from left to right.
local ADDON, ns = ...
local UI = ns.UI
local C = UI.C

local Arc = {}
ns.Arc = Arc

local FILE = 449486
local W, H = 128, 256        -- on the sides
local LYING = 0.72           -- below the character: size relative to the sides
local LAST = 3               -- the arc turns white when it reads this many seconds
local INWARD, ABOVE = 34, 52 -- the seconds: inside the curve, toward the character
local TIME, TIME_LAST = 24, 34
local UNLIT = { 0.46, 0.43, 0.58 }
local WHITE = { 1, 1, 1 }

Arc.FILE, Arc.LAST = FILE, LAST

local sin, min, max, floor = math.sin, math.min, math.max, math.floor

-- The part of the image left once `cut` (0 to 1) of the arc has been emptied. The image is an arc that stands
-- on the left; it is mirrored for the right, and turned a quarter to lie below the character.
local function crop(tex, side, cut)
  if side == "left" then
    tex:SetTexCoord(0, 1, cut, 1)
  elseif side == "right" then
    tex:SetTexCoord(1, 0, cut, 1)
  else
    tex:SetTexCoord(1, cut, 0, cut, 1, 1, 0, 1)
  end
end

-- side: "left", "right" or "below". color: the proc's; native: keep the image's own colors when lit.
function Arc.New(parent, side, color, native)
  local a = CreateFrame("Frame", nil, parent)
  a.side, a.native = side, native
  if side == "below" then a.w, a.h = H * LYING, W * LYING else a.w, a.h = W, H end
  a:SetSize(a.w, a.h)
  for i, name in ipairs({ "unlit", "lit", "echo" }) do
    local tex = a:CreateTexture(nil, "BACKGROUND", nil, i - 4)
    tex:SetTexture(FILE)
    tex:SetSize(a.w, a.h)
    crop(tex, side, 0)
    a[name] = tex
  end
  a.unlit:SetPoint("CENTER")
  a.unlit:SetDesaturated(true)
  local edge = side == "below" and "RIGHT" or "BOTTOM"   -- the end that stays lit the longest
  a.lit:SetPoint(edge, a.unlit, edge)
  a.echo:SetPoint("CENTER")
  a.echo:SetBlendMode("ADD")
  a.echo:SetAlpha(0)
  a.time = UI.Text(a, TIME, C.text, UI.FONT.body, "OUTLINE")
  if side == "below" then
    a.time:SetPoint("CENTER", 0, ABOVE)
  else
    a.time:SetPoint("CENTER", side == "left" and INWARD or -INWARD, 0)
  end
  a.pop, a.scale, a.numbers = 0, 1, true
  Arc.Tint(a, color[1], color[2], color[3])
  Arc.Draw(a, 1, nil)
  return a
end

local function paint(a)
  local r, g, b, last = a.r, a.g, a.b, a.last
  local own = a.native and not last
  local lit = (last or own) and WHITE or a
  for _, tex in ipairs({ a.lit, a.echo }) do
    tex:SetDesaturated(not own)
    if lit == a then tex:SetVertexColor(r, g, b) else tex:SetVertexColor(1, 1, 1) end
  end
  local dim = last and WHITE or UNLIT
  a.unlit:SetVertexColor(dim[1], dim[2], dim[3])
  a.time:SetFont(UI.FONT.body, last and TIME_LAST or TIME, "OUTLINE")
  if last then
    a.time:SetTextColor(1, 1, 1, 1)
  else   -- a lighter shade of the proc's color
    a.time:SetTextColor(0.55 + 0.45 * r, 0.55 + 0.45 * g, 0.55 + 0.45 * b, 1)
  end
  Arc.Pulse(a, 0)
end

function Arc.Tint(a, r, g, b)
  if r == a.r and g == a.g and b == a.b then return end
  a.r, a.g, a.b = r, g, b
  paint(a)
end

-- frac: the part still lit (1: whole). left: the seconds left, or nil when they are unknown.
function Arc.Draw(a, frac, left)
  local text, last = "", false
  if left then
    local v, unit = UI.GameTime(left)
    text = unit == "m" and (v .. "m") or tostring(v)
    last = unit == "s" and v <= LAST
  end
  if not a.numbers then text = "" end
  if text ~= a.text then
    a.text = text
    a.time:SetText(text)
  end
  if last ~= a.last then
    a.last = last
    paint(a)
  end
  local below = a.side == "below"
  local along = below and a.w or a.h
  local px = floor(min(1, max(0, frac)) * along + 0.5)   -- whole pixels: nothing is redrawn in between
  if px == a.px and a.scale == a.scaleDrawn then return end
  a.px, a.scaleDrawn = px, a.scale
  local k = a.scale
  a.unlit:SetSize(a.w * k, a.h * k)
  a.lit:SetShown(px > 0)
  if px > 0 then
    if below then a.lit:SetSize(px * k, a.h * k) else a.lit:SetSize(a.w * k, px * k) end
    crop(a.lit, a.side, 1 - px / along)
  end
end

-- The same, from the end of the proc and its duration; nil: unknown, the arc stays whole, without a number.
function Arc.Tick(a, now, expire, total)
  if expire and total and total > 0 then
    Arc.Draw(a, (expire - now) / total, max(0, expire - now))
  else
    Arc.Draw(a, 1, nil)
  end
end

function Arc.Pulse(a, pulse)
  a.lit:SetAlpha(0.60 + 0.40 * pulse)
  a.unlit:SetAlpha(a.last and 0.45 + 0.45 * pulse or 0.34)
end

-- The light wave when the proc arrives: an echo of the arc, which expands and fades.
function Arc.Wave(a, now)
  a.waveAt = now
end

function Arc.StopWave(a)
  a.waveAt = nil
  a.echo:SetAlpha(0)
end

-- One frame. pop: 1 when the proc arrives, then 0 (the arc is slightly larger as it arrives).
function Arc.Animate(a, now, pop)
  a.scale = 1 + pop * 0.08
  Arc.Pulse(a, 0.5 + 0.5 * sin(now * (a.last and 9 or 4.4)))
  if not a.waveAt then return end
  local t = (now - a.waveAt) / 0.6
  if t >= 1 then
    Arc.StopWave(a)
  else
    local e = 1 + 0.45 * (1 - (1 - t) * (1 - t))   -- slows down at the end of its course
    a.echo:SetSize(a.w * e, a.h * e)
    a.echo:SetAlpha((1 - t) * 0.8)
  end
end
