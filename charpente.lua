-- charpente
-- eight bars raised into a piece
--
-- record four layers (rhythm,
-- bass, chords, melody), draw
-- an energy curve: charpente
-- builds the piece (intro,
-- verse, build, drop, break,
-- reprise, outro), its fills
-- cut from your rhythm
--
-- E1 page
-- layers: E2 layer E3 tempo
--   K3 record (count-in, 8 bars)
--   K2 play / stop the loop
--   K1+K3 the demo band
--   K1+K2 clear the layer
--   K1+E3 the layer's level
-- roof: E2 section E3 energy
--   K3 play / stop the piece
--   K1+K3 play from here
--   K2 another curve
--   K1+E2 other fills
--   K1+E3 the ending
--
-- grid: a column per section,
--   its height the energy

engine.name = "Charpente"

local A = include("lib/arrange")
local Band = include("lib/band")
local View = include("lib/view")
local Splash = include("lib/splash")
local splash_t0 = nil      -- the opening plays until splash_t0 + Splash.DUR, or a key

local function splashing()
  return splash_t0 ~= nil and util.time() < splash_t0 + Splash.DUR
end
local function skip_splash()
  if splashing() then splash_t0 = nil; return true end
  return false
end

local g = grid.connect()
-- the grid's keys across and down: 8 x 8, 16 x 8 or 16 x 16
local function grid_size()
  local c, r = g.cols or 0, g.rows or 0
  return c > 0 and math.min(c, 16) or 16, r > 0 and math.min(r, 16) or 8
end

local DATA = _path.data .. "charpente/"
local LOOK = 0.12          -- events are planned this long ahead
local PRE, POST = 0.05, 0.35   -- recorded before the loop and after it (s)
local DET = 0.004          -- an onset is found this late
local TAIL = 3.0           -- the reverb's tail after the piece
local OPEN = A.OPEN
local NAMES = { "rhythm", "bass", "chords", "melody" }
local GAIN, CUT, HP, SEND, RATE = 0, 1, 2, 3, 4

-- ------------------------------------------------------------------------
-- state

local layers = {}
local function empty_layer() return { buf = nil, off = 0, len = 0, peaks = {}, onsets = {}, src = nil } end
for L = 1, 4 do layers[L] = empty_layer() end
local used = {}            -- used[b]: buffer b holds a layer or a take
local set_bpm = nil        -- the tempo the layers were recorded at
local open = {}            -- open[L]: the take being written for layer L

local curve = {}
local preset_i = 1
local plan, plan_dirty = {}, true
local seed = 1

local page = 2
local k1 = false
local sel, cursor = 1, 1
local msg, msg_until = nil, 0
local confirm = nil        -- { what, until }
local loading = false

local mode = "idle"        -- idle loop rec piece
local T_loop = nil         -- when the loop's pass began
local rec = nil            -- the recording under way
local piece = nil          -- the piece being played
local shown = nil          -- { i, col, bar, kind, T }: where the piece is, as heard
local live = { 0, 0, 0, 0 }
local in_level, out_level = 0, 0
local lit_t = 0

local function say(s, dur)
  msg = s
  msg_until = util.time() + (dur or 1.6)
end

-- a generator per seed (see tchak: the seed is mixed first)
local function rng_new(sd)
  local M = 2147483647.0      -- in floats: fengari's integers are 32 bits
  local s = math.floor(math.abs(sd) * 7919 + 104729) % M
  for _ = 1, 3 do
    s = (s * 16807) % M
    local hi, lo = math.floor(s / 46341), s % 46341
    s = (hi * lo * 7 + s) % M
    if s == 0 then s = 1 end
  end
  return function()
    s = (s * 16807) % M
    return (s - 1) / (M - 1)
  end
end
local jit = rng_new(17)

local function bpm() return params:get("tempo") end
local function tempo() return set_bpm or bpm() end
local function bar_s() return 240 / tempo() end
local function loop_len() return 8 * bar_s() end
local function has(L) return layers[L].buf ~= nil end
local function any_layer()
  for L = 1, 4 do if has(L) then return true end end
  return false
end
local function db_amp(db) return (db <= -40) and 0 or 10 ^ (db / 20) end
local function layer_amp(L) return db_amp(params:get("l" .. L .. "_level")) end

-- ------------------------------------------------------------------------
-- the dispatcher: everything waits for its moment on the script's clock

local queue = {}

local function sched(t, f)
  local i = #queue
  while i > 0 and queue[i].t > t do i = i - 1 end
  table.insert(queue, i + 1, { t = t, f = f })
end

local function dispatcher()
  while true do
    local e = queue[1]
    if not e then
      clock.sleep(0.004)
    else
      local w = e.t - util.time()
      if w > 0.0012 then
        clock.sleep(math.min(w - 0.0008, 0.02))
      else
        table.remove(queue, 1)
        local ok, err = pcall(e.f)
        if not ok then print("charpente: " .. tostring(err)) end
      end
    end
  end
end

-- ------------------------------------------------------------------------
-- the strips: each layer's gain, filters, send and rate move on ramps

