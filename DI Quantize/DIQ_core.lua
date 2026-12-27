-- @noindex
-- DIQ_core.lua : shared logic for the "DI Quantize" ReaScripts (guitar / bass DI).
-- Transient detection -> grid assignment -> slip edit -> phase-aligned gap fill.
-- No time stretching, no extensions required.

local M = {}

M.MARKER = "DIQ" -- take marker name used for reviewable transients

M.defaults = {
  grid = "1/16",        -- "1/8", "1/16", "1/8T", or mixed: "1/16+1/8T"
  strength = 100,       -- % of the way to the grid
  sensitivity = 50,     -- 0..100, higher = more transients
  preroll_ms = 10,      -- cut this long before the transient (keeps the pick contact)
  fix_offset = true,    -- remove constant early/late playing before snapping
  fill = true,          -- fill gaps with a phase-aligned loop of the sustain
  late_keep = 50,       -- % of a late note's lateness that stays (0 = snap late notes fully)
  late_cap_ms = 12,     -- but never leave a note later than this
  -- advanced (edit here if needed)
  xfade_ms = 4,         -- crossfade into each new note (ends before the pick contact)
  splice_ms = 15,       -- crossfade used by the gap-fill loop
  min_note_ms = 55,     -- two transients closer than this are one
  attack_ms = 55,       -- longest pick scrape before the hard attack
  landing_ms = 80,      -- a softer hit this close before a harder one is the pick landing
  review_ratio = 0.35,  -- flag notes further than this fraction of a grid step
  use_selection = true, -- with a time selection, edit only the notes inside it
  keep_original = true, -- keep the unedited audio on a muted lane
}

-- the modules in diq/ add their functions to M
local here = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
for _, name in ipairs({ "detect", "timing", "fill", "markers", "edit", "ui", "actions" }) do
  dofile(here .. "diq/" .. name .. ".lua")(M)
end

return M
