<p align="center">
  <img src="Resources/AppIcon-1024.png" width="128" alt="Stash icon">
</p>

<h1 align="center">Stash</h1>

<p align="center">
  A tiny, open source drag and drop shelf for macOS.<br>
  Shake the pointer while dragging, drop your files, pick them up later.
</p>

<p align="center">
  <img src="docs/shelves.png" width="800" alt="Two Stash shelves: one shows a pile of three images, the other a list of six items">
</p>

---

## What it does

- **Shake to open a shelf.** Start dragging files, images, text or links and give the pointer a quick shake. A floating shelf appears next to it; drop everything there. You can also hold a key (Shift by default) while dragging, or use a global keyboard shortcut.
- **Collect from anywhere.** Gather files from different folders, apps and Spaces, then drag the whole pile out in one go: to Finder, Mail, Slack, a browser upload, another app.
- **Pile or list.** The shelf shows a small pile of thumbnails. Click the item count to see a list and take items one by one.
- **Quick Look, share, copy, save to a folder,** all from the shelf. Space bar previews.
- **Recent shelves.** Closed shelves stay in the menu bar menu and in the widget, so you can reopen them.
- **Instant actions.** Drag over an empty shelf and drop on AirDrop, Messages or Mail to share right away.
- **Watched folders.** New files in folders you pick (Downloads, Screenshots, anything) open in a shelf by themselves.
- **New shelf from the clipboard**, from the menu or a shortcut.
- **Desktop and Notification Center widget** (small, medium, large) with your recent shelves. Click one to reopen it, or the + to start a new one.
- **Menu bar app**, no Dock icon. The menu bar icon can be changed or hidden.
- **English and Spanish**, following the language of your Mac.

<p align="center">
  <img src="docs/widget.png" width="800" alt="The Stash widget in small, medium and large sizes, showing recent shelves">
</p>

It is not a file manager. Files stay where they are; the shelf only keeps references. Text, images from the browser and other dropped data that is not a file is saved in `~/Library/Application Support/Stash`.

## Light on memory

Stash is written in plain AppKit (no SwiftUI, no web view, no frameworks to bundle) and does nothing while idle:

- Shake detection uses a global mouse-drag monitor, so the app only wakes up while a mouse button is held down. There is no polling timer at rest.
- Thumbnails are generated only for open shelves and released when the last shelf closes.
- The widget runs in its own process, started by macOS only when it needs to draw.

- The Settings window is built only when you open it.
- Watched folders use kernel file events: nothing runs until a folder actually changes.

Measured on an M-series Mac with macOS 26 (`footprint`): **about 11 MB** idle, **about 15 MB** with one shelf open, about 23 MB with two full shelves.

No special permissions are needed: not Accessibility, not Input Monitoring, not Full Disk Access. The only prompt you may see is the usual macOS one the first time a watched folder such as Downloads is read.

## Install

1. Download `Stash-x.y.z.zip` from [Releases](../../releases) and unzip it.
2. Move **Stash.app** to your **Applications** folder. The widget only registers from there.
3. Stash is open source and not notarized by Apple (that needs a paid developer account), so macOS blocks the first launch. Either run this once in Terminal:

   ```sh
   xattr -dr com.apple.quarantine /Applications/Stash.app
   ```

   or open it, then go to **System Settings > Privacy & Security** and click **Open Anyway**.
4. To add the widget: right click the desktop, **Edit Widgets**, search for **Stash**.

Built for macOS 14 Sonoma or later (developed and tested on macOS 26). Universal binary (Apple silicon and Intel), under 1 MB.

## Use

| Action | How |
| --- | --- |
| New shelf | Shake while dragging, hold the key you chose while dragging, your shortcut, menu bar icon > New Shelf, or the + in the widget |
| Share right away | Drag over an empty shelf and drop on AirDrop, Messages or Mail |
| Add to a shelf | Drop on it |
| Take everything | Drag the pile, or drag the item count in list view |
| Take one item | Switch to list (click the item count) and drag the row |
| Preview | Select and press Space |
| Remove an item | In list view, the x that appears on hover; or select and press Delete, or right click > Remove from Shelf |
| Close a shelf | The x button or Cmd+W. It stays in Recent Shelves |

If you drag items out and the destination **moves** them (Finder on the same disk, or the Trash), they leave the shelf. If it copies them, they stay.

Everything else is in **Settings** (menu bar icon > Settings, or open Stash again from Applications): shake sensitivity, the modifier key, where new shelves appear, copy instead of move, closing a shelf after emptying it, one Space only, ignored apps, shortcuts, instant actions, watched folders, the menu bar icon and opening at login.

<p align="center">
  <img src="docs/settings.png" width="560" alt="Stash Settings, Shelves tab">
</p>

## Build from source

Xcode is not needed, only the Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/aleinanalytics/stash.git
cd stash
./build.sh install      # builds, copies to /Applications and opens it
```

Other options:

```sh
./build.sh              # build into build/Stash.app
./build.sh release      # universal binary, zipped into dist/
VERSION=1.0.0 ./build.sh release
SIGN_ID="Developer ID Application: Your Name (TEAMID)" ./build.sh release   # sign with your certificate
```

The icon artwork was made with Google Gemini and lives in `Resources/AppIcon-artwork.png`. `swift tools/make-icon.swift` turns it into `Resources/AppIcon.icns` (rounded tile, transparent corners, shadow).

### How it is put together

```
Sources/
  App/          the menu bar app (AppKit)
    AppDelegate.swift     menu bar menu, settings, widget links
    Prefs.swift           settings, stored in UserDefaults
    SettingsWindow.swift  the Settings window (AppKit)
    ShakeDetector.swift   global drag monitor: shake and modifier key
    Hotkeys.swift         global shortcuts (Carbon hot keys, no permission needed)
    FolderWatcher.swift   watched folders (kernel vnode events)
    ShelfController.swift the floating panel: drops in, drags out, Quick Look, actions
    ShelfViews.swift      pile, list and empty views
    Model.swift           shelves and items, saved as JSON
    Thumbnails.swift      QuickLook thumbnails and the pile drawing
    WidgetBridge.swift    publishes data for the widget
  Widget/       the WidgetKit extension (SwiftUI)
  Shared/       code compiled into both
Resources/      Info.plist files, entitlements, icon, translations
build.sh        compiles both targets with swiftc and assembles the app bundle
```

Notes for anyone building a WidgetKit extension without Xcode:

- Link the extension with `-Xlinker -e -Xlinker _NSExtensionMain`. Xcode does this for every app extension; without it macOS registers the widget but never shows it in the gallery.
- The extension must be sandboxed. Without a paid developer account an App Group is not authorized, so the widget reads its data from a folder in Application Support through a `temporary-exception.files.home-relative-path.read-only` entitlement instead.
- Sign the extension first, with its entitlements, then the app. Copy with `ditto`.

## Contributing

Issues and pull requests are welcome. Please keep the app small: no new dependencies, and nothing that runs while the app is idle.

## License

[MIT](LICENSE)

---

### En español

Stash es un estante flotante para macOS, gratis y de código abierto. Mientras arrastrás archivos, agitás el puntero (o mantenés una tecla) y aparece un estante donde soltarlos; después los arrastrás todos juntos adonde quieras. Tiene acciones instantáneas (AirDrop, Mensajes, Mail), carpetas vigiladas, atajos de teclado, widget de escritorio con los estantes recientes, y usa unos 11 MB de memoria. La interfaz está en español y en inglés según el idioma de la Mac. Para instalarlo, seguí los pasos de [Install](#install).
