# Security

Please report problems privately through [GitHub's vulnerability reporting](https://github.com/vrnrn/quitch/security/advisories/new).

## What Quitch can and can't do

- It has no network code and stores nothing but your style choice, how often you open each app, and the app you last
  picked for each first letter. Searches are never saved.
- It can't see your screen or window titles. It reads window positions.
- It doesn't watch your keyboard. macOS tells it only about its own shortcuts, plus what you type in its search bar.
  While you hold ⌘Tab it also checks the ⌘ key and the mouse.
- Accessibility is optional and only used to raise the window you picked.
- It is built with the hardened runtime, so other programs can't load code into it.
