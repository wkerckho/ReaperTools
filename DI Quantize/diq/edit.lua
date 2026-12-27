-- @noindex
-- Grouped items and the actual cutting, moving and looping.
return function(M)

local function new_guids(chunk)
  return (chunk:gsub("(\n%s*I?GUID )%b{}", function(k) return k .. reaper.genGuid("") end))
end

local function clone_item(track, chunk)
  local it = reaper.AddMediaItemToTrack(track)
  reaper.SetItemStateChunk(it, new_guids(chunk), false)
  return it
end

local ORIGINAL = "DI original" -- name of the muted lane that keeps the unedited audio

local function lane_of(item)
  return math.floor(reaper.GetMediaItemInfo_Value(item, "I_FIXEDLANE"))
end

local function lane_name(track, n)
  local _, name = reaper.GetSetMediaTrackInfo_String(track, "P_LANENAME:" .. n, "", false)
  return name
end

function M.is_original(item)
  local track = reaper.GetMediaItem_Track(item)
  return reaper.GetMediaTrackInfo_Value(track, "I_FREEMODE") == 2 and lane_name(track, lane_of(item)) == ORIGINAL
end

-- Puts a copy of the item on the track's "DI original" lane, which does not play. Skipped when
-- that lane already holds audio for this stretch: it is older, so closer to what was recorded.
function M.keep_original(item)
  local track = reaper.GetMediaItem_Track(item)
  local mode = reaper.GetMediaTrackInfo_Value(track, "I_FREEMODE")
  if mode == 1 then return false end -- free item positioning: leave the track's layout alone
  if mode ~= 2 then
    reaper.SetMediaTrackInfo_Value(track, "I_FREEMODE", 2)
    reaper.UpdateTimeline()
  end
  local lanes = math.floor(reaper.GetMediaTrackInfo_Value(track, "I_NUMFIXEDLANES"))
  local lane
  for n = 0, lanes - 1 do
    if lane_name(track, n) == ORIGINAL then lane = n end
  end
  local from = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  local to = from + reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
  if lane then
    for i = 0, reaper.CountTrackMediaItems(track) - 1 do
      local other = reaper.GetTrackMediaItem(track, i)
      local a = reaper.GetMediaItemInfo_Value(other, "D_POSITION")
      if lane_of(other) == lane and a < to - 0.001 and a + reaper.GetMediaItemInfo_Value(other, "D_LENGTH") > from + 0.001 then
        return true
      end
    end
  end
  local own = lane_of(item)
  local _, chunk = reaper.GetItemStateChunk(item, "", false)
  local copy = clone_item(track, chunk)
  reaper.SetMediaItemInfo_Value(copy, "I_GROUPID", 0)
  reaper.SetMediaItemSelected(copy, false)
  for i = 0, reaper.CountTakes(copy) - 1 do
    local take = reaper.GetTake(copy, i)
    if take then M.delete_diq_markers(take) end
  end
  lane = lane or lanes
  reaper.SetMediaItemInfo_Value(copy, "I_FIXEDLANE", lane)
  reaper.UpdateTimeline()
  reaper.GetSetMediaTrackInfo_String(track, "P_LANENAME:" .. lane, ORIGINAL, true)
  reaper.SetMediaTrackInfo_Value(track, "C_LANEPLAYS:" .. lane, 0)
  if reaper.GetMediaTrackInfo_Value(track, "C_LANEPLAYS:" .. own) == 0 then
    reaper.SetMediaTrackInfo_Value(track, "C_LANEPLAYS:" .. own, 2)
  end
  return true
end

-- why an item can't be processed, or nil
function M.unsupported(item)
  local take = reaper.GetActiveTake(item)
  if not take or reaper.TakeIsMIDI(take) then return "not an audio item" end
  if reaper.GetTakeNumStretchMarkers(take) > 0 then return "has stretch markers" end
  if reaper.CountTakeEnvelopes(take) > 0 then return "has take envelopes (glue it first)" end
  return nil
end

-- "DI" as a word in the track or take name
local function named_di(item)
  local _, track = reaper.GetTrackName(reaper.GetMediaItem_Track(item))
  local take = reaper.GetActiveTake(item)
  local name = track .. " " .. (take and reaper.GetTakeName(take) or "")
  return name:upper():find("%f[%a]DI%f[%A]") ~= nil
end

local function track_number(item)
  return reaper.GetMediaTrackInfo_Value(reaper.GetMediaItem_Track(item), "IP_TRACKNUMBER")
end

