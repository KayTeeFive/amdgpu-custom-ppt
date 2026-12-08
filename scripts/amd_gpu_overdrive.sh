#!/bin/bash -x

echo "!!! amdgpu.ppfeaturemask=0xffffffff must be enabled !!!"

###### OVERDRIVE SETTINGS #######
# cat /sys/class/drm/card1/device/pp_od_clk_voltage
# OD_SCLK:
# 0: 500Mhz
# 1: 2218Mhz
# OD_VDDGFX_OFFSET:
# 0mV
# OD_RANGE:
# SCLK:     500Mhz       2750Mhz
#################################

GPU_FREQ_MAX=2218
echo "Set GPU MAX Frequency: ${GPU_FREQ_MAX}Mhz ..."
echo "s 1 ${GPU_FREQ_MAX}" | tee /sys/class/drm/card1/device/pp_od_clk_voltage
echo "Applying..."
echo "c" | tee /sys/class/drm/card1/device/pp_od_clk_voltage
echo "Done!"
