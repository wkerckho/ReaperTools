-- @noindex
-- Optional first step: put reviewable "DIQ" take markers on the selected items (grouped: the DI).
-- Move / delete / add markers named DIQ, then run Preview or Apply.
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local diq = dofile(dir .. "DIQ_core.lua")

local units, skipped = diq.selected_units()
if #units == 0 then return diq.nothing_selected(skipped) end

local p = diq.settings()
local ok, csv = reaper.GetUserInputs("DI Quantize - detect", 1, "Sensitivity (0-100)", tostring(p.sensitivity))
if not ok then return end
p.sensitivity = math.max(0, math.min(100, tonumber(csv) or p.sensitivity))
diq.save(p, { "sensitivity" })

diq.run("DI Quantize: detect transients", function()
  for _, u in ipairs(units) do diq.mark_item(u.leader, p) end
end)
