-- @noindex
-- Put a "DIQ" take marker on the attack nearest to the edit cursor (for a note that was missed).
-- Works on the selected item(s) under the cursor. Click just before or on the attack, then run.
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local diq = dofile(dir .. "DIQ_core.lua")

local cursor = reaper.GetCursorPosition()
local under = {}
for _, u in ipairs((diq.selected_units())) do
  local it = u.leader -- in a group only the DI carries markers
  local pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
  local len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
  if cursor >= pos and cursor < pos + len then under[#under + 1] = it end
end
if #under == 0 then
  reaper.MB("Select a DI item and place the edit cursor on it first.", "DI Quantize", 0)
  return
end

local p = diq.settings()
diq.run("DI Quantize: add marker at cursor", function()
  for _, it in ipairs(under) do diq.add_marker(it, cursor, p) end
end)
