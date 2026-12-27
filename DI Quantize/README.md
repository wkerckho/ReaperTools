# DI Quantize: tighten guitar and bass DIs in Reaper

Slip editing, crossfades and a phase-aligned sustain loop. No time stretching. Only the optional window needs an extension.

## Install
With ReaPack (recommended): follow the [steps for this repository](../README.md#install-with-reapack)
and install **DI Quantize**. The actions then appear in the action list.

By hand: copy this folder somewhere permanent. In Reaper: **Actions > Show action list > New action > Load ReaScript**, then pick
`DI Quantize - Apply.lua`, `DI Quantize - Preview.lua`, `DI Quantize - Detect transients.lua` and
`DI Quantize - Add marker at cursor.lua` (and `DI Quantize - Window.lua` for the window).
Keep `DIQ_core.lua` and the `diq` folder next to them. Assign a toolbar button or shortcut if you like.

## Use
1. Set the project tempo. The DI must have been recorded to it.
2. Select the DI item(s). Use one continuous item per take (glue first if it is already cut up).
3. Optional: run **Detect transients**, then move, delete or add the `DIQ` take markers.
   To add a missed note, click on its attack and run **Add marker at cursor** (turn snapping off
   first, or the click jumps to the grid).
4. Optional: run **Preview** and adjust the moves (see below).
5. Run **Apply**. One undo step restores the original.
6. Listen, and check the pieces marked `check timing`. Those were far from any grid line.

## Control window
`DI Quantize - Window.lua` puts the settings, presets, **Preview**, **Apply** and **Add marker** in one
window. It needs the free **ReaImGui** extension: install [ReaPack](https://reapack.com/), then
**Extensions > ReaPack > Browse packages > ReaImGui**, and restart Reaper.

**Presets:** set things up, type a name (say `Bass`, `Rhythm` or `Double track`) and press
**Save preset**. Choosing a preset loads it, and the Preview and Apply actions then use it too.

## One passage only
Make a time selection over the sloppy part and run Preview or Apply. Only notes on lines inside the
selection move. The notes just before and after keep their place, and their sustain takes up the
difference. Clear the selection to process the whole take. In the window you can also switch this off.
Preview adds and updates markers inside the selection only.

## A/B with the original
Apply keeps a copy of the unedited audio on a second lane of the track, named `DI original`, which
does not play. To compare, click that lane's play button. To restore a section, comp it from that lane
onto the edited one. The script never edits that lane. Turn this off with **Keep original**.

## Preview and veto
**Preview** changes nothing but the markers. Each one shows its planned move in ms: `DIQ -36` is 36 ms
earlier. Green is small, orange is over 15 ms, red is over 35 ms or doubtful (`?`).

| You do | Apply does |
|---|---|
| Nothing | Moves the note as shown |
| Change the number (double-click the marker) | Uses your number; `0` cuts the note but does not move it |
| Delete the marker | Leaves the note as played, attached to the one before |

Apply follows the numbers on the markers, even if you pick another grid or strength in its dialog.
Run Preview again after changing settings; that recalculates the numbers, including edited ones.
Deleted markers stay deleted. `DIQ skip` (grey) means two notes wanted the same grid line.

## Grouped tracks (DI with amp or mic)
Select the items and group them (press **G**). The DI leads: the item with `DI` as a word in its track
or take name, otherwise the one on the top track. The others get exactly the same cuts, moves and
loops, so they stay in phase. Markers go on the DI only. With live amp plugins on the DI track you
do not need this.

## Settings
| Field | Meaning |
|---|---|
| Grid | `1/8`, `1/16`, `1/8T`, or mixed such as `1/16+1/8T` |
| Strength | 100 is fully on the grid; 80-90 keeps some feel |
| Sensitivity | Raise it if notes are missed, lower it on false hits |
| Pre-roll | How far before the transient the cut is made (default 10 ms) |
| Fix constant early/late | Removes a steady offset (latency, playing behind) before snapping |
| Fill gaps | Where notes move apart: loops the sustain; short notes get one decaying string period repeated. The mute or release noise at the end of a note is kept and never looped |
| Late notes: keep % | How much of a late note's lateness stays (default 50, `0` = off). Early notes always go to the grid |
| Late notes: max ms | No note is left later than this (default 12). Use less for double-tracked parts |
| Keep original | Keeps the unedited audio on a muted lane (default on) |

## How timing is judged
- A soft hit just before a harder one is treated as the **pick landing**, not as a note.
- A note about halfway between two lines goes to the **stronger beat** (the 8th on a 1/16 grid).
- When notes move **closer**, the length comes out of the sustain so the ending survives. Notes too
  short for that are trimmed, and counted in the console message.
- The **hard attack** goes on the grid; the cut is made before any pick scrape that precedes it.
- Grid lines are assigned across the phrase, so two notes never share a line.

## Limits
- Very faint upstrokes may not be detected. Add a `DIQ` marker for those.
- Notes without a pick attack (hammer-ons, slides, tapping) move with the note before them.
- A looped sustain can be audible on bends, vibrato or very long gaps.
- Items with stretch markers or take envelopes are skipped.
- Loop points are chosen on the DI. Listen to long loops on grouped amp or mic tracks.
- Every item in a group follows one DI, so do not group two separate performances.

## Code
`DIQ_core.lua` holds the settings defaults and loads the modules in `diq/`: `detect` (transients),
`timing` (grid lines), `fill` (lengthening and shortening), `markers` (markers and Preview), `edit`
(groups, lanes and cutting), `ui` (dialogs and presets) and `actions` (Preview and Apply).

## Test
`pwsh tests\run_tests.ps1` (needs Python) runs everything in a separate Reaper instance, with no
dialogs to answer. It uses the silent Dummy Audio device and borrows your Reaper license for the run.
It covers:
- synthetic DIs with known timing, plus preview, veto, grouping, undo, time selection, the original lane,
  presets and the window (against a stand-in, and with ReaImGui itself if you have it installed);
- the real takes in `tests/takes/`, with one check per fault that was once audible and a snapshot of
  the exact edit.

If a change is meant to alter the edit, listen to the result first, then record new snapshots with
`-Update`. `-Break landing|scrape|release|ending` switches an old fix off; those runs must fail.
