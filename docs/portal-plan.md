# Rizoma as the desktop's file chooser — plan

Status: decided 2026-12-12 (§6); being built in the order of §4.

Every program's Open and Save dialog drawn by Rizoma, through the
`xdg-desktop-portal` FileChooser backend. Today the dialog is GTK's
(`xdg-desktop-portal-gtk`): Stroma's `stroma-portals.conf` says `default=gtk`,
niri's, Hyprland's and Umbriel's say the same or `gnome`.

## 1. How a program reaches the chooser

1. The program calls `org.freedesktop.portal.FileChooser.OpenFile` (or
   `SaveFile`, `SaveFiles`) on `xdg-desktop-portal`, with a parent window
   handle (`wayland:<xdg-foreign handle>`, `x11:<xid>` or empty).
2. `xdg-desktop-portal` reads `<desktop>-portals.conf` (`XDG_CURRENT_DESKTOP`)
   and calls the backend named for `org.freedesktop.impl.portal.FileChooser`.
3. The backend shows its window over the parent, waits for the choice and
   answers `(response u, results a{sv})`. `results.uris` carries the
   choice.

A backend is a D-Bus name `org.freedesktop.impl.portal.desktop.<name>`,
declared by `/usr/share/xdg-desktop-portal/portals/<name>.portal`
(`DBusName`, `Interfaces`, `UseIn`), started by D-Bus activation.

## 2. What the backend answers

`org.freedesktop.impl.portal.FileChooser`, version 4:

| Method | Arguments | Options Rizoma must honour |
|---|---|---|
| `OpenFile` | handle o, app_id s, parent_window s, title s, options a{sv} | `accept_label`, `modal`, `multiple`, `directory`, `filters` a(sa(us)), `current_filter`, `choices` a(ssa(ss)s), `current_folder` ay |
| `SaveFile` | same | `accept_label`, `modal`, `filters`, `current_filter`, `choices`, `current_name` s, `current_folder` ay, `current_file` ay |
| `SaveFiles` | same | `accept_label`, `modal`, `choices`, `current_folder` ay, `files` aay |

Results: `uris` as, `choices` a(ss), `current_filter` (sa(us)), `writable`
b (since v4, may be skipped: documents portal only). Response: 0 chosen,
1 cancelled, 2 ended otherwise. The `handle` path carries
`org.freedesktop.impl.portal.Request` with `Close()`, which shuts the dialog
with response 2.

Filters are globs (`0`) or MIME types (`1`). Choices are combo boxes
(a list of pairs) or checkboxes (empty list), drawn under the name field.

## 3. The parts

### 3.1 Genoma

- **Deferred answers in `g.dbus.serve`.** Today `call` must return its answer
  at once (`answer_call`, `crates/genoma-script/src/dbus_serve.rs`). The
  chooser answers minutes later. Proposed: `call` may return
  `g.dbus.later()`, a handle whose `:reply(…)` or `:fail(name, message)`
  sends the answer; the bus thread keeps the call's serial. Reference,
  `api.luau`, CHANGELOG.
- **xdg-foreign, client side.** A window option `parent = "wayland:<handle>"`
  imports the handle with `zxdg_importer_v2` and calls `set_parent_of`
  **before the window's first commit**, so every compositor places it as a
  dialog from the start (Stroma had to wait for GTK, which names its parent
  after; see Stroma `App::hold_for_parent`). `x11:` handles are ignored
  (Genoma is Wayland only).
- **xdg-dialog-v1** (`xdg_wm_dialog_v1`): a window option `dialog = true`
  (and `modal`) marks a parentless chooser as a dialog in any compositor
  that supports it. Both are generic window features, useful to every Genoma
  app.

### 3.2 Stroma

- Already done (2026-12-12, uncommitted): a parent named late is honoured,
  and portal backends' windows (`xdg-desktop-portal-*`) are dialogs even
  without a parent.
