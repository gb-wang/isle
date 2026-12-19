# Isle

A Dynamic Island for the MacBook notch. Native Swift and SwiftUI, macOS 26 or later.

- **Volume and brightness**: the keys show a level in the notch instead of the macOS indicator. ⌥⇧ with a key gives finer steps, and ⌥ alone still opens Sound or Displays settings.
- **Now playing**: while music plays, the closed notch shows the artwork and level bars tinted from the album colors. Hover to open a small player with scrubbing, previous/play/next, shuffle, repeat, a volume slider and, for Apple Music, a star to favorite the song. It works with any app that reports to Now Playing: Music, Spotify, browsers and so on. When the front app's menus reach toward the notch, the artwork and bars narrow to stay clear of the last menu, and hide if there's no room (this needs Accessibility).
- **Battery & Bluetooth**: click the battery level in the open notch. The Mac's battery shows its charge, time left or to full, maximum capacity (health), cycle count and power draw, with a Low Power Mode switch (macOS asks for an administrator's password, since only root may change it). Beside it, every paired Bluetooth device, connected ones first with battery levels (earbuds and their case separately) and the sound output marked; click a headset or other classic device that isn't connected to connect it, or right-click to disconnect. Levels come from headphones that report one and from keyboards, mice and trackpads; macOS doesn't share iPhone, iPad or Apple Watch levels with apps. Devices also show up in the closed notch as they connect and disconnect.
- **Battery**: shows when charging starts, and warns at a level you choose.
- **Ardia downloads**: while Ardia downloads something, the closed notch shows its progress, and the open notch gets a Downloads tab with pause, cancel, open and Show in Finder. A finished download says so for a moment.
- **Timers**: the open notch's Timers tab has a Pomodoro (focus, short and long breaks, with the day's count), a countdown with presets and a minute more or less, a stopwatch with laps, and a water tracker with a daily goal and reminders. A running timer shows its ring and time on the closed notch in place of now playing, and a timer ending or a reminder to drink says so there, with a sound. Timers keep going across sleep and relaunch.
- **Mirror**: check your camera before a call, right in the notch, as a mirror shows you or as others see you. A ring light turns the notch around the picture white, with brightness and warmth. The camera runs only while the mirror shows; it stays open when the pointer leaves, and Esc or a click elsewhere puts it away.
- **Teleprompter**: your script scrolls up right under the camera, so your eyes stay near the lens. Play, pause, drag to move it, change the speed and size, and mirror it for teleprompter glass. It stays open while it plays; Esc puts it away. Write the script in Settings › Mirror & Teleprompter.
- **Search & clipboard**: press ⌥Space (or the magnifying glass in the open notch) and the notch opens to a search field. It finds apps (the ones you open most rank higher), files by name, and btd's work items, events and mail. Type a command and press Return to open its screen: **Clipboard History** (⌥⌘V: text, images and files you copied, with a preview; Return pastes into the app in front, ⌘Return copies, ⌥Return pins), **Emoji** (search by name or keyword, with skin tones and the ones you use most first), **Files**, and btd's **Todos** (Return marks done, type to add one), **Calendar** (the next week; Return shows the event in the full calendar, ⌘Return joins its meeting) and **Mail** (btd's copy of your Gmail inbox; ⌘Return archives it, ⌥Return marks it read). Esc clears the field, then goes back, then closes. **⌘Space** opens the same search in the middle of the screen, laid out like tinycast: one quiet glass panel of dense rows (suggested apps, commands, then every app), a calculator that works out sums, units (`560 km to mi`, `30c`), pixels (`16px`) and times between zones (`6 pm to pst`) as you type, "Set Volume to 25%" from a number, and "Use … with" for files, the dictionary and the web. A floating bar shows the selected row's main action (Copy Answer, Paste to Notes) and ⌘K lists the rest. Apps and files with Chinese names are found by pinyin too, in full or by initials (`bili` or `blbl` for 哔哩哔哩). Clipboard History and Files sit beside a preview with an Information table, and the clipboard filters by type (text, links, colors, images, files). Turn off Spotlight's ⌘Space in System Settings › Keyboard › Keyboard Shortcuts › Spotlight first. Shortcuts and the clipboard are in Settings › Search & Clipboard, where each shortcut can be a suggested one or any combination you record (⌃⌥C, say). Inspired by [tinycast](https://github.com/abue-ammar/tinycast); Isle's code is its own.
- **Screen time for btd**: Isle records the front app, window and site for [btd](https://github.com/gb-wang/btd) and uploads it, in place of btd Recorder. See below.
- **Settings**: launch at login, an optional menu bar icon (off by default; the gear in the open notch or a right-click on it opens Settings), open on hover, haptics, hiding from screen recordings, and an on/off switch for each surface.

## Build

Needs Xcode, XcodeGen and CMake (`brew install xcodegen cmake`). Nothing of btd's has to be installed or checked out: its recorder code is copied into `Vendor/btd`.

```sh
bash build.sh            # build/Isle.app
bash build.sh --install  # build, install to /Applications and launch
bash build.sh --dev      # Debug build with debug commands, installed as /Applications/Isle.app
```

The app is signed with your Apple Development certificate if there is one, otherwise ad hoc. A stable signature matters: macOS ties Accessibility access to it, so with ad-hoc signing every rebuild asks again.

## Permissions

- **Accessibility**: lets Isle paste what you pick from the clipboard history or the emoji into the app in front (without it, picking only copies), and intercept the volume and brightness keys, so the macOS indicator stays hidden, and read where the front app's menus end, so now playing keeps clear of them. Without it, volume changes still show in the notch alongside the macOS indicator, but brightness changes don't, and now playing keeps its full width.
- **Bluetooth**: macOS asks on first launch. It's needed to see devices connect.
- **Automation (Music)**: macOS asks the first time you open the player on a Music song. Favorites go through Music's scripting dictionary, because Music disables MediaRemote's like command.
- **Automation (browsers)**: when btd records websites, macOS asks once per browser to let Isle read the front tab's address.
- **Camera**: macOS asks the first time you open the mirror.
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
| Timers: wall-clock rules (`TimerRules.swift`, unit-tested) and one task that sleeps until the next clock ends or water reminder is due | `Timers/`, `Views/TimersView.swift` |
| Mirror: an `AVCaptureSession` on its own queue, shown with its preview layer, running only while the tab shows | `Services/CameraMirror.swift`, `Views/MirrorView.swift` |
| Teleprompter: an offset that grows at the chosen speed, drawn per frame only while it plays | `Services/Teleprompter.swift`, `Views/TeleprompterView.swift` |
| Launcher: a tab of the notch, or a centered Liquid Glass panel (⌘Space), sharing one `LauncherModel`; both take the keyboard while staying non-activating, so the app in front stays in front; global shortcuts through Carbon's `RegisterEventHotKey`; ranking by `FuzzyMatch` (unit-tested) | `Launcher/`, `Views/LauncherView.swift`, `Views/CenterLauncherView.swift`, `Notch/GlobalHotKey.swift`, `Notch/HotKeyCombo.swift`, `Settings/ShortcutPicker.swift` |
| Clipboard history: `NSPasteboard`'s change count twice a second, kept in `~/Library/Application Support/com.gbwang.isle/clipboard`; paste is ⌘V posted to the front app | `Launcher/ClipboardHistory.swift` |
| Emoji: Unicode's `emoji-test.txt` and CLDR's English keywords, made into `Isle/Resources/emoji.txt` by `scripts/make-emoji.py` | `Launcher/EmojiIndex.swift` |
| Apps and files: the app folders, walked; Spotlight (`NSMetadataQuery`) for file names | `Launcher/AppIndex.swift`, `Launcher/FileSearch.swift` |
| btd mail and search: btd's REST API (`mail/inbox`, `mail/archive`, `mail/read`, `search`) with the calendar's token | `Services/BtdMail.swift` |
| Screen time: btd's recorder code and BtdKit, with Isle's own connection, recordings and device id | `Services/ScreenTimeRecorder.swift`, `Vendor/btd` |

macOS 15.4 and later only let Apple-signed processes read MediaRemote, which is why now-playing goes through the adapter: `/usr/bin/perl` is allowed, and it loads the bundled `MediaRemoteAdapter.framework` and streams JSON. If a macOS update breaks that, the Media settings pane shows "Unavailable". `Vendor/mediaremote-adapter/UPSTREAM_COMMIT` records the vendored version; to update, copy the upstream `bin`, `include`, `src` and `CMakeLists.txt` over and rebuild.

## Debugging

`bash build.sh --dev` builds Debug and installs it over `/Applications/Isle.app` with Isle's own name, bundle id and signature, so the camera, Bluetooth and Accessibility permissions and your settings carry over. A Debug build accepts preview commands; `bash build.sh --install` puts the Release build back.

```sh
scripts/islectl.sh open        # open and pin the notch; "close" to undo
scripts/islectl.sh volume      # also: brightness, bt, bt-off, charging, low, tab-media, tab-devices
scripts/islectl.sh menus-long  # pretend the menus end near the notch; menus-full, menus-real,
                               # tab-batteries, tab-downloads, download, download-done, download-off, download-probe
scripts/islectl.sh pomodoro    # a Pomodoro 5 s from done; also countdown, stopwatch, water, tab-timers
scripts/islectl.sh tab-mirror  # also tab-teleprompter, teleprompter-play
scripts/islectl.sh launcher emoji heart  # the launcher on a screen, typed; launcher-down, launcher-up, launcher-enter
scripts/islectl.sh center files budget   # the same in the centered launcher; center-hide
log stream --level debug --predicate 'subsystem == "com.gbwang.isle"'
```

Quit one copy before running the other, or both draw a notch.

## Credits

mediaremote-adapter by Jonas van den Berg and contributors, BSD 3-Clause License (`Vendor/mediaremote-adapter/LICENSE`).

The emoji list is made from Unicode's emoji data and CLDR's annotations, under the Unicode License (unicode.org/license).

The launcher follows how [tinycast](https://github.com/abue-ammar/tinycast) (abue-ammar) behaves. tinycast is AGPL-3.0, so none of its code is copied.
