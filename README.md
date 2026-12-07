# ZTE eCloudBook Pro 24RTW (W600D2) — mainline Linux port

Port of mainline Linux 6.12 LTS to the **eCloudBook Pro 24RTW /
`rk3568_r_w600d2`**. This is **not** the CloudBook Air CT2000-24RTW (W620D)
target of the donor repo; the DTS starts from that tree but the board differs
in panel, keyboard rail and WiFi chip.

**Read `HANDOFF.md` first — it documents the working state, the slot-control
gotchas and the remaining WiFi work.**

## Hardware

- Rockchip RK3568B2, 4 GB LPDDR4, 32 GB eMMC (`/dev/mmcblk0` in Linux)
- Panel: **KDC KD140N3030A01**, eDP, 1920×1080@60, 146.38 MHz, 309×174 mm,
  EDID present (`docs/factory/panel-edid.bin`)
- Keyboard: internal USB HID `258a:0001` SINO WEALTH, power rail **GPIO3_A3**
  (W620D used GPIO0_C7)
- Touchpad: `091A:0255` hid-over-i2c on i2c4
- WiFi: **MediaTek MT7920QEN on PCIe** (`14c3:7961`, ASIC rev 79200010,
  driven by `mt7921e`) — working, WiFi 6 80 MHz 2SS
- Factory U-Boot selects resource DTB entry 10
  (`rk3568-w600dsewifi6_v10`, SARADC ch1=598, ch4=779)

## Status

Working:
- Linux 6.12.117 boots Debian 13 from eMMC (`p20`, ext4, `LABEL=EMMC_ROOTFS`)
- Internal eDP panel, DRM (`card0-eDP-1`), framebuffer console, LightDM + i3
- Internal keyboard, touchpad, webcam, audio, battery/charger
- XFCE 4.20 desktop (LightDM default session), Mesa 25 / Panfrost GL 3.1
- **WiFi 6** (MT7920 on PCIe, MT7921E driver) — 5 GHz, 80 MHz, 2SS, ~1200 Mbit/s
- USB Ethernet, SSH
- A/B slots with a committed fallback image (slot B primary)

Not working yet:
- Bluetooth (untried)
- Vulkan (PanVK does not support Bifrost G52)

## Key files

- `mainline-6.12/rk3568-ecloudbook-pro-24rtw-w600d2.dts` — W600D2 DTS
  (panel-dpi node, eDP PHY override removed, keyboard rail on GPIO3_A3,
  `pcie2x1` + combphy2 + `vcc3v3_pcie`/PERST# for the MT7920, disabled SDIO)
- `pack_boot_linux.py` — packs kernel/initramfs/DTB and patches every resource
  DTB entry that fits (U-Boot selects entry 10; the old packer only did 0/17)
- `build_kernel_612.sh` — kernel build (pass `DTS_SRC` to override the DTS)
- `build_boot_linux_612.sh` — boot image assembly
- `tools/mkinitramfs_newc.py` — builds a newc cpio initramfs without root
- `docs/factory/` — factory EDID, resource DTB entry 10, dtbo dump,
  installer/final/diag initramfs init scripts

## Boot slots (important)

`misc` holds multiple A/B metadata records. **Always write a whole 4 MiB misc
image** (`/root/install/misc_*.img` on the device); never patch fields with
`dd seek`. See `HANDOFF.md` §2.
