# AMD Radeon RX6000

## Dell RX 6300 2 GB

### SPEC 
- https://www.techpowerup.com/gpu-specs/radeon-rx-6300.c4138

### BIOS
- https://www.techpowerup.com/vgabios/278099/dell-rx6300-2048-220919

### HW mod
1. Solder GDDR6 2GB chip: `Hynix H56G42AS8DX014`
2. Flash `Sapphire RX 6400 4 GB BIOS` to activate all 4GB GDDR6 VRAM:
    - https://www.techpowerup.com/vgabios/257504/257504
    - MD5 Hash:	`e6a68f5c13f76b362088ac5295f54027`
    - SHA1 Hash: `c4d4d69d04b57fe3234a03b9ab85db74b54a717d`

Pros:
- Navi 24 XL now works with 4GB GDDR6

Cons:
- Max GPU Frequency locked to 500MHz

**Note:**

**Fix GPU 500Mhz frequency lock -> Apply Custom PowerPlay Table** 

## Sapphire RX 6400 4 GB BIOS

### SPEC 
- https://www.techpowerup.com/gpu-specs/radeon-rx-6400.c3813

### BIOS
- https://www.techpowerup.com/vgabios/245758/245758
- https://www.techpowerup.com/vgabios/252671/252671
- https://www.techpowerup.com/vgabios/257504/257504

### PowerPlay Tables (tuned)
- custom_ppt_1002_743f.bin
- custom_ppt_1002_743f.dump
- custom_ppt_1002_743f.mpt

Note:
- Tested with BIOS ROM: https://www.techpowerup.com/vgabios/257504/257504
- MD5 Hash:	`e6a68f5c13f76b362088ac5295f54027`
- SHA1 Hash: `c4d4d69d04b57fe3234a03b9ab85db74b54a717d`


# Create Custom PowerPlay Table
There are two ways:
1. Using windows utility [MorePowerTools](https://www.igorslab.de/en/download-area-new-version-of-morepowertool-mpt-and-final-release-of-redbioseditor-rbe/)
2. Using [UPP](https://github.com/sibradzic/upp)

## MorePowerTools utility

By MorePowerTools:
1. Load you GPU bios
2. Edit `PPT Features` and `Overdrive Features` on your wish 
3. Save it as `custom_ppt_1002_743f.mpt`, where `1002` and `743f` is correct VID and PID for your GPU
4. On Linux by `upp` extract PPT from MPT-file:
   ```
   upp -m custom_ppt_1002_743f.mpt dump
   mv custom_ppt_1002_743f.mpt.pp_table custom_ppt_1002_743f.bin
   ```
5. Now you have Custom PowerPlay Table

## UPP utility

By UPP:
1. Change PPT `/sys/class/drm/card0/device/pp_table` by `upp`
   ```
   upp -p /sys/class/drm/card0/device/pp_table set --write overdrive_table/cap/0=1
   upp -p /sys/class/drm/card0/device/pp_table set --write overdrive_table/cap/1=1
   ...
   upp -p /sys/class/drm/card0/device/pp_table set --write overdrive_table/cap/6=1
   ...
   ```
   For more info, please, follow official guide - [UPP](https://github.com/sibradzic/upp).
2. If you are lucky (no GPU crashes appeared) you can dump Custom PowerPlay Table:
   ```
   cat /sys/class/drm/card0/device/pp_table > custom_ppt_1002_743f.bin
   ```
   , where `1002` and `743f` is correct VID and PID for your GPU
3. Now you have Custom PowerPlay Table

## Custom PowerPlay Table naming convention

Please, strictly follow naming convention. The patched kernel looks for files in `/lib/firmware/amdgpu/` in this order:

1. Board specific (recommended):
    ```
    custom_ppt_<VID>_<PID>_rev<REV>_sub<SVID>_<SDID>.bin
    ```
2. Any board with this GPU (fallback):
    ```
    custom_ppt_<VID>_<PID>.bin
    ```

Where (all values are lowercase hexadecimal, without `0x`):
- VID = vendor ID, 4 digits
- PID = device ID, 4 digits
- REV = PCI revision, 2 digits
- SVID = subsystem vendor ID (board vendor), 4 digits
- SDID = subsystem device ID (board model), 4 digits

The first file found is used; the fallback is checked only if the board specific file is missing.

Example #1: `custom_ppt_1002_743f.bin`

Example #2: `custom_ppt_1002_743f_revc7_sub1da2_e458.bin` (Sapphire RX 6400)

Files must be plain (uncompressed) `.bin`; `.bin.zst` / `.bin.xz` are not loaded.

MorePowerTool files (`custom_ppt_<VID>_<PID>.mpt`) may use the same naming, but only `.bin` is loaded by the kernel.

### Why VID/PID and board IDs

#### Purpose
This ensures that PowerPlay Table collisions are avoided when multiple AMD GPUs are installed in the system.

VID/PID identifies only the GPU chip, not the board. For example, RX 6400 and RX 6500 XT share `1002:743f`, and boards from different vendors (Sapphire, Dell, ...) have different VRM, power limits and cooling. A board specific name guarantees that the table is applied only to the exact card it was made for.

Without correct matching, the driver may load the wrong PPT for a GPU, leading to:
- Incorrect clock/voltage settings
- GPU instability or crashes
- Unexpected SMU behavior

The kernel only checks that the file size matches the table header. It cannot detect a table made for another GPU or board.

#### Recommendation
Always verify the IDs of your GPU before creating or naming a custom PowerPlay Table:
```
$ lspci -nn | grep VGA
03:00.0 VGA compatible controller [0300]: ... [1002:743f] (rev c7)

$ cat /sys/class/drm/card0/device/{vendor,device,revision,subsystem_vendor,subsystem_device}
0x1002
0x743f
0xc7
0x1da2
0xe458
```
Then name the PPT accordingly (drop `0x`):
```
custom_ppt_1002_743f_revc7_sub1da2_e458.bin
```
or, for any board with this GPU:
```
custom_ppt_1002_743f.bin
```
