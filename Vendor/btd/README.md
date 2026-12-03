# btd in Isle

Isle records screen time for [btd](https://github.com/gb-wang/btd), and shows its work items
and calendar, with btd's own code, copied here so Isle needs no btd checkout or btd app.

- `BtdKit/`: btd's `app/BtdKit` library (the API client, activity store, upload, screen
  time model, calendar feed and work items) and its tests, without its UI library.
  `swift test --package-path Vendor/btd/BtdKit` runs btd's tests on this copy.
- `Recorder/`: `FocusTracker`, `ScreenTimeModel`, `RecorderPermissions` and
  `ScreenTimePreview` from btd's `app/Mac/Sources`, unchanged.

`UPSTREAM_COMMIT` names the btd revision. To update, run `scripts/update-btd.sh` with a
btd checkout. The code is GPLv3 (`LICENSE`), ported in part from bkemo and Blinko, whose
credit the files keep.
