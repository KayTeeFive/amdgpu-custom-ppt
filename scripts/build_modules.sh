#!/bin/bash
# Rebuild and install only the patched amdgpu module for an already built
# custom kernel (see build_kernel.sh). Run as root.
#
# Usage: build_modules.sh [KERNEL_SRC_DIR] [PATCH]
#   KERNEL_SRC_DIR  default: /usr/src/linux-7.3.6
#   PATCH           default: ../patches/amdgpu_custom_ppt_v7.3.patch
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
KSRC=${1:-/usr/src/linux-7.3.6}
PATCH=$(realpath "${2:-$SCRIPT_DIR/../patches/amdgpu_custom_ppt_v7.3.patch}")

cd "$KSRC"

if [ ! -f include/config/kernel.release ]; then
	echo "Kernel in $KSRC is not built yet, run build_kernel.sh first" >&2
	exit 1
fi
# Release of the built kernel, e.g. 7.3.6-custom
KVER=$(cat include/config/kernel.release)
DEST=/lib/modules/$KVER/kernel/drivers/gpu/drm/amd/amdgpu

if [ ! -d "$DEST" ]; then
	echo "$DEST not found, install the $KVER kernel package first" >&2
	exit 1
fi

if patch -p1 -R -s -f --dry-run < "$PATCH" >/dev/null 2>&1; then
	echo "Patch already applied: $PATCH"
else
	patch -p1 < "$PATCH"
fi

make -j"$(nproc)" M=drivers/gpu/drm modules

KO=drivers/gpu/drm/amd/amdgpu/amdgpu.ko
strip --strip-unneeded "$KO"

# Sign after strip, otherwise the kernel taints with "module verification failed"
if [ -f certs/signing_key.pem ]; then
	HASH=$(sed -n 's/^CONFIG_MODULE_SIG_HASH="\(.*\)"/\1/p' .config)
	scripts/sign-file "${HASH:-sha512}" certs/signing_key.pem certs/signing_key.x509 "$KO"
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cp "$KO" "$TMP/amdgpu.ko"
xz --threads=1 --check=crc32 --lzma2=dict=512KiB "$TMP/amdgpu.ko"
cp "$TMP/amdgpu.ko.xz" "$DEST/"

depmod -a "$KVER"
update-initramfs -k "$KVER" -u

echo "amdgpu installed for $KVER, reboot to use it"
