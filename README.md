<p align="center">
  <img src="docs/icon.png" width="128" alt="TimePie icon">
</p>

<h1 align="center">TimePie</h1>

<p align="center">
  Log your time. See the week as a donut. Compare it with friends.
</p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/kravchenkonikolai05/timepie?label=download" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Windows-10%2B-0078D4?logo=windows" alt="Windows 10+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white" alt="SwiftUI">
</p>

<p align="center">
  <img src="docs/screenshots/week.png" width="360" alt="The week as a donut, with one row per activity">
</p>

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/timer-history.png" width="260" alt="A running timer and the history strip"><br><sub>Timer and history</sub></td>
    <td align="center"><img src="docs/screenshots/stats.png" width="260" alt="Stats for a month"><br><sub>Stats</sub></td>
    <td align="center"><img src="docs/screenshots/palette.png" width="260" alt="The week in another palette"><br><sub>Palettes</sub></td>
  </tr>
</table>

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
