# Browser Sessions for Omarchy

A bar widget that shows every open browser window with a live preview and tab
counts, and saves, autosaves and restores browser sessions.

Works with Firefox, Chromium, Brave, Google Chrome, Vivaldi, Microsoft Edge,
LibreWolf and Zen. Omarchy web apps (Chromium `--app` windows) are listed in
their own group and are not saved in sessions.

## Features

- **Open windows**: live preview of each browser window (including windows on
  other workspaces), page title, workspace and tab count. Click to focus.
- **Tab counts** per window and per browser.
- **Saved sessions** with name, save time, browsers, window and tab counts,
  pinned tabs and most visited sites.
- **Save** all open browser windows (button, `S` in the panel, middle-click the
  bar icon, or `omarchy-shell fedoraman.browser-sessions save`).
- **Restore** a whole session or a single window. Restores above a tab threshold
  ask for confirmation.
- **Autosave** on a timer, skipped when nothing changed, keeping the newest N.
- Rename and delete sessions.

## How it works

Browsers have no tab API for the desktop, so `bin/browser-sessions` (Python,
standard library only) reads the session files browsers write for crash
recovery:

| Browser          | File                                               |
| ---------------- | -------------------------------------------------- |
| Firefox family   | `<profile>/sessionstore-backups/recovery.jsonlz4`  |
| Chromium family  | `<profile>/Sessions/Session_*`                     |

Only profiles whose browser is currently running are read. These files are
written a few seconds behind the browser, so tab counts can briefly lag.
A window whose tabs cannot be matched yet shows `? tabs`.

Sessions are stored as JSON in `~/.local/share/omarchy-browser-sessions/`
(directory `0700`, files `0600`, since URLs can contain tokens).

## Limitations

- Restore opens new windows with the saved URLs. Page history, form data,
  scroll position, tab groups and pinned state are not restored.
- Internal pages (`about:`, `chrome://newtab`, extension pages) are skipped.
- Private and incognito windows are never written to disk by browsers, so they
  are never saved.
- Previews show the page currently visible in each window, not every tab.

## Install

```sh
git clone https://github.com/Fedora-Man/omarchy-browser-sessions.git ~/Projects/omarchy-browser-sessions
ln -s ~/Projects/omarchy-browser-sessions ~/.config/omarchy/plugins/fedoraman.browser-sessions
omarchy-restart-shell
```

Then add `fedoraman.browser-sessions` to your bar.

## IPC

```sh
omarchy-shell fedoraman.browser-sessions toggle
omarchy-shell fedoraman.browser-sessions save
omarchy-shell fedoraman.browser-sessions summary
```

## License

MIT
