# Idea: task times at the right edge of the rows

Tried on 2026-12-13 and reverted. The code is in `right-aligned-times.patch` next to this file.

## What it does

- The time column moves from the middle of the row to the right edge, 80 pt wide, right-aligned.
- The order in a task row is: name, controls (play and "‹ +30m ›"), time, drag handle.
- The controls and the drag handle show only on hover. Folder rows also hide their drag handle until hover.

## Why it was reverted

- In the narrow window, rows without buttons leave the right side empty. This layout fixes that.
- In the wide (full-screen) window, the rows are very wide. The name is at the far left and the time at the far right, so the eye cannot connect them.

## Before you try again

Find a layout that works in both windows. For example, limit the distance between the name and the time in the wide window.

## Apply

This patch needs `drag-add-button.patch` first.

```bash
git apply docs/ideas/drag-add-button.patch
git apply docs/ideas/right-aligned-times.patch
```
