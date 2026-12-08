#!/bin/bash
# Build Debian kernel packages with the patched amdgpu driver.
#
# Usage: build_kernel.sh [KERNEL_SRC_DIR] [PATCH]
#   KERNEL_SRC_DIR  default: /usr/src/linux-7.3.6 (from "apt source linux")
#   PATCH           default: ../patches/amdgpu_custom_ppt_v7.3.patch
# Env:
#   LOCALVERSION    kernel version suffix, default: -custom
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
KSRC=${1:-/usr/src/linux-7.3.6}
PATCH=$(realpath "${2:-$SCRIPT_DIR/../patches/amdgpu_custom_ppt_v7.3.patch}")
LOCALVERSION=${LOCALVERSION:--custom}

cd "$KSRC"

if patch -p1 -R -s -f --dry-run < "$PATCH" >/dev/null 2>&1; then
	echo "Patch already applied: $PATCH"
else
	patch -p1 < "$PATCH"
fi

if [ ! -f .config ]; then
	cp "/boot/config-$(uname -r)" .config
	make olddefconfig
fi

make -j"$(nproc)" bindeb-pkg LOCALVERSION="$LOCALVERSION"

echo "Packages are in $(dirname "$KSRC"):"
ls -1 "$(dirname "$KSRC")"/linux-*"$LOCALVERSION"*.deb
