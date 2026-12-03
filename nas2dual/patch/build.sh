#!/usr/bin/env bash
# Build OpenWrt 25.12 for the ipTIME NAS2dual (Ubuntu 22.04/24.04, WSL2, or GitHub Actions)
# Usage: bash build.sh [OpenWrt tag]   (default v25.12.6)
#   WORKDIR=~/owrt-nas2dual   where the source tree goes (on WSL, NOT under /mnt/c)
#   SKIP_DEPS=1               skip apt install
set -euo pipefail

TAG="${1:-v25.12.6}"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORKDIR="${WORKDIR:-$HOME/owrt-nas2dual}"

# On WSL, Windows PATH entries (spaces, parentheses) break the build
PATH=$(echo "$PATH" | tr : '\n' | grep -v '^/mnt/' | paste -sd:)

case "$WORKDIR" in /mnt/*) echo "WORKDIR must be on the Linux file system, not under /mnt" >&2; exit 1;; esac

if [ -z "${SKIP_DEPS:-}" ]; then
	sudo apt-get update
	sudo apt-get install -y build-essential clang flex bison g++ gawk gcc-multilib g++-multilib \
		gettext git libncurses-dev libssl-dev python3-setuptools python3-dev rsync swig unzip \
		zlib1g-dev file wget zstd
fi

if [ ! -d "$WORKDIR/.git" ]; then
	git clone --branch "$TAG" --depth 1 https://github.com/openwrt/openwrt.git "$WORKDIR"
fi
cd "$WORKDIR"
[ "$(git describe --tags --exact-match 2>/dev/null)" = "$TAG" ] || { echo "$WORKDIR is not $TAG - delete it or use a different WORKDIR" >&2; exit 1; }

T=target/linux/mvebu

# 1) DTS
cp "$HERE/armada-385-nas2dual.dts" $T/files/arch/arm/boot/dts/marvell/

# 2) Image device definition: reuse the NAS1dual one, but write "nas2dual" as the header model.
#    The stock web UI rejects any other model name. iptime-naspkg only knows nas1/nas1dual,
#    so add nas2dual to its table (same board type; the checksum depends only on the name length).
mkdir -p tools/firmware-utils/patches
cat > tools/firmware-utils/patches/900-iptime-naspkg-nas2dual.patch <<'EOF'
--- a/src/iptime-naspkg.c
+++ b/src/iptime-naspkg.c
@@ -81,6 +81,7 @@
 struct board_info boards[] = {
 	{ .model = "nas1", .type = BOARD_KIRKWOOD },
 	{ .model = "nas1dual", .type = BOARD_ARMADA380 },
+	{ .model = "nas2dual", .type = BOARD_ARMADA380 },
 	{ /* sentinel */ }
 };
EOF
if ! grep -q 'Device/iptime_nas2dual' $T/image/cortexa9.mk; then
	awk '{ print } /^TARGET_DEVICES \+= iptime_nas1dual$/ {
		print ""
		print "define Device/iptime_nas2dual"
		print "  $(Device/iptime_nas1dual)"
		print "  DEVICE_MODEL := NAS2dual"
		print "  KERNEL := kernel-bin | append-dtb | iptime-naspkg nas2dual"
		print "  SUPPORTED_DEVICES += iptime,nas1dual"
		print "endef"
		print "TARGET_DEVICES += iptime_nas2dual"
	}' $T/image/cortexa9.mk > /tmp/cortexa9.mk && mv /tmp/cortexa9.mk $T/image/cortexa9.mk
fi

# 3) Board name: same network and upgrade handling as NAS1dual
for f in $T/cortexa9/base-files/etc/board.d/02_network $T/cortexa9/base-files/lib/upgrade/platform.sh; do
	grep -q 'iptime,nas2dual' "$f" || sed -i 's/^\tiptime,nas1dual)$/\tiptime,nas1dual|iptime,nas2dual)/' "$f"
	grep -q 'iptime,nas2dual' "$f" || { echo "patch failed: $f" >&2; exit 1; }
done

# 4) feeds + config
./scripts/feeds update -a
./scripts/feeds install -a
cp "$HERE/config.seed" .config
# ccache lives outside the tree when CCACHE_DIR is set (GitHub cache); otherwise in ./.ccache
[ -z "${CCACHE_DIR:-}" ] || echo "CONFIG_CCACHE_DIR=\"$CCACHE_DIR\"" >> .config
make defconfig
# every =y in the seed must survive defconfig, and every "is not set" must stay out of the image
for l in $(grep -E '^CONFIG_[A-Za-z0-9_-]+=y$' "$HERE/config.seed"); do
	grep -qx "$l" .config || { echo "not applied: $l" >&2; exit 1; }
done
for s in $(sed -n 's/^# \(CONFIG_[A-Za-z0-9_-]*\) is not set$/\1/p' "$HERE/config.seed"); do
	! grep -q "^$s=y" .config || { echo "still selected (another package depends on it): $s" >&2; exit 1; }
done

# 5) build
make -j"$(nproc)" download
make -j"$(nproc)" || make -j1 V=s

OUT=bin/targets/mvebu/cortexa9
for f in $OUT/*nas2dual-initramfs-kernel.bin $OUT/*nas2dual-squashfs-sysupgrade.bin; do
	[ "$(head -c 8 "$f")" = nas2dual ] || { echo "header model is not nas2dual: $f" >&2; exit 1; }
done
echo
echo "== Done =="
ls -lh $OUT/*nas2dual*
echo "kmod repo: $WORKDIR/$OUT/packages (packages.adb)"
