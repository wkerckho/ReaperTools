-- @noindex
-- Which grid line each note goes to, and by how much it moves.
return function(M)

function M.parse_grid(str)
  local out = {}
  for part in tostring(str):gmatch("[^+]+") do
    local num, den, t = part:match("^%s*(%d+)%s*/%s*(%d+)%s*([tT]?)%s*$")
    if num and tonumber(den) > 0 and tonumber(num) > 0 then
      local qn = 4 * tonumber(num) / tonumber(den)
      if t ~= "" then qn = qn * 2 / 3 end
      out[#out + 1] = qn
    else
      return nil
    end
  end
  if #out == 0 then return nil end
  return out
end

-- nearest grid line to project time t; returns time and the step length in seconds
function M.nearest_grid(t, grids)
  local q = reaper.TimeMap2_timeToQN(0, t)
  local best, bestStep
  for _, g in ipairs(grids) do
    -- count from the start of the measure so triplets stay correct in odd meters
    local _, qnStart = reaper.TimeMap_QNToMeasures(0, q)
    local qg = qnStart + math.floor((q - qnStart) / g + 0.5) * g
    local tg = reaper.TimeMap2_QNToTime(0, qg)
    if not best or math.abs(tg - t) < math.abs(best - t) then
      best = tg
      bestStep = reaper.TimeMap2_QNToTime(0, qg + g) - tg
    end
  end
  return best, bestStep
end

-- how consistently late (+) or early (-) is the whole performance? loud notes count most
function M.constant_offset(times, grids, weights)
  local s, c, stepSum, total = 0, 0, 0, 0
  for i, t in ipairs(times) do
    local tg, step = M.nearest_grid(t, grids)
    local a = 2 * math.pi * (t - tg) / step
    local w = weights and weights[i] or 1
    s, c = s + w * math.sin(a), c + w * math.cos(a)
    stepSum, total = stepSum + step, total + w
  end
  local n = #times
  if n < 4 or math.sqrt(s * s + c * c) / total < 0.4 then return 0 end
  return math.atan(s, c) / (2 * math.pi) * (stepSum / n)
end

-- grid lines around t, nearest first
local function lines_near(t, grids)
  local tg, step = M.nearest_grid(t, grids)
  local list, seen = {}, {}
  for k = -4, 4 do
    local line = M.nearest_grid(tg + k * step / 2, grids)
    local key = math.floor(line * 1000 + 0.5)
    if not seen[key] then
      seen[key] = true
      list[#list + 1] = line
    end
  end
  return list, tg, step
end

-- is this line on the next coarser subdivision (an 8th when the grid is 1/16)?
local function strong_line(t, g)
  local q = reaper.TimeMap2_timeToQN(0, t)
  local _, qnStart = reaper.TimeMap_QNToMeasures(0, q + 1e-6)
  local k = (q - qnStart) / (2 * g)
  return math.abs(k - math.floor(k + 0.5)) < 0.01
end

-- Returns notes {onset, start, delta, review}. Lines are chosen for the phrase as a whole:
-- order is kept and no two notes share a line, so a rushed note is not stacked on its neighbour.
function M.assign(onsets, itemPos, grids, p, starts, levels)
  local abs = {}
  for i, o in ipairs(onsets) do abs[i] = itemPos + o end
  local off = p.fix_offset and M.constant_offset(abs, grids, levels) or 0
  local states = {}
  for i, t in ipairs(abs) do
    local lines, nearest, step = lines_near(t - off, grids)
    states[i] = {}
    for _, line in ipairs(lines) do
      local err = math.abs(t - off - line)
      -- between two lines at about the same distance, the stronger beat wins
      local dist = err + (strong_line(line, grids[1]) and 0 or 0.1 * step)
      local st = { line = line, err = err, step = step, nearest = math.abs(line - nearest) < 1e-4 }
      -- cost of starting here (all earlier notes left unmoved)
      st.cost, st.prev = dist * dist + (i - 1) * step * step, nil
      for j = math.max(1, i - 3), i - 1 do
        for _, q in ipairs(states[j]) do
          if q.line < line - 1e-4 then
            local c = q.cost + dist * dist + (i - j - 1) * step * step
            if c < st.cost then st.cost, st.prev, st.from = c, q, j end
          end
        end
      end
      states[i][#states[i] + 1] = st
    end
  end
  local best, bi
  for i = math.max(1, #abs - 3), #abs do
    for _, st in ipairs(states[i]) do
      local c = st.cost + (#abs - i) * st.step * st.step
      if not best or c < best then best, bi = c, { i, st } end
    end
  end
  local notes = {}
  local i, st = bi and bi[1], bi and bi[2]
  while st do
    -- playing behind the beat can feel good, ahead of it rarely does: only late notes keep some
    local late = math.max(0, abs[i] - st.line)
    local keep = math.min(late * p.late_keep / 100, p.late_cap_ms / 1000)
    table.insert(notes, 1, {
      onset = onsets[i], start = starts and starts[i] or onsets[i], target = st.line,
      delta = (st.line + keep - abs[i]) * p.strength / 100,
      review = st.err > p.review_ratio * st.step or not st.nearest,
    })
    i, st = st.from, st.prev
  end
  return notes, off
end

end
