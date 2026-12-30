# saqlume on Linux

English · [Русский](README.linux.ru.md)

saqlume watches the coding agents running on your computer — Codex, Claude Code
and agy — and tells you which session is waiting for you. This file is about
installing and running it on Linux. What saqlume does and how its window works
is in [README.md](README.md), which comes in the same archive; its
**Installing** section is about the Mac and does not apply here.

Pre-release, version `0.5.0`.

## What it needs

These are required. Without any of them saqlume does not work:

- KDE Plasma 6 in a Wayland session. Other desktops and X11 sessions are not
  supported.
- An x86_64 computer. There is no build for ARM.
- glibc 2.34 or newer and GTK 3. Every distribution that ships Plasma 6 has
  both.
- systemd with a user manager (`systemctl --user` answers). saqlume's helper
  runs as a user service, and without a user manager it cannot be installed;
  saqlume says so in its window.

These are optional. Without any of them some features say they are not
available:

- `git`, for the Source Control tab and the worktrees.
- `xdg-utils` (`xdg-open`, `xdg-mime`), to open links, files and code editors.
- The KDE desktop portal (`xdg-desktop-portal-kde`), for agent screenshots.
- KWallet, through the Secret Service, to keep the Telegram token.
- `usbmuxd`, to show iPhones and iPads. Without it saqlume does not see them.
- Qt 6 WebEngine (`qt6-qtwebengine` on Fedora, `qt6-webengine` on Arch and
  openSUSE, `libqt6webenginewidgets6` on Debian and Ubuntu), to show HTML files
  in a tab of the window. Without it they open in your browser.

saqlume has been tried on Fedora 45 KDE Plasma Desktop. It is built to run on
any distribution with Plasma 6, but nothing else has been tried yet.

## Installing

No administrator rights are needed: everything goes into your home folder.

