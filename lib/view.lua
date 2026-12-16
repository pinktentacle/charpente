-- the screen: two pages.
--   the layers  four lanes, the outline of what each one recorded; the
--               loop's playhead; the count-in and the tape as it records
--   the roof    the piece: a bay of the frame per section, as tall as its
--               energy, its members the layers that play; the section's
--               name, the playhead, and under the ground the layers bar
--               by bar

local Title = include("lib/title")
local F = include("lib/frame")

local V = {}
local lv = F.lv
local box = F.box

local function text(x, y, s, l, align)
  screen.level(lv(l))
  screen.move(x, y)
  if align == "r" then screen.text_right(s)
  elseif align == "c" then screen.text_center(s)
  else screen.text(s) end
end

local function page_dots(page)
  for i = 1, 2 do box(121 + (i - 1) * 4, 1, 2, 2, (i == page) and 12 or 2) end
end

-- a hint on a black ground, over what is under it
local function hint(x, y, s, l)
  local w = screen.text_extents(s)
  screen.level(0)
  screen.rect(math.floor(x - w / 2) - 2, y - 7, w + 4, 9)
  screen.fill()
  text(x, y, s, l, "c")
end

V.GY = 55
function V.height(e) return (e and e > 0) and (6 + 4 * e) or 0 end

-- the bays' layout for a number of columns
function V.layout(n)
  n = math.max(n, 8)
  local w = util.clamp(math.floor(126 / n), 7, 15)
  return math.floor((128 - n * w) / 2), w, n
end

-- ------------------------------------------------------------------------
-- the roof

