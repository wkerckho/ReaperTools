-- @noindex
-- DIQ take markers: reading, detecting, adding, and the Preview action.
return function(M)

-- "DIQ" = a note; "DIQ -36" = move it 36 ms earlier; a trailing "?" = check it; "DIQ skip" = leave it
function M.parse_marker(name)
  local rest = name:match("^" .. M.MARKER .. "$") or name:match("^" .. M.MARKER .. "%s+(.*)$")
  if name == M.MARKER then rest = "" end
  if not rest then return nil end
  return {
    ms = tonumber(rest:match("^%s*([%+%-]?%d+%.?%d*)")),
    review = rest:find("?", 1, true) ~= nil,
    skip = rest:lower():match("^%s*skip") ~= nil,
  }
end

-- lo, hi (optional): only the markers in this stretch of the source
function M.delete_diq_markers(take, lo, hi)
  for i = reaper.GetNumTakeMarkers(take) - 1, 0, -1 do
    local pos, name = reaper.GetTakeMarker(take, i)
    if M.parse_marker(name) and (not lo or (pos >= lo and pos < hi)) then reaper.DeleteTakeMarker(take, i) end
  end
end

-- the DIQ markers inside the item, in time order (rel = seconds from the item start)
function M.read_markers(take, item)
  local offs = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
  local rate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
  local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
  local out = {}
  for i = 0, reaper.GetNumTakeMarkers(take) - 1 do
    local pos, name = reaper.GetTakeMarker(take, i)
    local m = M.parse_marker(name)
    local rel = (pos - offs) / rate
    if m and rel >= 0 and rel < len then
      m.rel, m.index = rel, i
      out[#out + 1] = m
    end
  end
  table.sort(out, function(a, b) return a.rel < b.rel end)
  return out
end

-- After a Preview of a time selection the markers list the notes of that stretch only, and detection
-- still covers the rest of the take. The stretches (source seconds) are stored on the take.
-- An empty list means the markers, if any, stand for the whole take.
local STRETCH = "P_EXT:DIQ_STRETCH"

function M.stretches(take)
  local _, s = reaper.GetSetMediaItemTakeInfo_String(take, STRETCH, "", false)
  local list = {}
  for a, b in s:gmatch("(%-?[%d%.]+):(%-?[%d%.]+)") do list[#list + 1] = { tonumber(a), tonumber(b) } end
  return list
end

function M.set_stretches(take, list)
  local parts = {}
  for _, r in ipairs(list) do parts[#parts + 1] = string.format("%.6f:%.6f", r[1], r[2]) end
  reaper.GetSetMediaItemTakeInfo_String(take, STRETCH, table.concat(parts, " "), true)
end

-- forget lo..hi: the markers there have been used up
function M.cut_stretches(take, lo, hi)
  local left = {}
  for _, r in ipairs(M.stretches(take)) do
    if r[1] < lo then left[#left + 1] = { r[1], math.min(r[2], lo) } end
    if r[2] > hi then left[#left + 1] = { math.max(r[1], hi), r[2] } end
  end
  M.set_stretches(take, left)
end

-- a time selection in the source time of a take (with the 50 ms slack of plan_notes)
function M.source_span(take, item, range)
  local offs = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
  local rate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
  local at = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  return offs + (range[1] - 0.05 - at) * rate, offs + (range[2] - 0.05 - at) * rate
end

function M.marker_onsets(take, item)
  local out = {}
  for _, m in ipairs(M.read_markers(take, item)) do
    if not m.skip then out[#out + 1] = m.rel end
  end
  return out
end

function M.mark_item(item, p)
  local take = reaper.GetActiveTake(item)
  M.delete_diq_markers(take)
  M.set_stretches(take, {})
  local x, sr = M.read_mono(take, item)
  local onsets = M.detect(x, sr, p)
  local offs = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
  local rate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
  for _, o in ipairs(onsets) do
    reaper.SetTakeMarker(take, -1, M.MARKER, offs + o * rate)
  end
  return #onsets
end

-- Adds a DIQ marker at project time `time`. Apply uses only the markers once there are any,
-- so an item without markers first gets one on every detected note.
function M.add_marker(item, time, p)
  local take = reaper.GetActiveTake(item)
  if #M.marker_onsets(take, item) == 0 and #M.stretches(take) == 0 then M.mark_item(item, p) end
  local x, sr = M.read_mono(take, item)
  local t = M.snap_to_attack(x, sr, time - reaper.GetMediaItemInfo_Value(item, "D_POSITION"), p)
  for _, m in ipairs(M.read_markers(take, item)) do
    if math.abs(m.rel - t) < 0.015 then
      if not m.skip then return false, m.rel end -- already marked
      reaper.DeleteTakeMarker(take, m.index) -- adding a marker on a skipped note revives it
      break
    end
  end
  local offs = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
  local rate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
  reaper.SetTakeMarker(take, -1, M.MARKER, offs + t * rate)
  return true, t
end

-- What should happen to each note of an item: detection (or markers), grid lines, hand edits.
-- range (optional): { from, to } in project time; notes outside it are marked `outside` and stay put.
-- Returns notes, info. Changes nothing.
function M.plan_notes(item, p, grids, x, sr, range)
  local take = reaper.GetActiveTake(item)
  local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  local onsets, starts, levels = M.detect(x, sr, p)
  local markers = M.read_markers(take, item)
  local hand = {} -- rel time -> marker carrying a number
  local stretches = M.stretches(take)
  if #markers > 0 or #stretches > 0 then
    local list = {}
    for _, m in ipairs(markers) do
      if not m.skip then
        local n = { o = m.rel, s = m.rel, l = 0.1 }
        for j, a in ipairs(onsets) do
          if math.abs(a - m.rel) < 0.005 then n.s, n.l = starts[j], levels[j] end
        end
        list[#list + 1] = n
        if m.ms then hand[m.rel] = m end
      end
    end
    if #stretches > 0 then -- outside the previewed stretches, detected notes count as well
      local offs = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
      local rate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
      for j, a in ipairs(onsets) do
        local covered = false
        for _, r in ipairs(stretches) do
          local src = offs + a * rate
          covered = covered or (src >= r[1] and src < r[2])
        end
        for _, m in ipairs(markers) do covered = covered or math.abs(a - m.rel) < 0.015 end
        if not covered then list[#list + 1] = { o = a, s = starts[j], l = levels[j] } end
      end
      table.sort(list, function(a, b) return a.o < b.o end)
    end
    onsets, starts, levels = {}, {}, {}
    for k, n in ipairs(list) do onsets[k], starts[k], levels[k] = n.o, n.s, n.l end
  end
  local info = { offset = 0, hand = 0, clamped = 0 }
  if #onsets == 0 then return {}, info, onsets end
  local notes
  notes, info.offset = M.assign(onsets, pos, grids, p, starts, levels)

  local have = {}
  for _, n in ipairs(notes) do have[n.onset] = n end
  for i, o in ipairs(onsets) do
    local m = hand[o]
    if m then
      local n = have[o]
      if not n then
        n = { onset = o, start = starts[i] }
        notes[#notes + 1] = n
      end
      -- an untouched number is only rounded: keep the exact value
      if not n.delta or math.abs(n.delta - m.ms / 1000) > 0.00051 then n.delta = m.ms / 1000 end
      n.review = m.review
      n.hand = true
      info.hand = info.hand + 1
    end
  end
  table.sort(notes, function(a, b) return a.onset < b.onset end)
  if range then
    for _, n in ipairs(notes) do
      -- 50 ms of slack: the note for a line may be played just before it
      local t = pos + n.onset
      if t < range[1] - 0.05 or t >= range[2] - 0.05 then
        if n.hand then info.hand = info.hand - 1 end
        n.outside, n.delta, n.review = true, 0, false
      end
    end
  end
  -- hand-typed numbers must not push a note past its neighbour
  for k = 2, #notes do
    local n, q = notes[k], notes[k - 1]
    local earliest = q.onset + q.delta + 0.030
    if not n.outside and n.onset + n.delta < earliest then
      n.delta, n.review = earliest - n.onset, true
      info.clamped = info.clamped + 1
    end
    -- nor past the untouched note that follows a time selection
    if n.outside and not q.outside and q.onset + q.delta > n.onset - 0.030 then
      q.delta, q.review = n.onset - 0.030 - q.onset, true
      info.clamped = info.clamped + 1
    end
  end
  return notes, info, onsets
end

local function colour(r, g, b) return reaper.ColorToNative(r, g, b) | 0x1000000 end

-- write the planned move of every note onto its marker; nothing else changes
function M.preview_item(item, p, grids, range)
  local take = reaper.GetActiveTake(item)
  local x, sr = M.read_mono(take, item)
  local skipped = {}
  local before = M.read_markers(take, item)
  for _, m in ipairs(before) do
    local t = reaper.GetMediaItemInfo_Value(item, "D_POSITION") + m.rel
    if m.skip and (not range or (t >= range[1] - 0.05 and t < range[2] - 0.05)) then skipped[#skipped + 1] = m.rel end
  end
  local notes, info, onsets = M.plan_notes(item, p, grids, x, sr, range)
  if range then -- only the selection is rewritten; markers elsewhere are left as they are
    local lo, hi = M.source_span(take, item, range)
    local stretches = M.stretches(take)
    if #stretches > 0 or #before == 0 then
      stretches[#stretches + 1] = { lo, hi }
      M.set_stretches(take, stretches)
    end
    M.delete_diq_markers(take, lo, hi)
  else
    M.delete_diq_markers(take)
    M.set_stretches(take, {})
  end
  local offs = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
  local rate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
  local function mark(rel, name, col)
    reaper.SetTakeMarker(take, -1, name, offs + rel * rate, col)
  end
  local have, review, count = {}, 0, 0
  for _, n in ipairs(notes) do
    have[n.onset] = true
    if n.outside then goto continue end
    count = count + 1
    local ms = math.floor(n.delta * 1000 + 0.5)
    local col = colour(60, 180, 75)
    if n.review or math.abs(ms) > 35 then col = colour(220, 50, 50)
    elseif math.abs(ms) > 15 then col = colour(240, 150, 30) end
    if n.review then review = review + 1 end
    mark(n.onset, string.format("%s %+d%s", M.MARKER, ms, n.review and " ?" or ""), col)
    ::continue::
  end
  local grey = colour(130, 130, 130)
  for _, o in ipairs(onsets) do
    local t = reaper.GetMediaItemInfo_Value(item, "D_POSITION") + o
    if not have[o] and (not range or (t >= range[1] - 0.05 and t < range[2] - 0.05)) then mark(o, M.MARKER .. " skip", grey) end -- shares a grid line with a neighbour
  end
  for _, rel in ipairs(skipped) do mark(rel, M.MARKER .. " skip", grey) end
  return { notes = count, review = review, offset = info.offset, clamped = info.clamped }
end

end
