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

- Press **⌥⇧V** to open the popup, use the arrow keys to choose a clip, and press **Return** to paste it and move it to the top.
- Press **Delete** or click the trash icon to remove one clip. Use **Clear History** to remove all saved clips.
- cliplog skips known password managers and clipboard data marked private. Use **Excluded Apps** in the menu bar to exclude another app, including a browser that hosts a password manager extension.
