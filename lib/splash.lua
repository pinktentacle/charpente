-- the opening: a frame is raised on the ground, bay by bay and beam by
-- beam (posts, tie beam, king post, struts, rafters, collar), each bay as
-- tall as a section of a piece. The title is lowered onto it, the roofline
-- lights up from end to end (the energy curve), and a playhead runs along
-- the frame. Silent; any key skips it.

local Title = include("lib/title")
local F = include("lib/frame")

local S = {}

S.DUR = 3.2
local WORD = "charpente"
local SC = 2
local TY = 2
local GY = 52
local CURVE = { 2, 3, 4, 5, 7, 7, 3, 5, 8, 8, 3 }
local W = 10
local X0 = math.floor((128 - #CURVE * W) / 2)
local BAY0, BAY_GAP = 0.22, 0.11
-- each beam: when it starts in its bay, how long it takes
local BEAMS = {
  { "post_l", 0.00, 0.14 }, { "tie", 0.08, 0.12 }, { "king", 0.15, 0.12 },
  { "strut_l", 0.22, 0.12 }, { "strut_r", 0.24, 0.12 }, { "raft_l", 0.30, 0.13 },
  { "raft_r", 0.33, 0.13 }, { "collar", 0.42, 0.10 },
}
local TITLE0, LETTER = 1.25, 0.075
local RIDGE0, RIDGE = 1.95, 0.4
local SWEEP0 = 2.35

local function ease(x) x = util.clamp(x, 0, 1); return 1 - (1 - x) ^ 3 end
local lv = F.lv

local H, P
local function layout()
  if H then return end
  H, P = {}, {}
  for i, e in ipairs(CURVE) do H[i] = 3 + 3 * e end
  for i = 1, #CURVE do
    local hl, hc, hr = F.edges(H, i, #CURVE)
    P[i] = F.members(X0 + (i - 1) * W, W, GY, hl, hc, hr)
  end
end

function S.draw(t)
  layout()
  screen.clear()
  screen.line_width(1)
  local fade = 1
  if t > S.DUR - 0.35 then fade = util.clamp((S.DUR - t) / 0.35, 0, 1) end
  local n = #CURVE
  -- the ground, drawn out
  local g = ease(t / 0.3)
  F.hline(X0 - 4, X0 - 4 + (n * W + 8) * g, GY, 4 * fade)
  -- the playhead at the end
  local sweep = (t > SWEEP0) and (t - SWEEP0) / (S.DUR - SWEEP0 - 0.1) or nil
  local sx = sweep and (X0 + sweep * n * W) or nil
  -- the bays, beam by beam
  for i = 1, n do
    local tb = BAY0 + (i - 1) * BAY_GAP
    local near = sx and math.max(0, 1 - math.abs(sx - (X0 + (i - 0.5) * W)) / (W * 1.2)) or 0
    for _, b in ipairs(BEAMS) do
      local a = t - tb - b[2]
      if a > 0 then
        local f = ease(a / b[3])
        local land = (a > b[3]) and math.exp(-(a - b[3]) / 0.1) or 0
        local frame = b[1]:sub(1, 4) == "post" or b[1]:sub(1, 4) == "raft"
        local base = frame and 9 or 6
        if b[1] == "collar" and H[i] < 10 then f = 0 end
        F.draw_m(P[i][b[1]], (base + (15 - base) * math.max(land, (a < b[3]) and 1 or 0, near)) * fade, f)
      end
    end
    if i == n and t > tb + 0.1 then
      local a = t - tb - 0.1
      F.draw_m(P[i].post_r, 9 * 0.6 * fade, ease(a / 0.14))
    end
  end
  -- the roofline lights up, end to end
  if t > RIDGE0 then
    local a = util.clamp((t - RIDGE0) / RIDGE, 0, 1)
    local glow = (t < RIDGE0 + RIDGE + 0.3) and 1 or math.max(0.35, 1 - (t - RIDGE0 - RIDGE - 0.3) * 1.5)
    local upto = a * n
    for i = 1, n do
      if i - 1 < upto then
        local f = util.clamp(upto - (i - 1), 0, 1)
        local p = P[i].raft_l
        local q = P[i].raft_r
        local l = 15 * glow * fade
        F.draw_m(p, l, math.min(1, f * 2))
        if f > 0.5 then F.draw_m(q, l, (f - 0.5) * 2) end
      end
    end
  end
  if sx then F.vline(sx, GY - 1, GY - 30, 12 * fade) end
  -- the title, lowered onto the frame letter by letter
  local x0 = math.floor(64 - Title.cells(WORD) * SC / 2)
  Title.draw(WORD, x0, TY, SC, function(j)
    local a = t - TITLE0 - (j - 1) * LETTER
    if a <= 0 then return 0, 0, nil end
    local e = ease(a / 0.28)
    local bounce = (a > 0.28) and math.sin(math.min((a - 0.28) / 0.12, 1) * math.pi) * 1.5 or 0
    local dy = -24 * (1 - e) + bounce
    return 0, math.floor(dy + 0.5), (11 + 4 * math.exp(-math.max(a - 0.28, 0) / 0.15)) * fade
  end, true)
  -- the line under it
  if t > SWEEP0 - 0.1 then
    local a = util.clamp((t - SWEEP0 + 0.1) / 0.4, 0, 1)
    screen.font_face(1)
    screen.font_size(8)
    screen.level(lv(6 * a * fade))
    screen.move(64, 62)
    screen.text_center("your loop, raised into a song")
  end
  screen.update()
end

-- the grid: the columns rise, one per section, then the playhead runs
function S.grid(g, t, cols, rows)
  local h = rows // 8
  local n = math.min(#CURVE, cols)
  local function column(x, top, l, under)
    for k = 1, top * h do g:led(x, rows + 1 - k, (k > (top - 1) * h) and l or under) end
  end
  for x = 1, n do
    local a = t - BAY0 - (x - 1) * BAY_GAP
    if a > 0 then
      column(x, math.min(CURVE[x], math.floor(ease(a / 0.45) * CURVE[x] + 0.5)), 10, 3)
    end
  end
  if t > SWEEP0 then
    local x = math.floor((t - SWEEP0) / (S.DUR - SWEEP0 - 0.1) * #CURVE) + 1
    if x >= 1 and x <= n then column(x, CURVE[x], 15, 15) end
  end
end

return S