1. Download `Saqlume-linux-x86_64.tar.gz` from the
   [latest release](https://github.com/vi-k/saqlume-mirror/releases/latest).
   Every release has an archive of this name: if you still have an earlier one,
   delete it first, or the command below may unpack the old saqlume.
2. In the folder you downloaded it to, unpack the archive into
   `~/Applications`, or another folder of your own:

   ```bash
   mkdir -p ~/Applications
   tar -xzf Saqlume-linux-x86_64.tar.gz -C ~/Applications
   ```

   Do not unpack it into `~/.local/share`, or into `$XDG_DATA_HOME` if you set
   it. saqlume keeps its data, its database and its installed helper in
   `~/.local/share/saqlume` (`$XDG_DATA_HOME/saqlume` then), and the folder
   from the archive is called `saqlume` too: deleting it later would delete
   your data.
3. Run `~/Applications/saqlume/saqlume` once, from Dolphin or a terminal.
   saqlume installs its helper as a user service, `saqlume-helper.service`, and
   puts itself into the applications menu, under Development.
4. From then on, start it from the menu or with KRunner.

The monitoring is done by the helper, not by the window: closing the window
does not stop it. To have the window open when you log in, turn on **Settings →
Open at login**; it shows up in Plasma's **Autostart** settings too.

The window installs the helper again whenever it finds the helper was installed
by another copy of saqlume — after an update, or a move of the folder. Your
data and settings stay. A helper you took off yourself (**Unregister helper**)
it leaves off: the window says «The helper is unregistered» and installs it
only when you press **Register helper**.

## Updating

1. Close saqlume's window.
2. Delete the archive you installed from, if it is still among your downloads,
   and download the new one: they have the same name.
3. Delete the old `~/Applications/saqlume` folder and unpack the new archive in
   its place, as when installing.
4. Start saqlume. It installs its new helper over the old one, unless you took
   the helper off: then **Register helper** does it.

Unpacking the new release into another folder works too: once you start it from
there, the menu entry and the autostart entry follow it. Delete the old folder
afterwards.

## How it differs from the Mac

- **No menu bar icon.** Plasma's panel has no place for it: everything is in
  the window.
- **Only saqlume's own sessions.** On the Mac saqlume sees every agent session
  on the machine. On Linux the panel shows the sessions started in saqlume's
  own consoles; sessions in other terminals are not shown, though they too keep
  the computer awake and can raise an alert.
- **Agent screenshots go through KDE's dialog.** When an agent asks for a
  picture of the screen or of another app's window, Plasma asks you each time
  what to share. A picture of saqlume's own window needs no dialog.
- **A session's request while the window is out of sight** comes as a Plasma
  notification that stays until you answer. It has no buttons: press it, and
  saqlume's window opens with the request. This takes GTK 3.24.41 or newer;
  with an older one the request waits in the window.
- **Keeping awake.** saqlume keeps the computer from sleeping while agents
  work, through Plasma's power management; the screen still turns off. It holds
  a closed lid too, if you turn on **Settings → Stay awake → Hold a closed lid
  too**. It does not hold the lid when Plasma is set to shut down or log out on
  closing it. While the lid is held, neither the sleep key nor the menu puts
  the laptop to sleep. Once saqlume lets the lid go, the laptop does what
  Plasma's power settings say. This has been tried only on a virtual lid, not
  on a real laptop.
- **Emulators have no Show button**: the window cannot raise another program's
  window under Wayland.
- **The keys.** Where README.md says ⌘ with a letter for the window or a
  console, press Ctrl+Shift: a new session is Ctrl+Shift+N, the terminal under
  a conversation Ctrl+Shift+J, and ⌥⌘R is Ctrl+Alt+Shift+R. In a click and in
  the window's pages, as in copying from them, ⌘ is Ctrl.
- **A file manager instead of the Finder.** Where README.md says **Show in
  Finder**, here it is **Show in File Manager**, and the log opens by **Help →
  Show Log in File Manager**.
- **No commands run as saqlume.** An agent cannot ask the window to run a
  command in its name: the call is refused. Permissions of macOS, which that is
  for, do not exist here.
- **While you are away.** Time without input cannot be read here. Instead of it
  you count as away once the system has turned every screen off for idle, as
  Plasma's "Turn off screen" does.
- **No simulators.** iOS simulators and all that needs Xcode are the Mac's.
- **The menu bar sits under the window's title**, and the right panel's tabs
  are Ctrl+Shift+F1 to F7.
- **The folders**, unless your `XDG_…` variables name others. Where README.md
  names `~/Library/Application Support/Saqlume`, here it is
  `~/.local/share/saqlume`, and `~/Library/Caches/com.saqlume.Saqlume.helper`
  is `~/.cache/saqlume`; the log of errors is in
  `~/.local/state/saqlume/window`. The socket to open to a sandbox is
  `/run/user/<your uid>/saqlume/helper.sock`. Claude Code's sandbox cannot open
  one socket on Linux, only all of them: `sandbox.network.allowAllUnixSockets`.

## Removing saqlume

**Settings → Remove saqlume** works as on the Mac (see «Removing saqlume» in
README.md): it takes saqlume's entries out of the agents' hooks, the Telegram
token out of KWallet, the helper's service, the autostart entry and the menu
entry, and moves the data to the Trash if you ask for it. If KWallet is locked
or missing, saqlume says what is left and how to remove it.

A helper you installed with another `XDG_DATA_HOME` than the window's is
removed too: saqlume finds it by its service. Its data folder is named in the
dialog under the window's and goes to the Trash with it. A folder on another
disk than your Trash is not moved: saqlume names it and leaves the window open.

The program folder stays where you put it: delete `~/Applications/saqlume`
yourself.

Some files stay too; delete them if you want nothing left: the window's own
settings (theme, layout) in `~/.config/saqlume`, the logs in
`~/.local/state/saqlume`, the cache in `~/.cache/saqlume` if saqlume made one
(copies of archived tasks, logs of scheduled runs, copies of projects it cloned
for reviews), an empty folder
`~/.cache/org.swift.foundation.URLCache/saqlume-helper`, and in `~/.claude`,
`~/.codex` and `~/.gemini` the copies `*.saqlume-backup-*` saqlume made before
it changed the agents' settings, with `.saqlume-hooks.lock` beside them.
