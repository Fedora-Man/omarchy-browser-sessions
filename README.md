# Browser Sessions for Omarchy

A bar widget that shows every open browser window with a live preview and tab
counts, and saves, autosaves and restores browser sessions. Clicking the bar
icon opens a centered Browser Sessions window (Esc or click outside to close).

Works with Firefox, Chromium, Brave, Google Chrome, Vivaldi, Microsoft Edge,
LibreWolf and Zen. Omarchy web apps (Chromium `--app` windows) are listed in
their own group, saved with sessions, and restored as web apps.

## Features

- **Open windows**: live preview of each browser window (including windows on
  other workspaces) with the address of the page it shows, page title,
  workspace and tab count. Click to focus.
- **Tab counts** per window and per browser.
- **Tab search** across every open window: just start typing. Matches title
  and URL; Up/Down to choose, Enter (or click) focuses the window and switches
  to that tab.
- **Duplicate tabs**: the **Duplicates** button (`Ctrl+Shift+D`) lists pages
  open more than once, across all windows or within the same window, or with
  **Same site**, every site with several tabs (grouped by domain, so
  mail.google.com and docs.google.com are one site). Go to any tab, close the
  extra copies of a page (one copy is kept: a pinned one, else the one on
  screen), or close all of a site's tabs. Pinned tabs are never closed.
- **Move tabs between windows**: hover a window and choose **Move tabs to…**,
  then click the target window. Its tabs reopen there and the original window
  closes once the browser has recorded them (a snapshot is saved first, so the
  original can be restored).
- **Open a saved session in an open window**: the arrow button on a session (or
  on one of its windows) adds its tabs to the window you click, instead of
  opening new windows.
- **Closed windows** stay in the grid, grayed, with their last picture, as long
  as a saved session holds them. Click one to restore it from that session;
  hover for a dismiss button. `reopenClosed` over IPC reopens the most recent.
- **Saved sessions** with name, save time, browsers, window and tab counts,
  pinned tabs and most visited sites, in a drawer opened with the **Sessions**
  button (or `Ctrl+L`), so the window grid uses the full width.
- **Save** all open browser windows (button, `Ctrl+S` in the window, middle-click the
  bar icon, or `omarchy-shell fedoraman.browser-sessions save`).
- **Restore** a whole session or a single window. Restores above a tab threshold
  ask for confirmation.
- **Share** a session: **LocalSend** (opens the LocalSend app with the
  session file and a page of links, to send to a nearby device), **Gmail** (a
  new message listing the links), a **USB drive** (copied to a "Browser
  Sessions" folder; the drive is mounted if needed), or **Copy links**.
- **Import** a shared session: **Import a shared session…** in the Sessions
  drawer lists `*.browser-session.json` files in Downloads (where LocalSend
  saves) and on USB drives. Sessions from a computer with other browsers open
  in an installed one.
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
| Chromium web apps | `<profile>/Sessions/Apps_*`                       |

Only profiles whose browser is currently running are read. These files are
written a few seconds behind the browser, so tab counts can briefly lag.
A window whose tabs cannot be matched yet shows `? tabs`.

Sessions are stored as JSON in `~/.local/share/omarchy-browser-sessions/`
(directory `0700`, files `0600`, since URLs can contain tokens), along with
`closed.json` and `thumbs/` (window pictures, kept only for open and closed
windows shown in the grid). Pictures are taken while the Browser Sessions
window is open.

## Limitations

- Switching to a tab uses the browser's own shortcuts (`Ctrl+1`/`Ctrl+9`, or
  `Alt+1`/`Alt+9` in Firefox, then `Ctrl+PageDown`/`Ctrl+PageUp`), since
  browsers offer no API for it. It needs `wtype`. If you moved or opened tabs in
  the last few seconds, before the browser saved them, it can land on a
  neighbouring tab; you get a notification when the result does not match.
  Tabs inside collapsed tab groups may be skipped by the browser.
- Closing duplicates and moving tabs also work through browser shortcuts and
  reopen tabs by URL: moved tabs lose their page history, and the keyboard
  should be left alone while tabs close.
- The Gmail message lists the links (long sessions are cut short); attach the
  session file by hand if the recipient wants to import it. Shared files are
  kept in `exports/` for a day and include every tab's full address, which can
  contain sign-in tokens.
- Restore opens new windows with the saved URLs. Page history, form data,
  scroll position, tab groups and pinned state are not restored.
- Web apps reopen at the URL they were launched with (their home page), not the
  page they were on, so they keep the same app identity for Omarchy launchers
  and keybindings.
- Internal pages (`about:`, `chrome://newtab`, extension pages) are skipped.
- Private and incognito windows are never written to disk by browsers, so they
  are never saved.
- Previews show the page currently visible in each window, not every tab.

## Requirements

- Omarchy with its Quickshell-based shell
- `python3` (standard library only)
- `wtype`, for switching to a tab from search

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
omarchy-shell fedoraman.browser-sessions reopenClosed
omarchy-shell fedoraman.browser-sessions summary
```

## License

MIT
