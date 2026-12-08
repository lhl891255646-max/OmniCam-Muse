# OnePlus 15 (PLK110) Adaptation Notes

## Device
- OnePlus 15 (PLK110 / OP60FFL1)
- Camera: com.oplus.camera 7.006.295
- Android 17 SDK 37
- KernelSU + SusFS (hide_sus_mounts_for_all_procs=true)

## Original Config (OnePlus 15 stock)
- camera_unit_config: 19366 bytes, no gr_mode/retro_camera/tilt_shift
- camera_unit_feature_config.protobuf: 49992 bytes, no gr/retro entries
- Only master_video_mode (video), no master_mode (photo)

## Adapted Config (in module/payload/)
- camera_unit_config: 28941 bytes = original + gr_mode/retro_camera_mode/tilt_shift_mode entries
- camera_unit_feature_config.protobuf: 59502 bytes = original + gr/retro feature entries

## service.sh Changes (commit fb9215d)
1. APP_UID: packages.list lookup (stat returns 0 if data dir is root-owned)
2. exit 0 -> continue (check failure no longer kills script)
3. quickmodeswitch.enable config added
4. meishe_lut/basictone/gamma binds added to init namespace
5. libAlgoInterface.so removed from bind list (causes RefHdrTransform SIGSEGV)
6. Zygote namespace binds via nsenter (SusFS isolates app mount namespaces)

## SusFS Mount Namespace Issue
- SusFS hide_sus_mounts_for_all_procs=true hides mounts from /data/adb/modules
- post-fs-data binds in init ns -> zygote inherits -> camera inherits (works at boot)
- service.sh binds in init ns -> zygote already running -> camera doesn't inherit (broken)
- Fix: nsenter into zygote namespace to do binds there

## Fundamental Problem (UNSOLVED)
Xposed hooks crash on camera 7.006.295:
- 9 missing symbols: CaptureParams.refreshEffectEntry, WatermarkYuv.bundle,
  Zoom.fadeLabels, ZoomBase.fadeLabels, FilterPresenter.menus/storeStyle/syncPalette,
  FilterMenuHolder.menu/title
- CameraConfigHelper.getFeatureOperationMode NPE: null Map in protobuf parsing
- Camera crashes on startup even with original configs (no module binds)
- LSPosed hooks still active until reboot (disable flag needs reboot)

## Key Finding
GR mode and palette appear in UI even with original configs and no binds,
because LSPosed hooks inject at Java level, not config level.
