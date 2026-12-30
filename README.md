# Grid

Workspaces on a grid and a ⌘ Tab window switcher for macOS.

[![Grid: six workspaces on a grid. Click to watch the video.](docs/grid.jpg)](docs/grid.mp4)

[Watch the video](docs/grid.mp4) (23 seconds, with sound). The apps in it are made up, and the 3D map is only there to explain the idea.

Each workspace is a set of apps. Going to a workspace shows its apps and hides the rest.

- Workspaces sit on a grid. ⌃ H J K L moves left, down, up and right.
- Rows and columns where every app is closed are left out, so the grid shrinks to what you are using. An empty workspace between open ones stays, so nothing changes sides.
- When you move with the shortcuts or a swipe, the windows slide in the direction you go.
- ⌘ Tab shows only the windows on screen in the current workspace, with previews.

## Requirements

- macOS 26 or later.
- Apple silicon. Blood does not build for Intel Macs.
- [Blood](https://github.com/anomalyco/blood), to build it, and the command line tools of Xcode (`xcode-select --install`).

## Install

There is no binary to download. Build it from source:

```sh
git clone https://github.com/juanpa-a/grid.git
cd grid
./install.sh
```

It copies the app to `~/Applications` and opens it, replacing any copy that is running. `./build.sh` only builds it, in `build/Grid.app`.

Without an Apple certificate the app is signed ad hoc, and macOS forgets its permissions each time the code changes. To keep them, sign in to Xcode once with your Apple account, which can be a free one, and create an Apple Development certificate. The script uses the first one it finds, or the one named in `GRID_IDENTITY`.

Grid lives in the menu bar and has no Dock icon. Its menu has Open at Login.

To uninstall, turn off Open at Login, quit Grid, and delete `~/Applications/Grid.app` and `~/.config/grid`. **Quit it before taking away its Accessibility permission:** macOS may stop answering the keyboard and mouse for a moment when an app that listens to keys loses it while running.

## Permissions

| Permission | Used for | Without it |
|---|---|---|
| Accessibility | Listening for ⌘ Tab and trackpad swipes, and raising, moving or resizing a single window | ⌘ Tab, swipes and resizing do not work. ⌃ H J K L and the panel do |
| Screen Recording | Window previews, window titles and the slide animation | No previews, app names instead of titles, and workspaces change without sliding |

macOS ties these permissions to the app's signature, so it asks again if you change the certificate or the bundle ID. After changing the bundle ID, quit and delete the old `~/Applications/Grid.app` first.

## Privacy

Grid has no network code. It takes pictures of your screen and windows for the previews and the animation: when it opens, when you change app or workspace, when you open a panel, when you start a swipe, and each time you press the modifier of your workspace shortcuts (⌃ by default). They stay in memory, are never written to disk, and are cleared when you lock the screen or quit. To notice ⌘ Tab it sees key presses, compares them with your shortcut, and never stores or logs them. It listens even with ⌘ Tab turned off, to know when that modifier goes down. It saves one file, with your settings and the apps you assign.

## Shortcuts

| Keys | Action |
|---|---|
| ⌃ H, ⌃ J, ⌃ K, ⌃ L | Go to the workspace on the left, below, above or on the right. Stops at the edges |
| Swipe, off at first | The same. Turn it on with `swipeFingers`. The grid follows your fingers: swipe left to go right, swipe up to go down |
| ⌃ ; or F1 (fn F1 on most Macs) | Open or close the workspace panel |
| ⌘ Tab, ⌘ ⇧ Tab | Next or previous window. Release ⌘ to switch |
| None until you choose them | [Move and resize the window in use](#moving-and-resizing-windows) |

These can be changed in the [config file](#configuration).

While ⌘ Tab is open: arrows move, `` ` `` goes back, Return switches and Esc cancels.

While the workspace panel is open:

| Keys | Action |
|---|---|
| Arrows or H J K L | Move the selection. Left and right continue on the next row |
| Tab, ⇧ Tab | Next or previous workspace |
| 1 to 9 | Go straight to that workspace |
| Return or Space | Go to the selected workspace |
| Esc | Close |

Other behavior:

- Activating an app that belongs to another workspace takes you there.
- An app with no workspace shows in all of them, and keeps its place in front or behind in each one.
- Quitting Grid shows the apps of the other workspaces again. If it crashes, click the hidden apps in the Dock.
- An app you hide with ⌘ H stays hidden when you come back.
- The menu bar icon shows the current workspace. Its menu can move the app in use to another one.

## Editing in the panel

| To | Do this |
|---|---|
| Move an app to a workspace | Open it and drag its icon there |
| Show an app in every workspace | Drag its icon to the strip at the bottom |
| Reorder workspaces | Drag a workspace |
| Rename a workspace | Double-click its name |
| Create a workspace | Click + |
| Change the icon or delete it | Right-click the workspace |

Changes are saved to the config file. Deleting a workspace leaves its apps showing in every workspace, unless they are in another one too.

## Configuration

All settings except Open at Login are in `~/.config/grid/config.json`. Changes apply when you save. If Grid cannot read the file, its menu shows the error and the version already in use stays. If that happens when it opens, it starts with one empty workspace. Until the file is fixed, edits in the panel are off. Unknown keys are ignored.

If the file does not exist, Grid creates it with one workspace called Main.

```json
{
  "columns": 3,
  "shortcuts": {
    "windows": "cmd+tab",
    "left": "ctrl+h",
    "down": "ctrl+j",
    "up": "ctrl+k",
    "right": "ctrl+l",
    "overview": ["ctrl+;", "f1"]
  },
  "swipeFingers": 0,
  "workspaces": [
    { "name": "Web", "icon": "globe", "apps": { "com.apple.Safari": "Safari" } },
    { "name": "Code", "icon": "apple.terminal", "apps": { "com.apple.Terminal": "Terminal" } }
  ]
}
```

| Key | Default | Meaning |
|---|---|---|
| `workspaces` | required | At least one, in reading order |
| `workspaces[].name` | required | Use a different name for each one |
| `workspaces[].icon` | required | Name of an SF Symbol |
| `workspaces[].apps` | required, can be `{}` | Bundle ID → name. The name only sets the order of the icons |
| `columns` | `3` | Workspaces per row. `0` makes left and right go through all of them in one line, skipping those where every app is closed |
| `swipeFingers` | `0` | Fingers for the swipe. `0` turns it off |
| `shortcuts.windows` | `"cmd+tab"` | Needs `cmd`, `opt` or `ctrl`. Do not include `shift`, which goes backward |
| `shortcuts.left` | `"ctrl+h"` | Workspace on the left |
| `shortcuts.down` | `"ctrl+j"` | Workspace below |
| `shortcuts.up` | `"ctrl+k"` | Workspace above |
| `shortcuts.right` | `"ctrl+l"` | Workspace on the right |
| `shortcuts.overview` | `["ctrl+;", "f1"]` | A list. Each one opens the workspace panel |
| `shortcuts.resize` | `{}` | Action → shortcut, to [move and resize windows](#moving-and-resizing-windows) |

A shortcut is any number of modifiers and one key, joined with `+`:

- Modifiers: `cmd`, `opt`, `ctrl`, `shift`. Every shortcut needs one of the first three, except F keys.
- Keys: `a` to `z`, `0` to `9`, `f1` to `f12`, `tab`, `space`, `return`, `escape`, `delete`, `left`, `right`, `up`, `down` and `` ` - = [ ] \ ; ' , . / ``.

`"none"` turns a shortcut off. For workspaces only, set `windows` to `"none"`. For ⌘ Tab only, set the four directions to `"none"` and `overview` to `[]`.

Keys are positions on a US QWERTY keyboard. On another layout, a letter may be somewhere else: `;` is Ñ on a Spanish one.

### Moving and resizing windows

These have no shortcuts at first. Add the ones you want to `shortcuts.resize`:

```json
"resize": {
  "leftHalf": "ctrl+opt+left",
  "rightHalf": "ctrl+opt+right",
  "maximize": "ctrl+opt+return"
}
```

| Action | Where the window goes |
|---|---|
| `leftHalf`, `rightHalf`, `topHalf`, `bottomHalf`, `centerHalf` | Half of the screen |
| `topLeft`, `topRight`, `bottomLeft`, `bottomRight` | A quarter |
| `firstThird`, `centerThird`, `lastThird` | A third, from left to right |
| `firstTwoThirds`, `centerTwoThirds`, `lastTwoThirds` | Two thirds |
| `maximize`, `almostMaximize` | All of the screen, or 90% of it |
| `maximizeHeight`, `maximizeWidth` | As tall or as wide as the screen |
| `reasonableSize` | The middle, at 60% of the screen, up to 1025 × 900 |
| `center` | The middle, with the same size |
| `restore` | Back to where it was before these shortcuts |

They act on the window in use, in the screen it is on, and leave full screen windows alone. If another app, such as Raycast or Rectangle, has the same shortcut, turn it off there: both would answer.

## Limitations

- Workspaces hold apps, not windows. Two windows of the same app cannot be in different workspaces.
- It has only been tested with one display. With several there is a single workspace for all of them, and no slide.
- ⌘ Tab replaces the one in macOS and only has the windows you can see: no minimized ones, no other Spaces, no apps without windows. Use the Dock for those.
- The panels do not work with VoiceOver yet. Set `windows` to `"none"` to keep the ⌘ Tab in macOS.
- It is made for one Space and no Stage Manager. Do not use it with another app that manages workspaces, such as AeroSpace or FlashSpace.
- It uses private macOS APIs to focus a single window, and undocumented gesture events to read the trackpad. A macOS update can break either. If the window calls disappear, focusing falls back to public API.
- It does not use macOS Spaces. Full screen apps keep their own animation, and there is no slide while in one.
- There is no slide with Reduce Motion on, when macOS takes too long to give the picture, when you choose a workspace from the panel or the menu, or when activating an app takes you to one.
- ⌃ H J K L, ⌃ ; and F1 stop reaching other apps, including terminals, where ⌃ L clears the screen and ⌃ K deletes to the end of the line. Change them in the config file if you need them. The four directions are only taken once there is more than one workspace.
- Grid listens to swipes without blocking them, so a macOS gesture with the same fingers also runs. In System Settings → Trackpad, move those to four fingers before using three here. Vertical swipes are off if macOS used those fingers for Mission Control when Grid started.

## Code

Grid is written in [Blood](https://github.com/anomalyco/blood). It draws with AppKit and Core Animation, called directly. Everything is in `Blood`, one file for each thing. These decide, and never call macOS:

| File | What it decides |
|---|---|
| `model` | Which apps show, the shape of the grid and what is next to what |
| `config`, `shortcut` | The JSON file and edits to it |
| `hotkey` | What each key does during ⌘ Tab |
| `swipe` | When a movement is a swipe |
| `layout`, `geometry` | Size and position of previews and icons |

And these do it:

| File | What it does |
|---|---|
| `start` | Opens the app and hears what macOS says |
| `app` | Connects the parts: what each event does |
| `state` | What the main thread knows, its timers, and what it shares with other threads |
| `switching`, `windows`, `focus` | Shows, hides and focuses apps, and reads their windows |
| `slide`, `map` | The animation: pictures that move over the real switch, which happens underneath |
| `panels`, `view` | The ⌘ Tab panel and the workspace panel, and how they are drawn |
| `editing`, `menu` | Editing with the mouse, and the menus |
| `shots`, `icons` | Window pictures and app icons |
| `keys` | Global shortcuts, ⌘ Tab and the trackpad |
| `resize` | Where each resize shortcut puts a window, and putting it there |
| `store` | Reads, watches and saves the config file |
| `mac`, `cocoa`, `classes` | Every function of macOS that Grid calls, and the few classes it adds |

After a macOS update, look first at `focus` and `keys`. Blood is young and changes often, so `package.blood` says which version to use.

## Tests

`cd Blood && blood test` runs the tests of the rules. Nothing tests the panels, the animation or the real shortcuts: check those by hand after a change.

## License

[MIT](LICENSE). The notices for other people's work are in [THIRD-PARTY.md](THIRD-PARTY.md).

[FlashSpace](https://github.com/wojciech-kulik/FlashSpace) and [AltTab](https://github.com/lwouis/alt-tab-macos) showed that all of this was possible, and the grid comes from Workspace Grid for GNOME. Grid is not affiliated with any of them.
