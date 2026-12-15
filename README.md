# Rizoma

A file manager for Linux, built on [Genoma](https://github.com/AkusenArcade/Genoma) and part of the
[Bioma](https://github.com/AkusenArcade/Bioma) ecosystem.

A rhizome is an underground stem that branches, stores reserves and grows a
new shoot from any of its nodes — folders, files and links. Bioma, Genoma,
Rizoma.

Status: it browses, searches, previews, copies, moves, renames, makes folders
and has the trash. See [`docs/plan.md`](docs/plan.md).

On Arch, from the AUR:

```
paru -S rizoma           # or yay
```

Or for this user, from a clone:

```
./install.sh             # for this user; --here runs it from this checkout
rizoma [folder …]        # each in a tab
```

To open folders with it everywhere, turn DEFAULT on in the cell of the button at
the foot's right. DIALOGS, in the same cell, makes it every program's Open and
Save dialog (through xdg-desktop-portal); under Bioma that comes on by itself
at login (`rizoma --portal-auto`) until you switch it off, which is
remembered. `rizoma --portal-off` switches it off from a terminal.

It needs Genoma 0.1.36 or later. Folders on other machines (Windows shares,
SFTP) need `gvfs`, and `gvfs-smb` for the Windows ones.
