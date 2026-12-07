# MicroOS

Bootc images for the AYANEO Pocket MICRO 2 and the Lenovo Legion Y700 (2025, TB321FU), built on Fedora
(`registry.fedoraproject.org/fedora-bootc:44`). Files both devices ship are at the root, the rest are in
`devices/<device>/`.

## Pocket MICRO 2

Sessions: Steam OS, Micro EMU (ES-DE and RetroArch), Micro DAP (music player), Desktop (Hyprland, with the MicroSET
launcher and a Flathub store) and Android.

### Install

CI builds the `testing` channel, `ghcr.io/seilent/microos:testing`, from `main`, and `ghcr.io/seilent/microos:dev-<sha>`
from other branches that build the PM2. Each build has an SD card image, `microos-testing-<sha>.img.gz` or
`microos-dev-<sha>.img.gz`, as a workflow artifact kept 7 days.

The PM2 boots MicroOS from `\KERNEL` on the ESP. The stock ABL does not boot it, and the ROCKNIX ABL does.

1. Unpack `microos-*.img.gz` and write the image to a microSD card.
2. On a PM2 still in stock Android, copy the card's `rocknix_abl/SM8250/` to Android internal storage, then run
   `sh backup_abl.sh` and `sh flash_abl.sh` there from a root shell. `rocknix_abl/README` on the card has the details.
3. Boot with the card in. The PM2 boots MicroOS from it.

MicroOS ships ROCKNIX ABL v1.2 with writes off and never writes the ABL. `sudo /usr/libexec/microos/microos-abl status`
shows both slots, `writes off` and a verdict (`current` when both slots hold v1.2). `sudo` needs the `password` file at
boot. The update and recovery steps below use it.

### First Boot

