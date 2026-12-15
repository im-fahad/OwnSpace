# OwnSpace

A free, open-source Mac cleaner and file organizer. It finds caches, logs, Xcode leftovers and
package caches, shows how much space each takes, and moves what you pick to the Trash. It also
finds duplicate files and sorts photos and files into folders, on your Mac and on external drives.

No account, no subscription, no network access. Everything happens on your Mac.

## What it cleans

| Category | Where |
|---|---|
| App caches | `~/Library/Caches`, except Apple's own |
| Logs | `~/Library/Logs`, files more than a week old |
| Xcode | DerivedData and Products. Archives and iOS and watchOS DeviceSupport only when you tick them |
| Simulators | `~/Library/Developer/CoreSimulator/Caches` (your simulators stay) |
| Package caches | npm, pnpm, Gradle, and caches of known tools in `~/.cache`, such as uv, puppeteer and pre-commit |
| Trash | `~/.Trash` |

Smart Scan cleans all of these except the Trash in one go. It leaves out what needs a look, which
is listed with a warning for you to tick yourself:

- caches and logs of apps that are open, and Xcode's files while Xcode is open
- Xcode archives, which can't be made again, and device support, which takes a while to copy back

How the cleaner keeps your files safe:

- Sizes are what you get back. Package managers such as pnpm and uv share files between their cache and your projects, and the shared part stays on disk as long as a project uses it, so it isn't counted.
- Everything goes to the Trash, and History can put it back. Only items already in the Trash are deleted for good, and OwnSpace asks first.
- It never touches anything outside the folders above, and leaves Apple's caches to macOS.
- Some apps keep your work in their cache folder. JetBrains' Local History and Poetry's virtual environments stay when OwnSpace cleans those folders.
- In `~/.cache` it lists only caches of known tools, because other tools keep checkouts, downloaded models or sign-ins there.
- Clean takes only what is ticked on the screen you are on.

## Duplicates and organizing

These work only in folders you choose, on your Mac or on an external drive.

| Screen | What it does |
|---|---|
| Duplicates | Finds files with the same contents, even under different names and across drives. Keeps one copy of each (the oldest, the newest, the shortest path, or the one in a folder you prefer) and moves the rest into a `_Duplicates` folder, moves them to the Trash, or deletes them for good. |
| Photos by Date | Files photos and videos into folders such as `2024/03 March` by the date they were taken, read from the photo itself, or into a folder per camera. |
| By Source | Files photos, or any files, into a folder for where they came from: the phone or camera that took them, WhatsApp, Facebook, Messenger, Telegram, Screenshots, AirDrop or Downloaded. It reads the photo itself, the names apps give their files, and what macOS noted when the file arrived. |
| People | Finds faces with Apple's Vision framework, on your Mac, and groups the ones that look alike. Name the people you want, join groups by giving them the same name, take out faces that don't belong, then file each person's photos into `People/<Name>`. Grouping is approximate, so check each person before filing. |
| File Types | Tidies a folder such as Downloads into Documents, Images, Installers, Archives and more. |
| History | Lists every change the cleaner and these screens made, with Undo. |

How they keep your files safe:

- Nothing happens until you have seen where every file will go and confirmed.
- You choose to move or copy. A file never replaces another: if the name is taken, the new one gets a number, such as `photo (2).jpg`.
- Undo puts moved files back, and moves copies to the Trash. The only thing it can't undo is deleting duplicates permanently, and OwnSpace asks first.
- Folders that macOS or apps manage (`/System`, `~/Library`, the Photos and Music libraries, app bundles) and code projects (folders with `.git` or `node_modules`) are always left alone.
- Faces are found on your Mac. No photo or face leaves it.

## Build

Requires macOS 14 or later and Xcode (or the Swift toolchain).

```sh
swift run ownspace          # run it straight away
swift test                  # run the tests
scripts/build-app.sh        # build dist/OwnSpace.app, ad-hoc signed
```

## Full Disk Access

Some folders, such as the Trash, are readable only with Full Disk Access. OwnSpace says "Needs
access" where it hits one, with a button that opens System Settings → Privacy & Security → Full
Disk Access.

## License

MIT
