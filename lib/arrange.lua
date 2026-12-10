-- the piece: what each section is, and what plays in it, bar by bar.
--
-- The curve gives each section (8 bars, one loop) an energy, 1 to 8. A
-- section's kind comes from its energy and its neighbours': the first is
-- the intro, the last the outro; a fall after a high is a break; a section
-- that rises into a high one is a build; the high one after it a drop; what
-- climbs back after a break, short of a drop, a reprise; the rest verses.
-- Then the way out of each section: into a drop (a roll made of the rhythm
-- layer's snare, a riser, a gap and a reverse swell), up (the filter opens,
-- a short fill), down (a half-time bar, a wash of reverb) or level (a fill
-- every eighth bar: a stutter, a roll or a half-time).
--
-- Each layer gets lanes (gain, low-pass, high-pass, send, rate) of points
-- { bar position 0-8, value }, joined by ramps; and the fills are events.

local A = {}

A.OPEN = 19000
A.KINDS = { "intro", "verse", "build", "drop", "break", "reprise", "outro" }
A.PRESETS = {
  { name = "classic", curve = { 2, 3, 4, 5, 7, 7, 3, 5, 8, 8, 3 } },
  { name = "slow build", curve = { 1, 2, 3, 4, 5, 6, 7, 8, 8, 3 } },
  { name = "two drops", curve = { 2, 3, 5, 8, 8, 3, 3, 5, 8, 8, 2 } },
}
A.GAIN, A.CUT, A.HP, A.SEND, A.RATE = 0, 1, 2, 3, 4
local G, C, H, S, R = 0, 1, 2, 3, 4
local OPEN = A.OPEN

local function clamp(x, a, b) return math.min(math.max(x, a), b) end

local CUTS = { 500, 900, 1800, 5000, OPEN, OPEN, OPEN, OPEN }
local function cut_for(e) return CUTS[clamp(e, 1, 8)] end
A.cut_for = cut_for

