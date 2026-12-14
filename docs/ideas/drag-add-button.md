# Idea: one drag "+" button and buttons on hover

Built on 2026-12-13 and reverted. The code is in `drag-add-button.patch` next to this file.

## What it does

- The play, add and drag-handle controls on a task row show only on hover. A running timer keeps its stop button visible.
- One "‹ +30m ›" button replaces "+30m" and "+1h".
  - Click it to add 30 minutes.
  - Drag it sideways to choose the amount in steps of 5 minutes. Hold ⌥ for steps of 1 minute.
  - A fast drag moves in steps of 30 minutes, with a tick on the trackpad at each step. The amount stays on the half hour as the hand slows down.
  - Drag below zero to remove time. This lowers the week's total.
  - While you drag, a ruler shows above the button. The row, the donut or stripe and the total show the new amount before you release.

## Why it was reverted

With the buttons hidden, the right side of the rows in the narrow window is empty. A right-aligned time column fixed that, but in the wide window the name and the time were too far apart (see `right-aligned-times.md`). So all of it went back to the old layout for now.

## Apply

Apply this patch first. `right-aligned-times.patch` needs it.

```bash
git apply docs/ideas/drag-add-button.patch
```
