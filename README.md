<p align="center">
  <img src="docs/icon.png" width="128" alt="Quitch icon: two windows under a black notch">
</p>

<h1 align="center">Two keys. Every app.</h1>

<p align="center">
  <strong>Quitch</strong> is a tiny app switcher for Mac.<br>
  ⌘Space finds an app. ⌘Tab shows every window, live, and never asks to record your screen.
</p>

<p align="center"><a href="https://quitch.vrnrn.com"><strong>quitch.vrnrn.com</strong></a></p>

```bash
git clone https://github.com/vrnrn/quitch && cd quitch && ./build.sh install
```

It builds on your Mac in a few seconds with Apple's own compiler: no packages, no libraries. You need macOS 27, Apple
silicon and the Command Line Tools (`xcode-select --install`).

There is also a [ready-made download](https://github.com/vrnrn/quitch/releases/latest). It isn't notarized by Apple, so
macOS blocks it the first time until you allow it in System Settings > Privacy & Security. Building it yourself avoids that.

Quitch takes over ⌘Space and ⌘Tab while it runs, and gives them back when it quits.

## Use

| Keys | What happens |
| --- | --- |
| ⌘Space | Open the search bar. Type, then Return. With nothing typed, Return goes to the previous app. |
| ⌘, (in the bar) | Change between the notch and floating styles. Screens without a notch always get the floating one. |
| ⌘Tab, quick tap | Go to the previous app. |
| ⌘Tab, hold ⌘ | Live previews of every window. Tab, ⇧Tab or ←/→ to move, let go to switch, Esc to cancel. Or point at a preview and click it, or let go of ⌘. |

Type `quitch` in the bar for its settings: style, open at login, single-window switching, quit.

## How it shows previews without screen recording

Other switchers capture your screen to make thumbnails, so macOS asks you to allow it. Quitch asks Mission Control to
show the windows, then draws its selection on top. All it needs is where each window is, which macOS tells any app.

## How small

Measured on a MacBook Pro running macOS 27.2.

| | |
| --- | --- |
| Memory after use | about 15 MB, plus 1 MB for the crash helper |
| CPU at rest | 0% |
| One search | under 0.1 ms |
| Network code, accounts, analytics | none |

Most of the saving came from not using Apple's text field, which loads a whole text editor to type a few letters.
[QueryField.swift](Sources/QueryField.swift) replaces it, input methods included. While idle, Quitch swaps its panels for
fresh ones that have no graphics memory yet.

## Good to know

- ⌘Tab lists each app once. Picking one window of an app from the keyboard needs Accessibility, and Quitch only asks if
  you choose "Let ⌘Tab pick single windows". Clicking a preview works without it.
- Windows on other desktops, minimized or hidden have no preview. Those apps appear as icons at the bottom.
- Finder is left out of ⌘Tab and search while it has no window open.
- It uses a few private macOS calls, all in [System.swift](Sources/System.swift). They are looked up while running, so if
  an update removes one, that feature goes away and the rest keeps working.
- If Quitch crashes, a small helper puts the standard ⌘Tab back and reopens it. If ⌘Tab ever stops working anyway, open
  Quitch again or run `/Applications/Quitch.app/Contents/MacOS/Quitch --restore`.

## Uninstall

Type `quitch` in the bar, turn off opening at login if you turned it on, and choose Quit Quitch. Then delete
`/Applications/Quitch.app`.

## License

[MIT](LICENSE)
