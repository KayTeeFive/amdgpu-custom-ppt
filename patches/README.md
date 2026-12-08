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

## Supported GPUs

⚠️ The patch affects **only SMU v11** (`smu11/smu_v11_0.c`):
- Navi 1x: RX 5500 / 5600 / 5700 (`navi10_ppt`)
- Navi 2x: RX 6400 – RX 6950 XT (`sienna_cichlid_ppt`)
- Arcturus: Instinct MI100 (`arcturus_ppt`)

Not affected:
- RDNA3 (RX 7000, SMU v13.0.0/13.0.7) and RDNA4 (RX 9000, SMU v14): these load the PowerPlay Table from PMFW, not via the patched code path.

## Patch Behavior (7.3)

The feature is enabled only with the module parameter `amdgpu.custom_pptable=1` (default `0`). Without it the patched driver behaves like a stock one and does not look for any files:
```
amdgpu.custom_pptable=1                       # kernel command line
options amdgpu custom_pptable=1               # /etc/modprobe.d/amdgpu.conf
cat /sys/module/amdgpu/parameters/custom_pptable   # current value (read-only)
```

With the parameter enabled, on SMU initialization the driver looks in `/lib/firmware/amdgpu/` for a custom PowerPlay Table, from the most specific name to the generic one:

1. `custom_ppt_<vid>_<did>_rev<rev>_sub<svid>_<sdid>.bin`: one specific board
2. `custom_ppt_<vid>_<did>.bin`: any board with this GPU (fallback)

