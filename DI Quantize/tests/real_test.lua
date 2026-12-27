-- @noindex
-- Regression tests on real takes. Each check guards a fault that was once audible; the snapshot in
-- takes/*.expected.txt catches any other change in behaviour (timing, cuts, loops, fades).
-- DIQ_UPDATE=1 records new snapshots: do that only after listening to the new result.
return function(t)
  local diq, say, check, here, track_audio = t.diq, t.say, t.check, t.here, t.track_audio
  local TAKES = {
    { name = "guitar_130", bpm = 130, notes = 36 }, -- palm mutes, pick scrapes, rushed upstrokes
    { name = "bass_120", bpm = 120, notes = 39,     -- pick lands ~55 ms early, ringing notes
      slots = { { at = 8.711, slot = 70 } } },      -- a near-tie that belongs on the later line
  }

  local function corr(u, i, v, j, n)
    local uv, uu, vv = 0, 0, 0
    for k = 0, n - 1 do
      local a, b = u[i + k] or 0, v[j + k] or 0
      uv, uu, vv = uv + a * b, uu + a * a, vv + b * b
    end
    return uv / math.sqrt(uu * vv + 1e-20)
  end

  for _, take_info in ipairs(TAKES) do
    local name = take_info.name
    say("== take %s", name)
    for i = reaper.CountTracks(0) - 1, 0, -1 do reaper.DeleteTrack(reaper.GetTrack(0, i)) end
    reaper.SetCurrentBPM(0, take_info.bpm, false)
    reaper.InsertTrackAtIndex(0, false)
    local track = reaper.GetTrack(0, 0)
    local item = reaper.AddMediaItemToTrack(track)
    local take = reaper.AddTakeToMediaItem(item)
    local src = assert(reaper.PCM_Source_CreateFromFile(here .. "takes/" .. name .. ".wav"), "take missing")
    reaper.SetMediaItemTake_Source(take, src)
    local len = reaper.GetMediaSourceLength(src)
    reaper.SetMediaItemInfo_Value(item, "D_LENGTH", len)

    local p = {}
    for k, v in pairs(diq.defaults) do p[k] = v end
    local grids = diq.parse_grid("1/16")
    local x, sr = diq.read_mono(take, item)
    local notes = diq.plan_notes(item, p, grids, x, sr)
    local stats = diq.quantize_item(item, p, grids)

    -- every note found once: a pick scrape or landing must not count as a note of its own
    check(#notes == take_info.notes, "%s: %d notes", name, #notes)
    for _, want in ipairs(take_info.slots or {}) do
      local got
      for _, n in ipairs(notes) do
        if math.abs(n.onset - want.at) < 0.01 then got = n.target / (60 / take_info.bpm / 4) end
      end
      check(got and math.abs(got - want.slot) < 0.01, "%s: note at %s on the wrong line", name, want.at)
    end

    local items = {}
    for i = 0, reaper.CountTrackMediaItems(track) - 1 do
      local it = reaper.GetTrackMediaItem(track, i)
      local tk = reaper.GetActiveTake(it)
      local function g(k) return reaper.GetMediaItemInfo_Value(it, k) end
      items[#items + 1] = { pos = g("D_POSITION"), len = g("D_LENGTH"),
        offs = reaper.GetMediaItemTakeInfo_Value(tk, "D_STARTOFFS"), vol = g("D_VOL"),
        fin = g("D_FADEINLEN"), fout = g("D_FADEOUTLEN") }
    end
    table.sort(items, function(a, b) return a.pos < b.pos end)

    -- Noise at the end of a note (mute, release) is never played twice. Steady string may repeat:
    -- that is how short notes are lengthened.
    local function cut_before(k) -- where note k's audio ends, in the source
      local n = notes[k + 1]
      return math.min(n.onset - p.preroll_ms / 1000, n.start - 0.005)
    end
    local twice = {}
    for k = 1, #notes - 1 do
      local from, to, copies = cut_before(k) - 0.009, cut_before(k) - 0.006, 0
      for _, it in ipairs(items) do
        if it.offs <= from and it.offs + it.len >= to then copies = copies + 1 end
      end
      if copies > 1 then
        local n, at, periodic = math.floor(0.012 * sr), math.floor((cut_before(k) - 0.012) * sr), -1
        for lag = math.floor(0.004 * sr), math.floor(0.030 * sr), 4 do
          periodic = math.max(periodic, corr(x, at, x, at - lag, n))
        end
        if periodic < 0.85 then twice[#twice + 1] = string.format("note %d x%d", k, copies) end
      end
    end
    check(#twice == 0, "%s: note endings repeated: %s", name, table.concat(twice, ", "))
    check(stats.trimmed == 0 and stats.unfilled == 0, "%s: trimmed or unfilled notes", name)

    -- each attack is heard, unaltered, exactly where the plan puts it
    local y = track_audio(track, len)
    local worst = 1
    for _, n in ipairs(notes) do
      local best = -1
      local at = math.floor((n.onset + n.delta) * sr)
      for lag = -24, 24 do
        best = math.max(best, corr(y, at + lag + 1, x, math.floor(n.onset * sr) + 1, 1440))
      end
      worst = math.min(worst, best)
    end
    check(worst > 0.95, "%s: an attack is not where planned (match %s)", name, string.format("%.2f", worst))

    -- notes that were shortened still end the way they were played
    local lost = {}
    for k = 1, #notes - 1 do
      if notes[k + 1].delta - notes[k].delta < -0.008 then
        local cut = cut_before(k)
        local from, best = math.floor((cut - 0.015) * sr), -1 -- after the splice's crossfade
        local at = math.floor((cut - 0.015 + notes[k + 1].delta) * sr)
        for lag = -960, 960, 2 do
          best = math.max(best, corr(y, at + lag, x, from, 480))
        end
        if best < 0.9 then lost[#lost + 1] = string.format("note %d (%.2f)", k, best) end
      end
    end
    check(#lost == 0, "%s: note endings lost: %s", name, table.concat(lost, ", "))
    -- no clicks, no dropouts between the first and last note
    local stepIn, stepOut = 0, 0
    for i = 2, #x do stepIn = math.max(stepIn, math.abs(x[i] - x[i - 1])) end
    for i = 2, #y do stepOut = math.max(stepOut, math.abs(y[i] - y[i - 1])) end
    check(stepOut <= stepIn * 1.1, "%s: click introduced", name)
    local holes, run = 0, 0
    for i = math.floor(notes[1].onset * sr), math.floor(notes[#notes].onset * sr), 48 do
      local loud = 0
      for j = i, i + 47 do loud = math.max(loud, math.abs(y[j] or 0)) end
      if loud < 0.001 then
        run = run + 1
        if run == 5 then holes = holes + 1 end
      else
        run = 0
      end
    end
    check(holes == 0, "%s: %d dropouts", name, holes)

    -- snapshot
    local rows = {}
    for _, n in ipairs(notes) do
      rows[#rows + 1] = string.format("note %.4f %.4f %.4f", n.onset, n.start, n.delta)
    end
    for _, it in ipairs(items) do
      rows[#rows + 1] = string.format("item %.4f %.4f %.4f %.3f %.4f %.4f", it.pos, it.len, it.offs, it.vol, it.fin, it.fout)
    end
    local path = here .. "takes/" .. name .. ".expected.txt"
    local f = io.open(path, "r")
    if os.getenv("DIQ_UPDATE") == "1" then
      if f then f:close() end
      f = assert(io.open(path, "w"))
      f:write(table.concat(rows, "\n"), "\n")
      f:close()
      say("snapshot recorded: %d notes, %d items", #notes, #items)
    elseif not f then
      check(false, "%s: no snapshot, run with -Update", name)
    else
      local old = {}
      for line in f:lines() do old[#old + 1] = line end
      f:close()
      local differ, first = 0, nil
      for i = 1, math.max(#old, #rows) do
        local same = old[i] and rows[i] and old[i]:match("^%a+") == rows[i]:match("^%a+")
        if same then
          local nums = old[i]:gmatch("-?%d+%.%d+")
          for v in rows[i]:gmatch("-?%d+%.%d+") do
            if math.abs(tonumber(v) - (tonumber(nums()) or 1e9)) > 0.00015 then same = false end
          end
        end
        if not same then differ, first = differ + 1, first or i end
      end
      say("snapshot: %d rows, %d differ", #rows, differ)
      check(differ == 0, "%s: behaviour changed, first at row %d", name, first or 0)
    end
  end
end
