<p align="center">
  <img src="Resources/Curtshot.png" alt="Curtshot app icon" width="128" height="128">
</p>

# Curtshot

**Launch Mac apps and run their menu commands with shortcuts.**

Use a global shortcut to launch an app or bring it to the front. Use a menu shortcut to run a command with a key or mouse button while that app is frontmost. Curtshot lives in the menu bar, with no Dock icon.

## Build and run

You’ll need **macOS 13 or later** and the **Xcode Command Line Tools** (`xcode-select --install` if they aren’t installed). No full Xcode installation or third-party packages required.

```sh
./build.sh
open build/Curtshot.app
```

## Set up your shortcuts

1. Click the **keyboard icon** in the menu bar and choose **Settings…**.
2. In **Global Shortcuts**, click **Add App…**, choose an installed app, and press a key combo with **Control**, **Option**, or **Command**. Press **Escape** to cancel recording.
3. Click a shortcut to change it, or click the trash icon to delete it. Changes take effect immediately and are saved locally. If registration of a replacement fails, your old shortcut stays active.

### Assign an app’s menu command

1. Open the app you want to configure. In Curtshot, go to **Settings → Menu Shortcuts** and grant **Accessibility** access when asked. If macOS also asks for **Input Monitoring**, grant it and reopen Curtshot if needed.
2. Choose **Add Shortcut…**, select the running app, then search or browse its menu commands. Submenus appear as full paths, such as **History › Back**.
3. Click **Record Input…**, press a key or mouse button, and click **Save Shortcut**. Repeat for other commands, such as **History › Forward** on a second thumb button.

The same input can do different things in different apps. Within one app, Curtshot replaces the input’s normal behavior when it matches a binding, even if the command is temporarily disabled. Left and right clicks require a modifier so ordinary clicking still works. If your mouse driver translates the thumb buttons into keystrokes or gestures, Curtshot can only see the events the driver actually sends.

Curtshot lists commands the app exposes through macOS Accessibility. Some custom or dynamic menu items may not appear. If an app renames a command or you change its language, edit the shortcut and select the command again. Shortcut settings are stored locally; unrelated input is neither logged nor stored.

### Launch at login

To keep Curtshot running after you log in, quit it, move `Curtshot.app` to **Applications**, reopen it, and choose **Launch at Login** from the menu bar. macOS may ask you to approve the login item in System Settings.

## Development

Quit Curtshot before rebuilding or replacing the app. The build script compiles the Swift sources, generates the bundled macOS icon, and signs the app ad hoc for local use.

```sh
./test.sh           # Recording, binding changes, conflicts, and persistence
./test.sh --native  # Also check macOS hotkey registration and event dispatch
```

Run the native check in a logged-in macOS desktop session.

## License

[MIT](LICENSE)
