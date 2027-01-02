# Kernel patches

Base: kernel.org `v7.2.12` (`SOURCE.env`). `patches/series` applies in order with `patch -p1 -F0`, zero fuzz.
`00NN` are third party, `01NN` are my PM2 patches. The PM2 DTS is `dts/sm8250-ayaneo-pocket-micro2.dts`, copied into
`arch/arm64/boot/dts/qcom/` by `build.sh`.

Provenance traced 2026-10-12. ROCKNIX means `ROCKNIX/distribution` at `next` `d59bdaa28908`, ROCKNIX-old means
`ROCKNIX/distribution-old` before the 2025-07-13 squash import. Patchwork is `patchwork.kernel.org`.

## Provenance

| Patch | Earliest origin | Author | Chain | Confidence |
|---|---|---|---|---|
| 0001 input: add Qualcomm SPMI haptics driver | linux-arm-msm v3 2/6, 2021-08-16, `20210816221931.1998187-3-caleb@connolly.tech` (series v1 2021-06-12 to v7 2022-10-15, never merged); boost GPIO and relaxed actuator check `lineageos-on-retroid/android_kernel_retroid_sm8250_ack` `51ef2f2ed1da`, 2024-11-24 | Casey Connolly (the file says Caleb Connolly); Teguh Sobirin | patchwork v3, Teguh's Retroid kernel, ROCKNIX-old `SD865/0008` 2024-11-30, ROCKNIX `SM8250/0009` | CONFIRMED. The copy is v3 plus Teguh's commit plus a `void remove()` conversion by an unknown rebaser |
| 0002 power: supply: add Qualcomm SMB5 charger and PM8150B fuel gauge | `qcom_fg`: Qualcomm downstream fuel gauge, 2020 (The Linux Foundation copyright in the file), commit not traced; mainline port Joel Selvaraj, 2021-02-03, `map220v/sm8150-mainline` `27f8b500c7a6` (`MODULE_AUTHOR` Casey Connolly, Joel Selvaraj, Yassine Oudjana); pm8150b support map220v, 2023-08-02, `50cf85d48047`; SMB5 charger Teguh Sobirin, 2024-11-20, `android_kernel_retroid_sm8250_ack` `71fae666971c` (`MODULE_AUTHOR` Casey Connolly) | The Linux Foundation (Qualcomm downstream), Teguh Sobirin, Casey Connolly, Joel Selvaraj, Yassine Oudjana, map220v; later Nefirim (ROCKNIX `0393a000d2`, 2025-10-24, capacity scale), Xenocideend (ROCKNIX `1dc63e1531`, 2026-09-25, float voltage and charge current, committed by Jacob Cook, credit line says "with Claude Opus 5.5"), sunshineinabox (ROCKNIX `7b4da83200`, 2026-09-29, charge status) | sm8150-mainline, Teguh's Retroid kernel, ROCKNIX-old `SD865/0010` 2024-11-30, ROCKNIX `SM8250/0011` | PLAUSIBLE. The SMB5 driver's relation to Casey's mainline `qcom_smbx.c` is not traced line by line. The Makefile hunk context is rebased to 7.2.6, no code change |
| 0003 arm64: dts: qcom: pm8150b: add charger, fuel gauge and haptics nodes | fg node map220v, 2023-08-02, `map220v/sm8150-mainline` `462e45bc434a`; charger node and ADC channels Teguh Sobirin, 2024-11-20, `android_kernel_retroid_sm8250_ack` `23f7c4590989`; haptics node Teguh Sobirin, 2024-11-24, `876b57545d04` | Teguh Sobirin, map220v | sm8150-mainline, Teguh's Retroid kernel, ROCKNIX-old `SD865/0004` 2024-11-30, ROCKNIX `SM8250/0004` | CONFIRMED (hunks compared with the three commits) |
| 0004 regulator: add qcom pm8150l lcdb | Qualcomm downstream `qpnp-lcdb-regulator`, commit not traced; port ROCKNIX `063e530e58`, 2026-09-15 | Philippe Simons; The Linux Foundation (Qualcomm downstream) | ROCKNIX `SM8250/0066` | CONFIRMED |
| 0005 arm64: dts: qcom: pm8150l: add LCDB node | ROCKNIX `063e530e58`, 2026-09-15 | Philippe Simons | ROCKNIX `SM8250/0067` | CONFIRMED |
| 0006 ASoC: codecs: wcd938x-sdw: handle interrupts only on the TX device | `batocera-linux/batocera.linux` `ea7bbd5c7f84`, 2026-03-14 | Daniel Martin | batocera, ROCKNIX `957ddf7216` 2026-03-17 (`SM8250/0300`, context whitespace damaged) | CONFIRMED. The batocera file has no `From:`, only `#Signed-off-by: Daniel Martin`; header added here |
| 0007 drm/display: add hw_params callback to drm_connector_hdmi_audio_ops | dri-devel and linux-arm-msm v2, 2025-09-25, `20250925040530.20731-1-liujianfeng1994@gmail.com` (v1 2025-09-24); patchwork state new on dri-devel | Jianfeng Liu | lore, ROCKNIX SM8550 `0006`, ROCKNIX SM8250 `0017` (bare diff, Edvard Pedersen `705f43d24e`) | CONFIRMED. Taken from the patchwork mbox |
| 0008 drm/msm/dp: return 0 from audio_prepare when cable is disconnected | dri-devel and linux-arm-msm v1, 2026-06-16, `20260616151252.3599089-2-kumar.singh@oss.qualcomm.com` | Kumar Anurag | lore, ROCKNIX `7.2/0016` (`7b4da83200`, sunshineinabox) | CONFIRMED. Taken from the patchwork mbox |
| 0009 scsi: ufs: ufs-qcom: enable only lane clocks in lane clock APIs | linux-scsi V2, 2026-09-09, `20260909053944.2827968-1-nitin.rawat@oss.qualcomm.com`, `mkp/scsi.git` `f07317a8d57f` | Nitin Rawat | lore, mkp/scsi | CONFIRMED. Taken from git.kernel.org |
| 0010 serial: qcom-geni: add force suspend/resume to system sleep callbacks | linux-arm-msm v2, 2026-07-02, `20260702-add_force_suspend_resume_to_system_sleep_callbacks-v2-1-b79e254a7015@oss.qualcomm.com`, torvalds `d0cd9c8d0fd5` | Praveen Talari | lore, mainline | CONFIRMED. Taken from git.kernel.org. The Armada copy keeps this header over a body with extra error handling (virtudude, Armada `493b4f7`); not taken |
| 0011 crypto: qce: add runtime PM and interconnect bandwidth scaling support | v9, 2026-07-29, applied by Herbert Xu, torvalds `6f5569203bb6` | Udit Tiwari | mainline, Armada `v9_20260729_qualcomm_crypto_qce_runtime_pm_interconnect` (same code) | CONFIRMED. Taken from git.kernel.org. Context of the include hunk rebased to 7.2.6, no code change |
| 0012 PCI: allow D3 for native hotplug capable Root Ports on non-x86 platforms | linux-pci, 2026-07-29, `20260729165005.896725-1-manivannan.sadhasivam@oss.qualcomm.com`, torvalds `d4c79b63d82d` (pci-v7.3) | Manivannan Sadhasivam | mainline | CONFIRMED. Taken from git.kernel.org, applies as is |
| 0014 net: qrtr: send HELLO message on endpoint register | linux-arm-msm, torvalds `544d85de4dc2` (2026-08-27, `christopher.lew@oss.qualcomm.com`) | Chris Lew | mainline | CONFIRMED. patch-id matches torvalds (run 2026-10-28) |
| 0015 net: qrtr: resend HELLO on MHI resume | torvalds `6a5719cc3ef2` (2026-09-20, `daniel@quora.org`) | Daniel J Blueman | mainline | CONFIRMED. patch-id matches torvalds (run 2026-10-28) |
| 0016 net: qrtr: ns: keep going when an announcement cannot be sent | lore `20261019-upstream-qrtr-hello-gate-fix_b4-v1-1-bd420aec171b@oss.qualcomm.com` (2026-10-19, unmerged v1) | Igor Opaniuk (Assisted-by Claude) | lore v1 | CONFIRMED. patch-id matches the lore v1 mbox (run 2026-10-28) |
| 0017 net: qrtr: hold control packets behind the HELLO gate instead of dropping them | lore `20261019-upstream-qrtr-hello-gate-fix_b4-v1-2-bd420aec171b@oss.qualcomm.com` (2026-10-19, unmerged v1) | Igor Opaniuk (Assisted-by Claude) | lore v1 | CONFIRMED. patch-id matches the lore v1 mbox (run 2026-10-28) |
| 0018 to 0020 ASoC: codecs: lpass-tx-macro, lpass-rx-macro: PM clock framework for runtime PM, check clk_set_rate() | lore `20260707-xo-sd-codec-tx-rx-v2-1-f61b4622f97f@oss.qualcomm.com` to `v2-3`, 2026-07-07, torvalds `b9b23e72abef`, `b05482e7ce1b`, `b8ca90fafe6a` (merge `a5ee3180a2a7`) | Ajay Kumar Nandam, co-developed by Ravi Hothi | lore, mainline | CONFIRMED. Taken from git.kernel.org; on plain 7.2.6 the Kconfig hunk is 1 line off and `b8ca90fafe6a` applies with fuzz 2, refreshed on top of 0018 and 0019, no code change |
| 0021 ASoC: codecs: lpass-wsa-macro: use devm_clk_hw_register() for MCLK output | lore `20260702-xo-sd-codec-v7-b4-v8-3-d39d0fdb7859@oss.qualcomm.com`, 2026-07-02, torvalds `541735571578` | Ajay Kumar Nandam | lore, mainline | CONFIRMED. Taken from git.kernel.org; 1 line off on plain 7.2.6, refreshed in series order, no code change |
| 0022 PCI: qcom: mask and clear unused PARF interrupts on SM8250 | [shuuri-labs/pocknix-os](https://github.com/shuuri-labs/pocknix-os) PR #210, commit `f0891d75841c`, 2026-12-06 (open, not on any list) | Ondřej Herman | pocknix-os PR #210 `kernel/sm8250/patches/30-sm8250/1149` | CONFIRMED. Taken from the PR diff; 71 lines off on 7.2.12, refreshed, no code change; the PR copy has no `Signed-off-by` |
| 0023 phy: qcom: qmp-combo: keep the PHY mode when changing the orientation | lore `20261209-phy-qcom-qmp-combo-orientation-mode-with-dp-v1-1-b2df06ac46f1@oss.qualcomm.com` (v1 1/3, 2026-12-09) | Abel Vesa | lore, `packages/kernel-y700/patches/0056` | CONFIRMED. Ported by me to 7.2.12, without the USB4 cases |
| 0024 phy: qcom: qmp-combo: defer orientation changes while DP is powered on | lore `20261209-phy-qcom-qmp-combo-orientation-mode-with-dp-v1-2-b2df06ac46f1@oss.qualcomm.com` (v1 2/3, 2026-12-09) | Abel Vesa | lore, `packages/kernel-y700/patches/0057` | CONFIRMED. Ported by me to 7.2.12, without the USB4 cases |
| 0025 phy: qcom: qmp-combo: defer mode switches while DP is powered on | lore `20261209-phy-qcom-qmp-combo-orientation-mode-with-dp-v1-3-b2df06ac46f1@oss.qualcomm.com` (v1 3/3, 2026-12-09) | Abel Vesa | lore, `packages/kernel-y700/patches/0058` | CONFIRMED. Ported by me to 7.2.12, without the USB4 cases |
| 0026 phy: qcom: qmp-combo: leave the USB PCS alone in DP-only mode | lore `20261103135051.1668-1-26rote@gmail.com` (v3, 2026-11-03) | Joonhoe Kim | lore, `packages/kernel-y700/patches/0059` | CONFIRMED. Ported by me to 7.2.12, without the USB4 cases |
| 0027 phy: qcom: qmp-combo: don't disable the pipe clock on USB power on failure | lore `20261209-phy-qcom-qmp-combo-pipe-clk-imbalance-v1-1-781dd2c7a772@oss.qualcomm.com` (v1, 2026-12-09) | Abel Vesa | lore, `packages/kernel-y700/patches/0061` | CONFIRMED. Same code change |
| 0028 usb: dwc3: qcom: use the UTMI clock as PIPE clock in DisplayPort-only modes | lore `20261119124558.1548-3-26rote@gmail.com` (v4 2/2, 2026-11-19) | Joonhoe Kim | lore, `packages/kernel-y700/patches/0064` | CONFIRMED. Ported by me to `dwc3-qcom-legacy.c`, the glue SM8250 uses |
| 0029 scsi: ufs: core: fix a deadlock between clock scaling and device commands | linux-scsi, 2026-10-16, `20261016124608.46-1-26rote@gmail.com`, torvalds `2327df6d2a29` (Cc stable, not in 7.2.15) | Joonhoe Kim | lore, mainline | CONFIRMED. Taken from torvalds. Context rebased to 7.2.12, no code change |
| 0101 to 0111 | my Armada `pocket-micro-2-build` and ROCKNIX `pocket-micro2` trees | seilent; 0101 is based on danyi's AR16 driver (ROCKNIX SM8550 `0064`, `aa418ad72e`, 2026-08-13), 0102 on the Sitronix and Waveshare ST7123 driver (raspberrypi/linux `6d4adb6bfea6`, 2026-07-16), 0103 uses the rumble report format of the stock Android 4.19.157 `hid-ayaneo` | own | CONFIRMED |
| 0112 ASoC: qcom: sm8250: keep the PCM backend format | written new 2026-10-13; the S16_LE force is torvalds `89be3c15a58b` (lore `20250228161430.373961-1-alexey.klimov@linaro.org`, v6.15); the idea of dropping it for PCM is ROCKNIX-old `f7b53cc4b244`, 2025-06-02, `SM8250/0100-revert-force-16bit-audio.patch` | seilent; idea rmake (ROCKNIX-old), force Alexey Klimov | ROCKNIX-old `f7b53cc4b244`, ROCKNIX `9f1fab30f6` (squash import), removed in `4c7e4ab631` and restored in `7a554eedb9` (Philippe Simons), Armada `0100`, batocera and other SM8250 trees carry the same file; patchwork has no revert or follow up on the list | CONFIRMED. The ROCKNIX copy tests `dai_link->compr_ops`, which is never set on a backend link, so it drops the force for compressed playback too; 0112 keeps S16_LE when the format mask is empty (compressed) |
| 0113 ASoC: codecs: wsa881x: restore the PA gain after power up | written new 2026-10-15; mainline `wsa881x.c` has no fix up to `e857b163c8f4` (2026-07-09) | seilent | none | CONFIRMED |
| 0114 drm/msm/a6xx: add a GPU level override | written new 2026-10-20; mainline `a6xx_gmu.c` at `v7.2.6` and `v7.2.12` builds the GX votes only from the OPP levels and has no override | seilent | none | CONFIRMED |
| 0115 of: property: walk iommu-map by #iommu-cells | written new 2026-12-29 | seilent | none | CONFIRMED |
| 0121 net: qrtr: smd: stop rx delivery before unregistering the endpoint | written new 2026-10-22; mainline `qrtr-smd.c` has no guard for the rx worker delivering after `qrtr_endpoint_unregister` | seilent | none | CONFIRMED |
| 0129 driver core: leave the link status alone when the supplier check defers | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0122 ASoC: qcom: q6dsp-lpass-clocks: initialise the clocks before registering them | written new 2026-10-22; torvalds master still sets the driver data after the clocks register (fetched 2026-10-22) | seilent | none | CONFIRMED |
| 0123 ASoC: qcom: q6dsp-lpass-clocks: link the clock consumers to the clock controller | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0124 ASoC: codecs: wcd938x: keep the irq domain for the device lifetime | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0135 ASoC: codecs: wcd938x: hold the codec in reset while its soundwire devices are gone | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0125 ASoC: codecs: lpass-macro: balance runtime PM and clocks on remove | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0126 soundwire: qcom: balance runtime PM and the iface clock on remove | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0130 soundwire: qcom: take the controller irq trigger from the device tree | written new 2026-10-22; mainline `qcom.c` still requests the irq with `IRQF_TRIGGER_RISING` (checked 2026-10-22) | seilent | none | CONFIRMED |
| 0127 ASoC: qcom: q6afe: fail commands once the AFE service is removed | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0131 ASoC: qcom: q6afe: wait for the ADSP before adding the clock controller | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0132 ASoC: qcom: q6afe: complete the hw vote on an error response | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0134 ASoC: qcom: q6afe: retry a rejected lpass core hw vote | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0128 ASoC: qcom: sm8250: create the headset jack on every card bind | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0133 ASoC: soc-core: keep a copy of the dai names parsed from the device tree | written new 2026-10-22 | seilent | none | CONFIRMED |
| 0136 drm/msm/dpu: dither the DP output at 6 bpc | written new 2026-11-05; torvalds master still dithers INTF_DSI only in `_dpu_encoder_virt_enable_helper` and has no DPU facing bpc query past `msm_dp_wide_bus_available` (fetched 2026-11-05) | seilent | none | CONFIRMED |
| 0116 power: supply: qcom-pm8150b-charger: bound the apsd rerun | written new 2026-11-05; behavior reference Qualcomm downstream `smb5-lib.c` `smblib_icl_override` and `smblib_apsd_enable` (LineageOS `android_kernel_oneplus_sm8250` `98a7970a`), register layout is a hardware fact | seilent | none | CONFIRMED |
| 0117 power: supply: qcom-pm8150b-charger: take the input limit from the type-c port | written new 2026-11-05; behavior reference Qualcomm downstream `smb5-lib.c` `smblib_icl_override`, `smblib_set_icl_current` and `smblib_apsd_enable` (LineageOS `android_kernel_oneplus_sm8250` `98a7970a`), register layout is a hardware fact | seilent | none | CONFIRMED |
| 0137 phy: qcom: qmp-combo: split out the PHY reconfiguration | written new 2026-12-28; the function is from torvalds `89563a152973` ("phy: qualcomm: qmp-combo: Add preliminary USB4 support"), without the USB4 cases and with errors returned | seilent; function Konrad Dybcio | mainline | CONFIRMED |
| 0138 phy: qcom: qmp-combo: tell the USB controller when its PIPE clock goes away | my `packages/kernel-y700/patches/0067`, 2026-12-26 | seilent | own | CONFIRMED. Also passes on a mode stored while the PHY is not initialised |
| 0139 phy: qcom: qmp-combo: report the number of DP lanes | written new 2026-12-28; the Rockchip USBDP PHY sets the bus width the same way | seilent | none | CONFIRMED |
| 0140 drm/msm/dp: limit the link to the lanes of the PHY | written new 2026-12-28; torvalds master limits the lanes by `data-lanes` and LTTPR only (fetched 2026-12-28) | seilent | none | CONFIRMED |
| 0141 phy: qcom: qmp-combo: wait out a reset of the USB controller | written new 2026-12-28 | seilent | none | CONFIRMED |
| 0142 pstore: log every console level | written new 2026-12-28 | seilent | none | CONFIRMED |
| 0143 usb: misc: onboard_usb_dev: add the AYANEO Pocket MICRO 2 controller | written new 2026-12-29 | seilent | none | CONFIRMED |
| 0144 Input: qcom-spmi-haptics: stop the work after the input device is gone | written new 2026-12-29 | seilent | none | CONFIRMED |
| 0145 power: supply: qcom_fg: keep the battery data until the battery is gone | written new 2026-12-29 | seilent | none | CONFIRMED |
| 0146 usb: dwc3: reset the host controller on resume when wakeup is disabled | written new 2026-12-29; `power_lost` is used the same way by `drivers/usb/cdns3/host.c` | seilent | none | CONFIRMED |
| 0147 power: supply: qcom_fg: stop the charger notifier on remove | written new 2026-12-29 | seilent | none | CONFIRMED |
| 0149 power: supply: qcom-pm8150b-charger: read the plug again on resume | written new 2026-12-29 | seilent | none | CONFIRMED |
| 0150 usb: typec: qcom-pmic-typec: read the port again on resume | written new 2026-12-29 | seilent | none | CONFIRMED |
| 0151 hwmon: pwm-fan: turn the fan supply off in suspend | written new 2026-12-29 | seilent | none | CONFIRMED |
| 0152 Input: st7123: turn the supply off in suspend | written new 2026-12-29 | seilent | none | CONFIRMED |
| 0153 regulator: qcom-rpmh: support a mode for system suspend | written new 2026-12-29; the LDO modes in the device tree are those of Qualcomm downstream `kona-regulators.dtsi`, except for L1C. That file sets no mode for L1C and S4A | seilent | none | CONFIRMED |
| 0154 usb: typec: qcom-pmic-typec: power the PD PHY only with a partner | written new 2026-12-31 | seilent | none | CONFIRMED |
| 0155 power: supply: qcom-pm8150b-charger: report online as 0 or 1 | written new 2026-12-31 | seilent | none | CONFIRMED |
| 0156 power: supply: qcom-pm8150b-charger: detect the charger at probe | written new 2027-01-01 | seilent | none | CONFIRMED |
| 0157 power: supply: qcom-pm8150b-charger: lower the charge current in the cold | written new 2027-01-01; values from the battery profile of the stock PM2 device tree, register layout is a hardware fact | seilent | none | CONFIRMED |
| 0158 power: supply: qcom-pm8150b-charger: limit the input by temperature in software | written new 2027-01-01; behavior reference the stock PM2 firmware and Qualcomm downstream `smb5-lib.c` `smblib_die_rst_icl_regulate`, register layout is a hardware fact | seilent | none | CONFIRMED |
| 0159 usb: typec: tcpm: take the standby current from the higher voltage | written new 2027-01-01 | seilent | none | CONFIRMED |
| 0160 power: supply: qcom-pm8150b-charger: support 9 V from PD chargers | written new 2027-01-01; behavior reference Qualcomm downstream `smb5-lib.c` `smblib_set_usb_pd_allowed_voltage`, register layout is a hardware fact | seilent | none | CONFIRMED |
| 0161 power: supply: qcom-pm8150b-charger: turn the watchdog on | written new 2027-01-01; times from Qualcomm downstream `qpnp-smb5.c`, register layout is a hardware fact | seilent | none | CONFIRMED |
| 0162 power: supply: qcom-pm8150b-charger: read the temperature by timer | written new 2027-01-01 | seilent | none | CONFIRMED |
| 0163 power: supply: qcom-pm8150b-charger: open the input for 9 V | written new 2027-01-01; value from Qualcomm downstream `smb5-lib.c` `smblib_set_usb_pd_allowed_voltage`, register layout is a hardware fact | seilent | none | CONFIRMED |
| 0164 power: supply: qcom-pm8150b-charger: measure the input voltage at MID | written new 2027-01-02; channel from Qualcomm downstream `smb5-lib.c` `smblib_get_prop_usb_voltage_now`, channel number and divider from mainline `qcom,spmi-vadc.h` and `qcom-spmi-adc5.c` | seilent | none | CONFIRMED |
| 0165 power: supply: qcom-pm8150b-charger: free the wake interrupt at removal | written new 2027-01-02 | seilent | none | CONFIRMED |
| 0170 soundwire: qcom: resume the clock provider before the irq handler prepares the clock | written new 2027-01-02; mainline closes the same lock order in `6c067677192f` (v7.4, 7.3.y `075124a64cf6`) by turning the controller interrupt off in runtime suspend. Not taken: with no wake interrupt, as on SM8250, a jack plugged in on an idle bus is then not reported (list report of 2026-11-28), and its `disable_irq()` can wait for a handler that waits for the controller. Drop that commit when the base has it | seilent | none | CONFIRMED |
| 0171 soundwire: qcom: link the controller to the provider of its iface clock | written new 2027-01-02 | seilent | none | CONFIRMED |
| PM2 DTS | my Armada `pocket-micro-2-build` tree | seilent; block layout and many lines shared with mainline `qrb5165-rb5.dts`, `sm8250-retroidpocket-common.dtsi`, `sm8250-ayn-thorlite.dts`; the `gpio-sbu-mux` block follows Tom's Retroid routing (Armada `9741312`, 2026-09-19) with PM2 GPIOs | own | CONFIRMED. 403 of 677 non trivial lines also appear in mainline board files, 145 only in the sibling files |

## Why and test

| Patch | Why on the PM2 | Test |
|---|---|---|
| 0001 | `pm8150b_haptics` driver and `qcom,spmi-haptics.h`, which 0003 includes | `qcom_spmi_haptics` binds `c000.haptics` |
| 0002 | battery and charging (`pm8150b_charger`, `pm8150b_fg`) | battery capacity and status in `/sys/class/power_supply`, charging on the charger |
| 0003 | the charger, fuel gauge and haptics nodes the DTS uses | DTB builds, `dts-drivers.sh` |
| 0004, 0005 | `panel_bias` (lab supply of the AR18 panel) | panel lights up |
| 0006 | wcd938x SoundWire IRQ only on the TX device; headphone jack detection | plug and unplug switches between speaker and headphones |
| 0007 | DP audio: hdmi-codec runs `hw_params` before prepare | audio over USB-C DP |
| 0008 | a failed DP prepare makes PipeWire drop the whole card profile | speaker and headphones stay with DP unplugged |
| 0009 | s2idle: the lane clock refcount leak kept `gpll0` and XO on | s2idle residency |
| 0010 | s2idle: QUP clocks held across system sleep | s2idle residency |
| 0011 | s2idle: qce held its 393600 interconnect vote across system sleep | `1dfa000.crypto` runtime status `suspended` at idle, no qce vote in the suspend flush trace |
| 0012 | s2idle: the PCIe0 Root Port advertises hotplug (Slot Capabilities HPC, set by `pcie-qcom.c` since `f176c47683bf`), so without this patch the kernel keeps it in D0 and the host never deinit in suspend; with `HOTPLUG_PCI_PCIE=y` in `pm2.config` the port is native pciehp and may enter D3hot | `pcieport 0000:00:00.0: PCI PM: Suspend power state: D3hot` in a suspend with pci dyndbg, PCIe0 clocks and `bi_tcxo` unprepared |
| 0014 to 0017 | on some boots the apps side QRTR never sends HELLO, so APR audio services never register and the sound card is deferred; 0014 sends HELLO on endpoint register, 0015 resends it on MHI resume, 0016 and 0017 hold control packets behind the HELLO gate | HELLO injection boots recover the card 10/10 rx and 10/10 tx |
| 0018 to 0020 | the rx and tx macros drop every clock, the macro and dcodec votes too, in runtime suspend as PM clocks with a 100 ms autosuspend, and have no remove callback to unbalance them on an ADSP restart | s2idle residency (0108 to 0111 check), audio after an ADSP restart |
| 0021 | the wsa macro registered its `mclk` output with `clk_hw_register()` and never unregistered it, so its reprobe after an ADSP restart failed with -EEXIST | wsa macro and the card back after an ADSP restart |
| 0022 | s2idle: PCIe0 `PARF_INT_ALL_STATUS` reads `0x80800020` (LTR pending) at teardown, and while it stays pending the SoC never reaches CX collapse (`cxsd`), AOSS sleep (`aosd`) or DDR self refresh in suspend | `qcom_stats` `cxsd`, `aosd` and `ddr` counts rise across a suspend |
| 0101 | AR18 panel | panel lights up |
| 0102 | ST7123 touch | touch input |
| 0103 | pad rumble. Its data stays with the HID device: `input_ff_create_memless` frees what it is given, and freeing the driver's own block corrupted kernel memory at every disconnect of the pad | rumble in a game; with `kmem:kfree` traced, `ml_ff_destroy` frees a NULL pointer at a disconnect |
| 0104 | headphone impedance detect | headphones detected |
| 0105 | backlight | brightness changes |
| 0106 | boot with the dock attached | boot docked |
| 0107 | DP start after a clean stop | DP audio after a replug |
| 0108 to 0111 | s2idle drain, each gated on `ayaneo,pocket-micro2`; 0109 covers the va and wsa macros, rx and tx drop the votes through 0018 to 0020 | s2idle residency |
| 0112 | PCM backends ran at 16 bit (`params_format()` picks the lowest bit of FE format plus S16_LE), 24 bit streams truncated in the DSP | speaker and headphones play S24_LE without noise; DP audio |
| 0113 | the SPKR PGA power up writes PA gain 12 dB (`SPKR_DRV_GAIN 0x41`) over the PA Volume value, with no event | `SpkrLeft PA Volume` reads the set value after a speaker stream starts |
| 0114 | GPU undervolt presets: powerd writes `gpu_levels` at boot, a GPU hang or GMU fault turns it back to stock | invalid tables refused, `gpu_levels_applied` follows the next GMU start, a forced hang reads `hang` in `gpu_levels_fallback` and `stock` applied |
| 0115 | no Wi-Fi, because PCIe0 waited for the wrong node and never probed. With `fw_devlink.strict=1` the five cells of an `iommu-map` entry were read as four, and the ID base `0x100` was taken for a phandle | `iommu-map.sh`; `wlp1s0` exists after a start |
| 0121 | on an ADSP restart the qrtr smd rx worker could deliver a packet after `qrtr_endpoint_unregister` freed it; stops rx delivery before the unregister | the ADSP restart burst |
| 0129 | a device deferred at the supplier check kept `DL_DEV_PROBING`, so a device link added to it while it waited started in `CONSUMER_PROBE`: the supplier bind skipped it and a later supplier unbind looped on it | the 0123 links read active on every boot, no device link WARN |
| 0122 | the q6dsp clock prepare op read NULL driver data when a clock registered over a prepared orphan of a consumer, an oops on every ADSP restart | ADSP restart with audio running, no oops |
| 0123 | fw_devlink moves the links of the q6dsp clock consumers (rx, tx, va, wsa macros, LPASS TLMM) to the remoteproc, so they stayed bound over an ADSP restart on dead clocks and audio did not come back | a devlink from `q6afecc` to each of the five consumers, active; speaker, headphones and mic after an ADSP restart |
| 0124 | every wcd938x rebind leaked an irq domain, and the TX slave interrupt callback kept a stale `slave_irq` | `/proc/interrupts` wcd938x lines the same after every ADSP restart |
| 0135 | unbind and a failed bind hold the codec in reset and bind releases it, so the codec starts clean when its soundwire slaves come back; without it 3 of 7 ADSP restarts lost the wcd938x slaves ("trf on Slave 0 failed", "Initialization not complete") and the headphone path | WCD Playback and the headphone path after every T2 and T3 restart, no "Initialization not complete" |
| 0125 | va and wsa remove dropped their runtime clocks a second time when suspended and left runtime PM enabled | no "already unprepared" or "Unbalanced pm_runtime_enable" after an ADSP restart |
| 0126 | the soundwire master remove did the same with its iface clock, and runtime resume went on to the registers when the iface clock failed to enable | same as 0125 |
| 0130 | the soundwire master requested its irq with `IRQF_TRIGGER_RISING` over the DT's `IRQ_TYPE_LEVEL_HIGH`, so a reprobe after an ADSP restart failed in `of_irq_get()` with a type mismatch and had no irq | both soundwire masters have their irq after an ADSP restart, `/proc/interrupts` soundwire counts with no storm |
| 0127 | AFE commands sent after the AFE service went waited 3 s each, many under the clock prepare lock | ADSP restart teardown time |
| 0131 | the q6afe probe defers until q6core reports the ADSP ready, so the clock controller and its consumers probe after that; without it the va macro vote failed (error 0x16) a few ms after an ADSP restart and the card stayed down | no "AFE failed to vote" after an ADSP restart |
| 0132 | a failed LPASS core vote came back as a basic response q6afe did not handle ("Unknown cmd 0x100f4"), so the vote waited 3 s under `afe->lock`; the vote response read a status past its 4 byte payload | a rejected vote fails at once with "DSP returned error" |
| 0134 | a rejected LPASS core vote is sent again up to 10 times, 20 ms apart; the va macro vote was rejected (error 0x16) 53 ms after an ADSP restart although 0131's check had passed, and va failed its probe | no "AFE failed to vote" over the T2 injected restarts; `vote ... rejected` lines with dyndbg on q6afe |
| 0128 | a card rebind came back without the headset jack and the MBHC reported into the freed one | Jack controls and one Headset Jack input device after an ADSP restart |
| 0133 | the card kept the soundwire DAI name pointers it parsed at probe; soundwire DAI names are per device and freed on unbind, so after an ADSP restart the card bind never matched the new DAIs | the card binds again after an ADSP restart |
| 0136 | the dither ran for DSI only and read `display_info.bpc`, which a DP sink with EDID 1.3 leaves at 0, so a mode the DP panel drives at 18 bpp stayed undithered and banded | `PP_DITHER_EN` in the kms dump reads 1 at 1080p90 and 0 at 60 Hz, and an ftrace count on `dpu_hw_pp_setup_dither` across the modeset |
| 0116 | APSD reran every second forever and logged `Apsd not ready` as an error; a replug kept the old limit | a source where APSD never finishes ends at 500 mA after 4 reruns with one warning; 0x1370 reads 0x0a right after every plug edge |
| 0117 | the charger ignored the tcpm PD contract and drew about 100 mA from a 5 V 3 A dock | on a 5 V 3 A PD contract the charger draws at least 1.2 A and 0x1370 reads 0x3c |
| 0137, 0139, 0140 | DisplayPort had two lanes on every pin assignment, so an HBR only sink with four lanes (XREAL One) got 1080p90 at 18 bpp and stayed black; four lanes on C and E, two on D and F | `dp-lanes.sh`; `dp_debug` with the XREAL One reads `num_lanes = 4`, `bpp = 24` at 1080p90 |
| 0023 to 0025 | an unplug or a flipped replug while the display still runs changed the PHY under the DP link or lost the new mode | dynamic debug of the PHY: the switch out of DP-only mode follows the end of the DP output |
| 0026, 0027 | in DP-only mode the USB side of the PHY is off, and an exit or init of it timed out and dropped the pipe clock twice | no `already disabled` for `gcc_usb3_prim_phy_pipe_clk` |
| 0028, 0138 | with four DP lanes the USB controller loses its PIPE clock, and USB 2.0 of the glasses (sound card, HID) runs through it | the XREAL One enumerates again after a dwc3 role change in DP-only mode, no `Host halt failed` |
| 0029 | a UFS clock change and a device command (the clock update every 10 s) waited for each other, and all access to the internal storage stopped until a restart | reads of `attributes/bkops_status` in a loop while the UFS clock changes: no `blocked for more than` line |
| 0141 | the USB side of the PHY timed out in 4 of 9 unplugs of the glasses | no `phy initialization timed-out` over unplugs |
| 0142 | the kernel arguments hold `quiet` and `loglevel=3`, so the crash console got only the most severe lines before a hang | info lines in `console-ramoops-0` after a restart |
| 0143 | the pad controller ran through sleep and drew 77 mA of the 95 mA the PM2 used asleep. Its supply is `periph` (TLMM 119), tied to it by the `gamepad@1` node. USB resets it on resume, so its USB and input devices stay. It answers about 0.7 s after power on, so its resume waits 0.5 s, in parallel with the Wi-Fi start. A wake takes 1.6 s, against 1.5 s with the pad left on | about 18 mA asleep, the same `event` and `hidraw` nodes after a wake |
| 0144, 0145, 0147 | use after free on an unbind of the haptics and the fuel gauge | unbind and bind both, then a plug of the charger |
| 0146 | the pad was gone after 1 of about 600 wakes, until the next wake or until a restart. Its USB host restored its state on resume without a reset, wrote an event to an unmapped address and stopped with `Host System Error` | `root hub lost power or was reset` for `usb1` at every wake, with the same `event` and `hidraw` nodes. With the host stopped by a test module that changes its event ring address for one sleep, the pad back at the next wake |
| 0149, 0150 | the battery stayed at `Charging` after the charger was unplugged in sleep, until a restart. The interrupts of the charger and of the USB-C port are masked in sleep. A charger swapped for another one in sleep keeps the current of the old charger's PD contract | the charger unplugged in sleep, then plugged in again in the next sleep: the battery reads `Discharging`, then `Charging`, and `port0-partner` goes and comes back |
| 0151 | the 5 V supply of the fan and the pad (`periph_all`, TLMM 12) was always on and drew about 3 mA in sleep. The fan drops it in suspend and the pad in late suspend, so it is off only in sleep | `periph_all` off in sleep, the fan above 1000 rpm right after a wake, one USB reset of the pad per wake with no error -71 |
| 0152 | the 1.8 V supply of the panel and touch chip (L14A) was not in the device tree, so it stayed on from boot and drew 3 to 4 mA in sleep with the touch part running. Panel and touch now hold it, as in the stock device tree. Touch holds it while the screen is off and the PM2 awake | L14A off in sleep, picture and touch after every wake |
| 0153 | regulators kept their full mode in sleep. Lower modes in sleep only, measured over two sleeps of 4 minutes each, against runs with full modes before and after: S4A in PFM, 1.6 mA less (7.55 against 9.37 and 9.00 mA), and L2A, L6A, L18A, L1C, L10C and L11C in LPM, 1.0 mA less together (8.06 against 9.02 and 9.05 mA). The full mode runs fell from 9.5 to 9.0 mA while the battery cooled from 25 to 21 C. The average load on S4A is at most 24 mA, by the drain of the whole PM2. Peaks are not measured, and no limit for PFM is published. The average load of the LDOs is at most 3 mA on L18A and 2 mA on the others, by what they saved, with LPM made for up to 30 mA on L6A and L18A and 10 mA on the others. S8C in retention with BOB in pass through, as Qualcomm downstream sets them in sleep, 0.4 mA less over four sleeps (7.07 against 7.45 mA, single sleeps with the modes unchanged 7.2 to 7.7 mA). S6A in PFM and L3A in LPM saved nothing and keep their mode. L9A keeps it too, as its load can reach the limit of LPM | low modes only in the sleep set of the `rpmh_send_msg` trace, full modes in the wake set and after the resume; intact data on storage for writes right before and right after a sleep; gyro samples after a wake |
| 0154 | the PD PHY of the USB-C port was on from boot and held its supply (L2A), in sleep as well, with nothing plugged in: 0.3 mA over four sleeps of 4 minutes (7.13 mA with the PHY off against 7.45 mA, single sleeps with the PHY on 7.2 to 7.7 mA). The PHY is on only with a partner, so a sleep on the charger is unchanged | a charger found within a second when it is plugged in after a sleep, during a sleep and while the PM2 goes to sleep; a PD contract with a PD charger; no `Received hard reset` in the tcpm log at a plug |
| 0155 | `online` of the charger read 16 with a charger plugged in, and UPower logged `value "TRUE" of type 'gboolean' is invalid or out of range for property 'online'` at every change | `online` reads 1 with a charger plugged in, no such line over a plug |
| 0156 | a start with the charger in took the charger type of the last plug. Found once with a USB gadget connected, a CDP port stayed SDP over every restart: about 0.4 A, and the battery lost 0.5 A while the PM2 ran. A reload of the driver with a gadget connected still reads SDP | with the type forced to SDP once (detection run again with the USB console on), starts read `USB_TYPE` CDP and 0x1370 = 0x1e, with the console on and off |
| 0157 | 2 to 3 A could flow into a battery of 0 to 15 C. The stock firmware allows 790 mA there. `qcom,jeita-soft-cold-threshold` and `qcom,jeita-soft-cold-microamp` in the PM2 DTS hold its values. The hardware takes off steps of 50 mA, so the current is 750 mA, as with the stock firmware | 0x1093 reads 0x2d, 0x1096 and 0x1097 read 0x46 and 0x21, 0x1098 to 0x109b (stops at 45 and 0 C) and bit 4 of 0x1090 as before. With the threshold set above the battery's temperature for a test, 0x100a, the current the charger aims for, falls from 0x3c to 0x0f, and the battery gets 0.7 A |
| 0158 | plugged in with a warm connector (a game running), the PM2 took 100 mA until it had cooled down, and the battery went on falling. The stock firmware turns the hardware regulation off too (0x1670 = 0x80; ours keeps the die comparator, 0x81) | plugged in again under full CPU load with 0x1609 = 01: 0x1107 reads the full limit within 2 s |
| 0159 | a PD charger that changes from 5 V to 9 V could be loaded with 4.5 W during the change, 2.5 W is allowed | `Setting standby current 5000 mV @ 277 mA` in the tcpm log at a 9 V charger |
| 0160 | PD chargers gave 5 V 3 A at most. With 9 V 3 A in `sink-pdos` of the PM2 DTS the PM2 takes 9 V, as the stock firmware does. Stock goes to 12 V only when 9 V is not enough, and 12 V at the 2.25 A of its own sink capabilities gives the same 27 W, so 12 V is left out. With a hot die the input falls to 15 W; stock goes back to 5 V there | a 9 V contract with a PD charger: 0x1370 = 0x3c, and 0x1344 = 02 by `0163`; `smb5-pd.sh` |
| 0161 | with the kernel stuck the charger went on with the last input limit, while `0158` has its temperature regulation off. Its watchdog runs with a charger in: an interrupt every 16 s, and with no answer charging stops 8 s later. Every restart, after a panic too, turns the hardware regulation back on | `wdog-bark` in `/proc/interrupts` goes up every 16 s with a charger in, in sleep too, and the sleep goes on. With its interrupt off for 40 s in a test module the charge stops 24.5 s after the last answer, and the next answer starts it again with a line in the log |
| 0162 | the temperature interrupt `0158` waits for does not come with the hardware regulation off: 0x1609 changed several times with a charger in, and its count stayed at 0. So a hot connector was seen only by chance | with the connector's thresholds set below its temperature for a test, 0x1370 falls by 200 mA within 8 s and then every 30 s, and rises again after they are back |
| 0163 | with 0x1344 = 00 the charger took no current at 9 V: 0x1310 had its overvoltage bit set and the battery ran down. Stock writes 02 at a 9 V contract | at a 9 V contract 0x1344 = 02, 0x1310 = 10 and the battery charges; 08 at 500 mA or less, 00 at 5 V above that; `smb5-pd.sh` |
| 0164 | each uevent of the charger reads `voltage_now`. At 9 V, 46 reads a second of the USB input channel stopped the charger 26 times a minute (0x1310 bit 3, 0x1107 = 00, 0.4 s each), and 16 s without reads had no stop. The vendor driver names the same fault and reads MID on the PM8150B | at 9 V, read `in_voltage_chg_mid_chg_input` 46 times a second for a minute: 0x1107 never 00, and the value is close to the contract's voltage; `smb5-pd.sh` |
| 0165 | after an unbind of the charger or of `qcom,pmic-typec`, the next bind failed: `Couldn't set wake irq`, -EEXIST | unbind and bind `qcom-pm8150b-charger`: it probes again |
| 0170 | the PM2 froze when the speaker powered down, storage and CPU clocks included, until the blocked task check restarted it. The speaker amplifiers leave the bus at that moment, and the interrupt handler prepared its clock with the controller suspended: it held the clock prepare lock and waited for runtime PM of the wsa macro, or of the va macro as its supplier, while that one was suspending and waited for the prepare lock. The handler now resumes the macro and its suppliers before it takes the lock. The order is in mainline too, 0021 did not bring it in | with the headset buses idle, streams to the speaker opened and closed with an autosuspend delay of 10 ms, storage reads and CPU bursts beside them: without the patch frozen after 400 to 500 rounds. A module that raises the interrupt inside the macro's suspend froze it in the third round |
| 0171 | runtime resume of a SoundWire controller prepares the clock of its macro with the clock prepare lock held, the same lock order as in 0170. Only the device link of fw_devlink keeps the macro active there, and fw_devlink drops that link when the deferred probe timeout ends before the sound drivers load. The driver now adds the link itself | `runtime_pm` is 1 in `/sys/class/devlink` for the links `3240000.codec` to `3250000.soundwire`, `3200000.rxmacro` to `3210000.soundwire` and `3220000.txmacro` to `3230000.soundwire`, also with the fw_devlink links relaxed before the drivers bind; the macros suspend with `power/control` on `auto` for both headset codec devices and the buses idle |
| PM2 DTS | the board | `dts-drivers.sh`, `gpu-opp.sh`, `dp-lanes.sh` |

## Crash log and clock

A freeze or a panic restarts the PM2 and leaves its log. PID 1 feeds the watchdog at least every 12.5 s. When the feeding
stops, the pretimeout interrupt panics the kernel 5 s before the watchdog resets it, and the panic restarts it after 3 s.
A task blocked for 5 minutes panics the kernel too (`60-microos-hung-task.conf`): PID 1 can keep feeding the watchdog
while the disk is stuck. The limit is that high because a sync waits for the SD card: 72 s with 6 GB being copied to it.
Not covered: a PM notifier that hangs, as the check for blocked tasks is off in suspend, and the late suspend phase to
the early resume, where the watchdog is off and the console suspended.
`ramoops@b0000000` holds the panic records and the last 1 MB of console over the reset, with `0142` at every loglevel. A
cold reset clears it, so the image starts with `reboot=cold,panic_warm`: only a panic restarts warm.
`systemd-pstore.service` moves them to `/var/lib/systemd/pstore` at the next start and keeps a copy in the journal. Every
start after a panic replaces the files there, so after two of them the first is in the journal only. Check:
`echo c > /proc/sysrq-trigger`, and `echo 1 > /sys/fs/cgroup/init.scope/cgroup.freeze`, each with a `dmesg` file after it.

The PM8150 RTC is a counter the kernel does not set, so the DTS gives it an `offset` cell, `rtc-offset@bc` in
`pm8150_sdam_2`. The RTC, SDAM and SPMI drivers are built in, so the clock is right before PID 1 starts. Without it every
start began in the past, and the journal opened five or six new files for it and dropped its oldest after about 17 starts.
Check: `/sys/class/rtc/rtc0/since_epoch` is within a second or two of `date +%s` after an NTP sync and after a restart.

## patch-id

`git patch-id --stable` of the diff each copy produces on a clean 7.2.6 tree (`patch -p1 -F3`, staged, diffed), so
header and context differences drop out. Run 2026-10-12.

| Patch | MicroOS | ROCKNIX | Armada `b995457` | Upstream |
|---|---|---|---|---|
| 0001 | `fc2d104401f7` | `fc2d104401f7` (`SM8250/0009`) | `fc2d104401f7` (`0009`) | |
| 0002 | `e63021c1f752` | `e63021c1f752` (`SM8250/0011`) | `1817951590cb` (`0011`, older copy) | |
| 0003 | `d3fff4d73a66` | `d3fff4d73a66` (`SM8250/0004`) | `d3fff4d73a66` (`0004`) | |
| 0004 | `08628045a80d` | `08628045a80d` (`SM8250/0066`) | `08628045a80d` (`0066`) | |
| 0005 | `77d4b344ddc3` | `77d4b344ddc3` (`SM8250/0067`) | `77d4b344ddc3` (`0067`) | |
| 0006 | `ed59ad9b6b7d` | `ed59ad9b6b7d` (`SM8250/0300`) | `3738bd42494f` (`0300`, gated on `qcom,sm8250`) | `ed59ad9b6b7d` (batocera) |
| 0007 | `4079a90313f3` | `4079a90313f3` (`SM8250/0017`) | `4079a90313f3` (`0006`) | `4079a90313f3` (v2 mbox) |
| 0008 | `f9f70a7829e5` | `f9f70a7829e5` (`7.2/0016`) | `f21364e61939` (`0618`, same change, no author) | `f9f70a7829e5` (v1 mbox) |
| 0009 | `3a560368f8dc` | | `3a560368f8dc` (`0533`) | `3a560368f8dc` (`f07317a8d57f`) |
| 0010 | `d4b3ea706b2c` | | `64eba2c0ebec` (`0534`, modified) | `d4b3ea706b2c` (`d0cd9c8d0fd5`) |
| 0011 | `5fa3fcc62a14` | | `5fa3fcc62a14` (`v9_20260729_qualcomm_crypto_qce_runtime_pm_interconnect`, run 2026-10-18) | `5fa3fcc62a14` (`6f5569203bb6`, run 2026-10-18) |
| 0012 | `4c51254690d9` | | | `4c51254690d9` (`d4c79b63d82d`, run 2026-10-18) |
| 0014 | `f070ba4156c2` | | | `f070ba4156c2` (`544d85de4dc2`, run 2026-10-28) |
| 0015 | `6362932ae360` | | | `6362932ae360` (`6a5719cc3ef2`, run 2026-10-28) |
| 0016 | `2b66e4715c01` | | | `2b66e4715c01` (lore v1 1/2, run 2026-10-28) |
| 0017 | `7b842190b057` | | | `7b842190b057` (lore v1 2/2, run 2026-10-28) |
| 0018 | `9b42cdf4b612` | | | `9b42cdf4b612` (`b9b23e72abef`, run 2026-10-22) |
| 0019 | `95fc87ce237b` | | | `95fc87ce237b` (`b05482e7ce1b`, run 2026-10-22) |
| 0020 | `67d7f532fbfb` | | | `67d7f532fbfb` (`b8ca90fafe6a`, run 2026-10-22) |
| 0021 | `b092ef64e482` | | | `b092ef64e482` (`541735571578`, run 2026-10-22) |
| 0022 | `87b0f0642aea` | | | `87b0f0642aea` (pocknix-os PR #210 1149, run 2026-12-15) |
| 0101 | `ac0bf37aa420` | `fe316f1d41ff` (`pocket-micro2` `0068`, older) | `ac0bf37aa420` (`0301`) | |
| 0102 | `c4f2698387a8` | `c4f2698387a8` (`pocket-micro2` `0069`) | `c4f2698387a8` (`0302`) | |
| 0103 | `8480bba5271d` | `32d7b3149e64` (`pocket-micro2` `0070`, older) | `bae827a9b120` (`0303`), without the fix of the bad free | |
| 0105 | `adc3d10ff754` | `adc3d10ff754` (`pocket-micro2` `0073`) | `adc3d10ff754` (`0305`) | |

0104 and 0106 to 0111 exist only in my Armada tree; the MicroOS files are byte identical to it.

## Author check for my files

2026-10-12: every own file (the PM2 DTS, 0101 to 0111) has only my commits in Armada `b995457` (plain `git log`, no
`--follow`) and ROCKNIX `pocket-micro2` `d4aaf4b235`, and no Armada specific names.