-- last: where the planned ramps leave it; applied: the ramp it is on
local START = { [GAIN] = 0, [CUT] = OPEN, [HP] = 20, [SEND] = 0.12, [RATE] = 1 }
local last, applied = {}, {}
for L = 1, 4 do
  last[L] = {}
  for w, v in pairs(START) do last[L][w] = v end
  applied[L] = {}
end

local function value_now(L, w)
  local a = applied[L][w]
  if not a then return START[w] end
  local f = util.clamp((util.time() - a.t0) / a.dur, 0, 1)
  if w == CUT or w == HP then return a.from * (a.to / a.from) ^ f end
  return a.from + (a.to - a.from) * f
end

-- the engine ramps from where the value is; the script follows it the
-- same way, to know where it is
local function send_ramp(L, w, to, dur)
  dur = math.max(dur, 0.001)
  local from = value_now(L, w)
  engine.ramp(L - 1, w, to, dur)
  applied[L][w] = { from = math.max(from, 1e-6), to = to, t0 = util.time(), dur = dur }
end

-- planned: at t, to v
local function plan_ramp(t, L, w, v, dur)
  last[L][w] = v
  sched(t, function() send_ramp(L, w, v, dur) end)
end

-- now, unless it is there already
local function ramp_now(L, w, v, dur)
  local a = applied[L][w]
  local from = value_now(L, w)
  last[L][w] = v
  if math.abs(from - v) < 1e-6 and (not a or util.time() >= a.t0 + a.dur) then return end
  send_ramp(L, w, v, dur)
end

-- as recorded: on (or silent), the filters open, no rate change
local function neutral(L, on, fade)
  ramp_now(L, GAIN, on and 1 or 0, fade or 0.03)
  ramp_now(L, CUT, OPEN, 0.05)
  ramp_now(L, HP, 20, 0.05)
  ramp_now(L, SEND, 0.12, 0.05)
  ramp_now(L, RATE, 1, 0.01)
end

local function send_level(L)
  engine.gain(L - 1, has(L) and layer_amp(L) or 0)
  -- (the demo band heard a little under while it records: all four layers
  -- at once, with the clicks on top, were the loudest moment)
  engine.hear(L - 1, layer_amp(L) * 0.75)
end

local function send_pan(L)
  engine.pan(L - 1, params:get("l" .. L .. "_pan") / 100, params:get("l" .. L .. "_width") / 100)
end

local function free_buf()
  for b = 0, 7 do if not used[b] then return b end end
  return nil
end

local function click(accent, v)
  engine.click((v or 1) * (accent and 0.9 or 0.65), accent and 1 or 0)
end

-- ------------------------------------------------------------------------
-- the curve and the piece's plan

local function load_preset(i)
  preset_i = i
  local c = A.PRESETS[i].curve
  for k = 1, 16 do curve[k] = c[k] or 0 end
  plan_dirty = true
end

-- a curve drawn by hand (or loaded) is kept as yours, one of the curves K2
-- goes through
local own = nil
local function mine()
  own = {}
  for k = 1, 16 do own[k] = curve[k] or 0 end
  preset_i = 0
end

