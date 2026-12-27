-- @noindex
-- Settings, dialogs and the undo wrapper.
return function(M)

local SECTION = "DI_Quantize"

function M.settings()
  local p = {}
  for k, v in pairs(M.defaults) do
    local s = reaper.GetExtState(SECTION, k)
    if s == "" then p[k] = v
    elseif type(v) == "number" then p[k] = tonumber(s) or v
    elseif type(v) == "boolean" then p[k] = s == "true"
    else p[k] = s end
  end
  return p
end

function M.save(p, keys)
  for _, k in ipairs(keys) do reaper.SetExtState(SECTION, k, tostring(p[k]), true) end
end

function M.nothing_selected(skipped)
  reaper.MB(#skipped > 0 and ("Nothing to do: " .. skipped[1]) or "Select one or more DI items first.", "DI Quantize", 0)
end

-- the settings a preset holds
M.KEYS = { "grid", "strength", "sensitivity", "preroll_ms", "fix_offset", "fill", "late_keep", "late_cap_ms",
  "keep_original" }

function M.preset_names()
  local names = {}
  for name in reaper.GetExtState(SECTION, "presets"):gmatch("[^|]+") do names[#names + 1] = name end
  return names
end

local function store_names(names)
  table.sort(names, function(a, b) return a:lower() < b:lower() end)
  reaper.SetExtState(SECTION, "presets", table.concat(names, "|"), true)
end

-- returns the name as stored, or nil if there is nothing left of it
function M.save_preset(name, p)
  name = name:gsub("[|%c]", ""):match("^%s*(.-)%s*$")
  if name == "" then return nil end
  local parts = {}
  for _, k in ipairs(M.KEYS) do parts[#parts + 1] = k .. "=" .. tostring(p[k]) end
  reaper.SetExtState(SECTION, "preset:" .. name, table.concat(parts, ";"), true)
  local names = M.preset_names()
  for _, n in ipairs(names) do
    if n == name then return name end
  end
  names[#names + 1] = name
  store_names(names)
  return name
end

-- writes the preset's values into p; false if there is no such preset
function M.load_preset(name, p)
  local s = reaper.GetExtState(SECTION, "preset:" .. name)
  if s == "" then return false end
  for k, v in s:gmatch("([%w_]+)=([^;]*)") do
    local d = M.defaults[k]
    if type(d) == "number" then p[k] = tonumber(v) or p[k]
    elseif type(d) == "boolean" then p[k] = v == "true"
    elseif d ~= nil then p[k] = v end
  end
  return true
end

function M.delete_preset(name)
  reaper.DeleteExtState(SECTION, "preset:" .. name, true)
  local names = M.preset_names()
  for i = #names, 1, -1 do
    if names[i] == name then table.remove(names, i) end
  end
  store_names(names)
end

-- the settings dialog shared by Preview and Apply; returns p, grids (nil if cancelled)
function M.ask_settings(title)
  local p = M.settings()
  local yn = function(b) return b and "y" or "n" end
  local ok, csv = reaper.GetUserInputs(title, 9,
    "Grid (1/16, 1/8T, 1/16+1/8T),Strength %,Sensitivity (0-100),Pre-roll ms,Fix constant early/late (y/n),"
      .. "Fill gaps (y/n),Late notes: keep % (0 = off),Late notes: max ms late,Keep original on muted lane (y/n),extrawidth=60",
    table.concat({ p.grid, p.strength, p.sensitivity, p.preroll_ms, yn(p.fix_offset), yn(p.fill),
      p.late_keep, p.late_cap_ms, yn(p.keep_original) }, ","))
  if not ok then return nil end
  local v = {}
  for field in (csv .. ","):gmatch("([^,]*),") do v[#v + 1] = field end
  local function num(i, key, lo, hi) p[key] = math.max(lo, math.min(hi, tonumber(v[i]) or p[key])) end
  p.grid = v[1]
  num(2, "strength", 0, 100)
  num(3, "sensitivity", 0, 100)
  num(4, "preroll_ms", 1, 30)
  p.fix_offset = v[5]:lower():sub(1, 1) == "y"
  p.fill = v[6]:lower():sub(1, 1) == "y"
  num(7, "late_keep", 0, 100)
  num(8, "late_cap_ms", 0, 50)
  p.keep_original = v[9]:lower():sub(1, 1) == "y"
  local grids = M.parse_grid(p.grid)
  if not grids then
    reaper.MB("Could not read grid '" .. p.grid .. "'. Examples: 1/8, 1/16, 1/8T, 1/16+1/8T", title, 0)
    return nil
  end
  M.save(p, M.KEYS)
  return p, grids
end

function M.run(title, fn)
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  local ok, err = xpcall(fn, debug.traceback)
  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock(title, -1)
  if not ok then reaper.MB(tostring(err), title .. " failed (use Undo)", 0) end
end

end