function V.roof(d, now)
  local GY = V.GY
  local x0, w, n = V.layout(d.ncols)
  local h = {}
  for c = 1, n do h[c] = V.height(d.curve[c]) end
  local by_col = {}
  for _, s in ipairs(d.secs) do by_col[s.col] = s end
  local cur = d.pos and d.pos.col
  local blink = 0.5 + 0.5 * math.cos(now * 6)

  F.batch()
  -- the ground, with the empty columns as gaps
  for c = 1, n do
    local x = x0 + (c - 1) * w
    if h[c] > 0 then
      box(x, GY, w + 1, 1, 3)
    else
      for xx = x, x + w - 1, 2 do box(xx, GY, 1, 1, 2) end
    end
  end

  -- the bays
  for c = 1, n do
    local s = by_col[c]
    if s then
      local x = x0 + (c - 1) * w
      local hl, hc, hr = F.edges(h, c, n)
      local here = (cur == c)
      -- what each layer does in it, worked out once per plan
      local vw = s.view
      if not vw then
        vw = { m = {}, runs = {} }
        for L = 1, 4 do
          local mx, sum = 0, 0
          for b = 1, 8 do mx = math.max(mx, s.show[b][L]); sum = sum + s.show[b][L] end
          vw.m[L] = (mx > 0) and (sum / 8) or -1
          -- the lane: runs of bars at one level
          local runs, b = {}, 1
          while b <= 8 do
            local v = s.show[b][L]
            local l = (v > 0) and lv(2 + 8 * v) or 0
            local e = b
            while e < 8 and ((s.show[e + 1][L] > 0) and lv(2 + 8 * s.show[e + 1][L]) or 0) == l do e = e + 1 end
            if l > 0 then runs[#runs + 1] = { b, e, l } end
            b = e + 1
          end
          vw.runs[L] = runs
        end
        s.view = vw
      end
      -- while it plays, the bay under the playhead stands out
      local m = {}
      for L = 1, 4 do
        local a = vw.m[L]
        m[L] = (a < 0) and 0 or (d.playing and (1.5 + 2.5 * a) or (2 + 6 * a))
      end
      if here then
        m = {}
        for L = 1, 4 do
          local v = s.show[d.pos.bar][L]
          m[L] = (v > 0) and (5 + 6 * v + 4 * util.clamp((d.live[L] or 0) * 8, 0, 1)) or 0
        end
      end
      local fl = here and 13 or ((c == d.cursor and not d.playing) and (8 + 5 * blink) or (d.playing and 4 or 5))
      F.bay(x, w, GY, hl, hc, hr, m, fl, (c == n) or h[c + 1] == 0)
      -- the fills, marked on the ground
      for b, _ in pairs(s.fills) do box(math.floor(x + (b - 0.5) * w / 8), GY, 1, 1, here and 15 or 9) end
      -- the lanes under it, bar by bar
      for L = 1, 4 do
        local y = 57 + (L - 1) * 2
        for _, r in ipairs(vw.runs[L]) do
          local a = math.floor(x + (r[1] - 1) * w / 8 + 0.5)
          local z = math.floor(x + r[2] * w / 8 + 0.5)
          box(a, y, math.max(1, z - a), 1, r[3])
        end
        if here and s.show[d.pos.bar][L] > 0 then
          local b = d.pos.bar
          local a = math.floor(x + (b - 1) * w / 8 + 0.5)
          local z = math.floor(x + b * w / 8 + 0.5)
          box(a, y, math.max(1, z - a), 1, 15)
        end
      end
    end
  end
  F.flush()

  -- the cursor
  if not d.playing then
    local c = d.cursor
    local x = x0 + (c - 1) * w + math.floor(w / 2)
    local y = GY - h[c] - 3
    screen.level(lv(6 + 9 * blink))
    screen.move(x - 2, y - 2)
    screen.line(x + 3, y - 2)
    screen.line(x + 0.5, y + 1)
    screen.close()
    screen.fill()
  end

  -- the playhead
  if d.playing and cur then
    local f = d.pos.frac
    local x = x0 + (cur - 1) * w + f * w
    local hl, hc, hr = F.edges(h, cur, n)
    local hh = (f < 0.5) and (hl + (hc - hl) * f * 2) or (hc + (hr - hc) * (f - 0.5) * 2)
    F.vline(x, GY - 1, GY - hh, 15)
    F.vline(x, 57, 63, 6)
  end

  -- the header: the section's name, where we are
  Title.draw(d.name or "", 1, 1, 1, function() return 0, 0, d.playing and 15 or 11 end, false)
  if d.right then text(118, 7, d.right, d.right_l or 6, "r") end
  page_dots(2)
end

-- ------------------------------------------------------------------------
-- the layers

local NAMES = { "rhythm", "bass", "chords", "melody" }
local WX, WW = 46, 80

-- each layer's member, small: the tie beam, the king post, the struts,
-- the collar under the rafters
local function icon(L, cy, l)
  if L == 1 then F.hline(1, 6, cy + 3, l); F.hline(1, 6, cy + 2, l * 0.5)
  elseif L == 2 then F.vline(3, cy - 3, cy + 3, l); F.vline(4, cy - 3, cy + 3, l * 0.5)
  elseif L == 3 then F.seg(3, cy + 3, 0, cy - 2, l); F.seg(4, cy + 3, 7, cy - 2, l)
  else F.hline(2, 5, cy - 1, l); F.seg(0, cy + 3, 3, cy - 4, l * 0.5); F.seg(7, cy + 3, 4, cy - 4, l * 0.5) end
end

-- the outline of 128 peaks over the lane, up to px (all of it if nil)
local function outline(pk, mx, cy, l, upto, hot)
  for x = 0, (upto or WW) - 1 do
    local i0, i1 = math.floor(x * 128 / WW) + 1, math.floor((x + 1) * 128 / WW)
    local m = 0
    for i = i0, math.max(i0, i1) do m = math.max(m, pk[i] or 0) end
    local a = math.floor((m / mx) ^ 0.7 * 5 + 0.5)
    local ll = (hot and math.abs(x - hot) <= 1) and 15 or l
    if a > 0 then box(WX + x, cy - a, 1, 2 * a + 1, ll) else box(WX + x, cy, 1, 1, 3) end
  end
end

function V.layers(d, now)
  F.batch()
  page_dots(1)
  -- the bars
  for k = 0, 7 do box(WX + math.floor(k * WW / 8), 10, 1, 1, (k == 0) and 6 or 2) end
  -- the loop's playhead, under the lanes
  local hot = d.loop_frac and math.floor(d.loop_frac * WW) or nil
  if hot then box(WX + hot, 11, 1, 52, 3) end
  local pulse = 0.5 + 0.5 * math.cos(now * 5)
  local hints = {}
  for L = 1, 4 do
    local ly = d.layers[L]
    local cy = 11 + (L - 1) * 13 + 6
    local sel = (L == d.sel)
    icon(L, cy, sel and 15 or 5)
    local pk = ly.peaks
    local mx = 1e-4
    for i = 1, 128 do mx = math.max(mx, pk[i] or 0) end
    if ly.rec then
      -- the tape: what is recorded so far, the head, the rest to come
      local hx = math.floor((ly.rec_frac or 0) * WW)
      outline(pk, math.max(ly.recmax or mx, 1e-3), cy, 12, hx)
      for x = hx + 1, WW - 1, 3 do box(WX + x, cy, 1, 1, 2) end
      if ly.rec == "rec" then box(WX + hx, cy - 6, 1, 12, 15) end
      box(WX - 4, cy - 1, 3, 3, 6 + 9 * pulse)
    elseif mx > 1e-3 then
      outline(pk, mx, cy, sel and 10 or 5, nil, hot)
    else
      for x = 0, WW - 1, 3 do box(WX + x, cy, 1, 1, 2) end
      if sel then hints[#hints + 1] = { cy, d.hint or "K3: record", 5 + 5 * pulse }
      elseif L == 4 and d.all_empty then hints[#hints + 1] = { cy, "K2: the demo band", 6 } end
    end
    if sel and d.inlevel and not ly.rec then
      -- the input's level, in dB from -66 to -24 dBFS: a phone's quiet
      -- microphone still shows that it hears
      local db = 20 * math.log(math.max(d.inlevel, 1e-6), 10)
      local hh = math.floor(util.clamp((db + 66) / 42, 0, 1) * 10 + 0.5)
      if hh > 0 then box(WX - 3, cy + 5 - hh, 1, hh, 8) end
    end
  end
  F.flush()
  for L = 1, 4 do text(10, 11 + (L - 1) * 13 + 9, NAMES[L], (L == d.sel) and 15 or 5) end
  for _, hn in ipairs(hints) do hint(WX + WW / 2, hn[1] + 3, hn[2], hn[3]) end
  -- the header
  text(1, 7, d.state, d.state_l or 10)
  if d.count then
    for b = 1, 4 do box(44 + (b - 1) * 5, 3, 3, 3, (b == d.count) and 15 or 3) end
  end
  text(118, 7, d.bpm .. " bpm", d.locked and 9 or 6, "r")
  if d.locked then box(82, 3, 3, 3, 6) end
end

-- ------------------------------------------------------------------------

function V.message(s)
  local a, b = s, nil
  if screen.text_extents(s) > 112 then
    -- two lines, parted at the space nearest the middle
    local at
    for i in s:gmatch("() ") do
      if not at or math.abs(i - #s / 2) < math.abs(at - #s / 2) then at = i end
    end
    if at then a, b = s:sub(1, at - 1), s:sub(at + 1) end
  end
  local w = math.min(124, math.max(screen.text_extents(a), b and screen.text_extents(b) or 0) + 12)
  local h = b and 24 or 15
  local x = math.floor(64 - w / 2)
  screen.level(0)
  screen.rect(x, 23, w, h)
  screen.fill()
  screen.level(8)
  screen.rect(x + 0.5, 23.5, w - 1, h - 1)
  screen.stroke()
  text(64, 33, a, 15, "c")
  if b then text(64, 42, b, 15, "c") end
end

function V.draw(d, now)
  screen.clear()
  screen.font_face(1)
  screen.font_size(8)
  screen.line_width(1)
  if d.page == 1 then V.layers(d, now) else V.roof(d, now) end
  if d.msg then V.message(d.msg) end
  screen.update()
end

return V