See [naming convention](../ppt/README.md#custom-powerplay-table-naming-convention).

- The board specific file is checked first; the fallback is used only if the board specific file is not found.
- **Missing file name**: the kernel firmware loader prints a line for every name that was not found, once per tried variant (`.bin`, `.bin.zst`, `.bin.xz`; the suffix is not shown):
    ```
    amdgpu 0000:06:00.0: firmware: failed to load amdgpu/custom_ppt_1002_743f_revc7_sub1da2_e458.bin (-2)
    amdgpu 0000:06:00.0: firmware: failed to load amdgpu/custom_ppt_1002_743f_revc7_sub1da2_e458.bin (-2)
    amdgpu 0000:06:00.0: firmware: failed to load amdgpu/custom_ppt_1002_743f_revc7_sub1da2_e458.bin (-2)
    amdgpu 0000:06:00.0: [SMU v11] USING CUSTOM PPTABLE amdgpu/custom_ppt_1002_743f.bin (size=2690): not validated by AMD, may be unstable
    ```
  This is expected with `amdgpu.custom_pptable=1`: here the board specific file is missing and the fallback is used. If neither file exists, the same lines are printed for both names and the default PowerPlay Table (VBIOS / SMU firmware) is used. These lines are printed by the firmware loader itself and cannot be suppressed by `firmware_request_nowarn()`. Without the parameter nothing is printed.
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

## Building a Custom Kernel

The build runs as a regular user, `sudo` is needed only for installing packages.
In the examples below the kernel sources are in `~/src/linux-source-7.3`; adjust the version to yours.

### Requirements

- Debian with kernel 7.3.x (Forky / Testing)
- ~20 GB of free disk space; a full build with Debian config takes from 30 minutes to several hours
- Secure Boot disabled (or your own MOK key): a self-built kernel is not signed by Debian and will not boot with Secure Boot enabled
- `deb-src` entries enabled in APT sources (for `apt build-dep`)

### Quick Start

```bash
# 1. Build dependencies
sudo apt build-dep linux

# 2. Kernel sources (Debian package, already patched by Debian)
sudo apt install linux-source-7.3
mkdir -p ~/src && cd ~/src
tar xf /usr/src/linux-source-7.3.tar.xz

# 3. Patch + config + build .deb packages
~/github/amdgpu-custom-ppt/scripts/build_kernel.sh ~/src/linux-source-7.3

# 4. Install
sudo dpkg -i ~/src/linux-image-7.3.6-custom_*.deb ~/src/linux-headers-7.3.6-custom_*.deb

# 5. Custom PowerPlay Table + initramfs hook
sudo install -m 0755 ~/github/amdgpu-custom-ppt/scripts/initramfs-hook-amdgpu-custom-ppt.sh /etc/initramfs-tools/hooks/amdgpu-custom-ppt
sudo cp custom_ppt_1002_743f.bin /lib/firmware/amdgpu/
sudo update-initramfs -k 7.3.6-custom -u

# 6. Enable loading: add amdgpu.custom_pptable=1 to GRUB_CMDLINE_LINUX_DEFAULT
sudo nano /etc/default/grub
sudo update-grub

# 7. Reboot into 7.3.6-custom, then check
cat /sys/module/amdgpu/parameters/custom_pptable    # Y
dmesg | grep -i "custom pptable"
cat /proc/sys/kernel/tainted
```

[build_kernel.sh](../scripts/build_kernel.sh) arguments:
```
build_kernel.sh [KERNEL_SRC_DIR] [PATCH]
  KERNEL_SRC_DIR  default: /usr/src/linux-7.3.6
  PATCH           default: ../patches/amdgpu_custom_ppt_v7.3.patch
  LOCALVERSION    env, kernel version suffix, default: -custom
```
The script is safe to re-run: an already applied patch is skipped, and the existing `.config` is kept.

⚠️ If the source tree was built before with another config, run `make distclean` first, otherwise the old `.config` is reused.

### Manual Steps

What `build_kernel.sh` does, step by step:

1. Enter the kernel source directory:
    ```
    cd ~/src/linux-source-7.3
    ```
2. Apply the patch:
    ```
    patch -p1 --dry-run < amdgpu_custom_ppt_v7.3.patch   # check only
    patch -p1 < amdgpu_custom_ppt_v7.3.patch
    ```
   To revert: `patch -p1 -R < amdgpu_custom_ppt_v7.3.patch`
3. Use the configuration of the running kernel:
    ```
    cp /boot/config-$(uname -r) .config
    make olddefconfig
    ```
4. Build Debian packages with a custom version suffix:
    ```
    make -j$(nproc) bindeb-pkg LOCALVERSION=-custom
    ```
   Packages are created in the parent directory (`~/src`).
5. Install the packages and reboot:
    ```
    sudo dpkg -i ../linux-image-7.3.6-custom_*.deb ../linux-headers-7.3.6-custom_*.deb
    ```
6. Verify the patched driver is active:
    ```
    dmesg | grep -i "custom pptable"
    ```
   Without `amdgpu.custom_pptable=1` nothing is printed: this is expected, the patched driver behaves like a stock one and uses the default table.

**Next steps:**
- place the Custom PowerPlay Table binary (e.g. `custom_ppt_1002_743f.bin`) into `/lib/firmware/amdgpu/`
- add the Custom PowerPlay Table into initramfs, see [Initramfs hook](#initramfs-hook-add-custom-powerplay-table-into-initramfs)

### Alternative: `apt source linux`

Instead of the `linux-source-7.3` package you can download the sources with `apt source linux`. The directory is then `linux-7.3.6` (default of `build_kernel.sh`):
```
cd ~/src && apt source linux
~/github/amdgpu-custom-ppt/scripts/build_kernel.sh ~/src/linux-7.3.6
```

# Rebuilding Patched AMDGPU Driver
You can rebuild only the amdgpu driver without recompiling the entire kernel.

⚠️ Note: The first time you build with changes, all GPU/DRM modules may be rebuilt.

Subsequent builds that modify only amdgpu will rebuild just this module.

All steps below are automated by [build_modules.sh](../scripts/build_modules.sh) (run as root, the kernel must be built and installed first):
```
sudo ~/github/amdgpu-custom-ppt/scripts/build_modules.sh ~/src/linux-source-7.3
```
The script also signs the module with the key of the built kernel, so it does not taint the kernel with `module verification failed`.

1. Enter Kernel Source Directory:
    ```
    cd ~/src/linux-source-7.3
    ```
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

`amdgpu` is usually loaded from initramfs, so the Custom PowerPlay Table must be there too. Otherwise the driver does not find it and uses the default table.

Hook script works only with Custom PowerPlay Tables located in `/lib/firmware/amdgpu/` and copies all `custom_ppt_*.bin` files (both naming variants).

1. Install the hook script [initramfs-hook-amdgpu-custom-ppt.sh](../scripts/initramfs-hook-amdgpu-custom-ppt.sh) as `/etc/initramfs-tools/hooks/amdgpu-custom-ppt`:
    ```
    sudo install -m 0755 scripts/initramfs-hook-amdgpu-custom-ppt.sh /etc/initramfs-tools/hooks/amdgpu-custom-ppt
    ```
   The installed name must contain only letters, digits, `_`, `-` and `.`, otherwise initramfs-tools ignores the hook. If there are no Custom PowerPlay Tables, the hook does nothing.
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
