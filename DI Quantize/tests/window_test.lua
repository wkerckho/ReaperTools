-- @noindex
-- The control window with the real ReaImGui: it must draw, and Preview and Apply must work from it.
-- Run by run_tests.ps1 in its own Reaper instance, only when ReaImGui is installed.
local out = os.getenv("DIQ_TEST_DIR")
local here = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local log = assert(io.open(out .. "/window.txt", "w"))
local fails, frames, press, closed = 0, 0, nil, false
local function say(...) log:write(string.format(...), "\n"); log:flush() end
local function check(cond, what) if not cond then fails = fails + 1; say("FAIL %s", what) end end

local function finish()
  if closed then return end
  closed = true
  say(fails == 0 and "ALL PASSED" or ("FAILURES: " .. fails))
  log:close()
  local empty = out .. "/empty.rpp"
  local f = io.open(empty, "w")
  if f then
    f:write("<REAPER_PROJECT 0.1\n>\n")
    f:close()
    reaper.Main_openProject("noprompt:" .. empty)
  end
  reaper.Main_OnCommand(40004, 0)
end

local ok, err = xpcall(function()
  check(reaper.ImGui_GetBuiltinPath, "ReaImGui did not load")
  if not reaper.ImGui_GetBuiltinPath then return finish() end
  reaper.SetCurrentBPM(0, 120, false)
  reaper.InsertTrackAtIndex(0, false)
  local track = reaper.GetTrack(0, 0)
  reaper.GetSetMediaTrackInfo_String(track, "P_NAME", "Guitar DI", true)
  local item = reaper.AddMediaItemToTrack(track)
  local take = reaper.AddTakeToMediaItem(item)
  local src = reaper.PCM_Source_CreateFromFile(out .. "/guitar.wav")
  reaper.SetMediaItemTake_Source(take, src)
  reaper.SetMediaItemInfo_Value(item, "D_LENGTH", reaper.GetMediaSourceLength(src))
  reaper.SetMediaItemSelected(item, true)

  -- a button "press": the real button is drawn, and reports a click once
  local button = reaper.ImGui_Button
  reaper.ImGui_Button = function(ctx, label, ...)
    local clicked = button(ctx, label, ...)
    if label == press then press = nil; return true end
    return clicked
  end

  local defer, hold = reaper.defer, tonumber(os.getenv("DIQ_HOLD")) or 0
  local started
  local function step(f)
    frames = frames + 1
    if frames == 10 then press = "Preview" end
    if frames == 15 then
      check(reaper.GetNumTakeMarkers(take) == 32, "Preview from the window made no markers")
      press = "Apply"
    end
    if frames == 20 then
      check(reaper.CountTrackMediaItems(track) > 30, "Apply from the window did nothing")
      say("window drew %d frames", frames)
      started = reaper.time_precise()
    end
    if frames > 20 and reaper.time_precise() - started >= hold then return finish() end
    defer(function()
      local good, why = xpcall(f, debug.traceback)
      if not good then
        check(false, why)
        finish()
      end
    end)
  end
  reaper.defer = step
  dofile(here .. "../DI Quantize - Window.lua")
end, debug.traceback)
if not ok then
  check(false, err)
  finish()
end
