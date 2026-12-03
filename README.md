# Isle

A Dynamic Island for the MacBook notch. Native Swift and SwiftUI, macOS 26 or later.

- **Volume and brightness**: the keys show a level in the notch instead of the macOS indicator. ⌥⇧ with a key gives finer steps, and ⌥ alone still opens Sound or Displays settings.
- **Now playing**: while music plays, the closed notch shows the artwork and level bars tinted from the album colors. Hover to open a small player with scrubbing, previous/play/next, shuffle, repeat, a volume slider and, for Apple Music, a star to favorite the song. It works with any app that reports to Now Playing: Music, Spotify, browsers and so on. When the front app's menus reach toward the notch, the artwork and bars narrow to stay clear of the last menu, and hide if there's no room (this needs Accessibility).
- **Bluetooth**: devices show up as they connect and disconnect. The open notch's Bluetooth tab lists every paired device, connected ones first with battery levels and the sound output marked; click a headset or other classic device that isn't connected to connect it, or right-click to disconnect.
- **Batteries**: click the battery level in the open notch for the Mac and every connected device, earbuds and their case separately. Levels come from headphones that report one and from keyboards, mice and trackpads; macOS doesn't share iPhone, iPad or Apple Watch levels with apps.
- **Battery**: shows when charging starts, and warns at a level you choose.
- **Ardia downloads**: while Ardia downloads something, the closed notch shows its progress, and the open notch gets a Downloads tab with pause, cancel, open and Show in Finder. A finished download says so for a moment.
- **Screen time for btd**: Isle records the front app, window and site for [btd](https://github.com/gb-wang/btd) and uploads it, in place of btd Recorder. See below.
- **Settings**: launch at login, an optional menu bar icon (off by default; the gear in the open notch or a right-click on it opens Settings), open on hover, haptics, hiding from screen recordings, and an on/off switch for each surface.

## Build

Needs Xcode, XcodeGen and CMake (`brew install xcodegen cmake`). Nothing of btd's has to be installed or checked out: its recorder code is copied into `Vendor/btd`.

```sh
bash build.sh            # build/Isle.app
bash build.sh --install  # build, install to /Applications and launch
bash build.sh --dev      # build/Isle Dev.app: Debug, its own settings, debug commands
```

The app is signed with your Apple Development certificate if there is one, otherwise ad hoc. A stable signature matters: macOS ties Accessibility access to it, so with ad-hoc signing every rebuild asks again.

## Permissions

- **Accessibility**: lets Isle intercept the volume and brightness keys, so the macOS indicator stays hidden, and read where the front app's menus end, so now playing keeps clear of them. Without it, volume changes still show in the notch alongside the macOS indicator, but brightness changes don't, and now playing keeps its full width.
- **Bluetooth**: macOS asks on first launch. It's needed to see devices connect.
- **Automation (Music)**: macOS asks the first time you open the player on a Music song. Favorites go through Music's scripting dictionary, because Music disables MediaRemote's like command.
- **Automation (browsers)**: when btd records websites, macOS asks once per browser to let Isle read the front tab's address.
- **Screen Recording**: never needed. Nothing captures the screen.

## Screen time for btd

Isle replaces btd Recorder (btd's `docs/adr/0005-isle-records.md`) and needs nothing else of btd's: not btd.app, not btd Recorder, not a btd checkout. It records with btd's own `FocusTracker` and `ScreenTimeModel` and links `BtdKit`, copied into `Vendor/btd` (GPLv3; `scripts/update-btd.sh` refreshes the copy from a btd checkout). It uploads to btd.gbwang.me with a `recorder` token, every minute, and reads what to record from btd › Settings › Projects & time › Mac recorder.

Everything it keeps is its own: the connection in its preferences (`btd.session`) and the Keychain (`com.gbwang.isle.btd`), recordings in `~/Library/Application Support/com.gbwang.isle/btd`, and the device id and settings in the `com.gbwang.isle.screen-time` preferences. The first time it records for an account btd Recorder recorded for, it takes btd Recorder's device id, settings and recordings, so btd keeps seeing one Mac and nothing waiting to upload is lost.

Connect in Settings › Screen Time: **Replace btd Recorder** copies btd Recorder's connection (macOS asks once to let Isle read its token from the keychain), quits it and moves it to the Trash. Or paste a new recorder token from the web. Either way Isle then opens at login. It doesn't record while btd Recorder records for the same btd, and development builds can't take over. `isle://screen-time` opens that pane.

## How it works

| Piece | Where |
| --- | --- |
| Notch window: a click-through panel above the menu bar that only takes the mouse over the notch | `Isle/Sources/Notch/` |
| Key interception: a CGEvent tap for NX_SYSDEFINED media key events | `Services/MediaKeyTap.swift`, `Services/SystemHUD.swift` |
| Volume: Core Audio's virtual main volume on the default output, with property listeners | `Services/VolumeController.swift` |
| Brightness: the private DisplayServices framework, loaded with `dlopen` | `Services/BrightnessController.swift` |
| Now playing: [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), run through `/usr/bin/perl` | `Services/NowPlaying.swift`, `Vendor/` |
| Bluetooth: IOBluetooth connect notifications; battery from private IOBluetoothDevice properties and the IORegistry | `Services/BluetoothMonitor.swift` |
| Battery: IOPowerSources notifications | `Services/BatteryMonitor.swift` |
| Menu room: the front app's menu titles through Accessibility, on app switches and every 2 seconds while now playing shows | `Services/MenuBarSpace.swift` |
| Ardia downloads: `downloads.list` on Ardia's control socket (`~/Library/Application Support/com.ardia.browser/ArdiaControl.sock`), every 2 s while Ardia runs and every second while something downloads | `Services/ArdiaDownloads.swift` |
| Screen time: btd's recorder code and BtdKit, with Isle's own connection, recordings and device id | `Services/ScreenTimeRecorder.swift`, `Vendor/btd` |

macOS 15.4 and later only let Apple-signed processes read MediaRemote, which is why now-playing goes through the adapter: `/usr/bin/perl` is allowed, and it loads the bundled `MediaRemoteAdapter.framework` and streams JSON. If a macOS update breaks that, the Media settings pane shows "Unavailable". `Vendor/mediaremote-adapter/UPSTREAM_COMMIT` records the vendored version; to update, copy the upstream `bin`, `include`, `src` and `CMakeLists.txt` over and rebuild.

## Debugging

`bash build.sh --dev` builds a separate `Isle Dev.app` (bundle id `com.gbwang.isle.dev`) that accepts preview commands:

```sh
scripts/islectl.sh open        # open and pin the notch; "close" to undo
scripts/islectl.sh volume      # also: brightness, bt, bt-off, charging, low, tab-media, tab-devices
scripts/islectl.sh menus-long  # pretend the menus end near the notch; menus-full, menus-real,
                               # tab-batteries, tab-downloads, download, download-done, download-off, download-probe
log stream --level debug --predicate 'subsystem == "com.gbwang.isle"'
```

Quit one copy before running the other, or both draw a notch.

## Credits

mediaremote-adapter by Jonas van den Berg and contributors, BSD 3-Clause License (`Vendor/mediaremote-adapter/LICENSE`).
