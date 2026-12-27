-- @noindex
-- Show what Apply would do: each DIQ marker gets its move in ms. Nothing else changes.
-- Edit the number to override (0 = cut but do not move), delete a marker to leave a note as played.
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local diq = dofile(dir .. "DIQ_core.lua")

local units, skipped = diq.selected_units()
if #units == 0 then return diq.nothing_selected(skipped) end

local p, grids = diq.ask_settings("DI Quantize - preview")
if not p then return end

local msg = diq.preview(p, grids)
if msg then reaper.ShowConsoleMsg(msg .. "\n") end
