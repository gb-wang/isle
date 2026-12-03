# btd's screen time recorder

Isle records screen time for [btd](https://github.com/gb-wang/btd) with btd's own code,
copied here so Isle builds and records without a btd checkout or any btd app installed.

- `BtdKit/`: btd's `app/BtdKit` library (the API client, activity store, upload and
  screen time model), without its UI library and tests.
- `Recorder/`: `FocusTracker`, `ScreenTimeModel`, `RecorderPermissions` and
  `ScreenTimePreview` from btd's `app/Mac/Sources`, unchanged.

`UPSTREAM_COMMIT` names the btd revision. To update, run `scripts/update-btd.sh` with a
btd checkout. The code is GPLv3 (`LICENSE`), ported in part from bkemo and Blinko, whose
credit the files keep.
