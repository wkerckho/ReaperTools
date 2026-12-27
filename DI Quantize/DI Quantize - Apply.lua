-- @noindex
-- Quantize the selected guitar / bass DI items (slip edit, crossfade, loop fill).
-- Uses "DIQ" take markers if present (numbers from Preview are obeyed), otherwise detects itself.
-- Items grouped with a DI receive exactly the same cuts and moves.
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local diq = dofile(dir .. "DIQ_core.lua")

local units, skipped = diq.selected_units()
if #units == 0 then return diq.nothing_selected(skipped) end

local p, grids = diq.ask_settings("DI Quantize")
if not p then return end

local msg = diq.apply(p, grids)
if msg then reaper.ShowConsoleMsg(msg .. "\n") end
