# Browser Sessions for Omarchy

A bar widget for every open browser window: live previews, tab counts, tab
search, duplicate cleanup, and sessions you can save, autosave, restore and
share. Click the bar icon to open the Browser Sessions window (Esc or a click
outside closes it).

Works with Firefox, Chromium, Brave, Google Chrome, Vivaldi, Microsoft Edge,
LibreWolf and Zen. Omarchy web apps (Chromium `--app` windows) are listed in
their own group, saved with sessions, and restored as web apps.

## Features

### See your windows

- **Live previews** of every browser window, including windows on other
  workspaces and monitors, grouped by browser with web apps last. Each card
  shows the page address, a tab count badge, the page title and the workspace,
  numbered the way the bar numbers it (a second monitor's workspace reads
  "Workspace 6 · monitor 2"). The window that was last active is marked.
- **Hover** a preview to see it larger, with its full address. The larger
  preview stays open while the pointer is on it and ignores the cards beneath
  it; click it to go to the window, or use its **Go to window**, **Move
  tabs…** and **Remove** buttons (**Restore** for a closed window).
- **Click** a window to focus it.
- **Remove** a window with the × button on its card (or in the larger
  preview). It asks first; once confirmed, the window is saved as its own
  session ("Removed “…”") and then closed, so it can be restored from the
  Sessions drawer.
- Windows with no pages left are not shown.
- **Closed windows** stay in the grid, grayed, with their last picture, as long
  as a saved session holds them. Click one to reopen it from that session, or
  hover for a button to dismiss it.

### Find and clean up tabs

- **Tab search** across every open window: just start typing. It matches titles
  and addresses; Up/Down choose, Enter (or a click) focuses the window and
  switches to that tab.
- **Duplicates** (`Ctrl+Shift+D`) lists:
  - **All windows**: the same page open more than once anywhere,
  - **Same window**: the same page open twice in one window,
  - **Same site**: every site with several tabs, grouped by domain
    (`mail.google.com` and `docs.google.com` are one site).

  Go to any tab, close the extra copies of a page or of all pages (one copy is
  kept: a pinned one, else the one on screen), or close all of a site's tabs.
  Pinned tabs are never closed. A notification shows the progress
  ("5 of 12") while tabs close, then the result.

### Rearrange windows

- **Move tabs**: click the arrow button on a window's card (or right-click the
  card), then click the target window. The tabs reopen there, and the original
  window closes once the browser has recorded them, leaving no grayed card
  behind. A snapshot is saved first, so the original can be restored from the
  Sessions drawer.
- **Open in a window**: the arrow button on a saved session (or on one of its
  windows) adds its tabs to the open window you click, instead of opening new
  windows.

### Save and restore

- **Save** all open browser windows with **Save session**, `Ctrl+S`, a
  middle-click on the bar icon, or `omarchy-shell fedoraman.browser-sessions save`.
- **Saved sessions** live in a drawer (**Sessions** or `Ctrl+L`): name, age,
  tab, window and web app counts, browsers and most visited sites.
- **Restore** a whole session or a single window. Restores above a tab
  threshold ask first (each web app counts as a tab). One restore opens at
  most 60 windows and 2000 tabs; shared sessions above that are not imported.
  Each restored window goes back to the workspace it was saved from, without
  switching you there (shared sessions open on the current workspace).
- **Autosave** on a timer, skipped when nothing changed, keeping the newest N.
- Rename and delete sessions.

### Share and import

- **Share** a session from its share button:
  - **LocalSend** opens the LocalSend app with the session file and a page of
    links selected; pick a nearby device there.
  - **Gmail** opens a new message listing the pages' titles and sites, and
    shows the session files in the file manager to attach. Full addresses are
    never put in the message link, since they can contain sign-in tokens.
  - **USB** copies both files to a "Browser Sessions" folder on the drive
    (mounting it if needed). One button appears per plugged-in drive.
  - **Copy links** puts the list of links on the clipboard.
- **Import** a session someone shared: **Import a shared session…** in the
  Sessions drawer lists `*.browser-session.json` files in Downloads (where
  LocalSend saves) and on USB drives. Imported sessions get a "shared" badge.
  A session from a computer with other browsers opens in one you have.

The session file (`.browser-session.json`) imports into Browser Sessions on
another computer; the page of links (`.html`) opens in any browser, including
on a phone.

## Keyboard

| Key              | Action                                     |
| ---------------- | ------------------------------------------ |
| Type             | Search tabs in all windows                 |
| Up / Down, Enter | Choose a search result, go to that tab     |
| `Ctrl+Shift+D`   | Duplicates                                 |
| `Ctrl+L`         | Saved sessions drawer                      |
| `Ctrl+S`         | Save a session                             |
| `Ctrl+R`         | Refresh                                    |
| Esc              | Cancel, clear the search, close the drawer, then close the window |