-- The selected items as units { leader, followers }. Items in one Reaper item group form one
-- unit: the DI leads (else the top track) and the others receive exactly its cuts and moves.
function M.selected_units()
  local units, skipped, done = {}, {}, {}
  for i = 0, reaper.CountSelectedMediaItems(0) - 1 do
    local it = reaper.GetSelectedMediaItem(0, i)
    if not done[it] and not M.is_original(it) then
      local members = { it }
      local group = reaper.GetMediaItemInfo_Value(it, "I_GROUPID")
      if group ~= 0 then
        members = {}
        for j = 0, reaper.CountMediaItems(0) - 1 do
          local other = reaper.GetMediaItem(0, j)
          if reaper.GetMediaItemInfo_Value(other, "I_GROUPID") == group then members[#members + 1] = other end
        end
      end
      local why
      for _, m in ipairs(members) do
        done[m] = true
        why = why or M.unsupported(m)
      end
      if why then
        skipped[#skipped + 1] = why -- editing only part of a group would break its phase
      else
        table.sort(members, function(a, b)
          local da, db_ = named_di(a), named_di(b)
          if da ~= db_ then return da end
          return track_number(a) < track_number(b)
        end)
        local leader = table.remove(members, 1)
        local from = reaper.GetMediaItemInfo_Value(leader, "D_POSITION")
        local to = from + reaper.GetMediaItemInfo_Value(leader, "D_LENGTH")
        local followers = {}
        for _, m in ipairs(members) do
          local a = reaper.GetMediaItemInfo_Value(m, "D_POSITION")
          if a < to and a + reaper.GetMediaItemInfo_Value(m, "D_LENGTH") > from then followers[#followers + 1] = m end
        end
        units[#units + 1] = { leader = leader, followers = followers }
      end
    end
  end
  return units, skipped
end

local function next_group_id()
  local top = 0
  for j = 0, reaper.CountMediaItems(0) - 1 do
    top = math.max(top, reaper.GetMediaItemInfo_Value(reaper.GetMediaItem(0, j), "I_GROUPID"))
  end
  return top + 1
end

function M.quantize_item(item, p, grids, followers, range)
  local take = reaper.GetActiveTake(item)
  local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
  local x, sr = M.read_mono(take, item)
  local notes, info = M.plan_notes(item, p, grids, x, sr, range)
  local stats = { notes = #notes, review = 0, unfilled = 0, trimmed = 0, offset = info.offset,
    hand = info.hand, clamped = info.clamped }
  if range then
    -- keep the notes inside the selection, plus the one on either side: its sustain absorbs the
    -- change. Everything further away stays part of one untouched piece.
    local kept, inside = {}, 0
    for k, n in ipairs(notes) do
      if not n.outside then
        if inside == 0 and notes[k - 1] then kept[1] = notes[k - 1] end
        kept[#kept + 1] = n
        inside = inside + 1
      elseif inside > 0 then
        kept[#kept + 1] = n
        break
      end
    end
    notes, stats.notes = kept, inside
  end
  if #notes == 0 then return stats end

  local pre = p.preroll_ms / 1000
  local xf = math.min(p.xfade_ms / 1000, pre * 0.8)
  local splice = p.splice_ms / 1000

  if p.keep_original then
    for _, it in ipairs({ item, table.unpack(followers or {}) }) do
      if not M.keep_original(it) then stats.no_original = true end
    end
  end

  -- the leader first, then the group members that follow it
  local members = {}
  for _, it in ipairs({ item, table.unpack(followers or {}) }) do
    local takes = {}
    for i = 0, reaper.CountTakes(it) - 1 do
      local t = reaper.GetTake(it, i)
      if t then
        if range then -- markers elsewhere stay, for later passages
          local lo, hi = M.source_span(t, it, range)
          M.delete_diq_markers(t, lo, hi)
          M.cut_stretches(t, lo, hi)
        else
          M.delete_diq_markers(t)
          M.set_stretches(t, {})
        end
        takes[i] = {
          offs = reaper.GetMediaItemTakeInfo_Value(t, "D_STARTOFFS"),
          rate = reaper.GetMediaItemTakeInfo_Value(t, "D_PLAYRATE"),
        }
      end
    end
    local _, chunk = reaper.GetItemStateChunk(it, "", false)
    members[#members + 1] = {
      item = it, track = reaper.GetMediaItem_Track(it), chunk = chunk, takes = takes,
      pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION"),
      len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH"),
      fadeIn = reaper.GetMediaItemInfo_Value(it, "D_FADEINLEN"),
      fadeOut = reaper.GetMediaItemInfo_Value(it, "D_FADEOUTLEN"),
    }
  end
  local group = next_group_id()

  -- leader source time `src` (seconds from its item start) placed at project time `at`, for every
  -- member. edge: "head" / "tail" pieces also keep what a member has before / after the leader.
  local function make(src, at, length, fin, fout, edge)
    local made = {}
    for i, m in ipairs(members) do
      local s, a, l = src + pos - m.pos, at, length -- same project-time audio as the leader's
      local head, tail = edge == "head" or edge == "both", edge == "tail" or edge == "both"
      if i > 1 and head then a, l, s = a - s, l + s, 0 end
      if i > 1 and tail then l = m.len - s end
      if s < 0 then a, l, s = a - s, l + s, 0 end
      if s + l > m.len and i > 1 then l = m.len - s end
      if a < 0 then s, l, a = s - a, l + a, 0 end
      if l > 0.001 then
        local it = clone_item(m.track, m.chunk)
        reaper.SetMediaItemInfo_Value(it, "D_POSITION", a)
        reaper.SetMediaItemInfo_Value(it, "D_LENGTH", l)
        reaper.SetMediaItemInfo_Value(it, "D_SNAPOFFSET", 0)
        for t, was in pairs(m.takes) do
          reaper.SetMediaItemTakeInfo_Value(reaper.GetTake(it, t), "D_STARTOFFS", was.offs + s * was.rate)
        end
        for _, side in ipairs({ "IN", "OUT" }) do
          reaper.SetMediaItemInfo_Value(it, "D_FADE" .. side .. "LEN_AUTO", -1)
          reaper.SetMediaItemInfo_Value(it, "D_FADE" .. side .. "DIR", 0)
          reaper.SetMediaItemInfo_Value(it, "C_FADE" .. side .. "SHAPE", 0)
        end
        reaper.SetMediaItemInfo_Value(it, "D_FADEINLEN", head and m.fadeIn or fin)
        reaper.SetMediaItemInfo_Value(it, "D_FADEOUTLEN", tail and m.fadeOut or fout)
        if #members > 1 then reaper.SetMediaItemInfo_Value(it, "I_GROUPID", group) end
        reaper.SetMediaItemSelected(it, true)
        made[#made + 1] = it
        if i == 1 then made.leader = it end
      end
    end
    group = group + 1
    return made
  end

  local function level(made, vol)
    for _, it in ipairs(made) do
      reaper.SetMediaItemInfo_Value(it, "D_VOL", reaper.GetMediaItemInfo_Value(it, "D_VOL") * vol)
    end
  end

  local cuts = {}
  for k, n in ipairs(notes) do
    cuts[k] = k == 1 and 0 or math.max(0, math.min(n.onset - pre, n.start - xf - 0.001))
  end

  for k, n in ipairs(notes) do
    local a, nxt = cuts[k], notes[k + 1]
    local b = nxt and cuts[k + 1] or len
    local at = pos + a + n.delta
    local fin = xf
    local head = k == 1 and "head" or nil
    local main
    local gap = nxt and (nxt.delta - n.delta) or 0

    if not nxt then
      main = make(a, at, b - a, fin, xf, k == 1 and "both" or "tail")
    elseif gap <= 0.0005 then
      -- notes move closer: take the length out of the sustain, so the ending survives
      local r, drop, w
      if gap < -0.008 then -- smaller overlaps only touch the last few ms
        local floor = n.onset + math.min(0.012, 0.2 * (b - n.onset))
        r = M.find_release(x, sr, floor, b)
        w = math.min(splice, 0.25 * (r - n.onset))
        drop = M.plan_cut(x, sr, floor, r, -gap, w)
      end
      if drop then
        main = make(a, at, r - drop - a, fin, w, head)
        -- reaches the next note; up to one period at the very end may be overlapped by it
        local length = math.min(b - r + xf + w, b + gap + xf - (r - drop - w))
        make(r - w, pos + r - drop - w + n.delta, length, w, xf)
      else
        if gap < -0.008 then stats.trimmed = stats.trimmed + 1 end
        main = make(a, at, b - a + gap + xf, fin, xf, head)
      end
    else
      -- notes move apart: lengthen the clean sustain, then play the original ending once
      local floor = n.onset + math.min(0.012, 0.2 * (b - n.onset))
      local pieces, w, r
      if p.fill then
        r = M.find_release(x, sr, floor, b)
        if b - n.onset < 0.2 then
          pieces, w = M.plan_tail(x, sr, floor, r, gap)
        else
          w = math.min(splice, 0.25 * (r - n.onset))
          pieces = M.plan_fill(x, sr, n.onset + math.min(0.03, 0.2 * (r - n.onset)), r, gap, w)
        end
      end
      if pieces and #pieces > 0 then
        main = make(a, at, r - a, fin, w, head)
        for _, f in ipairs(pieces) do
          level(make(f.src, pos + f.at + n.delta, f.len, w, w), f.vol or 1)
        end
        local last = pieces[#pieces]
        local src = M.find_resume(x, sr, last.src + last.len, r, w)
        level(make(src - w, pos + r + gap - w + n.delta, b - r + xf + w, w, xf), last.vol or 1)
      else
        if not pieces or not p.fill then stats.unfilled = stats.unfilled + 1 end
        main = make(a, at, b - a, fin, math.min(0.015, (b - a) / 2), head)
      end
    end

    main = main and main.leader
    if main then
      local snap = n.onset - a
      reaper.SetMediaItemInfo_Value(main, "D_SNAPOFFSET", math.max(0, snap))
      if n.review then
        stats.review = stats.review + 1
        local t = reaper.GetActiveTake(main)
        local offs = reaper.GetMediaItemTakeInfo_Value(t, "D_STARTOFFS")
        local rate = reaper.GetMediaItemTakeInfo_Value(t, "D_PLAYRATE")
        reaper.SetTakeMarker(t, -1, "check timing", offs + snap * rate)
      end
    end
  end
  for _, m in ipairs(members) do reaper.DeleteTrackMediaItem(m.track, m.item) end
  return stats
end

end
