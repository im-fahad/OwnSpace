# OwnSpace

A free, open-source Mac cleaner and file organizer. It finds caches, logs, Xcode leftovers and
package caches, shows how much space each takes, and moves what you pick to the Trash. It also
finds duplicate files and sorts photos and files into folders, on your Mac and on external drives.

No account, no subscription, no network access. Everything happens on your Mac.

## What it cleans

| Category | Where |
|---|---|
| App caches | `~/Library/Caches` |
| Logs | `~/Library/Logs` |
| Xcode | DerivedData, Archives, Products, iOS and watchOS DeviceSupport |
| Simulators | `~/Library/Developer/CoreSimulator/Caches` (your simulators stay) |
| Package caches | npm, pnpm, Gradle, `~/.cache` |
| Trash | `~/.Trash` |

Every item is moved to the Trash, so you can put it back. Only items already in the Trash are
deleted for good. The cleaner never touches anything outside the folders above.

## Duplicates and organizing

These work only in folders you choose, on your Mac or on an external drive.

| Screen | What it does |
|---|---|
| Duplicates | Finds files with the same contents, even under different names and across drives. Keeps one copy of each (the oldest, the newest, the shortest path, or the one in a folder you prefer) and moves the rest into a `_Duplicates` folder, moves them to the Trash, or deletes them for good. |
| Photos by Date | Files photos and videos into folders such as `2024/03 March` by the date they were taken, read from the photo itself, or into a folder per camera. |
| By Source | Files photos, or any files, into a folder for where they came from: the phone or camera that took them, WhatsApp, Facebook, Messenger, Telegram, Screenshots, AirDrop or Downloaded. It reads the photo itself, the names apps give their files, and what macOS noted when the file arrived. |
| People | Finds faces with Apple's Vision framework, on your Mac, and groups the ones that look alike. Name the people you want, join groups by giving them the same name, take out faces that don't belong, then file each person's photos into `People/<Name>`. Grouping is approximate, so check each person before filing. |
| File Types | Tidies a folder such as Downloads into Documents, Images, Installers, Archives and more. |
| History | Lists every change these screens made, with Undo. |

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

Some folders, such as the Trash, are readable only with Full Disk Access. OwnSpace shows a link
when it hits one. Turn it on in System Settings → Privacy & Security → Full Disk Access.

## License

MIT
