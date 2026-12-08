#!/bin/sh
# initramfs-tools hook: add Custom PowerPlay Tables to initramfs.
# Install as /etc/initramfs-tools/hooks/amdgpu-custom-ppt (mode 0755).
set -e

PREREQ=""

prereqs() {
    echo "$PREREQ"
}

case "$1" in
    prereqs)
        prereqs
        exit 0
        ;;
esac

. /usr/share/initramfs-tools/hook-functions

for ppt in /lib/firmware/amdgpu/custom_ppt_*.bin; do
    # No custom tables: nothing to do, the default PowerPlay Table is used
    [ -e "$ppt" ] || exit 0
    # copy_file returns 1 if the file is already in initramfs
    copy_file firmware "$ppt" || [ $? -eq 1 ]
done
