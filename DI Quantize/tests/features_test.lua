-- @noindex
-- Time selection, the original lane, presets and the control window.
return function(t)
  local diq, say, check, here, out, track_audio, add, clear, truth =
    t.diq, t.say, t.check, t.here, t.out, t.track_audio, t.add, t.clear, t.truth
  local p = {}
  for k, v in pairs(diq.defaults) do p[k] = v end
  p.grid, p.late_keep = "1/8", 0
  local grids = diq.parse_grid(p.grid)

  local function items(track)
    local edited, original = {}, {}
    for i = 0, reaper.CountTrackMediaItems(track) - 1 do
      local it = reaper.GetTrackMediaItem(track, i)
      local row = { item = it, pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION"),
        len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH"),
        offs = reaper.GetMediaItemTakeInfo_Value(reaper.GetActiveTake(it), "D_STARTOFFS") }
      local list = diq.is_original(it) and original or edited
      list[#list + 1] = row
    end
    table.sort(edited, function(a, b) return a.pos < b.pos end)
    return edited, original
  end
  local function largest_gap(a, b, from, to)
    local d = 0
    for i = math.floor(from * 48000) + 1, math.floor(to * 48000) do d = math.max(d, math.abs((a[i] or 0) - (b[i] or 0))) end
    return d
  end

  say("== time selection")
  clear()
  local plain, _, ptrack = add("plain")
  local raw = track_audio(ptrack, 9)
  clear()
  local item, take, track = add("sel")
  p.keep_original = false
  -- notes are on the 0.5 + k * 0.25 lines: select notes 9 to 16
  local from, to = truth.guitar[9] - 0.02, truth.guitar[17] - 0.02
  local range = { 2.5, 4.5 }
  local s = diq.quantize_item(item, p, grids, nil, range)
  local edited = items(track)
  local y = track_audio(track, 9)
  local heard = diq.detect(y, 48000, p)
  local worst, moved = 0, 0
  for k = 1, #truth.guitar do
    local line = 0.5 + (k - 1) * 0.25
    local want = (line >= range[1] - 0.01 and line < range[2] - 0.01) and line or truth.guitar[k]
    local best = 1e9
    for _, o in ipairs(heard) do best = math.min(best, math.abs(o - want)) end
    worst = math.max(worst, best)
    if want == line then moved = moved + 1 end
  end
  say("%d notes edited, %d pieces, worst error %.1f ms", s.notes, #edited, worst * 1000)
  check(s.notes == moved and moved == 8, "selection: wrong number of notes")
  check(worst < 0.012, "selection: a note is not where expected")
  local before = largest_gap(y, raw, 0, range[1] - 0.35)
  local after = largest_gap(y, raw, range[2] + 0.35, 9)
  check(before < 0.001 and after < 0.001, "audio outside the selection changed: %s %s", before, after)
  check(#edited < 40, "selection: the rest of the take was cut up")

  say("== keep original")
  clear()
  item, take, track = add("keep")
  p.keep_original = false
  diq.quantize_item(item, p, grids)
  local reference = track_audio(track, 9)
  local pieces = #items(track)
  clear()
  item, take, track = add("keep")
  p.keep_original = true
  diq.quantize_item(item, p, grids)
  local original
  edited, original = items(track)
  say("%d edited pieces, %d original", #edited, #original)
  check(#edited == pieces and #original == 1, "keep: expected the pieces plus one original")
  local o = original[1]
  check(o and math.abs(o.pos) < 1e-9 and math.abs(o.offs) < 1e-9, "keep: original was moved")
  check(largest_gap(track_audio(track, 9), reference, 0, 9) < 0.001, "keep: the original lane can be heard")
  -- select everything and run again: the original lane is left alone and not doubled
  reaper.SelectAllMediaItems(0, true)
  local units = diq.selected_units()
  check(#units == #edited, "keep: the original must not be processed")
  diq.quantize_item(units[1].leader, p, grids)
  local _, again = items(track)
  check(#again == 1, "keep: a second run added another original")
  -- restoring: play the original lane instead
  reaper.SetMediaTrackInfo_Value(track, "C_LANEPLAYS:1", 1)
  check(largest_gap(track_audio(track, 9), raw, 0, 9) < 0.001, "keep: the original lane is not the recording")

  say("== two passages, then undo")
  clear()
  item, take, track = add("two")
  p.keep_original = true
  local function apply(a, b)
    reaper.GetSet_LoopTimeRange(true, false, a, b, false)
    reaper.SelectAllMediaItems(0, false)
    for _, row in ipairs((items(track))) do reaper.SetMediaItemSelected(row.item, true) end
    return diq.apply(p, grids)
  end
  reaper.Undo_BeginBlock(); reaper.Undo_EndBlock("setup", -1)
  local first = apply(2.5, 4.5)
  local second = apply(5.0, 6.5)
  edited, original = items(track)
  y = track_audio(track, 9)
  heard = diq.detect(y, 48000, p)
  worst = 0
  for k = 1, #truth.guitar do
    local line = 0.5 + (k - 1) * 0.25
    local inside = (line >= 2.49 and line < 4.49) or (line >= 4.99 and line < 6.49)
    local want, best = inside and line or truth.guitar[k], 1e9
    for _, o in ipairs(heard) do best = math.min(best, math.abs(o - want)) end
    worst = math.max(worst, best)
  end
  say("%d pieces, %d original, worst error %.1f ms", #edited, #original, worst * 1000)
  check(first:match(": 8 notes") and second:match(": 6 notes"), "two passages: %s / %s", first, second)
  check(worst < 0.012 and #original == 1, "two passages: wrong result")
  local steps = 0
  while reaper.CountTrackMediaItems(reaper.GetTrack(0, 0)) > 1 and steps < 6 and reaper.Undo_CanUndo2(0) do
    say("undo: %s", reaper.Undo_CanUndo2(0))
    reaper.Undo_DoUndo2(0)
    steps = steps + 1
  end
  track = reaper.GetTrack(0, 0)
  check(reaper.CountTrackMediaItems(track) == 1, "undo did not remove the edit and the original")
  reaper.GetSet_LoopTimeRange(true, false, 0, 0, false)
  say("== preview of a selection, then the whole take")
  clear()
  item, take, track = add("part")
  p.keep_original = false
  local range = { 2.5, 4.5 }
  local function marks_outside()
    local n = 0
    for _, m in ipairs(diq.read_markers(take, item)) do
      if m.rel < range[1] - 0.05 or m.rel >= range[2] - 0.05 then n = n + 1 end
    end
    return n
  end
  diq.preview_item(item, p, grids, range)
  local inside = #diq.read_markers(take, item)
  say("%d markers, %d outside the selection", inside, marks_outside())
  check(inside == 8 and marks_outside() == 0, "preview marked notes outside the selection")
  local whole = diq.plan_notes(item, p, grids, diq.read_mono(take, item))
  check(#whole == #truth.guitar, "whole take after a partial preview: %d notes", #whole)
  diq.preview_item(item, p, grids, { 5.0, 6.5 }) -- a second passage keeps the first one's markers
  check(#diq.read_markers(take, item) == 14 and #diq.stretches(take) == 2, "second passage lost markers")
  diq.quantize_item(item, p, grids)
  heard = diq.detect(track_audio(track, 9), 48000, p)
  worst = 0
  for k = 1, #truth.guitar do
    local best = 1e9
    for _, o in ipairs(heard) do best = math.min(best, math.abs(o - (0.5 + (k - 1) * 0.25))) end
    worst = math.max(worst, best)
  end
  say("whole take afterwards: worst error %.1f ms", worst * 1000)
  check(worst < 0.012, "whole take after a partial preview is off")
  clear()
  item, take, track = add("full")
  diq.preview_item(item, p, grids)
  local all = marks_outside()
  diq.preview_item(item, p, grids, range)
  check(all > 0 and marks_outside() == all and #diq.stretches(take) == 0, "markers outside the selection changed")

  say("== presets")
  local mine = {}
  for k, v in pairs(diq.defaults) do mine[k] = v end
  mine.grid, mine.strength, mine.fill, mine.keep_original = "1/8T", 80, false, true
  check(diq.save_preset("  Bass | DI ", mine) == "Bass  DI", "preset name not cleaned")
  local back = {}
  for k, v in pairs(diq.defaults) do back[k] = v end
  check(diq.load_preset("Bass  DI", back), "preset not found")
  check(back.grid == "1/8T" and back.strength == 80 and back.fill == false and back.keep_original == true,
    "preset values differ")
  diq.delete_preset("Bass  DI")
  check(#diq.preset_names() == 0 and not diq.load_preset("Bass  DI", back), "preset not deleted")

  -- the window script, driven through a stand-in for ReaImGui
  say("== window (stand-in)")
  local press, set, frame = {}, {}, nil
  local stub = { Cond_FirstUseEver = 0 }
  local function widget(_, label, value)
    if set[label] ~= nil then return true, set[label] end
    return false, value
  end
  stub.SliderInt, stub.Checkbox = widget, widget
  stub.InputTextWithHint = function(c, label, _, value) return widget(c, label, value) end
  stub.Button = function(_, label) return press[label] == true end
  stub.Selectable = function(_, label) return press[label] == true end
  stub.BeginCombo = function() return true end
  stub.Begin = function() return true, true end
  stub.CreateContext = function() return {} end
  for _, n in ipairs({ "EndCombo", "End", "SameLine", "Separator", "SetNextWindowSize" }) do stub[n] = function() end end
  local status
  stub.TextWrapped = function(_, text) status = text end
  local real = { path = reaper.ImGui_GetBuiltinPath, defer = reaper.defer, loaded = package.loaded.imgui }
  reaper.ImGui_GetBuiltinPath = function() return out end
  reaper.defer = function(f) frame = f end
  package.loaded.imgui = function() return stub end
  local function click(buttons, values)
    press, set = buttons or {}, values or {}
    local f = frame
    frame = nil
    f()
  end
  clear()
  item, take, track = add("win")
  reaper.SelectAllMediaItems(0, false)
  reaper.SetMediaItemSelected(item, true)
  reaper.GetSet_LoopTimeRange(true, false, 0, 0, false)
  dofile(here .. "../DI Quantize - Window.lua")
  click({}, { ["Strength %"] = 100, ["Late notes: keep %"] = 0 })
  click({ ["1/8"] = true })
  click({ ["Save preset"] = true }, { ["##name"] = "Lead" })
  check(diq.preset_names()[1] == "Lead", "window: preset not saved")
  click({ Preview = true })
  check(status:match("preview: 32 notes"), "window preview: %s", status)
  check(reaper.GetNumTakeMarkers(take) == 32, "window preview: no markers")
  click({ Apply = true })
  check(status:match(": 32 notes"), "window apply: %s", status)
  local _, kept = items(track)
  check(#kept == 1, "window apply: no original kept")
  click({ Delete = true })
  check(#diq.preset_names() == 0, "window: preset not deleted")
  reaper.ImGui_GetBuiltinPath, reaper.defer, package.loaded.imgui = real.path, real.defer, real.loaded
end
