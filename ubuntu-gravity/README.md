# ubuntu-gravity: Ubuntu 26.04 on the 13-inch M4 MacBook Air, on Gravity Linux's boot chain

**Experimental and not tested on hardware.** For the 13-inch M4 MacBook Air (2025), Mac16,12 / J713, only.

This replaces the earlier [`ubuntu-m4`](../ubuntu-m4) attempt. That kit used the Omarchy-M4-Native
boot chain, and on the Air it reset right after the text boot. This one uses
[Gravity Linux](https://gravitylinux.org)'s boot chain and its M4 drivers, which run a GPU-accelerated
desktop on M4 Macs. Only the operating system on top is Ubuntu.

| Layer | Source |
|---|---|
| m1n1, U-Boot, GRUB, kernel 7.3.0-538, device trees, initramfs | Gravity's, unchanged (taken from the [gravity-arch](https://github.com/vgs499p/gravity-arch) `image-20261208` GNOME image, pinned by SHA-256). Only the menu title and the logo m1n1 shows differ |
| Kernel modules, firmware loader, speaker safety daemon (`beatdropd`), microphones, power, video decoding | Gravity's, repackaged as `.deb` (`gravity-kernel`, `gravity-platform`, `gravity-boot`) |
| GPU drivers | Gravity's M4 Mesa as `gravity-mesa`. It replaces Ubuntu's Mesa entirely: Ubuntu's Asahi driver only knows M1/M2 GPUs, and its probing the M4 GPU was the likely cause of the reset with `ubuntu-m4` |
| Everything else | Ubuntu 26.04 LTS (resolute) with GNOME, from Ubuntu's archive |

Gravity Linux and gravity-arch have not made or endorsed this. Neither have Canonical or Apple.
Gravity's M4 support is an **alpha**: suspend, USB-C displays, Thunderbolt and USB4 don't work, and
shutdown and restart can be flaky. Suspend is switched off here on purpose.

## Install (in macOS)

Back up first (Time Machine): the installer makes macOS's part of the disk smaller. You need
macOS 26.6.2 or newer (Gravity's installer checks). Then, in Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/rib8653/cuddly-parakeet/claude/jolly-cerf-hp1qln/ubuntu-gravity/install.sh | sh
```

This installs Gravity Linux's own installer app and opens it with the Ubuntu image from this
repository's [releases](https://github.com/rib8653/cuddly-parakeet/releases) instead of Gravity's
images. Choose **Ubuntu 26.04 GNOME**, pick how much space to give it, and follow the instructions.
At the end it asks you to approve the new system in Recovery with your macOS password, as Apple
requires.

If an older Linux (Omarchy, or `ubuntu-m4`) is still installed, remove it first in macOS so the
installer has free space. Disk numbers differ on every Mac: run `diskutil list` and delete only that
system's partitions. Ask if unsure.

## First start

Choose **Ubuntu** in the startup picker (hold the power button). GNOME Initial Setup asks for
language, keyboard, Wi-Fi and time zone, and creates your account. The first start also grows the
root filesystem to the space you chose.

`sudo apt upgrade` updates Ubuntu's software. The kernel, boot loader and GPU drivers are
Gravity's and don't change through apt. Ubuntu kernels, GRUB, initramfs-tools and snapd are blocked
because they cannot work on this Mac. Firefox therefore isn't installed as Ubuntu's snap. Install
the `.deb` from Mozilla's APT repository if you want it.

## If it doesn't start

In macOS:

```sh
curl -fsSLO https://raw.githubusercontent.com/rib8653/cuddly-parakeet/claude/jolly-cerf-hp1qln/ubuntu-gravity/read-logs.sh && bash read-logs.sh
```

From the moment Linux can reach the disk, it saves its log to a small partition. `read-logs.sh`
copies that log to your home folder and says how far the start got: m1n1/U-Boot, GRUB, Linux's
initramfs, Ubuntu, or the desktop. Send the `ubuntu-logs-*` folder along with your report.

On a text screen, **Control + Option + F3** gives a login prompt once an account exists.

### Stuck at the logo

m1n1 prints what it's doing if macOS's verbose flag is set. In macOS, run the command below, then start Ubuntu and photograph the screen:

```sh
sudo nvram boot-args="-v $(nvram boot-args 2>/dev/null | cut -f2-)"
```

To undo it, run `sudo nvram boot-args="..."` with the value it had before.

### Back to macOS

Shut down, hold the power button until **Loading startup options**, and choose **Macintosh HD**.

## Building the image

GitHub Actions builds the image on every push that changes this folder
([`.github/workflows/ubuntu-gravity.yml`](../.github/workflows/ubuntu-gravity.yml), native arm64 runner,
about an hour). It publishes it as a release, and `install.sh` uses the newest release.

To build by hand, run as root on arm64 Debian/Ubuntu, or on x86_64 with `qemu-user-static` and
binfmt (much slower). Loop devices must work, and you need about 40 GB free:

```sh
sudo apt install mmdebstrap btrfs-progs e2fsprogs dosfstools zip unzip zstd curl python3 dpkg-dev
sudo ./build.sh            # or one step: fetch | root | gravity | settings | image | package
```

Results go to `out/`: `os/ubuntu-gnome-DATE.zip` (what the installer writes), `os/ubuntu-gnome.json`
(its entry in the installer's catalog) and `debs/` (the Gravity packages for Ubuntu).

What `build.sh` checks: the gravity-arch image matches its pinned SHA-256. The image's kernel
modules match the kernel in its boot partition. Every Gravity driver and program (Mesa's Gallium,
EGL, GBM and Vulkan drivers, the VA-API decoder, `beatdropd`, the LV2 speaker plugin and `liblzfse`)
resolves all its libraries and symbols against Ubuntu 26.04's (`ldd -r`). The Python firmware module
imports. No Ubuntu Mesa is left. The boot partition passes `e2fsck`, and the root passes `btrfs check`.

Not verifiable without the Air: that GNOME starts on Gravity's display and GPU drivers under
Ubuntu, Wi-Fi/Bluetooth/keyboard/trackpad/speakers on Ubuntu, and the installer run itself.

## Files

- `build.sh`: the build (steps above)
- `packages.txt`: Ubuntu packages in the image
- `overlay/`: Ubuntu settings shipped in the `ubuntu-gravity` package (apt pins, no suspend, boot-log saver, zram)
- `boot/m1n1.bin`: m1n1's first stage, Gravity's build as published by gravity-arch (commit `c2e938a`), with the plain orange logo. Gravity's installer downloads it from here
- `install.sh`, `read-logs.sh`: run in macOS
- `tools/`: logo drawing and m1n1 logo replacement

## Licensing

Gravity's binaries keep their upstream licenses (kernel GPL-2.0; Mesa MIT; m1n1 MIT; U-Boot
GPL-2.0). Kernel sources: <https://github.com/GravityLinux/linux>. `gravity-logs`, `read-logs.sh` and
`tools/m1n1-logo.py` are adapted from gravity-arch (MIT).
