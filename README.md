<p align="center">
  <img src="Resources/Curtshot.png" alt="Curtshot app icon" width="128" height="128">
</p>

# Curtshot

**Give your favorite Mac apps a keyboard shortcut.**

Press `⌃⌘B` for Safari, `⌃⌘M` for Mail, or whatever feels natural to you. Curtshot brings the assigned app to the front or launches it if it isn’t running. It lives in the menu bar and does just that: no macros, no window rules, no Dock icon.

## Build and run

You’ll need **macOS 13 or later** and the **Xcode Command Line Tools** (`xcode-select --install` if they aren’t installed). No full Xcode installation or third-party packages required.

```sh
./build.sh
open build/Curtshot.app
```

## Set up your shortcuts

1. Click the **keyboard icon** in the menu bar and choose **Settings…**.
2. Click **Add App…**, choose an installed app, and press a key combo with **Control**, **Option**, or **Command**. Press **Escape** to cancel recording.
3. Click a shortcut to change it, or click the trash icon to delete it. Changes take effect immediately and are saved locally. If registration of a replacement fails, your old shortcut stays active.

To keep Curtshot running after you log in, quit it, move `Curtshot.app` to **Applications**, reopen it, and choose **Launch at Login** from the menu bar. macOS may ask you to approve the login item in System Settings.

### When a shortcut doesn’t fire

- Disable the matching shortcut in Keyboard Maestro or any other hotkey utility.
- If Curtshot says macOS reserves a combo, **Try Anyway** attempts to register it without changing system settings. macOS can accept the registration and still intercept the keypress. For example, `⌃⌘D` is [Dictionary Look Up](https://support.apple.com/en-us/102650#text). If the combo still doesn’t fire, choose a different one or change the conflicting system shortcut where macOS allows it.

Curtshot does not require Accessibility or Input Monitoring permissions.

## Development

Quit Curtshot before rebuilding or replacing the app. The build script compiles the Swift sources, generates the bundled macOS icon, and signs the app ad hoc for local use.

```sh
./test.sh           # Recording, binding changes, conflicts, and persistence
./test.sh --native  # Also check macOS hotkey registration and event dispatch
```

Run the native check in a logged-in macOS desktop session.

## License

[MIT](LICENSE)
