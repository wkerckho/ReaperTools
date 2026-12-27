-- @noindex
-- Integration test, run inside Reaper by run_tests.ps1. Env var DIQ_TEST_DIR = work folder.
local out = os.getenv("DIQ_TEST_DIR")
local here = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local log = assert(io.open(out .. "/result.txt", "w"))
local function say(...) log:write(string.format(...), "\n"); log:flush() end
local fails = 0
local function check(cond, ...) if not cond then fails = fails + 1; local f, a, b = ...; say("FAIL " .. f, a, b) end end

local ok, err = xpcall(function()
  local diq = dofile(here .. "../DIQ_core.lua")
  local truth = dofile(out .. "/truth.lua")
  diq.defaults.keep_original = false -- tested on its own; elsewhere it only gets in the way of counting
  local p = {}
  for k, v in pairs(diq.defaults) do p[k] = v end
  p.grid = "1/8"
  p.late_keep = 0 -- the placement checks expect notes exactly on the grid
  local grids = diq.parse_grid(p.grid)
  reaper.SetCurrentBPM(0, 120, false)

  local function near(list, t)
    local best = 1e9
    for _, o in ipairs(list) do if math.abs(o - t) < math.abs(best) then best = o - t end end
    return best
  end

  -- what you would actually hear: a real render of this track, read back
  local function track_audio(track, seconds)
    local function set(k, v) reaper.GetSetProjectInfo(0, k, v, true) end
    local path = out .. "/render.wav"
    os.remove(path)
    reaper.SetOnlyTrackSelected(track)
    reaper.SetMediaTrackInfo_Value(track, "I_SOLO", 1)
    set("PROJECT_SRATE", 48000); set("PROJECT_SRATE_USE", 1)
    set("RENDER_SETTINGS", 0); set("RENDER_BOUNDSFLAG", 0)
    set("RENDER_STARTPOS", 0); set("RENDER_ENDPOS", seconds)
    set("RENDER_SRATE", 48000); set("RENDER_CHANNELS", 1); set("RENDER_TAILFLAG", 0); set("RENDER_DITHER", 0)
    reaper.GetSetProjectInfo_String(0, "RENDER_FILE", out, true)
    reaper.GetSetProjectInfo_String(0, "RENDER_PATTERN", "render", true)
    reaper.GetSetProjectInfo_String(0, "RENDER_FORMAT", "evaw", true)
    reaper.Main_OnCommand(42230, 0) -- render with these settings, auto-close
    reaper.SetMediaTrackInfo_Value(track, "I_SOLO", 0)
    local n = reaper.CountTracks(0)
    reaper.InsertTrackAtIndex(n, false)
    local tmp = reaper.GetTrack(0, n)
    local it = reaper.AddMediaItemToTrack(tmp)
    local tk = reaper.AddTakeToMediaItem(it)
    local src = assert(reaper.PCM_Source_CreateFromFile(path), "render missing")
    reaper.SetMediaItemTake_Source(tk, src)
    reaper.SetMediaItemInfo_Value(it, "D_LENGTH", reaper.GetMediaSourceLength(src))
    local y = diq.read_mono(tk, it)
    reaper.DeleteTrack(tmp)
    return y
  end

  local idx = 0
  for _, name in ipairs({ "bass", "guitar" }) do
    say("== %s", name)
    reaper.InsertTrackAtIndex(idx, false)
    local track = reaper.GetTrack(0, idx)
    idx = idx + 1
    local item = reaper.AddMediaItemToTrack(track)
    local take = reaper.AddTakeToMediaItem(item)
    local src = reaper.PCM_Source_CreateFromFile(out .. "/" .. name .. ".wav")
    reaper.SetMediaItemTake_Source(take, src)
    local len = reaper.GetMediaSourceLength(src)
    reaper.SetMediaItemInfo_Value(item, "D_LENGTH", len)

    local x, sr = diq.read_mono(take, item)
    local found = diq.detect(x, sr, p)
    local missed, worst = 0, 0
    for _, t in ipairs(truth[name]) do
      local e = near(found, t)
      if math.abs(e) > 0.01 then missed = missed + 1 else worst = math.max(worst, math.abs(e)) end
    end
    say("detected %d of %d (found %d), worst error %.1f ms", #truth[name] - missed, #truth[name], #found, worst * 1000)
    check(missed == 0, "missed %d onsets", missed)
    check(#found == #truth[name], "extra/missing detections: %d", #found)

    local t0 = reaper.time_precise()
    local s = diq.quantize_item(item, p, grids)
    say("notes %d, review %d, unfilled %d, offset %.1f ms, %d items, %.2f s", s.notes, s.review, s.unfilled,
      s.offset * 1000, reaper.CountTrackMediaItems(track), reaper.time_precise() - t0)
    check(math.abs(s.offset - 0.030) < 0.012, "offset estimate")

    local y = track_audio(track, len)
    local after = diq.detect(y, 48000, p)
    local sum, max, miss = 0, 0, 0
    for k = 1, #truth[name] do
      local e = math.abs(near(after, 0.5 + (k - 1) * 0.25))
      if e > 0.02 then miss = miss + 1 else sum, max = sum + e, math.max(max, e) end
    end
    local worstMatch = 1
    for k = 1, #truth[name] do
      local g, best = 0.5 + (k - 1) * 0.25, -1
      for lag = -96, 96 do -- +/- 2 ms
        local ab, aa, bb = 0, 0, 0
        for i = 0, 1439 do
          local u = y[math.floor(g * 48000) + i + 1]
          local v = x[math.floor(truth[name][k] * 48000) + i + lag + 1]
          ab, aa, bb = ab + u * v, aa + u * u, bb + v * v
        end
        best = math.max(best, ab / math.sqrt(aa * bb + 1e-20))
      end
      worstMatch = math.min(worstMatch, best)
    end
    say("worst attack placement match (1.0 = identical, on the grid): %.3f", worstMatch)
    check(worstMatch > 0.95, "an attack is not where it should be")
    say("after: mean grid error %.1f ms, max %.1f ms, off-grid %d, detections %d",
      sum / (#truth[name] - miss) * 1000, max * 1000, miss, #after)
    -- placement above is the strict test; re-detection may skip one soft attack but must never add one (flam)
    check(miss <= 1, "%d notes not re-detected on the grid", miss)
    check(#after <= #truth[name], "extra attacks (flams) after editing: %d", #after)

    -- every hole or jump in the output is a click / dropout
    local jumpIn, jumpOut = 0, 0
    for i = 2, #x do jumpIn = math.max(jumpIn, math.abs(x[i] - x[i - 1])) end
    for i = 2, #y do jumpOut = math.max(jumpOut, math.abs(y[i] - y[i - 1])) end
    say("largest sample step: input %.3f, output %.3f", jumpIn, jumpOut)
    check(jumpOut <= jumpIn * 1.3, "click introduced")

    local items = {}
    for i = 0, reaper.CountTrackMediaItems(track) - 1 do
      local it = reaper.GetTrackMediaItem(track, i)
      local a = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
      items[#items + 1] = { a, a + reaper.GetMediaItemInfo_Value(it, "D_LENGTH") }
    end
    table.sort(items, function(u, v) return u[1] < v[1] end)
    local holes, reach = 0, items[1][2]
    for i = 2, #items do
      if items[i][1] > reach + 1e-6 then holes = holes + 1 end
      reach = math.max(reach, items[i][2])
    end
    say("holes between items: %d", holes)
    check(holes == s.unfilled, "unexpected holes")
  end

  -- detect -> marker -> apply path
  reaper.InsertTrackAtIndex(idx, false)
  local track = reaper.GetTrack(0, idx)
  local item = reaper.AddMediaItemToTrack(track)
  local take = reaper.AddTakeToMediaItem(item)
  local src = reaper.PCM_Source_CreateFromFile(out .. "/bass.wav")
  reaper.SetMediaItemTake_Source(take, src)
  reaper.SetMediaItemInfo_Value(item, "D_LENGTH", reaper.GetMediaSourceLength(src))
  local n = diq.mark_item(item, p)
  check(#diq.marker_onsets(take, item) == n and n > 0, "markers round trip")
  -- trimmed item (start offset), then undo
  say("== trimmed item + undo")
  reaper.DeleteTrack(track)
  reaper.InsertTrackAtIndex(idx, false)
  track = reaper.GetTrack(0, idx)
  item = reaper.AddMediaItemToTrack(track)
  take = reaper.AddTakeToMediaItem(item)
  src = reaper.PCM_Source_CreateFromFile(out .. "/guitar.wav")
  reaper.SetMediaItemTake_Source(take, src)
  reaper.SetMediaItemTakeInfo_Value(take, "D_STARTOFFS", 0.25)
  reaper.SetMediaItemInfo_Value(item, "D_POSITION", 0.25)
  reaper.SetMediaItemInfo_Value(item, "D_LENGTH", reaper.GetMediaSourceLength(src) - 0.25)
  reaper.Undo_BeginBlock(); reaper.Undo_EndBlock("setup", -1)
  diq.run("quantize", function() diq.quantize_item(item, p, grids) end)
  local y = track_audio(track, 9)
  local after = diq.detect(y, 48000, p)
  local worst = 0
  for k = 1, #truth.guitar do worst = math.max(worst, math.abs(near(after, 0.5 + (k - 1) * 0.25))) end
  say("trimmed item: max grid error %.1f ms", worst * 1000)
  check(worst < 0.01, "trimmed item is off")
  local many = reaper.CountTrackMediaItems(track)
  local guard = 0
  while reaper.CountTrackMediaItems(reaper.GetTrack(0, idx)) > 1 and guard < 4 do reaper.Undo_DoUndo2(0); guard = guard + 1 end
  say("undo: %d items -> %d after %d undo step(s)", many, reaper.CountTrackMediaItems(reaper.GetTrack(0, idx)), guard)
  check(reaper.CountTrackMediaItems(reaper.GetTrack(0, idx)) == 1, "undo did not restore")

  for _, f in ipairs({ "DI Quantize - Apply.lua", "DI Quantize - Detect transients.lua" }) do
    local fn, e = loadfile(here .. "../" .. f)
    check(fn, "does not compile: %s", e)
  end
  -- late notes keep half their lateness up to the cap; early notes go fully to the grid
  say("== late allowance")
  local lp = {}
  for k, v in pairs(diq.defaults) do lp[k] = v end
  lp.fix_offset = false
  local played = { 0.010, 0.530, 0.960, 1.500 } -- +10, +30, -40, 0 ms around 0.5 s lines
  local want = { 0.005, 0.512, 1.000, 1.500 }
  local notes = diq.assign(played, 0, diq.parse_grid("1/4"), lp)
  for k = 1, 4 do
    local got = played[k] + notes[k].delta
    check(math.abs(got - want[k]) < 1e-6, "late allowance: note %d", k)
  end

  -- near-ties go to the stronger beat; a clear off-beat stays where it is
  say("== tie break")
  lp.late_keep = 0
  local tied = diq.assign({ 0.150, 0.686 }, 0, diq.parse_grid("1/16"), lp)
  check(math.abs(0.150 + tied[1].delta - 0.125) < 1e-6, "clear off-beat note moved away")
  check(math.abs(0.686 + tied[2].delta - 0.750) < 1e-6, "tie did not go to the stronger beat")

  -- the add-marker action, run for real: edit cursor just before a note whose marker is gone
  say("== add marker at cursor")
  reaper.InsertTrackAtIndex(0, false)
  local mt = reaper.GetTrack(0, 0)
  local mi = reaper.AddMediaItemToTrack(mt)
  local mk = reaper.AddTakeToMediaItem(mi)
  local ms = reaper.PCM_Source_CreateFromFile(out .. "/guitar.wav")
  reaper.SetMediaItemTake_Source(mk, ms)
  reaper.SetMediaItemInfo_Value(mi, "D_LENGTH", reaper.GetMediaSourceLength(ms))
  reaper.SelectAllMediaItems(0, false)
  reaper.SetMediaItemSelected(mi, true)
  local function run_action(at)
    reaper.SetEditCurPos(at, false, false)
    dofile(here .. "../DI Quantize - Add marker at cursor.lua")
  end
  local note = truth.guitar[5]
  run_action(note - 0.012) -- unmarked item: everything gets marked, nothing is doubled
  check(#diq.marker_onsets(mk, mi) == #truth.guitar, "unmarked item: expected all notes marked")
  for i = reaper.GetNumTakeMarkers(mk) - 1, 0, -1 do
    if math.abs(reaper.GetTakeMarker(mk, i) - note) < 0.01 then reaper.DeleteTakeMarker(mk, i) end
  end
  run_action(note - 0.012)
  local marks = diq.marker_onsets(mk, mi)
  check(#marks == #truth.guitar, "marker not restored")
  check(math.abs(near(marks, note)) < 0.003, "marker did not snap to the attack")
  run_action(note + 0.005)
  check(#diq.marker_onsets(mk, mi) == #truth.guitar, "duplicate marker added")

  local function clear()
    for i = reaper.CountTracks(0) - 1, 0, -1 do reaper.DeleteTrack(reaper.GetTrack(0, i)) end
  end
  local function add(name, pos, offs)
    local n = reaper.CountTracks(0)
    reaper.InsertTrackAtIndex(n, false)
    local tr = reaper.GetTrack(0, n)
    reaper.GetSetMediaTrackInfo_String(tr, "P_NAME", name, true)
    local it = reaper.AddMediaItemToTrack(tr)
    local tk = reaper.AddTakeToMediaItem(it)
    local sc = reaper.PCM_Source_CreateFromFile(out .. "/guitar.wav")
    reaper.SetMediaItemTake_Source(tk, sc)
    reaper.SetMediaItemTakeInfo_Value(tk, "D_STARTOFFS", offs or 0)
    reaper.SetMediaItemInfo_Value(it, "D_POSITION", pos or 0)
    reaper.SetMediaItemInfo_Value(it, "D_LENGTH", reaper.GetMediaSourceLength(sc) - (offs or 0))
    return it, tk, tr
  end
  local function layout(tr)
    local list = {}
    for i = 0, reaper.CountTrackMediaItems(tr) - 1 do
      local it = reaper.GetTrackMediaItem(tr, i)
      list[#list + 1] = {
        pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION"),
        len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH"),
        offs = reaper.GetMediaItemTakeInfo_Value(reaper.GetActiveTake(it), "D_STARTOFFS"),
        group = reaper.GetMediaItemInfo_Value(it, "I_GROUPID"),
      }
    end
    table.sort(list, function(a, b) return a.pos < b.pos end)
    return list
  end

  say("== preview, then apply")
  clear()
  local direct, _, dt = add("a")
  local shown, stk, st = add("b")
  diq.quantize_item(direct, p, grids)
  local info = diq.preview_item(shown, p, grids)
  local marks = diq.read_markers(stk, shown)
  check(info.notes == #truth.guitar and #marks == #truth.guitar, "preview: one marker per note")
  local numbered = 0
  for _, m in ipairs(marks) do if m.ms then numbered = numbered + 1 end end
  check(numbered == #marks and reaper.CountTrackMediaItems(st) == 1, "preview changes only markers")
  diq.quantize_item(shown, p, grids)
  local A, B = layout(dt), layout(st)
  local far = math.abs(#A - #B)
  for i = 1, math.min(#A, #B) do if math.abs(A[i].pos - B[i].pos) > 0.002 then far = far + 1 end end
  say("direct %d pieces, via preview %d, differing %d", #A, #B, far)
  check(far == 0, "apply after preview differs from direct apply")

  say("== veto")
  clear()
  local vi, vt = add("v")
  diq.preview_item(vi, p, grids)
  marks = diq.read_markers(vt, vi)
  local frozen, gone = marks[5], marks[9]
  local srcpos = reaper.GetTakeMarker(vt, frozen.index)
  reaper.SetTakeMarker(vt, frozen.index, "DIQ 0", srcpos)
  reaper.DeleteTakeMarker(vt, gone.index)
  local res = diq.quantize_item(vi, p, grids)
  check(res.notes == #truth.guitar - 1 and res.hand == #truth.guitar - 1, "veto: note counts")
  local heard = diq.detect(track_audio(reaper.GetTrack(0, 0), 9), 48000, p)
  say("frozen note moved %.1f ms", near(heard, frozen.rel) * 1000)
  check(math.abs(near(heard, frozen.rel)) < 0.004, "note with 0 was moved")

  say("== grouped")
  clear()
  local ampItem = add("Amp", 0)
  local di = add("Guitar DI", 0)
  local late = add("Room", 0.3, 0.3) -- trimmed at the front, like a partial recording
  reaper.SetMediaItemInfo_Value(ampItem, "D_VOL", 0.5)
  for _, it in ipairs({ ampItem, di, late }) do reaper.SetMediaItemInfo_Value(it, "I_GROUPID", 7) end
  reaper.SelectAllMediaItems(0, false)
  reaper.SetMediaItemSelected(ampItem, true) -- one member selected is enough
  local units = diq.selected_units()
  check(#units == 1 and units[1].leader == di and #units[1].followers == 2, "the DI should lead its group")
  diq.quantize_item(units[1].leader, p, grids, units[1].followers)
  local amp, lead, room = layout(reaper.GetTrack(0, 0)), layout(reaper.GetTrack(0, 1)), layout(reaper.GetTrack(0, 2))
  check(#amp == #lead, "follower piece count")
  local bad, ids = 0, {}
  for i = 1, math.min(#amp, #lead) do
    local a, b = amp[i], lead[i]
    if math.abs(a.pos - b.pos) > 1e-6 or math.abs(a.len - b.len) > 1e-6 or math.abs(a.offs - b.offs) > 1e-6
      or a.group ~= b.group or ids[b.group] then bad = bad + 1 end
    ids[b.group] = true
  end
  say("%d leader pieces, %d follower pieces out of step, room has %d", #lead, bad, #room)
  check(bad == 0, "follower not in step with its DI")
  local ya = track_audio(reaper.GetTrack(0, 0), 9)
  local yd = track_audio(reaper.GetTrack(0, 1), 9)
  local yr = track_audio(reaper.GetTrack(0, 2), 9)
  local da, dr = 0, 0
  for i = 1, math.min(#ya, #yd, #yr) do
    da = math.max(da, math.abs(ya[i] - 0.5 * yd[i]))
    if i > 48000 then dr = math.max(dr, math.abs(yr[i] - yd[i])) end
  end
  say("largest difference from the DI: amp %.5f, room %.5f", da, dr)
  check(da < 0.001 and dr < 0.001, "grouped audio differs from the DI")

  for _, f in ipairs({ "DI Quantize - Preview.lua" }) do
    local fn, e = loadfile(here .. "../" .. f)
    check(fn, "does not compile: %s", e)
  end

  dofile(here .. "features_test.lua")({ diq = diq, say = say, check = check, here = here, out = out,
    track_audio = track_audio, add = add, clear = clear, truth = truth })
  diq.defaults.keep_original = false

  -- DIQ_BREAK switches a past fix off again, to prove the take tests notice
  local broken = os.getenv("DIQ_BREAK")
  if broken == "landing" then diq.defaults.landing_ms = 0 end
  if broken == "scrape" then diq.defaults.attack_ms = 0 end
  if broken == "release" then diq.find_release = function(_, _, _, b) return b end end
  if broken == "ending" then diq.plan_cut = function() return nil end end
  dofile(here .. "real_test.lua")({ diq = diq, say = say, check = check, here = here, track_audio = track_audio })

  check(diq.parse_grid("1/16+1/8T")[2] - 1 / 3 < 1e-9, "grid parsing")
  check(diq.parse_grid("banana") == nil, "bad grid rejected")
end, debug.traceback)

if not ok then fails = fails + 1; say("ERROR %s", err) end
say(fails == 0 and "ALL PASSED" or ("FAILURES: " .. fails))
log:close()
-- swap the edited test project for an empty one, discarding changes, so that quitting never asks
local empty = out .. "/empty.rpp"
local f = io.open(empty, "w")
if f then
  f:write("<REAPER_PROJECT 0.1\n>\n")
  f:close()
  reaper.Main_openProject("noprompt:" .. empty)
end
reaper.Main_OnCommand(40004, 0) -- quit
