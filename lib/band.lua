-- the demo band: eight bars in D minor, written for this script.
-- Dm9 | Dm9 | Bbmaj9 | Bbmaj9 | Gm9 | Gm9 | A7sus4 | A7
-- Each part is a list of events on sixteenths (0-127): { step, ... }.

local B = {}

B.NAMES = { "drums", "bass", "keys", "lead" }

-- drums: { step, kind, vel }  1 kick 2 snare 3 clap 4 hat 5 open hat
function B.drums()
  local ev = {}
  local function add(s, k, v) ev[#ev + 1] = { s, k, v } end
  for bar = 0, 7 do
    local b = bar * 16
    local last = (bar == 7)
    for _, st in ipairs({ 0, 4, 8, 12 }) do add(b + st, 1, (st == 0) and 1.0 or 0.92) end
    if bar == 3 then add(b + 14, 1, 0.62) end
    add(b + 4, 2, 0.9); add(b + 4, 3, 0.62)
    if not last then add(b + 12, 2, 0.92); add(b + 12, 3, 0.66) end
    for st = 0, 15 do
      if st % 4 == 2 then
        if not (last and st == 14) then add(b + st, 5, 0.5) end
      elseif not (last and st >= 12) then
        add(b + st, 4, (st % 4 == 0) and 0.55 or 0.34)
      end
    end
    add(b + 7, 2, 0.2)
    if bar % 2 == 1 and not last then add(b + 15, 2, 0.24) end
    if last then
      add(b + 12, 2, 0.6); add(b + 13, 2, 0.55); add(b + 14, 2, 0.72); add(b + 15, 2, 0.88)
      add(b + 12, 3, 0.5); add(b + 14, 4, 0.4)
    end
  end
  table.sort(ev, function(a, c) return a[1] < c[1] end)
  return ev
end

local ROOTS = { 38, 38, 34, 34, 31, 31, 33, 33 }     -- D2 Bb1 G1 A1
local APPROACH = { [2] = -2, [4] = -1, [6] = 1, [8] = 4 }  -- the last note of each pair walks to the next root

-- bass: { step, note, vel, len (steps) }
function B.bass()
  local ev = {}
  local PAT = { { 2, 0, 2, 0.9 }, { 5, 12, 1, 0.55 }, { 6, 0, 2, 0.8 }, { 10, 0, 2, 0.9 }, { 13, 12, 1, 0.55 }, { 14, 0, 2, 0.8 } }
  for bar = 0, 7 do
    local r = ROOTS[bar + 1]
    for _, p in ipairs(PAT) do
      local n = r + p[2]
      if p[1] == 14 and APPROACH[bar + 1] then n = r + APPROACH[bar + 1] + ((bar == 7) and 0 or 12) end
      ev[#ev + 1] = { bar * 16 + p[1], n, p[4], p[3] }
    end
  end
  return ev
end

local VOICINGS = {
  { 53, 57, 60, 64 },    -- Dm9 (F A C E)
  { 53, 57, 60, 62 },    -- Bbmaj9 (F A C D)
  { 53, 57, 58, 62 },    -- Gm9 (F A Bb D)
  { 55, 57, 62, 64 },    -- A7sus4 (G A D E)
}
local A7 = { 55, 57, 61, 64 }

-- keys: { step, notes, vel, len }
function B.keys()
  local ev = {}
  local A_ = { { 0, 6, 0.72 }, { 6, 4, 0.55 }, { 10, 6, 0.62 } }
  local B_ = { { 2, 4, 0.6 }, { 6, 6, 0.66 }, { 12, 4, 0.5 } }
  for bar = 0, 7 do
    local v = VOICINGS[bar // 2 + 1]
    if bar == 7 then v = A7 end
    for _, h in ipairs((bar % 2 == 0) and A_ or B_) do
      ev[#ev + 1] = { bar * 16 + h[1], v, h[3], h[2] }
    end
  end
  return ev
end

-- lead: { step, note, vel, len }
local MEL = {
  { 0, 69, 3 }, { 3, 72, 3 }, { 6, 74, 4 }, { 10, 76, 2 }, { 12, 74, 4 },
  { 16, 72, 2 }, { 18, 69, 6 }, { 26, 67, 2 }, { 28, 69, 4 },
  { 32, 77, 3 }, { 35, 76, 3 }, { 38, 74, 4 }, { 42, 72, 2 }, { 44, 74, 4 },
  { 48, 69, 8 }, { 56, 65, 2 }, { 58, 67, 2 }, { 60, 69, 4 },
  { 64, 70, 3 }, { 67, 74, 3 }, { 70, 77, 4 }, { 74, 76, 2 }, { 76, 74, 4 },
  { 80, 72, 2 }, { 82, 74, 6 }, { 88, 69, 8 },
  { 96, 76, 3 }, { 99, 74, 3 }, { 102, 76, 4 }, { 106, 79, 2 }, { 108, 76, 4 },
  { 112, 73, 4 }, { 116, 76, 2 }, { 118, 74, 2 }, { 120, 73, 2 }, { 122, 69, 6 },
}
function B.lead()
  local ev = {}
  for _, m in ipairs(MEL) do
    ev[#ev + 1] = { m[1], m[2], (m[1] % 4 == 0) and 0.8 or 0.66, m[3] }
  end
  return ev
end

-- every part as { step, layer, ... }, in order of time
function B.part(L)
  if L == 1 then return B.drums() end
  if L == 2 then return B.bass() end
  if L == 3 then return B.keys() end
  return B.lead()
end

return B
