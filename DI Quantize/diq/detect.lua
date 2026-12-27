-- @noindex
-- Audio reading and transient detection.
return function(M)

function M.read_mono(take, item)
  local src = reaper.GetMediaItemTake_Source(take)
  local sr = reaper.GetMediaSourceSampleRate(src)
  if sr <= 0 then sr = 48000 end
  local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
  local total = math.floor(len * sr)
  local acc = reaper.CreateTakeAudioAccessor(take)
  local block = 16384
  local buf = reaper.new_array(block)
  local x = {}
  local done = 0
  while done < total do
    local n = math.min(block, total - done)
    buf.clear()
    reaper.GetAudioAccessorSamples(acc, sr, 1, done / sr, n, buf)
    local t = buf.table(1, n)
    for i = 1, n do x[done + i] = t[i] end
    done = done + n
  end
  reaper.DestroyAudioAccessor(acc)
  return x, sr
end

local function db(p) return 10 * math.log(p + 1e-12, 10) end

-- mean square per 1 ms frame, full band and high passed (pick attack)
local function frame_energies(x, sr)
  local hop = math.max(1, math.floor(sr * 0.001 + 0.5))
  local w0 = 2 * math.pi * 1500 / sr
  local alpha, cw = math.sin(w0) / (2 * 0.7071), math.cos(w0)
  local a0 = 1 + alpha
  local b0, b1 = (1 + cw) / 2 / a0, -(1 + cw) / a0
  local a1, a2 = -2 * cw / a0, (1 - alpha) / a0
  local x1, x2, y1, y2 = 0, 0, 0, 0
  local full, high, peak = {}, {}, {}
  local pk = 0
  local sf, sh, c, f = 0, 0, 0, 0
  for i = 1, #x do
    local s = x[i]
    local y = b0 * s + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2
    x2, x1, y2, y1 = x1, s, y1, y
    sf, sh, c = sf + s * s, sh + y * y, c + 1
    if s > pk then pk = s elseif -s > pk then pk = -s end
    if c == hop then
      f = f + 1
      full[f], high[f], peak[f] = sf / hop, sh / hop, pk
      sf, sh, c, pk = 0, 0, 0, 0
    end
  end
  return full, high, hop, peak
end

local function smoothed_db(e, win)
  local out, sum = {}, 0
  for i = 1, #e do
    sum = sum + e[i]
    if i > win then sum = sum - e[i - win] end
    out[i] = db(math.max(sum, 0) / win)
  end
  return out
end

-- Returns three parallel lists (times in seconds from the start of x):
--   anchors: the hard attack of each note, which goes on the grid
--   starts:  where the pick first touches the string, which is where we cut before
--   levels:  attack peak, used to trust loud notes more
function M.detect(x, sr, p)
  local full, high, hop, peak = frame_energies(x, sr)
  local F, H = smoothed_db(full, 5), smoothed_db(high, 3)
  local n = #F
  local peakF, peakH, top = -120, -120, 0
  for i = 1, n do
    if F[i] > peakF then peakF = F[i] end
    if H[i] > peakH then peakH = H[i] end
    if peak[i] > top then top = peak[i] end
  end
  local scale = 2 ^ ((50 - p.sensitivity) / 50) -- 0.5x .. 2x
  local thrF, thrH = 6 * scale, 9 * scale
  local spike = 1 + 0.5 * scale -- sample peak against the previous string periods
  local gateF, gateH = peakF - 36, peakH - 34

  local function ref(L, i) -- loudest recent level, long enough to span a low B period
    local m = -120
    for j = math.max(1, i - 34), i - 6 do if L[j] > m then m = L[j] end end
    return m
  end
  local function refPeak(i)
    local m = 0
    for j = math.max(1, i - 40), i - 2 do if peak[j] > m then m = peak[j] end end
    return m
  end

  local anchors, starts, levels = {}, {}, {}
  local minGap, window = p.min_note_ms, p.attack_ms
  local i, lastAnchor = 1, -1e9
  while i <= n do
    local rf, rh, rp = ref(F, i), ref(H, i), refPeak(i)
    local hit = (F[i] > gateF and F[i] - rf > thrF) or (H[i] > gateH and H[i] - rh > thrH)
      or (peak[i] > 0.15 * top and peak[i] > spike * rp)
    if hit then
      -- walk back while the signal is still above the previous level (tolerate a 1 ms dip)
      local start, quiet = i, 0
      for j = i, math.max(1, i - 8), -1 do
        local fj, hj = db(full[j]), db(high[j])
        if (fj > gateF and fj > rf + 3) or (hj > gateH and hj > rh + 3) then
          start, quiet = j, 0
        else
          quiet = quiet + 1
          if quiet > 1 then break end
        end
      end
      -- the hard attack: first frame reaching half of the loudest peak shortly after
      local last = math.min(n, start + window)
      local loud = 0
      for j = start, last do if peak[j] > loud then loud = peak[j] end end
      local anchor = start
      for j = start, last do
        if peak[j] >= 0.5 * loud then anchor = j break end
      end
      if loud > 0.06 * top and anchor - lastAnchor >= minGap then
        anchors[#anchors + 1] = (anchor - 1) * hop / sr
        starts[#starts + 1] = (start - 1) * hop / sr
        levels[#levels + 1] = loud
        lastAnchor = anchor
        i = math.max(anchor + 30, start + minGap)
      else
        i = i + 1
      end
    else
      i = i + 1
    end
  end
  -- a soft hit shortly before a harder one is the pick landing on the string, not a note
  local function strength(t)
    local m, j = 0, math.floor(t * sr / hop + 0.5) + 1
    for k = j, math.min(n, j + 8) do if peak[k] > m then m = peak[k] end end
    return m
  end
  for k = #anchors - 1, 1, -1 do
    if anchors[k + 1] - anchors[k] < p.landing_ms / 1000 and strength(anchors[k]) < 0.85 * strength(anchors[k + 1]) then
      starts[k + 1] = starts[k] -- cut before the landing, align the attack that follows
      table.remove(anchors, k)
      table.remove(starts, k)
      table.remove(levels, k)
    end
  end
  return anchors, starts, levels
end

-- The attack at or just after `t` (seconds into x): you click in front of it. Falls back to the sharpest rise, then to t itself,
-- so that hits too faint for the detector can still be marked.
function M.snap_to_attack(x, sr, t, p)
  local back, ahead = 0.012, 0.020 -- looking further back finds the previous note's ripple
  local q = {}
  for k, v in pairs(p) do q[k] = v end
  q.sensitivity = 100
  local best
  for _, a in ipairs((M.detect(x, sr, q))) do
    if a >= t - back and a <= t + ahead and (not best or math.abs(a - t) < math.abs(best - t)) then best = a end
  end
  if best then return best end
  local hop = math.floor(sr * 0.001 + 0.5)
  local first = math.floor((t - back) * sr)
  local last = 8 + math.floor((back + ahead) * 1000 + 0.5)
  local edge = {} -- steepest sample step per ms: a pick click, not the string's fundamental
  for k = 0, last do
    local m = 0
    for i = first + (k - 8) * hop, first + (k - 7) * hop - 1 do
      local d = math.abs((x[i + 1] or 0) - (x[i] or 0))
      if d > m then m = d end
    end
    edge[k] = m
  end
  local rise, at = 1.5, nil -- must stand out clearly from the 8 ms before it
  for k = 8, last do
    local before = 1e-4
    for j = k - 8, k - 1 do if edge[j] > before then before = edge[j] end end
    if edge[k] / before > rise then rise, at = edge[k] / before, k end
  end
  return at and (first + (at - 8) * hop) / sr or t
end

end