-- when each layer (rhythm, bass, chords, melody) comes in, by energy
local START = {
  { nil, nil, 0, nil },
  { 0, nil, 0, nil },
  { 0, 0, 0, nil },
  { 0, 0, 0, nil },
  { 0, 0, 0, 4 },
  { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, { 0, 0, 0, 0 },
}

-- ------------------------------------------------------------------------
-- the sections and their kinds

function A.sections(curve)
  local out = {}
  for c = 1, 16 do
    local e = curve[c] or 0
    if e > 0 then out[#out + 1] = { col = c, e = e } end
  end
  return out
end

function A.kinds(S_)
  local n = #S_
  for i, s in ipairs(S_) do
    local e = s.e
    local p = S_[i - 1] and S_[i - 1].e
    local q = S_[i + 1] and S_[i + 1].e
    local pk = S_[i - 1] and S_[i - 1].kind
    local k
    if i == 1 then k = (n == 1) and "verse" or "intro"
    elseif i == n then k = "outro"
    elseif p >= 5 and e <= p - 2 then k = "break"
    elseif q >= 6 and q > e and e >= 3 then k = "build"
    elseif e >= 6 and (pk == "build" or e >= p + 2) then k = "drop"
    elseif pk == "break" then k = (e > p) and "reprise" or "break"
    elseif pk == "reprise" and e >= p then k = "reprise"
    elseif e >= 6 then k = "drop"
    else k = "verse" end
    s.kind = k
  end
  for i, s in ipairs(S_) do
    local q = S_[i + 1]
    if not q then s.trans = "end"
    elseif q.kind == "drop" and (q.e >= s.e + 2 or s.kind == "build") then s.trans = "big"
    elseif q.e > s.e then s.trans = "up"
    elseif q.e < s.e - 1 then s.trans = "down"
    else s.trans = "same" end
  end
  return S_
end

-- ------------------------------------------------------------------------
-- lanes: { { p, v }, ... } in bars, linear (or exponential) between points

local function at(ln, p, ex)
  local prev = ln[1]
  if p <= prev[1] then return prev[2] end
  for k = 2, #ln do
    local q = ln[k]
    if q[1] >= p then
      if q[1] <= prev[1] then return q[2] end
      local f = (p - prev[1]) / (q[1] - prev[1])
      if ex then return prev[2] * (q[2] / prev[2]) ^ f end
      return prev[2] + (q[2] - prev[2]) * f
    end
    prev = q
  end
  return prev[2]
end
A.at = at

-- from bar p, go to v in r bars (what was planned after p is dropped)
local function go(ln, p, v, r, ex)
  local cur = at(ln, p, ex)
  while #ln > 1 and ln[#ln][1] > p do table.remove(ln) end
  if ln[#ln][1] > p then ln[#ln] = { p, cur } end
  if ln[#ln][1] < p then ln[#ln + 1] = { p, cur } end
  ln[#ln + 1] = { p + math.max(r or 0.01, 0.005), v }
end

-- silence between p0 and p1, and back as it was (what is after is kept);
-- up to the section's end, the next section brings it back
local function dip(ln, p0, p1)
  if p1 >= 7.95 then go(ln, p0, 0, 0.01); return end
  local v0, v1 = at(ln, p0), at(ln, p1 + 0.01)
  local out = {}
  for _, q in ipairs(ln) do if q[1] < p0 then out[#out + 1] = q end end
  out[#out + 1] = { p0, v0 }
  out[#out + 1] = { p0 + 0.01, 0 }
  out[#out + 1] = { p1, 0 }
  out[#out + 1] = { p1 + 0.01, v1 }
  for _, q in ipairs(ln) do if q[1] > p1 + 0.01 then out[#out + 1] = q end end
  for k = #ln, 1, -1 do ln[k] = nil end
  for k, q in ipairs(out) do ln[k] = q end
end

-- ------------------------------------------------------------------------
-- the rhythm layer's onsets: what to slice

-- an onset's kind from its bands: a kick is mostly low, a hat mostly high
function A.kind_of(o)
  local pk = math.max(o.pk or 0, 1e-6)
  if (o.low or 0) / pk > 0.45 and (o.low or 0) > (o.high or 0) * 2 then return "kick" end
  if (o.high or 0) / pk > 0.3 and (o.mid or 0) < (o.high or 0) * 1.5 and pk < 0.5 * (o.loud or pk * 2) then return "hat" end
  return "snare"
end

-- the snare to roll: the loudest "snare" near a backbeat, else the
-- loudest that is not a kick, else the loudest
local function snare_of(ons, bs)
  local best, bv = nil, -1
  for _, o in ipairs(ons) do
    local f = (o.pos / bs) % 1
    local near = math.min(math.abs(f - 0.25), math.abs(f - 0.75)) < 0.04
    local v = (o.pk or 0) * ((o.kind == "snare") and 2 or ((o.kind == "kick") and 0.3 or 0.7)) * (near and 1.5 or 1)
    if v > bv then best, bv = o, v end
  end
  return best
end

-- the onset that starts a loop bar (0-7): the loudest within an eighth
local function downbeat_of(ons, bs, bar)
  local t0 = bar * bs
  local best, bv = nil, -1
  for _, o in ipairs(ons) do
    if o.pos >= t0 - 0.02 and o.pos < t0 + bs / 8 then
      if (o.pk or 0) > bv then best, bv = o, o.pk or 0 end
    end
  end
  return best or ons[1]
end

-- ------------------------------------------------------------------------
-- a section's plan

local PRE_S = 0.008   -- slices start this early (an onset is found a little late)
A.PRE_S = PRE_S

local function plan_section(S_, i, ctx)
  local s = S_[i]
  local e = s.e
  local P, Q = S_[i - 1], S_[i + 1]
  local bs = ctx.bs
  local ons = ctx.has[1] and ctx.ons or {}
  local ln = {}
  for L = 1, 4 do ln[L] = { [G] = { { 0, 0 } }, [C] = { { 0, OPEN } }, [H] = { { 0, 20 } }, [S] = { { 0, 0.12 } }, [R] = { { 0, 1 } } } end
  local ev, fills = {}, {}
  local function on(L, p, g, r) go(ln[L][G], p, g or 1, r) end
  local function cut(L, p, c, r) go(ln[L][C], p, c, r, true) end
  local function send(L, p, v, r) go(ln[L][S], p, v, r) end
  local function fill(b, name) if not fills[b] then fills[b] = name end end
  local function slice(p, o, dur, rate, gain, pan, cf, snd, L, swell)
    ev[#ev + 1] = { p = p, ev = "slice", L = L or 1, pos = math.max(0, o - PRE_S), dur = dur, rate = rate or 1,
      gain = gain or 0.8, pan = pan or 0, cut = cf or 18000, send = snd or 0.1, swell = swell or 0 }
  end
  -- (the layers a little under full level below a drop's energy: the
  -- low-pass alone left a verse as loud as a drop -- measured, RMS 0.16
  -- against 0.17)
  local function start_set(en, mel_now)
    local st = START[clamp(en, 1, 8)]
    local g = clamp(0.5 + 0.07 * en, 0.6, 1)
    for L = 1, 4 do
      local p0 = st[L]
      if L == 4 and mel_now and p0 then p0 = 0 end
      if p0 then on(L, p0, g, (p0 > 0) and 0.25 or 0.01) end
    end
  end
  local function every(f) for L = 1, 4 do f(L) end end

  -- ---------------------------------------------------------------- body
  local k = s.kind
  if k == "intro" then
    start_set(e)
    local c0 = math.min(cut_for(e), 2200)
    local c1 = c0 * 1.8
    if Q and cut_for(Q.e) < c1 then c1 = math.max(c0, cut_for(Q.e)) end
    every(function(L) cut(L, 0, c0, 0.01); cut(L, 0.01, c1, 7.99); send(L, 0, 0.22) end)
  elseif k == "verse" then
    start_set(e)
    every(function(L) cut(L, 0, cut_for(e), 0.01); send(L, 0, (e >= 7) and 0.1 or 0.12) end)
  elseif k == "build" then
    local st = START[clamp(e - 1, 1, 8)]
    local missing = {}
    for L = 1, 4 do
      if st[L] == 0 then on(L, 0, 1) else missing[#missing + 1] = L end
    end
    local when = { 2, 4, 6 }
    for j, L in ipairs(missing) do on(L, when[math.min(j, 3)], 1, 0.5) end
    local c0 = clamp(cut_for(e) * 0.5, 700, 2500)
    every(function(L) cut(L, 0, c0, 0.01); cut(L, 0.01, OPEN, 7.6); send(L, 0, 0.1); send(L, 4, 0.3, 4) end)
  elseif k == "drop" then
    every(function(L) on(L, 0, 1); send(L, 0, 0.08) end)
    if P and P.trans == "big" then ev[#ev + 1] = { p = 0, ev = "impact", gain = 0.55 + 0.05 * (e - 6) } end
  elseif k == "break" then
    if e >= 5 then on(2, 0, 0.7); cut(2, 0, 350) end
    on(3, 0, 1); cut(3, 0, 1300); cut(3, 0.01, 2200, 7.99); send(3, 0, 0.42)
    on(4, (e >= 3) and 0 or 4, 1, 0.5); cut(4, 0, 2600); send(4, 0, 0.42)
  elseif k == "reprise" then
    start_set(math.max(e, 5), true)
    every(function(L) send(L, 0, 0.14) end)
    for L = 1, 2 do cut(L, 0, 600); cut(L, 0.01, OPEN, 1) end
    if e >= 6 then ev[#ev + 1] = { p = 0, ev = "impact", gain = 0.45 } end
  else -- outro
    start_set(math.max(e, 4), e >= 5)
    on(4, 2, 0, 0.5)
    on(1, 4, 0, 1)
    on(2, 6, 0, 1)
    every(function(L) cut(L, 0, OPEN, 0.01); cut(L, 0.01, 350, 7.99); send(L, 0, 0.15); send(L, 0.01, 0.45, 7.99) end)
  end

  -- ------------------------------------------------- the way out of it
  local tr = s.trans
  local function snare_roll(hits)
    local o = snare_of(ons, bs)
    if not o then return false end
    local n = #hits
    for j, h in ipairs(hits) do
      local f = (j - 1) / math.max(n - 1, 1)
      slice(h[1], o.pos, clamp(h[2] * bs * 0.92, 0.02, 0.25), 1 + 0.15 * f, 0.3 + 0.7 * f ^ 1.5,
        ((j % 2) * 2 - 1) * 0.15, 1800 * 10 ^ f, 0.15)
    end
    return true
  end
  local function grid(p0, p1, step)
    local out = {}
    local p = p0
    while p < p1 - 1e-6 do out[#out + 1] = { p, step }; p = p + step end
    return out
  end
  local function stutter(p0)
    local o = downbeat_of(ons, bs, math.floor(p0))
    if not o then return false end
    local hits = { { p0, 1 / 16 }, { p0 + 1 / 16, 1 / 16 } }
    for j = 0, 3 do hits[#hits + 1] = { p0 + 2 / 16 + j / 32, 1 / 32 } end
    for j, h in ipairs(hits) do
      slice(h[1], o.pos, clamp(h[2] * bs * 0.95, 0.02, 0.2), 1, 0.7 + 0.05 * j, 0, 16000, 0.1)
    end
    dip(ln[1][G], p0, math.floor(p0) + 1 - 0.011)
    return true
  end
  local function roll4(p0)
    local o = snare_of(ons, bs)
    if not o then return false end
    for j = 0, 3 do
      slice(p0 + j / 16, o.pos, clamp(bs / 16 * 0.92, 0.02, 0.2), 1 + 0.03 * j, 0.45 + 0.15 * j, 0, 9000 + 2000 * j, 0.12)
    end
    return true
  end
  -- the first half of the span, played at half speed over all of it
  local function half(p0, p1)
    local span = (p1 - p0) / 2
    local a, b = p0 * bs, (p0 + span) * bs
    local list = {}
    for _, o in ipairs(ons) do if o.pos >= a - 0.005 and o.pos < b then list[#list + 1] = o end end
    if #list < 2 then return false end
    table.sort(list, function(x, y) return x.pos < y.pos end)
    for j, o in ipairs(list) do
      local nxt = list[j + 1] and list[j + 1].pos or b
      local p = p0 + 2 * (math.max(o.pos, a) - a) / bs
      slice(p, o.pos, clamp(math.min(2 * (nxt - o.pos), (p1 - p) * bs), 0.03, 0.45), 1, 0.85, 0, 18000, 0.12)
    end
    dip(ln[1][G], p0, p1 - 0.011)
    return true
  end
  local function swell(p0)
    local src = nil
    for _, L in ipairs({ 3, 4, 2, 1 }) do if ctx.has[L] then src = L; break end end
    if not src then return end
    ev[#ev + 1] = { p = p0, ev = "slice", L = src, pos = 0, dur = bs / 4, rate = -1, gain = 0.9,
      pan = 0, cut = 12000, send = 0.35, swell = 1 }
  end

  if tr == "big" then
    local build = (k == "build")
    local rolled
    if build then
      go(ln[1][H], 5, 20, 0.01, true); go(ln[1][H], 5.01, 600, 2, true)
      rolled = snare_roll((function()
        local h = grid(6, 7, 1 / 8)
        for _, x in ipairs(grid(7, 7.5, 1 / 16)) do h[#h + 1] = x end
        for _, x in ipairs(grid(7.5, 7.75, 1 / 32)) do h[#h + 1] = x end
        return h
      end)())
      if rolled then on(1, 7, 0, 0.03) end
      fill(7, "roll")
    else
      local h = grid(7, 7.5, 1 / 16)
      for _, x in ipairs(grid(7.5, 7.75, 1 / 32)) do h[#h + 1] = x end
      rolled = snare_roll(h)
      if rolled then on(1, 7, 0, 0.03) end
    end
    on(2, 7, 0, 0.05)
    every(function(L)
      if at(ln[L][C], 7) < OPEN then cut(L, 7, OPEN, 0.75) end
      send(L, 6, 0.3, 1.75)
    end)
    ev[#ev + 1] = { p = build and 4 or 6, ev = "riser", dur = build and 4 or 2, gain = 0.4 }
    every(function(L) on(L, 7.75, 0, 0.02) end)
    swell(7.75)
    fill(8, rolled and "roll" or "rise")
  elseif tr == "up" then
    every(function(L)
      local tc = cut_for(Q.e)
      if at(ln[L][C], 7) < tc then cut(L, 7, tc, 1) end
    end)
    if e >= 2 and at(ln[1][G], 7.5) > 0 then
      local pick = (i * 7 + (ctx.seed or 0) * 13) % 2
      local ok = (pick == 0) and roll4(7.75) or stutter(7.75)
      if ok then fill(8, (pick == 0) and "roll" or "stutter") end
    end
  elseif tr == "down" then
    if at(ln[1][G], 7.5) > 0 and half(7, 8) then fill(8, "half") end
    every(function(L) send(L, 7, 0.45, 1) end)
    if fills[8] == nil then fill(8, "wash") end
  elseif tr == "same" then
    if e >= 3 and at(ln[1][G], 7.5) > 0 then
      local pick = (i * 5 + (ctx.seed or 0) * 11) % 3
      local ok
      if pick == 0 then ok = stutter(7.75)
      elseif pick == 1 then ok = roll4(7.75)
      else ok = half(7.5, 8) end
      if ok then fill(8, ({ "stutter", "roll", "half" })[pick + 1]) end
    end
    if e >= 7 and at(ln[1][G], 3.5) > 0 and stutter(3.75) then fill(4, "stutter") end
  else -- the end
    if ctx.ending == 2 then
      every(function(L) on(L, 4, 0, 4) end)
      fill(8, "fade")
    else
      every(function(L) go(ln[L][R], 7.5, 0, 0.5); on(L, 8, 0, 0.05) end)
      fill(8, "stop")
    end
  end

  table.sort(ev, function(a, b) return a.p < b.p end)
  s.lanes, s.ev, s.fills = ln, ev, fills
  -- what the screen shows: each layer, each bar, how present it is
  s.show = {}
  for b = 1, 8 do
    s.show[b] = {}
    for L = 1, 4 do
      local gv = at(ln[L][G], b - 0.5)
      local cv = at(ln[L][C], b - 0.5, true)
      local bright = clamp(math.log(cv / 150) / math.log(OPEN / 150), 0.15, 1)
      s.show[b][L] = (ctx.has[L] or ctx.all) and clamp(gv * bright, 0, 1) or 0
    end
  end
end

-- the whole piece: ctx = { bs (bar seconds), has[L], ons (the rhythm
-- layer's onsets: { pos, pk, low, mid, high, kind }), ending (1 tape stop,
-- 2 fade), seed, all (show layers that are empty, as if they were there) }
function A.plan(curve, ctx)
  local S_ = A.kinds(A.sections(curve))
  for i = 1, #S_ do plan_section(S_, i, ctx) end
  return S_
end

return A
