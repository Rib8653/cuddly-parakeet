#!/bin/sh
# In macOS: open Gravity Linux's own installer with the Ubuntu image. It asks before it changes the disk.
#   curl -fsSL https://raw.githubusercontent.com/rib8653/cuddly-parakeet/claude/jolly-cerf-hp1qln/ubuntu-gravity/install.sh | sh
if true; then   # so nothing runs if only half of this arrives
	set -eu
	repo=${UBUNTU_GRAVITY_REPO:-rib8653/cuddly-parakeet}
	[ "$(uname -s)" = Darwin ] || { echo "Run this in macOS." >&2; exit 1; }
	[ "$(sysctl -n hw.model)" = Mac16,12 ] || { echo "This Ubuntu image is only for the 13-inch MacBook Air M4 (Mac16,12)." >&2; exit 1; }
	rel="https://github.com/$repo/releases/latest/download"
	# The release names the commit it was built from; m1n1's first stage is taken from that commit.
	ref=$(curl -fsSL "$rel/ref.txt") || { echo "No Ubuntu image has been published yet at github.com/$repo/releases." >&2; exit 1; }
	case $ref in *[!0-9a-f]*|"") echo "Unexpected ref.txt in the release." >&2; exit 1 ;; esac
	export INSTALLER_DATA="$rel/installer_data.json"
	export REPO_BASE="https://raw.githubusercontent.com/$repo/$ref/ubuntu-gravity"   # for boot/m1n1.bin
	for u in "$INSTALLER_DATA" "$REPO_BASE/boot/m1n1.bin.sha256"; do curl -fsSL -o /dev/null "$u" || { echo "Cannot reach $u" >&2; exit 1; }; done
	script=$(curl -fsSL https://install.gravitylinux.org)
	sh -c "$script" gravity-install --update
	exec caffeinate -dis "/Applications/Gravity Installer.app/Contents/Resources/launch.sh" --catalog "$INSTALLER_DATA" --repository "$REPO_BASE" "$@"
fi