At boot, the files in `microos/` on the ESP (the card's FAT partition `MICROOS`) are imported, then shredded:
`*.nmconnection` (NetworkManager connections), `authorized_keys` (the SSH keys of `micro`) and `password` (the password
of `micro`). SSH takes `micro` with a key, and starts at boot once `/var/home/micro/.ssh/authorized_keys` exists.

### Sessions and Keys

- Boot into: MicroSET > system > BOOT INTO
- Steam OS to Desktop: `Switch to Desktop` in Steam's power menu
- The pad's guide button held 1 s: the session menu, in every session but Recovery and Desktop. On the desktop it goes
  back to the Boot into session, or to Steam OS when that is the desktop
- Start or Select held while it boots: Steam OS for that boot
- RC: the MicroSET overlay in Steam OS, Micro EMU, Micro DAP and Android
- Power tap: sleep, or the screen off and on in Micro DAP
- Power held 1 s: Steam's power menu in Steam OS, the session menu in Android, the power page on the desktop, the
  Micro DAP power menu

### Updates and Recovery

The PM2 checks the `testing` channel daily. `sudo microos-update` stages the update, and the next reboot applies it.
MicroSET > updates has the `IMAGE` and `SYSTEM UPDATE` rows. Steam's own update check always finds nothing.

A session that does not start opens Recovery: `TRY <SESSION> AGAIN`, `STEAM OS`, `BOOT THE PREVIOUS IMAGE` (hold A 1 s),
`STOCK GPU CLOCKS` while a GPU undervolt is set, and `POWER OFF`. An update that has not confirmed a boot rolls back
once by itself when Recovery fails too. Over SSH: `sudo bootc rollback`, then reboot. The boot image of the next
deployment is written at shutdown, so updates and rollbacks need a clean shutdown or reboot.

### microSD Format

After the `Format` confirm in Settings > Storage, release A, then hold it for 1 s within 15 s.
A MicroOS card formats the same way, except the one the PM2 is running from.

## Legion Y700

It boots from slot b, next to Android on slot a. Sessions: Steam OS, Android and Desktop (Hyprland with
illogical-impulse). The desktop config is in `~/.config/hypr`, `~/.config/quickshell/ii` and `~/.config/matugen`; an
update replaces only the files you have not changed.

### Install

CI builds the `testing` channel, `ghcr.io/seilent/microos-y700:testing`, from `main`,
`ghcr.io/seilent/microos-y700:dev-<sha>` from other branches that build the Y700 (every `y700-*` branch does), and
moves `branch-<name>` to the head of each `y700-*` branch once its Y700 build is green.

There is no public install path for the Y700 yet. I install it by hand. `build/y700-install-images.sh` builds the
install images from a signed image. It runs podman through `sudo -n` and needs cosign.

- `--image <repo>@sha256:<digest>`
- `--channel <tag>`: the tag the first deployment tracks. The tablet updates by itself only while
  `/var/lib/microos/update-channel` names the same tag, `testing` by default
- The tablet's own firmware: `--vendor-fw <vendor-firmware.tar>` with a `SHA256SUMS` beside it, `--non-hlos
  <NON-HLOS.bin>` and `--btfm <BTFM.bin>`
- `--authorized-keys <file>`, and optionally `--wifi <name>.nmconnection` (mode 600)
- `--panel boe|csot`: the display panel, `boe` by default. The ABL names it in `msm_drm.dsi_display0=` on the kernel
  command line (`_boe_` or `_csot_`)
- `--dev-sudo`: `sudo` without a password for `micro`
- `--work <dir>` with 48 GiB free, and an empty `--out <dir>`

The boot image for `boot_b` is `boot.img`, or `boot-csot.img` with `--panel csot`. The image's `bootimg.conf` names no
CSOT boot DTB (`MICROOS_DTB_CSOT`), so a `--panel csot` build stops before `boot-csot.img`.

### First Boot

The install images put the `--authorized-keys` file and the `--wifi` connection in `microos/` on `microos_efi`. They are
imported at boot, then shredded, and SSH starts as on the PM2. The Y700 takes no `password` file, so `sudo` needs
`--dev-sudo`.

### Sessions and Keys

- Boot into: MicroSET > system > BOOT INTO
- `Switch to Desktop` in Steam's power menu and `Steam OS` in the desktop's session menu switch between them
- Power tap: sleep. Held 1 s in Steam OS: Steam's power menu
- Power double tap: the MicroSET overlay in Steam OS and Android, the session menu on the desktop
- `SWITCH SESSION` in the overlay opens the session menu

### Updates and Recovery

The tablet checks its channel daily and after each boot, pulls the update and writes it to `boot_b`. The next reboot
applies it. An update waits for `sudo microos-update` when it changes the kernel, the initramfs, the boot image or a
user or group ID, when it rolled back once, and after two rollbacks in a row. Under 30% battery and unplugged, `boot_b`
is written on the next run above 30% or plugged in. `sudo touch /var/lib/microos/update-pause` holds the automatic run
for 24 h.

The channel is `/var/lib/microos/update-channel`, written with `sudo`: `testing` (the default) or `branch-<name>`. A
new channel applies at the next `sudo microos-update`.

An update that has not confirmed a boot by its third start is replaced on `boot_b` by the last confirmed image. For a
confirmed image that is broken, run `sudo /usr/libexec/microos/microos-bootimg-update --tree / --status` first. When
`boot_b` is not the `running` image, an update is waiting and a reboot applies it. Otherwise run the same command with
`--restore-prev` in place of `--status`, then reboot. If the tablet lands in fastboot, a computer runs
`fastboot set_active b` and `fastboot reboot`.

## Android

The Android session runs LineageOS 20 in Waydroid. Its images download on first boot and need 20 GiB free. While they
are missing, the session menu shows Android `NOT INSTALLED, A TO INSTALL`, or `not installed, select to install` in the
Y700 desktop menu, and picking it starts the download. Google Play: MicroSET > android > INSTALL GOOGLE PLAY
(MindTheGapps 13).

## Development

CI builds both devices from `main` and on a manual run. Other branches build the devices their changes since `main`
touch (`build/ci-devices.sh`): `devices/<device>/`, the device's kernel and its packages build that device. Anything
else builds both, and so do `device.env`, a new file at a path the other device or `build/` names, and a branch with no
changes.

## License

GPL-2.0-or-later, see [LICENSE](LICENSE). Components taken from other projects keep their own license and are listed
in [CREDITS.md](CREDITS.md).

MicroOS is not provided or supported by the Fedora Project. Official Fedora is available at
[fedoraproject.org](https://fedoraproject.org/). Steam is a trademark of Valve. Android and Google Play are trademarks
of Google LLC. MicroOS is not affiliated with Valve, AYANEO, Lenovo or Google.
