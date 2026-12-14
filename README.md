# cliplog

cliplog is a macOS menu bar app that keeps your last 50 plain and formatted text clips on your Mac across restarts.

## Build and install

You need an Apple silicon Mac running macOS 27 Golden Gate or later and an Xcode or Command Line Tools installation with a macOS 27 SDK.

```sh
git clone https://github.com/akshayvis/cliplog.git
cd cliplog
./scripts/build.sh
```

Move `dist/cliplog.app` to Applications and open it. cliplog registers to open at login on first launch. Allow clipboard access if macOS asks, and grant Accessibility access when prompted to paste into other apps.

## Use cliplog

- Press **⌥⇧V** to open the popup and type to search your clips. Use the arrow keys to choose a result and press **Return** to paste it and move it to the top.
- Press **⌘Delete** or click the trash icon to remove one clip. Use **Clear History** to remove all saved clips.
- History is encrypted on disk with AES-256-GCM. The key is stored in your Mac’s login Keychain. Existing history is encrypted in place on upgrade. macOS may ask for Keychain access after a rebuild.
- cliplog skips known password managers, clipboard data marked private, and copies detected while macOS Secure Input is active. Use **Excluded Apps** for a browser that hosts a password manager extension. Use **Pause Capture** before copying secrets from an app that leaves them unmarked.
