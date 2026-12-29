# Blood Panel

Grid's Liquid Glass panel drawn with [Blood](https://github.com/anomalyco/blood) and its `ui` package, with no Swift in it. It exists to compare the two before deciding whether all of Grid moves to Blood. It is not part of the app: Grid neither builds nor uses it.

```sh
./build.sh
open "../../build/Blood Panel.app"
```

It needs macOS 26 and Blood 0.0.25, and it asks for its own Screen Recording permission: allow it and open it again. Without it there are icons instead of previews and app names instead of titles.

It opens with the windows on screen. The arrows, Tab and the pointer move the highlight. Return, Esc or a click closes it, and it quits. It has no shortcut of its own and only sees the keys pressed while it is open. `BloodPanel --seconds 5` closes by itself and leaves the keyboard alone.

## What it leaves out

- A click only closes the panel. It does not go to the window.
- Every opening starts from nothing, so the pictures arrive a moment later. Grid keeps the last ones.
- Grid leaves out the invisible windows that some apps keep, which takes the Accessibility permission. This does not.
- App icons under each tile, dimmed tiles, editing names and the tray, which only the workspace panel uses.

## What `ui` does differently

- Its picture lies over the glass instead of being the content of the glass, so AppKit does not adapt the text to what is behind.
- The glass is always dark or always light. The panel reads the setting of macOS when it opens.
- It blends in linear light and the result lands on the glass as sRGB. `ink` in `view.blood` makes up for it; without that, a faint white looks several times brighter.
- It can only fade the end of a long text, so `shortened` puts the ellipsis.
- The highlight moves on a spring instead of an ease-out of the same length.
- The panel takes the keyboard while it is open, which gives the glass a brighter edge. Grid's never does.