-- the rhythm layer's onsets, each with its kind
local function rhythm_onsets()
  local src = layers[1].onsets or {}
  local loud = 0
  for _, o in ipairs(src) do loud = math.max(loud, o.pk or 0) end
  local out = {}
  for _, o in ipairs(src) do
    local x = { pos = o.pos, pk = o.pk, low = o.low, mid = o.mid, high = o.high, loud = loud }
    x.kind = A.kind_of(x)
    out[#out + 1] = x
  end
  table.sort(out, function(a, b) return a.pos < b.pos end)
  return out
end

local function make_plan()
  local hv, any = {}, false
  for L = 1, 4 do hv[L] = has(L); any = any or hv[L] end
  plan = A.plan(curve, { bs = bar_s(), has = hv, ons = rhythm_onsets(), ending = params:get("ending"),
    seed = seed, all = not any })
  plan_dirty = false
  if piece then piece.secs = plan end
end

local function last_col()
  local n = 0
  for c = 1, 16 do if (curve[c] or 0) > 0 then n = c end end
  return n
end

local function sec_of_col(c)
  for i, s in ipairs(plan) do if s.col == c then return i, s end end
  return nil
end

-- ------------------------------------------------------------------------
-- the demo band: its parts, played into the tape

local function play_demo(L, e, st)
  if L == 1 then engine.drum(e[2], e[3] * (0.94 + 0.12 * jit()))
  elseif L == 2 then engine.bass(e[2], e[3], e[4] * st * 0.9)
  elseif L == 3 then local n = e[2]; engine.keys(n[1], n[2], n[3], n[4], e[3], e[4] * st * 0.95)
  else engine.lead(e[2], e[3], e[4] * st * 0.92) end
end

local function schedule_demo(list, T)
  local st = bar_s() / 16
  local evs = {}
  local JIT = { 0.004, 0.006, 0.01, 0.008 }
  for _, L in ipairs(list) do
    for _, e in ipairs(Band.part(L)) do evs[#evs + 1] = { t = T + e[1] * st + (jit() - 0.5) * JIT[L], L = L, e = e } end
  end
  table.sort(evs, function(a, b) return a.t < b.t end)
  for _, x in ipairs(evs) do sched(x.t, function() play_demo(x.L, x.e, st) end) end
end

-- ------------------------------------------------------------------------
-- recording: a bar of count-in, then eight bars, while the others play

local start_piece   -- (below)

local function loop_go(t)
  mode = "loop"
  T_loop = t
  sched(t, function()
    engine.jump(-1, 0)
    for L = 1, 4 do neutral(L, has(L)) end
  end)
end

-- a little before the take's end: the new layers are set (silent), and
-- they come in on the loop's next pass at Tb
local function finish_record(Tb)
  local r = rec
  if not r then return end
  for _, L in ipairs(r.list) do
    local old = layers[L].buf
    if old then used[old] = nil end
    local d = r.data[L]
    layers[L] = { buf = r.bufs[L], off = r.off, len = r.len, peaks = d.peaks, onsets = d.onsets, src = r.src }
    engine.strip(L - 1, r.bufs[L], r.off, r.len)
    send_level(L)
  end
  rec = nil
  plan_dirty = true
  if r.then_piece then
    start_piece(1, Tb, true)
    say("the piece", 1.2)
  else
    loop_go(Tb)
    if #r.list == 1 then say(NAMES[r.list[1]] .. ": recorded", 1.4)
    else say("E1: the roof, K3: the piece", 2.5) end
  end
end

local function start_record(list, src, then_piece)
  if rec then return end
  if not set_bpm then set_bpm = bpm() end
  local need = #list
  local free = 0
  for b = 0, 7 do if not used[b] then free = free + 1 end end
  if free < need then say("no room on the tape", 1.5); return end
  local len, bs = loop_len(), bar_s()
  local beat = bs / 4
  local now = util.time()
  local T_cnt
  if mode == "loop" and T_loop then
    T_cnt = T_loop + math.ceil((now + 0.12 - T_loop) / bs) * bs
  else
    T_cnt = now + 0.15
  end
  if mode == "piece" then
    for L = 1, 4 do ramp_now(L, GAIN, 0, 0.1) end
    piece, shown = nil, nil
  end
  queue = {}
  local T_rec = T_cnt + bs
  local lat = (src == "input") and params:get("latency") / 1000 or 0
  local r = { list = list, src = src, T_cnt = T_cnt, T_rec = T_rec, len = len, off = PRE + lat, bufs = {}, data = {},
    then_piece = then_piece, state = "count" }
  local mine = {}
  for _, L in ipairs(list) do
    local b = free_buf()
    used[b] = true
    r.bufs[L] = b
    r.data[L] = { peaks = {}, onsets = {}, recmax = 1e-3, off = r.off, len = len }
    open[L] = r.data[L]
    mine[L] = true
  end
  rec = r
  mode = "rec"
  page = 1
  local others = false
  for L = 1, 4 do if has(L) and not mine[L] then others = true end end
  -- the count-in, over the loop's last bar (what is being replaced is silent)
  sched(T_cnt, function()
    engine.jump(-1, 7 * bs)
    for L = 1, 4 do neutral(L, has(L) and not mine[L]) end
  end)
  for j = 0, 3 do sched(T_cnt + j * beat, function() click(j == 0) end) end
  if params:get("metronome") == 2 or not others then
    for j = 0, 31 do sched(T_rec + j * beat, function() click(j % 4 == 0, 0.55) end) end
  end
  for _, L in ipairs(list) do
    sched(T_rec - PRE, function()
      engine.rec(L - 1, r.bufs[L], (src == "input") and 0 or 1, PRE + lat + len + POST, 128 / len)
    end)
  end
  sched(T_rec, function()
    if rec == r then r.state = "rec" end
    engine.jump(-1, 0)
  end)
  if src == "demo" then schedule_demo(list, T_rec) end
  sched(T_rec + len - 0.15, function() if rec == r then finish_record(T_rec + len) end end)
  if #list == 4 then say("the demo band: eight bars", 2)
  else say(NAMES[list[1]] .. ((src == "demo") and ": the demo's part" or ": play after the count-in"), 1.6) end
end

local function cancel_record()
  local r = rec
  if not r then return end
  for _, L in ipairs(r.list) do
    engine.stoprec(L - 1)
    used[r.bufs[L]] = nil
    open[L] = nil
  end
  rec = nil
  queue = {}
  if any_layer() then
    mode = "loop"
    T_loop = (util.time() < r.T_rec) and (r.T_cnt - 7 * bar_s()) or r.T_rec
    for L = 1, 4 do neutral(L, has(L)) end
  else
    mode, T_loop = "idle", nil
  end
  if not any_layer() then set_bpm = nil end
  say("not recorded", 1.2)
end

local function on_onset(a)
  local L = math.floor(a[1] or -1) + 1
  local d = open[L]
  if not d then return end
  local pos = (a[2] or 0) - d.off - DET
  if pos >= -0.01 and pos < d.len - 0.01 then
    d.onsets[#d.onsets + 1] = { pos = math.max(pos, 0), pk = a[3] or 0, low = a[4] or 0, mid = a[5] or 0, high = a[6] or 0 }
    if L == 1 then lit_t = util.time() end
    if not rec then plan_dirty = true end
  end
end

local function on_peak(a)
  local L = math.floor(a[1] or -1) + 1
  local d = open[L]
  if not d then return end
  local j = math.floor(a[2] or 0) - 1 - math.floor(d.off / (d.len / 128) + 0.5)
  if j >= 1 and j <= 128 then
    d.peaks[j] = a[3] or 0
    d.recmax = math.max(d.recmax, a[3] or 0)
  end
end

-- a take is complete. a[2]: what the engine raised it by (a take from the
-- microphone comes back with its loop as loud as the demo band's): its outline
-- is raised with it, as the lanes tell an empty layer by its outline's
-- level; the onsets' levels are only ever compared with one another
local function on_done(a)
  local L = math.floor(a[1] or -1) + 1
  if L < 1 or L > 4 then return end
  local d = open[L]
  if d and not (rec and rec.data[L] == d) then
    local g = a[2] or 1
    if g ~= 1 then for i, v in pairs(d.peaks) do d.peaks[i] = v * g end end
    open[L] = nil
  end
end

local function clear_layer(L)
  if layers[L].buf then used[layers[L].buf] = nil end
  layers[L] = empty_layer()
  engine.gain(L - 1, 0)
  if not any_layer() then
    set_bpm = nil
    if mode == "loop" then mode, T_loop = "idle", nil end
  end
  plan_dirty = true
end

-- ------------------------------------------------------------------------
-- the piece

local function schedule_section(i)
  local s = piece.secs[i]
  if not s then return end
  local len, bs = loop_len(), bar_s()
  local T = piece.T0 + (i - 1) * len
  sched(T, function() engine.jump(-1, 0) end)
  for L = 1, 4 do
    for w = GAIN, RATE do
      local pts = s.lanes[L][w]
      local k0 = 1
      -- from where the last section left it: into its first move, or to
      -- its first value at once
      if #pts >= 2 and pts[1][1] <= 0 and math.abs(pts[2][2] - pts[1][2]) > 1e-6 then
        plan_ramp(T, L, w, pts[2][2], math.max(pts[2][1] * bs, 0.005))
        k0 = 2
      elseif math.abs(last[L][w] - pts[1][2]) > 1e-6 then
        plan_ramp(T, L, w, pts[1][2], (w == GAIN) and 0.015 or 0.03)
      end
      for k = k0, #pts - 1 do
        local a, b = pts[k], pts[k + 1]
        if math.abs(b[2] - a[2]) > 1e-6 then plan_ramp(T + a[1] * bs, L, w, b[2], (b[1] - a[1]) * bs) end
      end
    end
  end
  for _, e in ipairs(s.ev) do
    local t = T + e.p * bs
    if e.ev == "slice" then
      if has(e.L) then
        local early = (e.swell == 1) and 0 or A.PRE_S
        sched(t - early, function()
          engine.slice(e.L - 1, e.pos, e.dur, e.rate, e.gain * layer_amp(e.L), e.pan, e.cut, e.send, e.swell)
        end)
      end
    elseif e.ev == "riser" then
      sched(t, function() engine.riser(e.dur * bs, e.gain * params:get("fills_level") / 100) end)
    elseif e.ev == "impact" then
      sched(t, function() engine.impact(e.gain * params:get("fills_level") / 100) end)
    end
  end
  for b = 1, 8 do
    sched(T + (b - 1) * bs, function() shown = { i = i, col = s.col, bar = b, kind = s.kind, T = T } end)
  end
end

local function end_piece()
  piece, shown = nil, nil
  mode = "idle"
  for L = 1, 4 do neutral(L, false, 0.05) end
  say("the end. K3: again", 2)
end

local function stop_piece(fade)
  queue = {}
  piece, shown = nil, nil
  mode = "idle"
  for L = 1, 4 do ramp_now(L, GAIN, 0, fade or 0.25) end
  sched(util.time() + (fade or 0.25) + 0.05, function() for L = 1, 4 do neutral(L, false) end end)
end

start_piece = function(from, T, keep)
  if rec then return end
  make_plan()
  if #plan == 0 then say("the curve is empty", 1.5); return end
  from = util.clamp(from or 1, 1, #plan)
  if not keep then queue = {} end
  local len = loop_len()
  T = T or (util.time() + 0.12)
  piece = { secs = plan, T0 = T - (from - 1) * len, next = from }
  mode = "piece"
  page = 2
  for L = 1, 4 do ramp_now(L, RATE, 1, 0.01) end
end

local function stop_all(fade)
  if rec then cancel_record() end
  queue = {}
  piece, shown = nil, nil
  mode, T_loop = "idle", nil
  for L = 1, 4 do ramp_now(L, GAIN, 0, fade or 0.1) end
end

local function conductor()
  while true do
    local now = util.time()
    if mode == "loop" and T_loop then
      local len = loop_len()
      while T_loop + len < now + LOOK do
        T_loop = T_loop + len
        sched(T_loop, function() engine.jump(-1, 0) end)
      end
    elseif mode == "piece" and piece then
      if plan_dirty then make_plan() end
      local len = loop_len()
      while piece and piece.next <= #piece.secs and piece.T0 + (piece.next - 1) * len < now + LOOK do
        schedule_section(piece.next)
        piece.next = piece.next + 1
      end
      if piece and piece.next > #piece.secs and now > piece.T0 + #piece.secs * len + TAIL then end_piece() end
    end
    clock.sleep(0.02)
  end
end

-- ------------------------------------------------------------------------
-- the pieces on disk: the curve and the four layers, on request

local function ser(v, ind)
  ind = ind or ""
  local t = type(v)
  if t == "number" then return string.format("%.6g", v) end
  if t == "boolean" then return tostring(v) end
  if t == "string" then return string.format("%q", v) end
  if t ~= "table" then return "nil" end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local out = { "{" }
  for _, k in ipairs(keys) do
    local ks = (type(k) == "string" and k:match("^[%a_][%w_]*$")) and k or ("[" .. ser(k) .. "]")
    out[#out + 1] = ind .. "  " .. ks .. " = " .. ser(v[k], ind .. "  ") .. ","
  end
  out[#out + 1] = ind .. "}"
  return table.concat(out, "\n")
end

local function piece_dir(n) return DATA .. "piece" .. n .. "/" end
local pending_load = {}

local function save_piece(n)
  if not any_layer() then say("nothing to keep yet", 1.5); return end
  local dir = piece_dir(n)
  util.make_dir(dir)
  local t = { version = 1, bpm = set_bpm, curve = {}, ending = params:get("ending"), layers = {} }
  for c = 1, 16 do t.curve[c] = curve[c] or 0 end
  for L = 1, 4 do
    local ly = layers[L]
    if ly.buf then
      t.layers[L] = { off = ly.off, len = ly.len, peaks = ly.peaks, onsets = ly.onsets, src = ly.src }
      engine.keep(ly.buf, dir .. "layer" .. L .. ".wav", ly.off + ly.len + 0.05)
    else
      t.layers[L] = false
    end
  end
  local f = io.open(dir .. "piece.lua", "w")
  if f then
    f:write("return " .. ser(t) .. "\n")
    f:close()
    say("kept as piece " .. n, 1.5)
  end
end

local function load_piece(n)
  local dir = piece_dir(n)
  local f = io.open(dir .. "piece.lua", "r")
  if not f then say("piece " .. n .. " is empty", 1.5); return end
  local src = f:read("*a")
  f:close()
  local ok, t = pcall(function() return load(src, "piece", "t", {})() end)
  if not (ok and type(t) == "table" and t.version == 1 and tonumber(t.bpm)) then say("piece " .. n .. ": unreadable", 1.5); return end
  stop_all(0.05)
  for L = 1, 4 do clear_layer(L) end
  set_bpm = util.clamp(tonumber(t.bpm), 75, 160)
  loading = true
  params:set("tempo", set_bpm)
  if tonumber(t.ending) then params:set("ending", t.ending) end
  loading = false
  if type(t.curve) == "table" then
    for c = 1, 16 do curve[c] = util.clamp(math.floor(tonumber(t.curve[c]) or 0), 0, 8) end
    mine()
  end
  for L = 1, 4 do
    local ly = type(t.layers) == "table" and t.layers[L]
    local path = dir .. "layer" .. L .. ".wav"
    if type(ly) == "table" and tonumber(ly.len) and util.file_exists(path) then
      local b = free_buf()
      used[b] = true
      local onsets = {}
      if type(ly.onsets) == "table" then
        for _, o in ipairs(ly.onsets) do
          if type(o) == "table" and tonumber(o.pos) then
            onsets[#onsets + 1] = { pos = tonumber(o.pos), pk = tonumber(o.pk) or 0, low = tonumber(o.low) or 0,
              mid = tonumber(o.mid) or 0, high = tonumber(o.high) or 0 }
          end
        end
      end
      local peaks = {}
      if type(ly.peaks) == "table" then for i = 1, 128 do peaks[i] = tonumber(ly.peaks[i]) end end
      pending_load[b] = { L = L, off = util.clamp(tonumber(ly.off) or PRE, 0, 1), len = tonumber(ly.len),
        peaks = peaks, onsets = onsets, src = ly.src }
      engine.recall(b, path)
    end
  end
  plan_dirty = true
  say("piece " .. n, 1.2)
end

local function on_loaded(a)
  local b = math.floor(a[1] or -1)
  local p = pending_load[b]
  if not p then return end
  pending_load[b] = nil
  if layers[p.L].buf then used[layers[p.L].buf] = nil end
  layers[p.L] = { buf = b, off = p.off, len = p.len, peaks = p.peaks, onsets = p.onsets, src = p.src }
  engine.strip(p.L - 1, b, p.off, p.len)
  send_level(p.L)
  plan_dirty = true
end

local function osc_in(path, a)
  if path == "/charpente/lv" then
    for L = 1, 4 do live[L] = a[L] or 0 end
    in_level, out_level = a[5] or 0, a[6] or 0
  elseif path == "/charpente/onset" then on_onset(a)
  elseif path == "/charpente/peak" then on_peak(a)
  elseif path == "/charpente/done" then on_done(a)
  elseif path == "/charpente/loaded" then on_loaded(a) end
end

-- ------------------------------------------------------------------------
-- the screen

local function piece_time()
  local secs = #plan * loop_len()
  return string.format("%d:%02d", math.floor(secs / 60), math.floor(secs % 60))
end

local function layers_view(d, now)
  d.layers = {}
  for L = 1, 4 do
    local ly = layers[L]
    local x = { peaks = ly.peaks }
    if rec and rec.data[L] then
      x.rec = rec.state
      x.peaks = rec.data[L].peaks
      x.recmax = rec.data[L].recmax
      x.rec_frac = (rec.state == "rec") and util.clamp((now - rec.T_rec) / rec.len, 0, 1) or 0
    end
    d.layers[L] = x
  end
  d.sel = sel
  d.bpm = math.floor(tempo() + 0.5)
  d.locked = set_bpm ~= nil
  d.all_empty = not any_layer() and not rec
  local src = (params:get("source") == 1) and "mic" or "demo"
  d.hint = (src == "demo") and "K3: the demo's part" or "K3: record"
  if src == "mic" and not rec then d.inlevel = in_level end
  local len = loop_len()
  if rec then
    if rec.state == "count" or now < rec.T_rec then
      d.state = "count-in"
      if now >= rec.T_cnt then d.count = util.clamp(math.floor((now - rec.T_cnt) / (bar_s() / 4)) + 1, 1, 4) end
    else
      d.state = "rec " .. util.clamp(math.floor((now - rec.T_rec) / bar_s()) + 1, 1, 8) .. "/8"
      d.loop_frac = util.clamp((now - rec.T_rec) / len, 0, 1)
    end
    d.state_l = 15
  elseif mode == "loop" and T_loop then
    local f = ((now - T_loop) / len) % 1
    d.loop_frac = f
    d.state = "loop " .. (math.floor(f * 8) + 1) .. "/8"
  elseif mode == "piece" and shown then
    d.loop_frac = util.clamp((now - shown.T) / len, 0, 1)
    d.state = "piece: " .. shown.kind
  else
    d.state = (any_layer() and "stopped" or "ready") .. " (" .. src .. ")"
    d.state_l = 7
  end
end

function redraw()
  if splashing() then
    Splash.draw(util.time() - splash_t0)
    return
  end
  local now = util.time()
  if msg and now > msg_until then msg = nil end
  if plan_dirty and not rec then make_plan() end
  local d = { page = page, msg = msg }
  if page == 2 then
    d.curve, d.secs, d.cursor = curve, plan, cursor
    d.ncols = math.max(last_col(), cursor)
    d.live = live
    d.playing = (mode == "piece") and shown ~= nil
    if d.playing then
      local frac = util.clamp((now - shown.T) / loop_len(), 0, 0.9999)
      d.pos = { col = shown.col, bar = math.floor(frac * 8) + 1, frac = frac }
      d.name = shown.kind
      d.right = "bar " .. d.pos.bar .. "/8"
      d.right_l = 9
    else
      local _, s = sec_of_col(cursor)
      d.name = s and s.kind or ""
      d.right = (s and ("e" .. s.e) or "off") .. "  " .. piece_time()
      if rec then d.right = "recording" end
    end
  else
    layers_view(d, now)
  end
  View.draw(d, now)
end

-- ------------------------------------------------------------------------
-- the grid: a column per section, its height the energy. On 64 keys, eight
-- sections, those of the cursor; K1 held, a key of the left half shows the
-- first eight, one of the right half the last. On 256, under them, the four
-- layers that play in each, and a row to play the piece from a section.

local function grid_redraw()
  if not g then return end
  g:all(0)
  local cols, rows = grid_size()
  if splashing() then
    Splash.grid(g, util.time() - splash_t0, cols, rows)
    g:refresh()
    return
  end
  local now = util.time()
  local pc = (mode == "piece" and shown) and shown.col or nil
  local beat_on = false
  if pc then beat_on = ((now - shown.T) / (bar_s() / 4)) % 1 < 0.3 end
  local off = (cols < 16 and cursor > 8) and 8 or 0
  for k = 1, cols do
    local x = k + off
    local e = curve[x] or 0
    -- K1 held: which half is shown
    if cols < 16 and k1 and (k > 4) == (off > 0) then
      for y = 1, 8 do g:led(k, y, 2) end
    end
    for i = 1, e do
      local l = (i == e) and 9 or 3
      if x == pc then l = (i == e) and 15 or (beat_on and 9 or 6) end
      if x == cursor and page == 2 and not pc and i == e then l = 13 end
      g:led(k, 9 - i, l)
    end
    if rows > 8 then
      local _, s = sec_of_col(x)
      if s and s.show then
        for L = 1, 4 do
          local sum = 0
          for b = 1, 8 do sum = sum + s.show[b][L] end
          if sum > 0 then g:led(k, 9 + L, (x == pc) and (beat_on and 15 or 10) or math.floor(3 + sum / 8 * 5)) end
        end
      end
      if e > 0 then g:led(k, 16, x == pc and 15 or 4) end
    end
  end
  g:refresh()
end

local function grid_key(x, y, z)
  if z == 1 and skip_splash() then return end
  if z ~= 1 then return end
  if grid_size() < 16 then
    if k1 then
      cursor = (cursor - 1) % 8 + (x > 4 and 9 or 1)
      return
    end
    if cursor > 8 then x = x + 8 end
  end
  if y > 8 then
    -- the last row: the piece from there
    if y == 16 and (curve[x] or 0) > 0 and not rec then
      if plan_dirty then make_plan() end
      start_piece(sec_of_col(x) or 1)
    end
    return
  end
  local e = 9 - y
  -- its top again: the column is off
  if curve[x] == e then curve[x] = 0 else curve[x] = e end
  mine()
  cursor = x
  plan_dirty = true
end

-- ------------------------------------------------------------------------
-- keys and encoders

local function user_material()
  for L = 1, 4 do if has(L) and layers[L].src == "input" then return true end end
  return false
end

local function demo_all()
  if rec then cancel_record(); return end
  if user_material() and not (confirm and confirm.what == "demo" and util.time() < confirm.t) then
    confirm = { what = "demo", t = util.time() + 2.5 }
    say("K1+K3 again: the demo band", 2.5)
    return
  end
  confirm = nil
  start_record({ 1, 2, 3, 4 }, "demo", false)
end

function key(n, z)
  if z == 1 and n > 1 and skip_splash() then return end
  if n == 1 then
    k1 = (z == 1)
    return
  end
  if z ~= 1 then return end
  if page == 1 then
    if n == 2 then
      if k1 then
        if confirm and confirm.what == "clear" .. sel and util.time() < confirm.t then
          confirm = nil
          if rec then cancel_record() end
          clear_layer(sel)
          say(NAMES[sel] .. ": cleared", 1.2)
        elseif has(sel) then
          confirm = { what = "clear" .. sel, t = util.time() + 2.5 }
          say("K1+K2 again: clear " .. NAMES[sel], 2.5)
        end
      elseif rec then cancel_record()
      elseif mode == "loop" then stop_all(0.1)
      elseif mode == "piece" then stop_piece(0.2)
      elseif any_layer() then loop_go(util.time() + 0.08)
      else start_record({ 1, 2, 3, 4 }, "demo", false) end
    else
      if k1 then demo_all()
      elseif rec then cancel_record()
      else start_record({ sel }, (params:get("source") == 2) and "demo" or "input", false) end
    end
  else
    if n == 2 then
      if preset_i == #A.PRESETS and own then
        for k = 1, 16 do curve[k] = own[k] end
        preset_i = 0
        plan_dirty = true
        say("curve: yours", 1.4)
      else
        load_preset(preset_i % #A.PRESETS + 1)
        say("curve: " .. A.PRESETS[preset_i].name, 1.4)
      end
    else
      if mode == "piece" then stop_piece(0.25)
      elseif rec then cancel_record()
      elseif not any_layer() then start_record({ 1, 2, 3, 4 }, "demo", true)
      else
        if plan_dirty then make_plan() end
        start_piece(k1 and (sec_of_col(cursor) or 1) or 1)
      end
    end
  end
end

function enc(n, d)
  if skip_splash() then return end
  if n == 1 then
    page = util.clamp(page + d, 1, 2)
    return
  end
  if page == 1 then
    if n == 2 then
      sel = util.clamp(sel + d, 1, 4)
    elseif k1 then
      params:delta("l" .. sel .. "_level", d)
      local db = params:get("l" .. sel .. "_level")
      say(NAMES[sel] .. ((db <= -40) and " off" or string.format(" %+d dB", math.floor(db + 0.5))), 0.8)
    elseif set_bpm then
      say("the layers' tempo (K1+K2 clears)", 1.5)
    else
      params:delta("tempo", d)
    end
  else
    if n == 2 then
      if k1 then
        seed = seed + d
        plan_dirty = true
        say("other fills", 0.8)
      else
        cursor = util.clamp(cursor + d, 1, 16)
      end
    else
      if k1 then
        params:set("ending", (params:get("ending") == 1) and 2 or 1)
        say("ending: " .. ((params:get("ending") == 1) and "tape stop" or "fade"), 1)
      else
        curve[cursor] = util.clamp((curve[cursor] or 0) + d, 0, 8)
        mine()
        plan_dirty = true
      end
    end
  end
end

-- ------------------------------------------------------------------------
-- parameters

local LEVEL0 = { 0, -1, -3, -4 }
local PAN0 = { 0, 0, -10, 15 }
local WIDTH0 = { 0, 0, 60, 35 }

local function add_params()
  params:add_separator("charpente", "charpente")
  params:add_number("tempo", "tempo", 75, 160, 118)
  params:set_action("tempo", function(v)
    if set_bpm and v ~= set_bpm and not loading then
      params:set("tempo", set_bpm, true)
      say("the layers' tempo (clear them)", 1.5)
    end
    plan_dirty = true
  end)
  params:add_option("source", "record from", { "the input (mic, line)", "the demo band" }, 1)
  params:set_action("source", function(v) engine.mic((v == 1) and 1 or 0) end)
  params:add_option("metronome", "click", { "count-in only", "while recording" }, 2)
  params:add_control("latency", "input latency", controlspec.new(0, 300, "lin", 1, 40, "ms"))
  params:add_option("ending", "ending", { "tape stop", "fade" }, 1)
  params:set_action("ending", function() plan_dirty = true end)
  params:add_control("fills_level", "riser and impact", controlspec.new(0, 150, "lin", 1, 100, "%"))

  for L = 1, 4 do
    local p = "l" .. L .. "_"
    params:add_separator("charpente_l" .. L, NAMES[L])
    params:add_control(p .. "level", "level", controlspec.new(-40, 6, "lin", 0.5, LEVEL0[L], "dB"))
    params:set_action(p .. "level", function() send_level(L) end)
    params:add_control(p .. "pan", "pan", controlspec.new(-100, 100, "lin", 1, PAN0[L], ""))
    params:set_action(p .. "pan", function() send_pan(L) end)
    params:add_control(p .. "width", "width", controlspec.new(0, 100, "lin", 1, WIDTH0[L], "%"))
    params:set_action(p .. "width", function() send_pan(L) end)
  end

  params:add_separator("charpente_in", "input")
  params:add_control("micgain", "input gain", controlspec.new(0.25, 8, "exp", 0, 1, "x"))
  params:set_action("micgain", function(v) engine.micgain(v) end)
  params:add_control("monitor", "hear the input", controlspec.new(0, 100, "lin", 1, 0, "%"))
  params:set_action("monitor", function(v) engine.monitor(v / 100) end)
  params:add_control("sens", "onset sensitivity", controlspec.new(0, 100, "lin", 1, 60, "%"))
  params:set_action("sens", function(v) engine.thresh(0.6 - 0.45 * v / 100) end)

  params:add_separator("charpente_pieces", "pieces")
  params:add_number("piece_slot", "piece", 1, 8, 1)
  params:add_trigger("piece_save", "keep this piece")
  params:set_action("piece_save", function() save_piece(params:get("piece_slot")) end)
  params:add_trigger("piece_load", "load the piece")
  params:set_action("piece_load", function() load_piece(params:get("piece_slot")) end)

  params:add_separator("charpente_fx", "effects")
  params:add_control("space", "reverb", controlspec.new(0, 1.5, "lin", 0.01, 1))
  params:set_action("space", function(v) engine.space(v) end)
  params:add_control("reverb_size", "reverb size", controlspec.new(0, 100, "lin", 1, 70, "%"))
  params:set_action("reverb_size", function(v) engine.fx("room", v / 100) end)
  params:add_control("damp", "reverb damping", controlspec.new(0, 100, "lin", 1, 45, "%"))
  params:set_action("damp", function(v) engine.fx("damp", v / 100) end)
  params:add_control("comp", "compression", controlspec.new(0, 100, "lin", 1, 30, "%"))
  params:set_action("comp", function(v) engine.fx("comp", v / 100) end)
  params:add_control("bass_eq", "bass", controlspec.new(-12, 12, "lin", 0.5, 0, "dB"))
  params:set_action("bass_eq", function(v) engine.fx("bass", v) end)
  params:add_control("treble", "treble", controlspec.new(-12, 12, "lin", 0.5, 0, "dB"))
  params:set_action("treble", function(v) engine.fx("treble", v) end)
  params:add_control("level", "level", controlspec.new(0, 1.5, "lin", 0.01, 1))
  params:set_action("level", function(v) engine.level(v) end)
end

-- ------------------------------------------------------------------------

function init()
  splash_t0 = util.time()
  load_preset(1)
  add_params()
  loading = true
  if util.file_exists(DATA .. "params.pset") then params:read(DATA .. "params.pset") end
  params:bang()
  loading = false
  for L = 1, 4 do send_level(L); send_pan(L) end
  g.key = grid_key
  osc.event = osc_in
  clock.run(conductor)
  clock.run(dispatcher)
  clock.run(function()
    while true do
      -- smooth for the splash, then at norns' pace
      clock.sleep(splashing() and (1 / 30) or (1 / 15))
      local ok, err = pcall(function()
        redraw()
        grid_redraw()
      end)
      if not ok then print("charpente: " .. tostring(err)) end
    end
  end)
  msg, msg_until = "K3: play the piece", util.time() + Splash.DUR + 3
  make_plan()
end

function cleanup()
  util.make_dir(DATA)
  params:write(DATA .. "params.pset")
  osc.event = nil
end