- **xdg-dialog-v1** served (Smithay has `xdg::dialog`): a window that says
  it is a dialog floats; modal ones keep the focus off their parent.
  Then Rizoma's chooser needs no name in Stroma, which must stay
  shell- and app-neutral.
- `dist/stroma-portals.conf`: `FileChooser` stays `gtk` in the package; the
  person switches it from Rizoma (§3.3).

### 3.3 Rizoma

- **The backend process.** `rizoma --portal`, started by D-Bus activation
  (`org.freedesktop.impl.portal.desktop.rizoma.service`), owns the name and
  serves `/org/freedesktop/portal/desktop`. Same shape as the FileManager1
  service in `genoma/core/desktop.luau`: one process, one window per request,
  ends a while after the last window closes.
- **The chooser window.** Rizoma's own views (grid and list, places,
  path steps, search, preview) with picker chrome instead of tabs:
  - a bottom bar: the name field (Save), the filter dropdown, the choices,
    Cancel and the accept button (`accept_label`, else Open / Save / Select);
  - double-click or Enter on a file chooses it; on a folder enters it;
    `directory` mode accepts the folder shown or selected;
  - `multiple`: the normal selection; the accept button counts it;
  - Save over an existing file asks to replace it (kit dialog);
  - opened at `current_folder`, else the last folder used by that `app_id`
    (kept in Rizoma's state), else home;
  - its size and place remembered per app_id, like GTK's.
- **Settings → "Rizoma opens and saves for every program"**: writes, per
  compositor, `~/.config/xdg-desktop-portal/<desktop>-portals.conf` with
  `org.freedesktop.impl.portal.FileChooser=rizoma` on top of the desktop's
  existing lines (Stroma, niri, Hyprland, Umbriel: the three compositors
  are peers), and puts them back when switched off. The setting shows where it
  is in force, like the default file manager row.
- **Packaging:** `rizoma.portal` (`UseIn=Stroma;niri;Hyprland;Umbriel`),
  the D-Bus service file, both in the PKGBUILD's `package()`.

### 3.4 Bioma

Nothing to change: `services/picker.luau` asks the portal, so it gets Rizoma
when Rizoma is chosen. Check that a chooser opened from a layer surface (no
parent) is centred on the active monitor.

## 4. Order

1. Genoma: deferred D-Bus answers, xdg-foreign import, xdg-dialog. Test each
   headless (a scratch client: import, set parent before commit; Stroma
   headless reports `floating` and parent).
2. Stroma: xdg-dialog-v1. Headless test like `a_dialog_is_racked_beside_its_window`.
3. Rizoma: `--portal` with `OpenFile` only, one folder view, the accept bar.
   Tested in an isolated portal (private `dbus-run-session` with
   `xdg-desktop-portal` and `XDG_CURRENT_DESKTOP=Stroma`, a headless Stroma
   and a test program calling the portal, the setup used on 2026-12-12 for the
   Figma dialog).
4. `SaveFile`, `SaveFiles`, filters, choices, `directory`, `multiple`.
5. The settings switch and packaging; then a real test from Figma, Zen,
   Telegram, Steam, Bioma.

## 5. Fallbacks

- Rizoma fails to start or crashes mid-request: the portal answers 2 and
  the program shows its error; the person switches back from settings or
  `rizoma --portal-off`, which removes the lines (also callable without a
  display).
- A program that bypasses the portal (GTK's own dialog in-process, Qt
  without `QT_QPA_PLATFORMTHEME=xdgdesktopportal`) keeps its own dialog.
  Electron and Chromium use the portal by default; GTK 4 apps do with
  `GTK_USE_PORTAL=1` or under Flatpak. Whether Bioma's session should set
  `GTK_USE_PORTAL=1` is a question (§6).

## 6. Decided (Akusen, 2026-12-12)

1. The chooser is the full Rizoma browser in picker mode, not the kit's
   `file_picker`.
2. Off until switched on in Rizoma's settings; GTK's dialog stays the
   fallback. Changed 2026-12-14: with Bioma it comes on by itself at
   login (`rizoma --portal-auto`), and stays off once the person switches
   it off.
3. Yes: Bioma's session makes GTK and Qt programs use the portal's chooser
   (GTK 3 `GTK_USE_PORTAL=1`, GTK 4 `GDK_DEBUG=portals`, Qt
   `QT_QPA_PLATFORMTHEME=xdgdesktopportal` unless the person has a platform
   theme of their own), on all compositors.
4. One `rizoma --portal` process serves every request, one window each.
   Refined 2026-12-14 (hybrid): the process keeps one window ready, the
   dialog of one request at a time (shown at once, reset between
   requests); a request that comes while it is somebody's gets a process
   of its own (`rizoma --pick`), whose choice comes back over IPC. The
   process ends five minutes after the last dialog.

## 7. Progress

- 2026-12-14, steps 1–3 done. Genoma 24edbe2 lets `parent` be a function
  (read at each opening). Rizoma branch `portal`: `core/portal.luau` serves
  `OpenFile` (`later = true`), `core/picker.luau` holds the request, the
  shell shows the CANCEL / accept bar, Escape cancels, a file opened is
  chosen, several selected are chosen together. Tested in an isolated
  portal (scratch `inner.sh`): open + accept, cancel (1), two requests at
  once (the second in `--pick`, a folder chosen), double-click, a parent
  handle from two exported windows in turn. `multiple` and `directory`
  already pass through; step 4 is `SaveFile`, filters and choices.
- 2026-12-14, step 4 done. Genoma: `g.directory { kinds }` (globs and MIME
  types; folders always). Rizoma: `SaveFile` (a name field, a folder of
  that name entered, "Replace it?" before a file is written over, a file
  clicked gives its name), `SaveFiles` (a folder, each of the program's
  files in it, asked before any is replaced), filters (a button with the
  filter's name, its menu; the one chosen answered as `current_filter`),
  choices (an OPTIONS menu, lists in place, yes-or-no marked; answered as
  `choices`), the second process answering in JSON. The bar gives the foot
  to a question while one is asked. Tested isolated (scratch `inner3.sh`,
  `inner4.sh`).
- 2026-12-14, step 5. The switch (View → Dialogs, `core/portal.luau`):
  for Stroma, niri, Hyprland and Umbriel it writes the person's
  `<desktop>-portals.conf` as the one in force was, with
  `FileChooser=rizoma;<what served before>` and a `# Rizoma:` line saying
  what it replaced; a file it wrote whole (the person had none) says so in
  its first line and goes when switched off. It writes the D-Bus service
  in `~/.local/share/dbus-1/services` and restarts xdg-desktop-portal.
  Shown only once `/usr/share/xdg-desktop-portal/portals/rizoma.portal` is
  there (xdg-desktop-portal reads backends from /usr/share only; the
  package installs it, `install.sh` prints the sudo line). No `UseIn`: off
  until switched on. `rizoma --portal-off` undoes it without a window.
  Bioma's `scripts/launch` sets GTK_USE_PORTAL, GDK_DEBUG=portals and the
  Qt portal theme (unless the person's own) while Rizoma is the chooser
  of the session's desktop.
- 2026-12-14, Akusen: on by itself with Bioma. `rizoma --portal-auto`
  (no window, ends when done) switches it on in every desktop's file
  where it is not yet, unless `~/.config/rizoma/dialogs-off` is there: the
  person's no, written when the switch is turned off or by
  `rizoma --portal-off`, and taken away when the switch is turned on.
  Bioma runs it once per login (`services/dialogs.luau`), only when the
  launcher knows the option. Tested isolated (headless Stroma, private
  bus, stubbed busctl/systemctl): fresh home, again (nothing done), after
  --portal-off (stays off), over a person's own FileChooser line (kept as
  `# Rizoma: before`, restored byte for byte by --portal-off).
