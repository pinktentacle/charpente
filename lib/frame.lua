-- the timber frame: each section a bay under the roof, the roofline the
-- energy curve. The members of a bay are the layers that play in it:
--   the tie beam (along the ground)   the rhythm, what it all stands on
--   the king post (upright, centre)   the bass
--   the two struts (diagonals)        the chords
--   the collar (high, across)         the melody
-- the posts and rafters are the frame itself, always there.

local F = {}

local function lv(x) return util.clamp(math.floor(x + 0.5), 0, 15) end
F.lv = lv

-- boxes and lines of the same level wait and are drawn together (a frame
-- has hundreds of them): F.batch() ... F.flush(); brighter ones land on top
local batch, lines = nil, nil
function F.batch() batch, lines = {}, {} end
function F.flush()
  if not batch then return end
  local b, ln = batch, lines
  batch, lines = nil, nil
  for l = 1, 15 do
    local t = b[l]
    if t then
      screen.level(l)
      for i = 1, #t, 4 do screen.rect(t[i], t[i + 1], t[i + 2], t[i + 3]) end
      screen.fill()
    end
    t = ln[l]
    if t then
      screen.level(l)
      for i = 1, #t, 4 do
        screen.move(t[i], t[i + 1])
        screen.line(t[i + 2], t[i + 3])
      end
      screen.stroke()
    end
  end
end

function F.box(x, y, w, h, l)
  l = lv(l)
  if l <= 0 then return end
  if batch then
    local t = batch[l]
    if not t then t = {}; batch[l] = t end
    t[#t + 1] = x; t[#t + 1] = y; t[#t + 1] = w; t[#t + 1] = h
  else
    screen.level(l)
    screen.rect(x, y, w, h)
    screen.fill()
  end
end

function F.vline(x, y0, y1, l)
  local a, b = math.floor(math.min(y0, y1) + 0.5), math.floor(math.max(y0, y1) + 0.5)
  F.box(math.floor(x + 0.5), a, 1, b - a + 1, l)
end

function F.hline(x0, x1, y, l)
  local a, b = math.floor(math.min(x0, x1) + 0.5), math.floor(math.max(x0, x1) + 0.5)
  F.box(a, math.floor(y + 0.5), b - a + 1, 1, l)
end

function F.seg(x0, y0, x1, y1, l)
  l = lv(l)
  if l <= 0 then return end
  local a, b, c, d = math.floor(x0) + 0.5, math.floor(y0) + 0.5, math.floor(x1) + 0.5, math.floor(y1) + 0.5
  if lines then
    local t = lines[l]
    if not t then t = {}; lines[l] = t end
    t[#t + 1] = a; t[#t + 1] = b; t[#t + 1] = c; t[#t + 1] = d
  else
    screen.level(l)
    screen.move(a, b)
    screen.line(c, d)
    screen.stroke()
  end
end

-- where the collar meets the rafters at height hm
local function collar_x(x, w, hl, hc, hr, hm)
  local xc = x + w / 2
  local xl = (hl >= hm or hc <= hl) and (x + 1) or (x + (hm - hl) / (hc - hl) * w / 2)
  local xr = (hr >= hm or hc <= hr) and (x + w - 1) or (x + w - (hm - hr) / (hc - hr) * w / 2)
  return math.max(xl, x + 1), math.min(xr, x + w - 1), xc
end

-- the member's points, for drawing or for animating
function F.members(x, w, gy, hl, hc, hr)
  local xc = math.floor(x + w / 2)
  local hm = hc * 0.68
  local xl, xr = collar_x(x, w, hl, hc, hr, hm)
  return {
    tie = { x + 1, gy - 1, x + w - 1, gy - 1 },
    king = { xc, gy - 2, xc, gy - hc + 1 },
    strut_l = { xc, gy - 2, x + w / 4, gy - (hl + hc) / 2 },
    strut_r = { xc, gy - 2, x + 3 * w / 4, gy - (hc + hr) / 2 },
    collar = { xl, gy - hm, xr, gy - hm },
    raft_l = { x, gy - hl, xc, gy - hc },
    raft_r = { xc, gy - hc, x + w, gy - hr },
    post_l = { x, gy, x, gy - hl },
    post_r = { x + w, gy, x + w, gy - hr },
  }
end

local function draw_m(p, l, f)
  f = f or 1
  if l <= 0 or f <= 0 then return end
  local x1, y1 = p[1] + (p[3] - p[1]) * f, p[2] + (p[4] - p[2]) * f
  if p[1] == p[3] then F.vline(p[1], p[2], y1, l)
  elseif p[2] == p[4] then F.hline(p[1], x1, p[2], l)
  else F.seg(p[1], p[2], x1, y1, l) end
end
F.draw_m = draw_m

-- a bay: left edge x, width w, ground gy, the roof's height at its left
-- edge, centre and right edge; m = levels of { tie, king, struts, collar }
-- (0: not there), fl the frame's level, rp: its right post too
function F.bay(x, w, gy, hl, hc, hr, m, fl, rp)
  local P = F.members(x, w, gy, hl, hc, hr)
  if hc >= 6 then
    draw_m(P.strut_l, m[3]); draw_m(P.strut_r, m[3])
    draw_m(P.king, m[2])
    if hc >= 10 then draw_m(P.collar, m[4]) end
  end
  draw_m(P.tie, m[1])
  draw_m(P.post_l, fl * 0.6)
  if rp then draw_m(P.post_r, fl * 0.6) end
  draw_m(P.raft_l, fl); draw_m(P.raft_r, fl)
  return P
end

-- the roof's heights at each bay's edges: halfway between neighbours, an
-- eave at the ends
function F.edges(h, i, n)
  local hc = h[i]
  local hl = (i > 1 and h[i - 1] > 0) and (h[i - 1] + hc) / 2 or hc * 0.45
  local hr = (i < n and h[i + 1] > 0) and (h[i + 1] + hc) / 2 or hc * 0.45
  return hl, hc, hr
end

return F
