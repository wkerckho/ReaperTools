-- @noindex
-- Audio analysis for lengthening and shortening notes without time stretching.
return function(M)

-- find the lag (in samples) whose audio best matches the w samples ending at e
local function best_lag(x, e, w, lo, hi)
  local function score(lag, stride)
    local xy, xx, yy = 0, 0, 0
    for i = e - w + 1, e, stride do
      local a, b = x[i], x[i - lag]
      xy, xx, yy = xy + a * b, xx + a * a, yy + b * b
    end
    return xy / math.sqrt(xx * yy + 1e-20)
  end
  local best, bestLag = -2, lo
  for lag = lo, hi, 4 do
    local s = score(lag, 3)
    if s > best then best, bestLag = s, lag end
  end
  local coarse = bestLag
  best = -2
  for lag = math.max(lo, coarse - 4), math.min(hi, coarse + 4) do
    local s = score(lag, 1)
    if s > best then best, bestLag = s, lag end
  end
  return bestLag, best
end

local function rms(x, a, b)
  local s, n = 0, 0
  for i = math.max(1, a), math.min(#x, b) do s, n = s + x[i] * x[i], n + 1 end
  return n > 0 and math.sqrt(s / n) or 0
end

-- Loop pieces that extend audio ending at source time `e` by `need` seconds.
-- floor = earliest source time that may be reused (just after the note's attack).
-- Returns { {src=, at=, len=}, ... } (at = source-timeline position), or nil.
function M.plan_fill(x, sr, floor, e, need, splice)
  local E, F = math.floor(e * sr), math.floor(floor * sr)
  local w = math.floor(splice * sr)
  local needS = math.floor(need * sr + 0.5)
  local minLag = math.floor(0.015 * sr)
  if E - w - minLag < F or E > #x or F < 0 then return nil end
  if rms(x, E - w, E) < 0.002 then return {} end -- tail already silent: keep the rest
  local pieces, curEnd, at = {}, E, E
  while needS > 0 do
    local hi = math.min(curEnd - w - F, curEnd - w)
    if hi < minLag or #pieces >= 64 then return nil end
    local lo = math.max(minLag, math.min(needS, hi))
    hi = math.min(hi, lo + math.floor(0.05 * sr))
    local lag = best_lag(x, curEnd, w, lo, hi)
    local start = curEnd - w - lag          -- 0-based source sample of the loop piece
    local grow = math.min(needS, lag)
    pieces[#pieces + 1] = { src = start / sr, at = (at - w) / sr, len = (w + grow) / sr }
    curEnd = start + w + grow
    at = at + grow
    needS = needS - grow
  end
  return pieces
end

-- Short notes (palm mutes) have too little sustain to loop. Instead repeat ONE string period
-- ending at source time `e`, getting quieter at the string's own rate, so the attack is never
-- replayed. Adds `need` seconds; returns pieces like plan_fill, plus the crossfade to use.
function M.plan_tail(x, sr, floor, e, need)
  local w, W = math.floor(0.003 * sr), math.floor(0.015 * sr)
  local minLag, maxLag = math.floor(0.004 * sr), math.floor(0.030 * sr)
  local F, E = math.floor(floor * sr), math.floor(e * sr)
  local hi = math.min(maxLag, E - F - W)
  if hi < minLag or E > #x then return nil end
  local lag, score = best_lag(x, E, W, minLag, hi)
  if score < 0.3 then return nil end
  local ratio = 0.9
  if E - 2 * lag >= F then
    local before = rms(x, E - 2 * lag + 1, E - lag)
    if before > 0 then ratio = math.max(0.7, math.min(1, rms(x, E - lag + 1, E) / before)) end
  end
  local stop = E + math.floor(need * sr + 0.5)
  local pieces, n = {}, 0
  while E + n * lag < stop do
    local at = E + n * lag - w
    if n > 0 and stop - at < 3 * w then -- too small for its own fades: lengthen the last one
      pieces[n].len = pieces[n].len + (stop - at - w) / sr
      break
    end
    local length = math.min(lag + w, stop - at)
    n = n + 1
    pieces[n] = { src = (E - lag - w) / sr, at = at / sr, len = length / sr, vol = ratio ^ n }
  end
  return pieces, w / sr
end

-- Where does the clean sustain stop? The last part of a note often holds the mute or release
-- noise, which must be heard once and never looped. Returns a source time at or before `b`.
function M.find_release(x, sr, floor, b)
  local F, B = math.floor(floor * sr), math.min(#x, math.floor(b * sr))
  local W, win, back = math.floor(0.015 * sr), math.floor(0.020 * sr), math.floor(0.030 * sr)
  local minLag, maxLag = math.floor(0.004 * sr), math.floor(0.030 * sr)
  local bestScore, bestE = -1, B
  for e = B, math.max(F, B - math.floor(0.150 * sr)), -math.floor(0.005 * sr) do
    local hi = math.min(maxLag, e - F - W)
    if hi < math.floor(0.020 * sr) then break end
    local _, score = best_lag(x, e, W, minLag, hi)
    local level = rms(x, e - win, e)
    local earlier = rms(x, math.max(F, e - back - win), e - back)
    if score >= 0.85 and level >= 0.65 * earlier then
      return math.max(F, e - math.floor(0.010 * sr)) / sr
    end
    if score > bestScore then bestScore, bestE = score, e end
  end
  return bestE / sr
end

-- To shorten a note by `cut` seconds but keep its ending, drop a whole number of string periods
-- from the sustain just before the ending (starting at source time `r`). Returns the length
-- to drop, as close to `cut` as the waveform allows, or nil if there is too little sustain.
function M.plan_cut(x, sr, floor, r, cut, w)
  local F, R = math.floor(floor * sr), math.floor(r * sr)
  local W, C = math.floor(w * sr), math.floor(cut * sr + 0.5)
  local minLag, maxLag = math.floor(0.004 * sr), math.floor(0.030 * sr)
  if W < 32 or R - W - minLag < F or R > #x then return nil end
  local period, score = best_lag(x, R, W, minLag, math.min(maxLag, R - W - F))
  if score < 0.3 then return nil end
  -- never drop more than asked: a slight overlap is harmless, a gap is not
  local lo, hi = math.max(minLag, C - period), math.min(C, R - W - F)
  if hi < lo then return nil end
  return best_lag(x, R, W, lo, hi) / sr
end

-- after the loop, pick up the original again where its waveform lines up, at or just before `r`
function M.find_resume(x, sr, loopEnd, r, w)
  local E, R, n = math.floor(loopEnd * sr + 0.5), math.floor(r * sr), math.floor(w * sr)
  local best, at = -2, R
  for c = R, math.max(n + 1, R - math.floor(0.025 * sr)), -1 do
    local xy, xx, yy = 0, 0, 0
    for i = 0, n - 1 do
      local a, b = x[E - i] or 0, x[c - i] or 0
      xy, xx, yy = xy + a * b, xx + a * a, yy + b * b
    end
    local score = xy / math.sqrt(xx * yy + 1e-20)
    if score > best then best, at = score, c end
  end
  return at / sr
end

end
