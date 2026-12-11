#!/bin/bash
# Build Ubuntu 26.04 GNOME for the 13-inch M4 MacBook Air on Gravity Linux's boot chain.
#
# Run as root on arm64 Debian/Ubuntu (or x86_64 with qemu-user-static + binfmt), with loop
# devices available (a --privileged container is fine). Needs ~40 GB free in $B.
#   build.sh                  everything, results in $OUT (default ./out)
#   build.sh fetch|root|gravity|settings|image|package    one step (each needs the earlier ones)
#
# What it does:
#   fetch     download the pinned gravity-arch GNOME image (Gravity's own boot files, kernel 538)
#   root      bootstrap Ubuntu 26.04 + GNOME with mmdebstrap
#   gravity   turn the Gravity kernel modules, firmware loaders, speaker daemon and M4 Mesa
#             installed in that image into .debs and install them into Ubuntu
#   settings  fstab, services, apt pins, no suspend, first-boot cleanup
#   image     boot.img with an Ubuntu menu entry, Ubuntu logo in m1n1, btrfs root.img
#   package   zip + installer_data.json entry for Gravity's installer
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
B=${B:-$HERE/work} OUT=${OUT:-$HERE/out}
VERSION=${VERSION:-$(date -u +%Y%m%d)}
SUITE=resolute MIRROR=${MIRROR:-http://ports.ubuntu.com/ubuntu-ports}
# The gravity-arch image whose boot files and Gravity packages are reused (kernel 7.3.0-538).
GA_URL=https://github.com/vgs499p/gravity-arch/releases/download/image-20261208/arch-gnome-20261208.zip
GA_SHA256=8b7c4d49c5dd910e48e5bc0d1e7cfabe829656533c1c5b10120b5a74bc50335b
GA=$B/ga R=$B/root
log() { echo; echo "=== $*"; }
die() { echo "build.sh: $*" >&2; exit 1; }
[[ $(id -u) == 0 ]] || die "run as root"

mounts() { # the gravity-arch boot and root images, read-only
	mkdir -p "$GA/mb" "$GA/mr"
	mountpoint -q "$GA/mb" || mount -o loop,ro "$GA/x/boot.img" "$GA/mb"
	mountpoint -q "$GA/mr" || mount -o loop,ro,subvol=root "$GA/x/root.img" "$GA/mr"
}
unmount_all() {
	local m; for m in "$R/dev/pts" "$R/dev" "$R/proc" "$R/sys" "$R/run" "$GA/mb" "$GA/mr" "$B/img/root" "$B/img/boot"; do
		mountpoint -q "$m" 2>/dev/null && umount -l "$m"; done; return 0
}
trap unmount_all EXIT
chroot_mounts() {
	local d; for d in proc sys dev dev/pts run; do mkdir -p "$R/$d"; done
	mountpoint -q "$R/proc" || mount -t proc proc "$R/proc"
	mountpoint -q "$R/sys" || mount -t sysfs sys "$R/sys"
	mountpoint -q "$R/dev" || mount --bind /dev "$R/dev"
	mountpoint -q "$R/dev/pts" || mount -t devpts devpts "$R/dev/pts"
	mountpoint -q "$R/run" || mount -t tmpfs tmpfs "$R/run"
}
in_r() { chroot_mounts; chroot "$R" /usr/bin/env -i HOME=/root LANG=C.UTF-8 DEBIAN_FRONTEND=noninteractive PATH=/usr/sbin:/usr/bin:/sbin:/bin "$@"; }

info() { # facts about the gravity-arch image, written once by fetch
	KV=$(cat "$GA/kv") ROOT_UUID=$(cat "$GA/root_uuid") BOOT_UUID=$(cat "$GA/boot_uuid") ESP_ID=$(cat "$GA/esp_id") ENTRY=$(cat "$GA/entry")
}

fetch() {
	log "gravity-arch image"
	mkdir -p "$GA"
	if [[ ! -e $GA/x/.done ]]; then
		[[ -s $GA/image.zip ]] && echo "$GA_SHA256  $GA/image.zip" | sha256sum -c --quiet 2>/dev/null || curl -fL --retry 3 -o "$GA/image.zip" "$GA_URL"
		echo "$GA_SHA256  $GA/image.zip" | sha256sum -c --quiet || die "the gravity-arch image does not match its pinned checksum"
		rm -rf "$GA/x"; mkdir -p "$GA/x"; (cd "$GA/x" && unzip -q ../image.zip); touch "$GA/x/.done"
	fi
	mounts
	local e; e=$(cd "$GA/mb/loader/entries" && ls *.conf); [[ $(echo "$e" | wc -l) == 1 ]] || die "expected one boot entry, found: $e"
	ENTRY=${e%.conf}; KV=${ENTRY#*-}
	grep -q 'idle=nop arm64.nowfxt appledrm.hdmi_audio=1' "$GA/mb/loader/entries/$e" || die "Gravity changed its kernel options"
	ROOT_UUID=$(grep -oE 'root=UUID=[0-9a-f-]{36}' "$GA/mb/loader/entries/$e" | cut -d= -f3)
	BOOT_UUID=$(grep -oE -m1 '[0-9a-f-]{36}' "$GA/x/esp/EFI/fedora/grub.cfg")
	ESP_ID=$(awk '$2=="/boot/efi"{print $1}' "$GA/mr/etc/fstab" | cut -d= -f2)
	[[ -d $GA/mr/usr/lib/modules/$KV && $(cat "$GA/mr/usr/lib/modules/gravity-current") == "$KV" ]] || die "the image's root has no modules for $KV"
	echo "$KV" > "$GA/kv"; echo "$ROOT_UUID" > "$GA/root_uuid"; echo "$BOOT_UUID" > "$GA/boot_uuid"; echo "$ESP_ID" > "$GA/esp_id"; echo "$ENTRY" > "$GA/entry"
	echo "kernel $KV, root $ROOT_UUID, boot $BOOT_UUID, ESP $ESP_ID"
}

root() {
	[[ -e $R/.bootstrapped ]] && { echo "Ubuntu root already bootstrapped"; return 0; }
	log "Ubuntu 26.04 + GNOME (mmdebstrap)"
	rm -rf "$R"
	# Ubuntu kernels, boot loaders, initramfs-tools and snapd cannot boot or run on this Mac: never install them.
	mmdebstrap --mode=root --arch=arm64 --variant=important --skip=check/empty \
		--components="main restricted universe multiverse" \
		--include="$(paste -sd, "$HERE/packages.txt")" \
		--dpkgopt='path-exclude=/usr/share/doc/*' --dpkgopt='path-include=/usr/share/doc/*/copyright' \
		--aptopt='APT::Install-Recommends "true"' \
		--essential-hook="mkdir -p \"\$1/etc/apt/preferences.d\"; cp '$HERE/overlay/etc/apt/preferences.d/90-ubuntu-gravity' \"\$1/etc/apt/preferences.d/\"" \
		"$SUITE" "$R" \
		"deb $MIRROR $SUITE main restricted universe multiverse" \
		"deb $MIRROR $SUITE-updates main restricted universe multiverse" \
		"deb $MIRROR $SUITE-security main restricted universe multiverse"
	touch "$R/.bootstrapped"
}

# Ubuntu's Mesa only knows the M1/M2 GPU, and probing the M4 GPU with it can hang the Mac.
# gravity-mesa takes the place of these packages (and their files) completely.
UBUNTU_MESA="libegl-mesa0 libglx-mesa0 libgbm1 libgl1-mesa-dri mesa-libgallium mesa-vulkan-drivers"

gravity() {
	info; mounts
	log "Gravity packages from the image (kernel $KV)"
	local P=$B/debs pkg d ver l
	rm -rf "$P"; mkdir -p "$P"
	# gravity-arch's pacman packages, already moved from Fedora's paths to plain /usr/lib.
	for pkg in linux-gravity gravity-platform gravity-boot mesa-gravity; do
		d=$(ls -d "$GA/mr/var/lib/pacman/local/$pkg"-[0-9]*); ver=${d##*/$pkg-}
		mkdir -p "$P/$pkg/DEBIAN"
		awk '/^%FILES%/{f=1;next} /^$/{f=0} f' "$d/files" | grep -v '/$' > "$P/$pkg.list"
		tar -C "$GA/mr" --no-recursion -cf - -T "$P/$pkg.list" | tar -C "$P/$pkg" -xpf -
		echo "${ver//:/.}" | tr '_' '.' > "$P/$pkg.ver"
	done
	# Python module: Ubuntu's system site directory.
	mkdir -p "$P/gravity-platform/usr/lib/python3/dist-packages"
	mv "$P"/gravity-platform/usr/lib/python3.*/site-packages/* "$P/gravity-platform/usr/lib/python3/dist-packages/"
	rm -rf "$P"/gravity-platform/usr/lib/python3.*; find "$P/gravity-platform" -name __pycache__ -prune -exec rm -rf {} +
	# Kernel-install hooks are for Fedora/Arch kernel updates, which do not happen here.
	rm -rf "$P/gravity-platform/usr/lib/dracut"
	# Fedora's compiled-in paths say /usr/lib64; gravity-arch makes that a link to /usr/lib, and so does Ubuntu here.
	[[ -e $R/usr/lib64 && ! -L $R/usr/lib64 ]] && die "Ubuntu has a real /usr/lib64"

	# Which Ubuntu packages already own one of these files? They are declared as replaced.
	(cd "$R/var/lib/dpkg/info" && for l in *.list; do sed "s|\$|	${l%.list}|" "$l"; done) | sed 's/:arm64$//' > "$P/owners.tsv"
	owners() { # pkg -> comma list of Ubuntu packages that own any of its files
		(cd "$P/$1" && find . -path ./DEBIAN -prune -o \( -type f -o -type l \) -print | sed 's/^\.//') |
			awk -F'\t' 'NR==FNR{own[$1]=own[$1] " " $2; next} ($0 in own){print own[$0]}' "$P/owners.tsv" - | tr ' ' '\n' | grep -v '^$' | sort -u | paste -sd, -
	}
	local fw_ver; fw_ver=$(cat "$P/gravity-platform.ver")
	control() { # name version depends replaces provides conflicts description
		cat > "$P/$1/DEBIAN/control" <<-C
			Package: $1
			Version: $2
			Architecture: arm64
			Maintainer: ubuntu-gravity <noreply@localhost>
			Section: misc
			Priority: optional
			${3:+Depends: $3
			}${4:+Replaces: $4
			}${5:+Provides: $5
			}${6:+Conflicts: $6
			}Description: $7
			 Repackaged from Gravity Linux (https://gravitylinux.org) via gravity-arch.
		C
		sed -i '/^$/d' "$P/$1/DEBIAN/control"
	}
	mv "$P/linux-gravity" "$P/gravity-kernel"; mv "$P/linux-gravity.ver" "$P/gravity-kernel.ver"
	mv "$P/mesa-gravity" "$P/gravity-mesa"; mv "$P/mesa-gravity.ver" "$P/gravity-mesa.ver"
	# Fedora's Mesa links the shared libSPIRV-Tools.so, which Ubuntu does not ship (only a static
	# library). Take it from the same image's Arch spirv-tools package (Apache-2.0); it needs only libstdc++.
	cp -a "$GA/mr/usr/lib/libSPIRV-Tools.so" "$P/gravity-mesa/usr/lib/"
	local mv_; mv_=$(cat "$P/gravity-mesa.ver"); mv_=${mv_#*.}   # drop the pacman epoch
	local prov="" p; for p in $UBUNTU_MESA; do prov+="${prov:+, }$p (= 99:${mv_}-gravity)"; done
	control gravity-kernel "$(cat "$P/gravity-kernel.ver")" "kmod" "$(owners gravity-kernel)" "" "" "Gravity Linux kernel modules and device trees for Apple M4 Macs"
	control gravity-platform "$fw_ver" "python3, cpio, pipewire, wireplumber, alsa-ucm-conf, libva2, liblilv-0-0" \
		"$(owners gravity-platform)" "" "" "Gravity hardware support: firmware, speakers, microphones, power, video decoding"
	control gravity-boot "$(cat "$P/gravity-boot.ver")" "gravity-platform" "$(owners gravity-boot)" "" "" "m1n1 and U-Boot as Gravity ships them"
	control gravity-mesa "99:${mv_}-gravity" "libllvm22, libdisplay-info3, libdrm2, libelf1t64, libexpat1, libzstd1, zlib1g, libglvnd0, libegl1, libwayland-client0, libwayland-server0, libx11-6, libx11-xcb1, libxcb1, libxcb-dri3-0, libxcb-present0, libxcb-randr0, libxcb-sync1, libxcb-xfixes0, libxcb-shm0, libxext6, libxshmfence1, libxxf86vm1, libstdc++6, libudev1, libvulkan1" \
		"$(echo $UBUNTU_MESA | tr ' ' ,)" "$prov" "$(echo $UBUNTU_MESA | tr ' ' ,)" "Mesa with Gravity's Apple M4 GPU drivers (built for Fedora 44)"
	# Our own settings package: /usr/lib64 link, ld.so path, boot logs, defaults.
	mkdir -p "$P/ubuntu-gravity/DEBIAN" "$P/ubuntu-gravity/usr"; ln -s lib "$P/ubuntu-gravity/usr/lib64"
	cp -a "$HERE/overlay/." "$P/ubuntu-gravity/"
	control ubuntu-gravity "$VERSION" "gravity-kernel, gravity-platform, gravity-boot, gravity-mesa, btrfs-progs, dosfstools" "" "" "" "Ubuntu on Gravity Linux's M4 boot chain: settings"
	cat > "$P/ubuntu-gravity/DEBIAN/postinst" <<-'S'
		#!/bin/sh
		set -e
		ldconfig
		systemd-sysusers >/dev/null 2>&1 || :
		[ -d /var/lib/beatdropd ] || install -d -m0750 -o beatdropd -g beatdropd /var/lib/beatdropd 2>/dev/null || :
		glib-compile-schemas /usr/share/glib-2.0/schemas 2>/dev/null || :
	S
	chmod 755 "$P/ubuntu-gravity/DEBIAN/postinst"
	mkdir -p "$R/tmp/debs"; rm -f "$R"/tmp/debs/*.deb
	for pkg in gravity-kernel gravity-platform gravity-boot gravity-mesa ubuntu-gravity; do
		find "$P/$pkg" -path "$P/$pkg/DEBIAN" -prune -o -type d -exec chmod 755 {} +
		dpkg-deb --root-owner-group -Zzstd --build "$P/$pkg" "$R/tmp/debs/$pkg.deb" >/dev/null
		grep -E '^(Package|Version|Replaces):' "$P/$pkg/DEBIAN/control" | paste -sd' '
	done
	log "Installing into Ubuntu"
	in_r apt-get install -y --allow-downgrades /tmp/debs/gravity-kernel.deb /tmp/debs/gravity-platform.deb /tmp/debs/gravity-boot.deb /tmp/debs/gravity-mesa.deb /tmp/debs/ubuntu-gravity.deb
	mkdir -p "$OUT/debs"; cp "$R"/tmp/debs/*.deb "$OUT/debs/"; rm -rf "$R/tmp/debs"
	in_r depmod "$KV"
	log "Checking that Gravity's programs and drivers find every library in Ubuntu"
	# Every program and library in the Gravity packages (not kernel modules or firmware).
	in_r bash -c 'bad=0; n=0
	for f in $(dpkg -L gravity-mesa gravity-platform gravity-boot | grep -vE "^/usr/lib/(modules|firmware)/" | sort -u); do
		[ -f "$f" ] && [ ! -L "$f" ] && [ "$(head -c4 "$f" | od -An -c | tr -d " ")" = "177ELF" ] || continue
		case $f in */m1n1/*|*/uboot/*) continue ;; esac   # boot loader images, not Linux programs
		n=$((n+1))
		out=$(ldd -r "$f" 2>&1 | grep -E "not found|undefined symbol" | grep -v lv2_) && { echo "BROKEN $f"; echo "$out"; bad=1; } || :
	done
	echo "$n programs and libraries checked"
	python3 -c "import gravity_firmware" || bad=1; exit $bad'
	# Nothing but Gravity's Mesa may be loaded for the GPU.
	in_r bash -c 'ls /usr/lib/aarch64-linux-gnu/libgallium-* /usr/lib/aarch64-linux-gnu/libEGL_mesa* /usr/lib/aarch64-linux-gnu/libgbm.so* 2>/dev/null' && die "Ubuntu's Mesa is still installed" || :
	in_r ldconfig -p | grep -E 'libgbm.so.1|libEGL_mesa.so.0'
}

settings() {
	info
	log "Settings"
	cat > "$R/etc/fstab" <<-F
		UUID=$ROOT_UUID / btrfs subvol=root,compress=zstd:1,x-systemd.growfs 0 0
		UUID=$ROOT_UUID /home btrfs subvol=home,compress=zstd:1 0 0
		UUID=$BOOT_UUID /boot ext4 defaults 0 2
		UUID=$ESP_ID /boot/efi vfat umask=0077,nofail 0 2
	F
	echo ubuntu-air > "$R/etc/hostname"
	printf '127.0.0.1\tlocalhost\n127.0.1.1\tubuntu-air\n::1\tlocalhost ip6-localhost ip6-loopback\n' > "$R/etc/hosts"
	sed -i 's/^# *\(en_US.UTF-8\)/\1/' "$R/etc/locale.gen"; echo LANG=en_US.UTF-8 > "$R/etc/default/locale"
	in_r bash -e <<-'C'
		locale-gen >/dev/null
		systemctl -q enable NetworkManager bluetooth gravity-logs ubuntu-gravity-snakeoil beatdropd-setup beatdropd-setup-online beatdropd
		systemctl -q enable gdm3 2>/dev/null || systemctl -q enable gdm
		# Ubuntu 26.04 keeps time with chrony; older ones with timesyncd.
		systemctl -q enable chrony 2>/dev/null || systemctl -q enable systemd-timesyncd 2>/dev/null || :
		systemctl -q --global enable beatdropd-pipewire.service
		systemctl -q set-default graphical.target
		# Neither works without Ubuntu's kernel and boot loader.
		systemctl -q mask apport.service unattended-upgrades.service fwupd-refresh.timer 2>/dev/null || :
		install -d -m0750 -o beatdropd -g beatdropd /var/lib/beatdropd
		usermod -L root
		apt-get clean
	C
	# Every computer makes its own keys and ids: none may be in a published image.
	rm -f "$R/etc/ssl/private/ssl-cert-snakeoil.key" "$R/etc/ssl/certs/ssl-cert-snakeoil.pem"   # remade at first boot
	: > "$R/etc/machine-id"; rm -f "$R/var/lib/dbus/machine-id" "$R"/etc/ssh/ssh_host_* "$R/var/lib/systemd/random-seed"
	if grep -rlE "BEGIN .*PRIVATE KEY" "$R/etc" "$R/root" 2>/dev/null | grep -v '^$' ; then die "private keys in the image"; fi
	find "$R/var/log" -type f -delete; rm -rf "$R"/var/lib/apt/lists/* "$R"/tmp/* "$R/.bootstrapped"
	mkdir -p "$R/var/log/journal" "$R/boot" "$R/boot/efi" "$R/usr/lib/firmware/vendor"
	ln -sfn ../run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf"
	touch "$R/.bootstrapped"
	du -sxm "$R" | awk '{print "installed size: " $1 " MiB"}'
}

image() {
	info; mounts
	local Z=$B/zip I=$B/img
	log "Boot files: Gravity's, with an Ubuntu menu entry and logo"
	unmount_all; rm -rf "$Z" "$I"; mkdir -p "$Z" "$I/boot" "$I/root"
	cp -a "$GA/x/esp" "$Z/"; cp --sparse=always "$GA/x/boot.img" "$GA/x/logs.img" "$Z/"
	python3 "$HERE/tools/logo.py" "$B/logo"; cp "$B/logo/os.icns" "$Z/ubuntu.icns"
	python3 "$HERE/tools/m1n1-logo.py" "$B/logo/logo.rgba" "$Z/esp/m1n1/boot.bin"
	mount -o loop "$Z/boot.img" "$I/boot"
	local e=$I/boot/loader/entries/$ENTRY.conf
	sed -i "s/^title .*/title Ubuntu 26.04 ($KV)/; s/^grub_class .*/grub_class ubuntu/" "$e"
	grep -q '^title Ubuntu' "$e" || die "boot entry not renamed"; cat "$e"
	umount "$I/boot"; e2fsck -fn "$Z/boot.img" >/dev/null || die "boot.img is damaged"

	log "Root filesystem (btrfs, same UUID as Gravity's entry expects)"
	local used size; used=$(du -sxm "$R" | cut -f1)
	size=$(( (used * 13 / 10 + 1024) / 16 * 16 ))   # MiB; the installer grows it to the chosen size
	rm -f "$Z/root.img"; truncate -s "${size}M" "$Z/root.img"
	mkfs.btrfs -q -f -U "$ROOT_UUID" -L ubuntu "$Z/root.img"
	mount -o loop,compress=zstd:3 "$Z/root.img" "$I/root"
	btrfs -q subvolume create "$I/root/root"; btrfs -q subvolume create "$I/root/home"
	(cd "$R" && tar --numeric-owner --xattrs --acls -cf - --exclude=./proc/* --exclude=./sys/* --exclude=./dev/* --exclude=./run/* --exclude=./.bootstrapped .) | tar -C "$I/root/root" --numeric-owner --xattrs --acls -xpf -
	btrfs filesystem df "$I/root" | head -3
	umount "$I/root"; btrfs check --readonly "$Z/root.img" >/dev/null 2>&1 || die "root.img failed btrfs check"
	echo "root.img: ${size} MiB"
}

package() {
	info
	local Z=$B/zip
	log "Package"
	mkdir -p "$OUT/os"; rm -f "$OUT/os/ubuntu-gnome-"*.zip
	(cd "$Z" && zip -q -r -6 "$OUT/os/ubuntu-gnome-$VERSION.zip" esp boot.img logs.img root.img ubuntu.icns)
	python3 - "$OUT/os/ubuntu-gnome.json" "$VERSION" "0x$(echo "$ESP_ID" | tr -d - | tr A-F a-f)" "$Z/root.img" <<-'P'
		import json, os, sys
		f, v, esp, root = sys.argv[1:]
		L = lambda name, size, image, **k: {"name": name, "type": "Linux", "size": f"{size}B", "image": image, **k}
		json.dump({"name": f"Ubuntu 26.04 GNOME ({v})", "default_os_name": "Ubuntu", "boot_object": "m1n1.bin", "next_object": "m1n1/boot.bin",
		  "package": f"ubuntu-gnome-{v}.zip", "icon": "ubuntu.icns", "supported_fw": ["26.6.2"], "supported_boards": ["j713"], "extras": [],
		  "partitions": [{"name": "EFI", "type": "EFI", "size": "524288000B", "format": "fat", "volume_id": esp, "copy_firmware": True, "copy_installer_data": True, "source": "esp"},
		    L("Boot", 1 << 30, "boot.img"), L("Logs", 256 << 20, "logs.img"), L("Root", os.path.getsize(root), "root.img", expand=True)]}, open(f, "w"), indent=1)
	P
	(cd "$OUT/os" && sha256sum "ubuntu-gnome-$VERSION.zip" > "ubuntu-gnome-$VERSION.zip.sha256")
	ls -lh "$OUT/os"
}

case ${1:-all} in
	fetch) fetch ;; root) root ;; gravity) gravity ;; settings) settings ;; image) image ;; package) package ;;
	all) fetch; root; gravity; settings; image; package ;;
	*) die "usage: build.sh [all|fetch|root|gravity|settings|image|package]" ;;
esac
