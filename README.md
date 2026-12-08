# TECHMANIA T2 Updates

Public update feed for the TECHMANIA Technika 2 cabinet build.

## TECHMANIA launcher setup

Keep `MXGG-TECHMANIA-Launcher.exe`, `TECHMANIA-Updater.ps1`, and
`TECHMANIA-Launcher-Swap.ps1` beside `TECHMANIA.exe`. The MXGG launcher is the cabinet's
permanent entrypoint: it checks the latest GitHub Release, verifies its SHA-256
checksum, updates the TECHMANIA client and T2 theme, then launches the game. The
updater checks GitHub's public release page. If it cannot connect, the launcher
opens the installed build offline automatically. Other update errors show the
recovery screen with a retry button and `TECHMANIA-Launcher.log`.

If your current launcher reports a GitHub 403, extract the three files from
`MXGG-TECHMANIA-Updater-Launcher.zip` in the latest release beside `TECHMANIA.exe`.
Replace the existing updater files and open `MXGG-TECHMANIA-Launcher.exe`.

Build the portable launcher from `launcher/` with:

```powershell
npm install
npm test
npm run pack
```

The generated `launcher/dist/MXGG-TECHMANIA-Launcher.exe` is the standalone
cabinet entrypoint. In an update payload, store the same bytes as
`MXGG-TECHMANIA-Launcher.update`; the updater promotes them after the running
launcher closes, so no second launcher executable appears. The old
`TECHMANIA-Launcher.exe` staging name remains supported only to finish legacy
migrations.

## Recovery updater

Place `TECHMANIA-Updater.ps1` and `Update TECHMANIA.bat` beside `TECHMANIA.exe`.
Run `Update TECHMANIA.bat` whenever an update is available. The updater downloads
the latest GitHub Release, verifies its SHA-256 checksum, and installs it without
touching profiles, records, options, user assets, or user tracks.

The release asset names are fixed:

- `TECHMANIA-Update.zip`
- `TECHMANIA-Update.zip.sha256`

Payloads stay selective. T2-only releases contain `.tmtheme` files;
client-only releases contain the client plus `Themes/Default.tmtheme`; combined
releases contain both sets. The updater also accepts the staged launcher and the
optional `MXGG-CabinetSync.exe` companion at the package root.

