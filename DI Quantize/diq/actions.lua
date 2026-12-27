-- @noindex
-- What the Preview and Apply buttons and actions do with the selection.
return function(M)

-- { from, to } of the time selection, or nil if there is none or it is to be ignored
function M.time_range(p)
  if not p.use_selection then return nil end
  local from, to = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if to - from < 0.05 then return nil end
  return { from, to }
end

local function touches(item, range)
  if not range then return true end
  local from = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  return from < range[2] and from + reaper.GetMediaItemInfo_Value(item, "D_LENGTH") > range[1]
end

local function where(range)
  if not range then return "" end
  return string.format(" (time selection %s to %s only)",
    reaper.format_timestr(range[1], ""), reaper.format_timestr(range[2], ""))
end

-- both return a message for the user, or nil and the skipped reasons when there is nothing to do
function M.apply(p, grids)
  local units, skipped = M.selected_units()
  if #units == 0 then return nil, skipped end
  local range = M.time_range(p)
  local total = { notes = 0, review = 0, unfilled = 0, trimmed = 0, hand = 0, clamped = 0 }
  local offsets, followers, unkept = {}, 0, false
  M.run("DI Quantize", function()
    reaper.SelectAllMediaItems(0, false)
    for _, u in ipairs(units) do
      if touches(u.leader, range) then
        followers = followers + #u.followers
        local s = M.quantize_item(u.leader, p, grids, u.followers, range)
        for k in pairs(total) do total[k] = total[k] + s[k] end
        unkept = unkept or s.no_original
        if s.notes > 0 then offsets[#offsets + 1] = string.format("%+.0f ms", s.offset * 1000) end
      end
    end
  end)
  if total.notes == 0 then return "DI Quantize: no notes found" .. where(range) .. "." end
  local msg = string.format(
    "DI Quantize%s: %d notes, %d marked 'check timing', %d gaps left unfilled, %d endings trimmed, constant offset removed: %s",
    where(range), total.notes, total.review, total.unfilled, total.trimmed, table.concat(offsets, " / "))
  if followers > 0 then msg = msg .. string.format(", %d grouped item(s) followed", followers) end
  if total.hand > 0 then msg = msg .. string.format(", %d moves taken from the markers", total.hand) end
  if total.clamped > 0 then msg = msg .. string.format(", %d moves limited to keep note order", total.clamped) end
  if unkept then msg = msg .. ", no original kept on tracks with free item positioning" end
  if #skipped > 0 then msg = msg .. string.format(", %d skipped: %s", #skipped, skipped[1]) end
  return msg
end

function M.preview(p, grids)
  local units, skipped = M.selected_units()
  if #units == 0 then return nil, skipped end
  local range = M.time_range(p)
  local total = { notes = 0, review = 0, clamped = 0 }
  M.run("DI Quantize: preview", function()
    for _, u in ipairs(units) do
      if touches(u.leader, range) then
        local s = M.preview_item(u.leader, p, grids, range)
        for k in pairs(total) do total[k] = total[k] + s[k] end
      end
    end
  end)
  return string.format("DI Quantize preview%s: %d notes, %d to check (red, marked ?). Adjust markers, then Apply.",
    where(range), total.notes, total.review)
end

end
