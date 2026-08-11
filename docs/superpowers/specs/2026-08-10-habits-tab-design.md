# Habits Tab — Design Spec

**Date:** 2026-08-10
**Status:** Approved by Noah (design dialogue, this session)
**Branch plan:** worktree branch `habits-tab` off `main`; `/Applications/Pacer.app` untouched until Noah approves replacement.

## Summary

A gamified monthly habit tracker as a new top-level tab in Pacer, second in tab order after Dashboard. Grid-first layout modeled on a classic monthly habit-tracker sheet (habit rows × day columns), rendered in Pacer's Carbide design language with one earned accent color (ember amber) reserved for streaks, perfect days, and level-ups. Completion is made satisfying through stamp animations, a daily completion ring, XP roll-ups, and procedural audio.

## Goals

- Track manual habits (e.g. floss, read) and data-linked habits (Strava runs, health steps) in one monthly grid.
- Make checking a habit off feel rewarding: animation, sound, ring progress, XP.
- Gamification: per-habit streaks, XP + level, perfect-day chain. No monthly medals (explicitly cut).
- Whole month visible at a glance on a 14" MacBook Pro window without scrolling.
- Zero risk to the currently installed Pacer build.

## Non-Goals

- Monthly medals / trophy case (cut during design).
- iOS/widget versions of the habits UI (future work).
- Cloud sync, sharing, notifications.

## Data Model + Storage

New `HabitStore.swift`, persisting to a JSON file alongside Pacer's existing store data (same pattern as `Store.swift`). The file is new and separate — the currently installed Pacer build never reads it, and the new build reads existing Strava/store data unchanged, so both builds run side by side with zero migration risk.

### Types

- **Habit**: `id`, `name`, `glyph` (SF Symbol name), `monthlyGoal` (count per month), `sortOrder`, `archived` flag, `linkType`: `manual` / `strava` / `healthSteps(threshold)`.
- **Completion**: `habitID` + `date` (date-only key, no time component) + `source`: `manual` / `auto`. One record per checked cell.
- **Progress ledger**: total XP and per-completion XP grants. Level is derived from total XP. Unchecking a completion removes exactly the XP it granted (the ledger records each grant), so XP can never drift.

### Derived, never stored

Streaks and the perfect-day chain are always computed from completion records, never persisted. This makes corruption/drift impossible; recomputation over a month of data is cheap.

### Auto-check (hybrid)

- After each Strava sync or health import, a linker scans new activities/step counts and stamps matching completions with `source: auto`.
- Matching rules: a `strava`-linked habit completes on any day with at least one Strava run activity; a `healthSteps(threshold)`-linked habit completes on any day whose imported step total meets the threshold.
- Auto-checked habits are listed in the grid like every other habit and fire the same completion animations when data lands — the satisfaction is preserved.
- Health-linked habits show a stale-data nudge: if the last health import is older than 3 days, an amber "import health data" hint appears on those rows.
- No data available → cell stays empty with a dimmed link glyph; never a false completion.

## Habits Tab Layout (grid-first)

Fits a 14" MacBook Pro window with menu bar and Dock visible, no scrolling. Carbide monochrome plus earned amber.

- **Top strip** (one row): today's completion ring (one segment per active habit; segments fill white; full ring pulses amber) · XP bar + level numeral (IBM Plex Mono) · month success rate % · perfect-day chain count with flame glyph.
- **Grid** (main body): habit rows × days-in-month columns.
  - Row label: glyph + name + streak flame (amber at streak ≥ 3).
  - Cells: empty = hairline dotted outline; done = solid white stamp; auto-done = white stamp with a tiny link glyph in the corner.
  - Today's column has a brighter background lane. Future days are dimmed.
  - Click a cell to toggle. Today and the past 7 days are editable; older cells are locked (anti streak-cheating) with a right-click "amend" escape hatch.
- **Right rail**: per-habit month progress bar + `n/goal` count in mono digits.
- **Bottom strip**: daily-completions sparkline bars across the month; month picker ‹ › to browse history.
- **Habit management**: `+` opens a sheet — name, glyph picker, monthly goal, optional data link (Strava run / steps threshold). Drag to reorder. Archive, never delete.
- **Dashboard tie-in**: small today-ring tile on Dashboard; clicking it jumps to the Habits tab.
- **Tab order**: Dashboard, Habits, then the existing tabs.

## Gamification Rules

### XP + level

- Completion = 10 XP.
- Streak bonus: +1 XP per current streak day, capped at +20.
- Perfect day = +50 XP.
- Level curve: level *n* requires `100 × n^1.5` total XP — early levels come fast (the hook), later levels slow. Level and XP persist forever; months roll over but level never resets.
- Unchecking removes exactly the XP that completion granted (per-completion ledger).

### Streaks

Consecutive days with that habit completed. Flame appears at 3 days and brightens at 7 / 14 / 30. Longest-ever streak per habit is kept as a record.

### Perfect-day chain

A perfect day = every non-archived habit completed that day. The chain counts consecutive perfect days. Current chain and best chain both show in the top strip.

## Completion Feedback (the juice)

- **Manual check**: cell spring-stamps (scale 1.3 → 1.0) with a white flash; the ring segment sweeps in; the XP number rolls up in the top strip.
- **Streak threshold hit**: flame ignites amber with a small particle flick.
- **Perfect day**: ring fills, a full amber pulse ripples outward along the grid row lines, and a deep procedural "thunk" plays (short synth click layered with a low sine — procedural audio generated in code, no asset files).
- **Level-up**: ascending two-tone chime; the level numeral flips.
- **Auto-check after sync/import**: the same stamp animation, queued one cell at a time 150 ms apart — you watch them land.
- **Sound toggle** lives in the tab.

## Error Handling

- Corrupt or missing habits JSON: start empty, rename the bad file to `.bak`, never crash.
- Auto-link with no Strava/health data: cell stays empty; row shows a dimmed link glyph and the import nudge. No false completions.
- Month boundaries: Monday-first calendar from `Theme.mondayCalendar`; correct for 28–31-day months; DST-safe via date-only day keys.

## Testing

- **Unit tests**: streak derivation, perfect-day chain, XP ledger add/remove symmetry, level curve, month grid math (February, DST transitions), auto-linker matching.
- **Manual pass**: check/uncheck flow, animations, sync-triggered auto-stamps, month browsing.

## Build + Rollout

- Work happens in a git worktree on branch `habits-tab`; the built `Pacer.app` stays in the worktree.
- `/Applications/Pacer.app` is not replaced until Noah approves the new build.
- Because habit data is a separate new file and existing data is read unchanged, both builds can run side by side safely.
