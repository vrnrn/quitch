<p align="center">
  <img src="docs/social.png" width="720" alt="Quitch. Find any app. See every window.">
</p>

<p align="center">
  Find any app. See every window.<br>
  A free app switcher for Mac that never asks to record your screen.
</p>

<p align="center">
  <a href="https://github.com/vrnrn/quitch/releases/latest/download/Quitch.dmg"><strong>Download for Mac</strong></a>
  &nbsp;&nbsp; <a href="https://quitch.vrnrn.com">Try it on the website</a>
</p>

## Install

1. Open the download and drag Quitch to Applications.
2. Open Quitch. It isn't notarized by Apple, so macOS stops it the first time. Choose Done.
3. Go to System Settings > Privacy & Security, scroll down and choose Open Anyway.

You need macOS 27 and Apple silicon.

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

## Build it yourself

`./build.sh install` builds and installs Quitch with Apple's own compiler. No packages, no libraries, only the Command
Line Tools (`xcode-select --install`).

## Brand

The logo, icons and a short guide are in [brand](brand).

## License

[MIT](LICENSE) for the code. The website's demo shows other companies' app names and icons, which belong to their owners. Quitch isn't
affiliated with Apple.
