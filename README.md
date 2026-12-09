<p align="center">
  <img src="docs/icon.png" width="128" alt="TimePie icon">
</p>

<h1 align="center">TimePie</h1>

<p align="center">
  Log your time. See the week as a donut. Compare it with friends.
</p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/kravchenkonikolai05/timepie?label=download&color=70cd4a" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-344bb5?logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Windows-10%2B-4da6ff?logo=windows&logoColor=white" alt="Windows 10+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-9085e9?logo=swift&logoColor=white" alt="SwiftUI">
</p>

<p align="center">
  <img src="docs/screenshots/wide.png" width="820" alt="The wide window: the week as a stripe, the activities, Stats, and the year map along the bottom">
</p>

<p align="center">
  <img src="docs/screenshots/week.png" height="320" alt="The narrow window: the week as a donut, with one row per activity">
  &nbsp;&nbsp;
  <img src="docs/screenshots/friends.png" height="320" alt="Friends ranked by hours this week, with the year map folded into weekly bars">
</p>

## Download

Get `TimePie-Mac.pkg` or `TimePie-Windows-Setup.exe` from [Releases](../../releases/latest).

The installers are not signed. On Mac, click **Open Anyway** in **System Settings → Privacy & Security**. On Windows, click **More info → Run anyway**.

## Stack

| Part | Technology |
| --- | --- |
| Mac app | Swift, SwiftUI, Swift Package Manager |
| Windows app | Electron, Preact |
| Friends server | Cloudflare Worker, D1 (SQLite) |
| Releases | GitHub Actions |

## Build

```bash
./build.sh                                # Mac: TimePie.app and TimePie-Mac.pkg
cd windows && ./build-windows.sh          # Windows (Git Bash)
cd server && npx wrangler deploy          # Friends server
```

A published GitHub release builds both installers and attaches them.
