# ZTE eCloudBook Pro 24RTW (W600D2) — mainline Linux port

This is a new, separate port for the **eCloudBook Pro 24RTW / rk3568_r_w600d2**.
It is **not** the CloudBook Air CT2000-24RTW / W620D target of the donor repo.

## Hardware

- Rockchip RK3568B2, 4 GB LPDDR4, 32 GB eMMC
- Internal panel: **KDC KD140N3030A01**, eDP, **1920×1080@60**, EDID present
- Android uses `card0-eDP-1`; factory U-Boot selects resource DTB entry 10
  (`w600dsewifi6_v10`, SARADC ch1=598, ch4=779)
- WiFi/BT: MT7663S SDIO (same family as the donor port)

## Status

- Kernel 6.12.117 build and W600D2 DTB: **built**
- Factory EDID/DTB/DTBO analysis: **done**
- W600D2 DTB change: remove the W620D/BOE `zte,edp-v12-v13` PHY override
- Rootfs installer already reached `INSTALL_OK` on this device, but the final
  Linux boot used the old W620D DTB/panel and stayed black.
- The next step is to prove the W600D2 eDP panel with the diagnostic image,
  then install. **Do not boot the old W620D final image again.**

## Key files

- `mainline-6.12/rk3568-ecloudbook-pro-24rtw-w600d2.dts` — new DTS
- `pack_boot_linux.py` — patches **all** resource DTB entries that fit
  (U-Boot selects entry 10; the old packer only did 0/17)
- `build_kernel_612.sh` — defaults to the W600D2 DTS
- `build_boot_linux_612.sh` — W600D2 boot image name
- `HANDOFF.md` — complete state, findings, recovery/install commands, pitfalls
- `docs/factory/` — panel EDID, factory resource entry 10, dtbo_b overlay

## Local diagnostic artifacts

Ignored by git but present in `artifacts/`:

- `boot_diag_w600d2.img` — panel/eMMC diagnostic via pstore; does not touch p20
- `boot_linux_w600d2.img` — final boot image (not yet boot-tested)
- `boot_installer_w600d2.img` — installer with W600D2 DTB
- `diag-initramfs-w600d2.img`

Rootfs archives remain in the donor repo:
`~/Desktop/cloudbook-air-mainline-linux/artifacts/`.

## Read first

**`HANDOFF.md`**. It contains the recovery sequence, the device-side backup
layout, exact flash commands, the eDP debugging plan, and the mistakes already
made.
