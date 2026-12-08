# Building a Debian Kernel with Patched AMDGPU Driver

Working directly via SYSFS with `/sys/class/drm/card0/device/pp_table` is unstable.

Using the Python utility [upp](https://github.com/sibradzic/upp) to modify PowerPlay tables can cause random GPU freezes and AMDGPU driver crashes:

```
$ upp -p /sys/class/drm/card1/device/pp_table set --write overdrive_table/cap/0=1
...
kernel: amdgpu 0000:03:00.0: amdgpu: SMU: I'm not done with your previous command: SMN_C2PMSG_66:0x00000006 SMN_C2PMSG_82:0x00000000
kernel: amdgpu 0000:03:00.0: amdgpu: Failed to enable requested dpm features!
kernel: amdgpu 0000:03:00.0: amdgpu: Failed to setup smc hw!
kernel: amdgpu 0000:03:00.0: amdgpu: smu reset failed, ret = -62
```

To solve this, there is a patch that loads a custom PowerPlay Table early, while the SMU is initialized:
```
amdgpu 0000:03:00.0: amdgpu: [SMU v11] USING CUSTOM PPTABLE amdgpu/custom_ppt_1002_743f.bin (size=2690): not validated by AMD, may be unstable
amdgpu 0000:03:00.0: amdgpu: SMU is initialized successfully!
```

## Patches

| Patch | Kernel | Format | Status |
|-------|--------|--------|--------|
| [amdgpu_custom_ppt_v7.3.patch](amdgpu_custom_ppt_v7.3.patch) | 7.3.x (Debian Forky) | `-p1` | ✅ current |
| [amdgpu_custom_ppt_v6.12.57.patch](amdgpu_custom_ppt_v6.12.57.patch) | 6.12.x (Debian Trixie), 6.17.x | `-p0` | ⚠️ legacy, see below |

## Supported GPUs

⚠️ The patch affects **only SMU v11** (`smu11/smu_v11_0.c`):
- Navi 1x: RX 5500 / 5600 / 5700 (`navi10_ppt`)
- Navi 2x: RX 6400 – RX 6950 XT (`sienna_cichlid_ppt`)
- Arcturus: Instinct MI100 (`arcturus_ppt`)

Not affected:
- RDNA3 (RX 7000, SMU v13.0.0/13.0.7) and RDNA4 (RX 9000, SMU v14): these load the PowerPlay Table from PMFW, not via the patched code path.
- The legacy 6.12 patch also hooks `smu_v13_0_setup_pptable()`, but that function is used only by Aldebaran (Instinct MI200). This hook was dropped in the 7.3 patch.

## Patch Behavior (7.3)

On SMU initialization the driver looks in `/lib/firmware/amdgpu/` for a custom PowerPlay Table, from the most specific name to the generic one:

1. `custom_ppt_<vid>_<did>_rev<rev>_sub<svid>_<sdid>.bin`: one specific board
2. `custom_ppt_<vid>_<did>.bin`: any board with this GPU (fallback)

See [naming convention](../ppt/README.md#custom-powerplay-table-naming-convention).

- **No file**: the default PowerPlay Table (VBIOS / SMU firmware) is used silently, nothing is printed to dmesg.
- **File found**: the size must match `usStructureSize` from the table header, otherwise the file is rejected with an error and the default table is used:
    ```
    amdgpu 0000:03:00.0: amdgpu: [SMU v11] custom pptable amdgpu/custom_ppt_1002_743f.bin rejected: file size 2000 does not match header, using default
    ```
- **File accepted**: a warning is printed and the kernel is tainted with `TAINT_FIRMWARE_WORKAROUND` (flag `I`, `/proc/sys/kernel/tainted` bit 11), so bug reports clearly show a modified PowerPlay Table.
- The table is loaded **once** per driver load. S3 resume and GPU reset reuse the loaded copy.
- Writing `/sys/class/drm/cardN/device/pp_table` still works and takes precedence over the file until the driver is reloaded.

Debug messages for missing files can be enabled with dynamic debug:
```
echo 'file smu_v11_0.c +p' > /sys/kernel/debug/dynamic_debug/control
```

### Legacy 6.12 patch limitations

`amdgpu_custom_ppt_v6.12.57.patch` is kept for reference only. Known issues:
- leaks the firmware buffer and re-reads the file on every S3 resume / GPU reset;
- overrides tables written via sysfs `pp_table` after `smu_reset`;
- prints `failed to load` warnings when the file is missing;
- no size validation, no taint, VID/PID naming only.

## Steps to Build a Custom Kernel
It is recommended to build a custom kernel to modify and test the `amdgpu` module safely.

Steps 4–6 are automated by [build_kernel.sh](../scripts/build_kernel.sh):
```
scripts/build_kernel.sh /usr/src/linux-7.3.6
```

1. Install Build Dependencies:
    ```
    apt build-dep linux
    ```
2. Download Debian Kernel Sources:
    ```
    cd /usr/src
    apt source linux
    ```
3. Enter Kernel Source Directory located in `/usr/src/linux-7.x.x`:
    ```
    cd /usr/src/linux-7.3.6
    ```
   _(Replace 7.3.6 with your actual kernel version)_
4. Apply patch:
    ```
    patch -p1 < amdgpu_custom_ppt_v7.3.patch
    ```
   - to revert patch: `patch -p1 -R < amdgpu_custom_ppt_v7.3.patch`
   - check first without changes: `patch -p1 --dry-run < amdgpu_custom_ppt_v7.3.patch`
5. Use the configuration of the running kernel:
    ```
    cp /boot/config-$(uname -r) .config
    make olddefconfig
    ```
6. Build the Kernel with Custom Suffix:
    ```
    make -j$(nproc) bindeb-pkg LOCALVERSION=-custom
    ```
7. Install the DEB Packages:
    ```
    cd /usr/src
    dpkg -i linux-headers-7.3.6-custom_*.deb linux-image-7.3.6-custom_*.deb
    ```
8. Reboot
9. Verify the patched driver is active:
    ```
    dmesg | grep -i "custom pptable"
    ```
   Without a custom PowerPlay Table in `/lib/firmware/amdgpu/` nothing is printed: this is expected, the default table is used.

**Next steps:**
- place the Custom PowerPlay Table binary (e.g. `custom_ppt_1002_743f.bin`) into `/lib/firmware/amdgpu/`
- add the Custom PowerPlay Table into initramfs, see [Initramfs hook](#initramfs-hook-add-custom-powerplay-table-into-initramfs)

# Rebuilding Patched AMDGPU Driver
You can rebuild only the amdgpu driver without recompiling the entire kernel.

⚠️ Note: The first time you build with changes, all GPU/DRM modules may be rebuilt.

Subsequent builds that modify only amdgpu will rebuild just this module.

All steps below are automated by [build_modules.sh](../scripts/build_modules.sh) (run as root, the kernel must be built and installed first):
```
scripts/build_modules.sh /usr/src/linux-7.3.6
```
The script also signs the module with the key of the built kernel, so it does not taint the kernel with `module verification failed`.

1. Enter Kernel Source Directory:
    ```
    cd /usr/src/linux-7.3.6
    ```
   _(Replace 7.3.6 with your actual kernel version)_
2. Re-apply Patches:
   - apply: `patch -p1 < amdgpu_custom_ppt_v7.3.patch`
   - revert: `patch -p1 -R < amdgpu_custom_ppt_v7.3.patch`
3. Build Only the Changed `amdgpu` Module:
    ```
    make -j$(nproc) M=drivers/gpu/drm modules
    ```
   `M=drivers/gpu/drm` tells the kernel build system to compile only modules in the `drivers/gpu/drm` directory.
4. Strip the `amdgpu` Module:
    ```
    strip --strip-unneeded drivers/gpu/drm/amd/amdgpu/amdgpu.ko
    ```
   Reduces module size and removes unneeded symbols.
5. Install the New `amdgpu` Module:
    ```
    cp drivers/gpu/drm/amd/amdgpu/amdgpu.ko .
    xz --threads=1 --check=crc32 --lzma2=dict=512KiB amdgpu.ko
    cp amdgpu.ko.xz /lib/modules/7.3.6-custom/kernel/drivers/gpu/drm/amd/amdgpu/
    depmod -a 7.3.6-custom
    ```
   Adjust paths for your kernel version. Compressing with xz is optional but recommended for space efficiency in initramfs.
6. Update Initramfs:
    ```
    update-initramfs -k 7.3.6-custom -u
    ```
   Ensures your new amdgpu driver is included in the initramfs.
7. Reboot to your custom kernel with new `amdgpu` (it's easier than reloading the in-use amdgpu module)

**Tip**: After reboot, check `dmesg | grep amdgpu` to verify the custom driver is loaded correctly.

# Initramfs HOOK: Add Custom PowerPlay Table into Initramfs

`amdgpu` is usually loaded from initramfs, so the Custom PowerPlay Table must be there too. Otherwise the driver silently uses the default table.

Hook script works only with Custom PowerPlay Tables located in `/lib/firmware/amdgpu/` and copies all `custom_ppt_*.bin` files (both naming variants).

1. Place script [custom_firmware_ppt](../scripts/custom_firmware_ppt) into `/etc/initramfs-tools/hooks/`
2. Place **Custom PowerPlay Table** into `/lib/firmware/amdgpu/`
3. Update Initramfs:
    ```
    update-initramfs -k 7.3.6-custom -u
    ```
   Ensures your **Custom PowerPlay Table** is included in the initramfs. Check it with:
    ```
    lsinitramfs /boot/initrd.img-7.3.6-custom | grep custom_ppt
    ```
4. Reboot to your custom kernel and check, that **Custom PowerPlay Table** is loaded and used by SMU:
    ```
    amdgpu 0000:03:00.0: amdgpu: [SMU v11] USING CUSTOM PPTABLE amdgpu/custom_ppt_1002_743f.bin (size=2690): not validated by AMD, may be unstable
    amdgpu 0000:03:00.0: amdgpu: SMU is initialized successfully!
    ```
   The kernel is tainted (`I` flag, bit 11 = `2048`; the value is larger if other taint flags are set):
    ```
    $ cat /proc/sys/kernel/tainted
    2048
    ```
5. Check that **Custom PowerPlay Table** works:
    ```
    $ cat /sys/class/drm/card1/device/pp_od_clk_voltage
    OD_SCLK:
    0: 500Mhz
    1: 500Mhz
    OD_MCLK:
    0: 97Mhz
    1: 1000MHz
    OD_VDDGFX_OFFSET:
    0mV
    OD_RANGE:
    SCLK:     500Mhz       2322Mhz
    MCLK:      97Mhz       1075Mhz
    ```
