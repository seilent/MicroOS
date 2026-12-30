# MicroOS

MicroOS is a Fedora system for the AYANEO Pocket MICRO 2 handheld and the Lenovo Legion Y700 (2025, TB321FU) tablet.
Both devices get Steam, Android and a Hyprland desktop, and the Pocket MICRO 2 also gets emulators and a music player.
Each device checks for updates every day and keeps the previous image to go back to.

[SD card images for the Pocket MICRO 2](https://github.com/seilent/MicroOS/actions/workflows/image.yml)
[Pocket MICRO 2 image](https://github.com/users/seilent/packages/container/package/microos)
[Legion Y700 image](https://github.com/users/seilent/packages/container/package/microos-y700)

## Sessions

| Session | What runs | Pocket MICRO 2 | Legion Y700 |
|---|---|---|---|
| Steam OS | Steam | yes | yes |
| Micro EMU | ES-DE and RetroArch | yes | no |
| Micro DAP | a music player | yes | no |
| Desktop | Hyprland | with the MicroSET launcher and a Flathub store | with illogical-impulse |
| Android | LineageOS 20 in Waydroid | yes, not tested on the Pocket MICRO 2 yet | yes |

The session a device starts in: MicroSET > system > BOOT INTO.

### Android

The Android images download on first boot and need 20 GiB free. Until the download is done, the session menu shows
Android as `NOT INSTALLED, A TO INSTALL`, or `not installed, select to install` in the Y700 desktop menu. Picking
Android there starts the download.

Google Play: MicroSET > android > INSTALL GOOGLE PLAY (MindTheGapps 13).

### The Y700 Desktop

The desktop config lives in `~/.config/hypr`, `~/.config/quickshell/ii` and `~/.config/matugen`. An update replaces
only the files you have not changed.

## Switching Sessions

| Action | Pocket MICRO 2 | Legion Y700 |
|---|---|---|
| Session menu | Guide button held 1 s, in every session but Recovery and the desktop | Power double tap on the desktop, or `SWITCH SESSION` in the MicroSET overlay |
| MicroSET overlay | RC, in Steam OS, Micro EMU, Micro DAP and Android | Power double tap, in Steam OS and Android |
| Steam OS to the desktop | `Switch to Desktop` in Steam's power menu | `Switch to Desktop` in Steam's power menu |
| The desktop to Steam OS | Guide button held 1 s: the BOOT INTO session, or Steam OS when BOOT INTO is the desktop | `Steam OS` in the desktop's session menu |
| Steam OS for one boot | Start or Select held while the device boots | no |
| Sleep | Power tap. In Micro DAP, a power tap turns the screen off and on | Power tap |
| Power held 1 s | Steam's power menu in Steam OS, the session menu in Android, the power page on the desktop, the Micro DAP power menu in Micro DAP | Steam's power menu in Steam OS |

## Updates

Each device follows the `testing` channel by default, built from `main`. Steam's own update check always finds nothing.

### Pocket MICRO 2

The Pocket MICRO 2 checks the channel every day. An update is staged from MicroSET > updates (the `IMAGE` and
`SYSTEM UPDATE` rows) or with `sudo microos-update`, and the next reboot applies the update. The boot image of the next
deployment is written at shutdown, so an update needs a clean shutdown or reboot.

### Legion Y700

The Y700 checks the channel every day and after each boot. A new update is written to `boot_b`, and the next reboot
applies the update. An update waits for `sudo microos-update` instead when:

- the update changes the kernel, the initramfs, the boot image or a user or group ID
- the update rolled back once
- two rollbacks came in a row

Below 30% battery and unplugged, `boot_b` is written on the next run above 30% or on the charger.
`sudo touch /var/lib/microos/update-pause` holds the automatic update for 24 h.

The channel is set in `/var/lib/microos/update-channel` with `sudo`: `testing` by default, or `branch-<name>` for a
branch. A new channel applies at the next `sudo microos-update`.

## Recovery

### Pocket MICRO 2

A session that does not start opens Recovery:

- `TRY <SESSION> AGAIN`
- `STEAM OS`
- `BOOT THE PREVIOUS IMAGE`, with A held 1 s
- `STOCK GPU CLOCKS`, while a GPU undervolt is set
- `POWER OFF`

An update with no confirmed boot rolls back once by itself when Recovery fails too. Over SSH, `sudo bootc rollback`
and a clean reboot go back one image.

### Legion Y700

An update with no confirmed boot after three starts is replaced on `boot_b` by the last confirmed image. For a
confirmed image that is broken:

1. Run `sudo /usr/libexec/microos/microos-bootimg-update --tree / --status`.
2. When `boot_b` is not the `running` image, an update is waiting. Reboot to apply the update.
3. Otherwise run the same command with `--restore-prev` in place of `--status`, then reboot.

If the tablet lands in fastboot, run `fastboot set_active b` and `fastboot reboot` from a computer.

## Install

### Pocket MICRO 2

Every build of `main` publishes `ghcr.io/seilent/microos:testing` and an SD card image,
`microos-testing-<sha>.img.gz`. Branches that build the Pocket MICRO 2 publish `ghcr.io/seilent/microos:dev-<sha>` and
`microos-dev-<sha>.img.gz`. The SD card images stay on the workflow run for 7 days.

The Pocket MICRO 2 boots MicroOS from `\KERNEL` on the ESP, which the stock ABL does not do and the ROCKNIX ABL does.

1. Unpack `microos-*.img.gz` and write the image to a microSD card.
2. On a Pocket MICRO 2 still on stock Android, copy the card's `rocknix_abl/SM8250/` to Android's internal storage.
   From a root shell there, run `sh backup_abl.sh`, then `sh flash_abl.sh`. `rocknix_abl/README` on the card has the
   details.
3. Boot with the card in.

MicroOS ships ROCKNIX ABL v1.2 with writes off and never writes the ABL. `sudo /usr/libexec/microos/microos-abl status`
shows both slots and `writes off`, with the verdict `current` when both slots hold v1.2.

On the first boot, MicroOS imports these files from `microos/` on the card's `MICROOS` partition, then shreds the files:

- `*.nmconnection`: Wi-Fi and other NetworkManager connections
- `authorized_keys`: the SSH keys of the `micro` user
- `password`: the password of `micro`, which `sudo` needs

SSH takes `micro` with a key and starts once `/var/home/micro/.ssh/authorized_keys` exists.

To format a microSD card in Settings > Storage, release A after the `Format` confirm, then hold A for 1 s within 15 s.
A MicroOS card formats the same way, except the card the device is running from.

### Legion Y700

MicroOS boots from slot b and leaves Android on slot a. Every build of `main` publishes
`ghcr.io/seilent/microos-y700:testing`. Branches that build the Y700 publish `ghcr.io/seilent/microos-y700:dev-<sha>`,
and every `y700-*` branch builds the Y700. When a `y700-*` branch builds green, `branch-<name>` moves to the head of
that branch.

There is no public install path for the Y700 yet. I install MicroOS on mine by hand, with
`build/y700-install-images.sh`. The script builds the install images from a signed image, runs podman through
`sudo -n` and needs cosign. Options:

- `--image <repo>@sha256:<digest>`
- `--channel <tag>`: the tag the first deployment follows, `testing` by default. The tablet updates by itself only
  while `/var/lib/microos/update-channel` names the same tag
- `--vendor-fw <vendor-firmware.tar>` with a `SHA256SUMS` file beside the tar, `--non-hlos <NON-HLOS.bin>` and
  `--btfm <BTFM.bin>`: the tablet's own firmware
- `--authorized-keys <file>`, and optionally `--wifi <name>.nmconnection` (mode 600)
- `--panel boe|csot`: the display panel, `boe` by default. The ABL names the panel in `msm_drm.dsi_display0=` on the
  kernel command line (`_boe_` or `_csot_`)
- `--dev-sudo`: `sudo` without a password for `micro`
- `--deployment <checksum>.0`: boot images only, for that deployment of the image on the tablet. Only a deployment with
  serial 0 can be built. `--vendor-fw`, `--non-hlos` and `--btfm` are not needed, and `--wifi`, `--wlan-board`, `--tplg`
  and `--dev-sudo` are refused. `--bootimg stub7f`, the default, builds `boot-stub7f.img`, with the kernel, initramfs
  and stub an update writes to `boot_b`. The image is the running one only when its id in `bootimg.ids` starts with the
  tablet's `microos.id`. With `--kround <round>` the images are for test boots
- `--bootlink /ostree/boot.<0|1>/default/<boot checksum>/0`: boot link for the `--deployment` images, copied from
  `ostree=` in the tablet's `/proc/cmdline`. Default: `boot.1`, the link in a new sysroot. An update can move the tablet
  to `boot.0`, and an image with the other link has another id
- `--work <dir>` with 48 GiB free, and an empty `--out <dir>`

In a full build, the boot image for `boot_b` is `boot.img`, or `boot-csot.img` with `--panel csot`. The image's
`bootimg.conf` names no CSOT boot DTB (`MICROOS_DTB_CSOT`), so a `--panel csot` build stops before `boot-csot.img`.

The install images put the `--authorized-keys` file and the `--wifi` connection in `microos/` on `microos_efi`. MicroOS
imports and shreds both files on the first boot, and SSH starts as on the Pocket MICRO 2. The Y700 takes no `password`
file, so `sudo` needs `--dev-sudo`.

## Development

The images are built on `registry.fedoraproject.org/fedora-bootc:44`. Files both devices ship are at the root of this
repository, and the rest are in `devices/<device>/`.

CI builds both devices from `main` and on a manual run. A branch builds only the devices that the branch's changes since
`main` touch, as `build/ci-devices.sh` reads the changes:

- a change in `devices/<device>/`, the device's kernel or the device's packages builds that device
- a change to `device.env`, a new file at a path the other device or `build/` names, or any other change builds both
- a branch with no changes builds both

## Support

- Supported devices: AYANEO Pocket MICRO 2, Lenovo Legion Y700 (2025, TB321FU)
- License: GPL-2.0-or-later, in [LICENSE](LICENSE)
- [Credits](CREDITS.md): the projects MicroOS builds on, each under that project's own license

MicroOS is not provided or supported by the Fedora Project. Official Fedora is available at
[fedoraproject.org](https://fedoraproject.org/). Steam is a trademark of Valve. Android and Google Play are trademarks
of Google LLC. MicroOS is not affiliated with Valve, AYANEO, Lenovo or Google.