## Settings

In the bar widget's settings (or the Sessions drawer for autosave):

| Setting                        | Default |
| ------------------------------ | ------- |
| Autosave sessions              | off     |
| Autosave every (minutes)       | 30      |
| Autosaves to keep              | 10      |
| Confirm restores above (tabs)  | 30      |

## How it works

Browsers have no tab API for the desktop, so `bin/browser-sessions` (Python,
standard library only) reads the session files browsers write for crash
recovery:

| Browser           | File                                               |
| ----------------- | -------------------------------------------------- |
| Firefox family    | `<profile>/sessionstore-backups/recovery.jsonlz4`  |
| Chromium family   | `<profile>/Sessions/Session_*`                     |
| Chromium web apps | `<profile>/Sessions/Apps_*`                        |

Only profiles whose browser is running are read. These files are written a few
seconds behind the browser, so tab counts and addresses can briefly lag; a
window whose tabs cannot be matched yet shows `?` tabs.

Switching to, closing and moving tabs use the browser's own keyboard
shortcuts (sent with `wtype`) and command-line URL opening, since browsers
offer no other way in. Every switch is checked against the window title.

Everything is stored in `~/.local/share/omarchy-browser-sessions/` (directory
`0700`, files `0600`, since URLs can contain sign-in tokens):

| Path           | Contents                                                     |
| -------------- | ------------------------------------------------------------ |
| `*.json`       | Saved sessions                                               |
| `closed.json`  | Closed windows shown grayed in the grid                      |
| `thumbs/`      | Window pictures, kept only for windows shown in the grid     |
| `exports/`     | Files made for sharing, deleted after a day                  |

Pictures are taken while the Browser Sessions window is open.

## Limitations

- Tab switching uses `Ctrl+1`/`Ctrl+9` (`Alt+1`/`Alt+9` in Firefox) and then
  `Ctrl+PageDown`/`Ctrl+PageUp`. If tabs moved in the last few seconds, before
  the browser saved them, it can land on a neighbouring tab; you get a
  notification when the result does not match, and closing duplicates stops
  instead of closing the wrong tab. Tabs inside collapsed tab groups may be
  skipped by the browser. Leave the keyboard alone while tabs close.
- Moved and restored tabs reopen by URL: page history, form data, scroll
  position, tab groups and pinned state are not carried over.
- Web apps reopen at the URL they were launched with (their home page), so
  they keep the same app identity for Omarchy launchers and keybindings.
- Internal pages (`about:`, `chrome://newtab`, extension pages) are skipped.
- Private and incognito windows are never written to disk by browsers, so they
  are never seen or saved.
- The Gmail message lists titles and sites only (long sessions are cut
  short); the links are in the files you attach.
- Shared files include every tab's full address, which can contain sign-in
  tokens; share sessions only with people you trust.
- Previews show the page on screen in each window, not every tab.

## Requirements

- Omarchy with its Quickshell-based shell
- `python3` (standard library only)
- `wtype`, to switch to and close tabs
- Optional, for sharing: LocalSend (`localsend`, or `localsend-cli`),
  `udisksctl` for USB drives, `wl-copy` for copying links. Gmail opens through
  Omarchy's web app launcher.

## Install

```sh
omarchy plugin add https://github.com/Fedora-Man/omarchy-browser-sessions.git --enable
```

This installs the plugin into `~/.config/omarchy/plugins/` and asks where on
the bar to put it.

To update:

```sh
omarchy plugin update fedoraman.browser-sessions
```

## Remove

```sh
omarchy plugin remove fedoraman.browser-sessions
```

This unloads the plugin and deletes its folder (or only the link, if you
linked a clone). Your saved sessions and window pictures stay in
`~/.local/share/omarchy-browser-sessions/`; delete that folder too to remove
everything:

```sh
rm -rf ~/.local/share/omarchy-browser-sessions
```

## IPC

```sh
omarchy-shell fedoraman.browser-sessions toggle        # open or close the window
omarchy-shell fedoraman.browser-sessions save          # save a session now
omarchy-shell fedoraman.browser-sessions reopenClosed  # reopen the last closed window
omarchy-shell fedoraman.browser-sessions summary       # windows, tabs, sessions as JSON
```

`bin/browser-sessions --help` lists the helper's commands (`live`, `save`,
`restore`, `close-tabs`, `move-tabs`, `share`, `import`, ...), all printing
JSON.

## License

MIT
