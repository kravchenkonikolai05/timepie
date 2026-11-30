# TimePie

A weekly time donut: log how long you spend on each activity and see the week as a pie.

## Download

Grab the latest build from the [Releases page](../../releases/latest):

- **Mac (Apple Silicon):** `TimePie-Mac.pkg`. Open it and follow the installer, which puts TimePie in Applications.
- **Windows:** `TimePie-Windows-Setup.exe`. Run it and follow the wizard: pick a folder (your own user folder by default, no admin rights needed) and it adds Start menu and desktop shortcuts. Uninstall from **Settings → Apps**.

Installing a new version replaces the old one but keeps everything you've logged, and so does uninstalling. On Windows, if you used an older unzipped copy, delete its folder after installing.

### "Can't be opened" / "Windows protected your PC"

The installers aren't signed with a paid developer certificate, so both systems warn the first time.

- **Mac:** try to open the installer once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.
- **Windows:** click **More info → Run anyway**.

Your data stays on your own computer. Nothing is uploaded unless you join a friends group (below).

## Friends

Click the **people button** (☰ menu → **Friends**) to compare weeks with friends. No accounts or passwords.

The **All** tab shows all your friends in one list, ranked by hours logged in the week you're viewing. The arrows step through weeks as usual. Click a person to see their donut. Right-click a friend to remove them, or right-click yourself to change your name.

To add a friend, click **+** → **Add a Friend**. Click **Make My Friend Code** and send the six-character code (like `ABC-DEF`) to your friend, or enter the code they sent you. A code works once, for a week.

Groups are for a team, a club or any other purpose. Click **+** → **Start or Join a Group** to start one or to join one with its code. Each group has its own tab after **All**. Drag a tab to change the order, or right-click it to move it left or right. In a group, **+** → **Invite to …** asks one of your friends in: their app shows the invite until they join or decline. The slim **Code** panel at the bottom of a group holds its code, its **Group name**, **Open in Browser** (the group as a web page for your phone) and **Leave Group**.

Your name and **Hide my activity names** are set for your friends on **All**, and again for each group: right-click yourself to change your name, and find the hide setting in **Settings** for your friends and in the **Code** panel for a group. So you can share activity names with close friends and only the coloured slices elsewhere.

What's shared: your display name and, for each of the last 12 weeks, your total and the hours per activity, and a running timer. Your individual entries are never shared. **Leave Group** removes you from the group on screen; your friends stay on **All**.

Updating from 2.8 or older: everyone you were in a group with becomes a friend on **All**, once they update too. Until then they show on **All** with the name of their group.

## Building

Publishing a GitHub release builds both installers and attaches them to it (`.github/workflows/release.yml`). To build by hand:

- Mac: `./build.sh` (needs the Swift toolchain), giving `TimePie.app` and the installer `TimePie-Mac.pkg`
- Windows: `cd windows && ./build-windows.sh` (Git Bash on Windows), giving `windows/dist/TimePie-Windows-Setup.exe`
- Friends server (a Cloudflare Worker with a D1 database): `cd server && npx wrangler deploy`. The tables are in `server/schema.sql`.
