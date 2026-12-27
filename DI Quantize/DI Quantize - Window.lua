-- @noindex
-- One window for DI Quantize: settings, presets, Preview and Apply.
-- Needs the ReaImGui extension (Extensions > ReaPack > Browse packages > ReaImGui).
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local diq = dofile(dir .. "DIQ_core.lua")

if not reaper.ImGui_GetBuiltinPath then
  return reaper.MB("This window needs the ReaImGui extension.\n\nInstall it with ReaPack: Extensions > ReaPack > "
    .. "Browse packages > ReaImGui, then restart Reaper.\n\nThe Preview and Apply actions work without it.",
    "DI Quantize", 0)
end
package.path = reaper.ImGui_GetBuiltinPath() .. "/?.lua;" .. package.path
local ImGui = require "imgui" "0.9"

local ctx = ImGui.CreateContext("DI Quantize")
local p = diq.settings()
local preset, new_name, status = "", "", "Select the DI item(s), then Preview or Apply."
local GRIDS = { "1/4", "1/8", "1/16", "1/8T", "1/16T", "1/8+1/8T", "1/16+1/8T" }

local function keep(changed, key, value)
  if changed then
    p[key] = value
    diq.save(p, { key })
  end
end

local function checkbox(label, key)
  local changed, value = ImGui.Checkbox(ctx, label, p[key])
  keep(changed, key, value)
end

local function run(action)
  local grids = diq.parse_grid(p.grid)
  if not grids then
    status = "Could not read grid '" .. p.grid .. "'. Examples: 1/8, 1/16, 1/8T, 1/16+1/8T"
    return
  end
  local msg, skipped = action(p, grids)
  status = msg or (skipped[1] and ("Nothing to do: " .. skipped[1]) or "Select one or more DI items first.")
end

local function presets()
  if ImGui.BeginCombo(ctx, "Preset", preset) then
    for _, name in ipairs(diq.preset_names()) do
      if ImGui.Selectable(ctx, name, name == preset) and diq.load_preset(name, p) then
        preset, new_name = name, name
        diq.save(p, diq.KEYS)
        status = "Loaded preset " .. name .. "."
      end
    end
    ImGui.EndCombo(ctx)
  end
  local _
  _, new_name = ImGui.InputTextWithHint(ctx, "##name", "Name for a new preset, e.g. Bass", new_name)
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Save preset") then
    local saved = diq.save_preset(new_name, p)
    preset = saved or preset
    status = saved and ("Saved preset " .. saved .. ".") or "Type a name for the preset first, e.g. Bass."
  end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Delete") and preset ~= "" then
    diq.delete_preset(preset)
    status = "Deleted preset " .. preset .. "."
    preset, new_name = "", ""
  end
end

local function body()
  presets()
  ImGui.Separator(ctx)
  if ImGui.BeginCombo(ctx, "Grid", p.grid) then
    for _, g in ipairs(GRIDS) do
      if ImGui.Selectable(ctx, g, g == p.grid) then keep(true, "grid", g) end
    end
    ImGui.EndCombo(ctx)
  end
  for _, s in ipairs({ { "Strength %", "strength", 0, 100 }, { "Sensitivity", "sensitivity", 0, 100 },
    { "Pre-roll ms", "preroll_ms", 1, 30 }, { "Late notes: keep %", "late_keep", 0, 100 },
    { "Late notes: max ms", "late_cap_ms", 0, 50 } }) do
    local changed, value = ImGui.SliderInt(ctx, s[1], math.floor(p[s[2]] + 0.5), s[3], s[4])
    keep(changed, s[2], value)
  end
  checkbox("Fix constant early/late playing", "fix_offset")
  checkbox("Fill gaps", "fill")
  checkbox("Keep the original on a muted lane", "keep_original")
  checkbox("Only inside the time selection", "use_selection")
  ImGui.Separator(ctx)
  if ImGui.Button(ctx, "Preview") then run(diq.preview) end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Apply") then run(diq.apply) end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Add marker at cursor") then dofile(dir .. "DI Quantize - Add marker at cursor.lua") end
  ImGui.TextWrapped(ctx, status)
end

local function loop()
  ImGui.SetNextWindowSize(ctx, 460, 440, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, "DI Quantize", true)
  if visible then
    body()
    ImGui.End(ctx)
  end
  if open then reaper.defer(loop) end
end

reaper.defer(loop)
