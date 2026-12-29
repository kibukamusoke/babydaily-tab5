# BabyDaily for the Tab5
Runs in the app player of Tab5 Eagle (firmware 18 or later). How apps work: `tab5eagle/docs/apps.md`. The server's side:
`documentation/tab5-api.md` in the BabyDaily repo. This folder is meant to move into that repo.

- `app/main.lua`: the screens. `app/core.lua`: requests, the offline queue, the last known status.
  `app/background.lua`: sends what is waiting and updates the home screen tile while the app is closed.
  `app/config.lua` and `hosts` in `app/app.json`: the server's address.
- `test/server.py`: a stand-in server that follows the contract. `python3 test/test_app.py` runs the real app in the
  simulator against it. `test/on_device.py <this PC's address>` does a short run on a real Tab5.

Pack: `"Tab5 Eagle.exe" -pack app`. Raise `version` in `app/app.json` for every release.

The token is in the Tab5's internal memory. Names, the last status and waiting entries are on its SD card, unencrypted.

Not possible on the Tab5 yet: notes, new foods and amounts of solids (no keyboard), nursing and bottle in one entry.
