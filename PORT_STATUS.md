# OnePlus 15 (PLK110) 适配状态

本文记录一加 15（PLK110，ColorOS 17.0.1.201，相机 7.006.295）的适配结论：哪些功能可用、哪些受限、以及受限的技术原因。面向后续维护者，说明的是**实测结果**，不是推测。

## 设备基线

| 项目 | 值 |
| --- | --- |
| 机型 | PLK110 / OP60FFL1 / 一加 15 |
| 系统 | ColorOS 17.0.1.201(CN01)，Android 17 (SDK 37) |
| 相机 | com.oplus.camera 7.006.295 |
| 相册 | com.coloros.gallery3d 17.24.84 |
| 内核 | 6.12.69-android16，KernelSU + SusFS |

与原项目目标机型（Find X9 Ultra，PMA110，相机 7.006.119）相比，镜头组、配置加密方式、原生库布局都不同。

## 可用的功能

- **相机调色盘**：需要在 `oplus_camera_config` 里读到 `com.oplus.feature.color.palette.support`，本机原厂该文件是密文，因此使用 X9U 的明文副本。
- **大师滤镜 / 滤镜列表**：SDK 层注入正常（日志 `FilterGroups: SDK MASTER sProFilterGroup +39`）。
- **GR / POP 模式入口与界面**：配置里有 `gr_mode` 即可显示。
- **补丁后的算法库**：`libAlgoInterface.so` 两处 BasicTone 门限 NOP 后，POP 的 SDR 路径可用。

## 配置文件的取舍

本机原厂的相机配置是**密文**（`01 01` 开头），X9U 的是明文。这决定了每个文件能不能改。

| 文件 | 使用版本 | 原因 |
| --- | --- | --- |
| `camera_unit_config` | 原厂 + 追加 | 以本机 19366 字节为基底，补 `gr_mode`/`retro_camera_mode`，再从 X9U 移植 `sat_photo_none_yuv*` 两个 usecase |
| `camera_unit_feature_config.protobuf` | **原厂** | X9U 副本会让 `CameraConfigHelper.getFeatureOperationMode` 拿到 null Map 而崩溃 |
| `oplus_camera_config` | X9U 明文 | 原厂是密文，读不到调色盘开关 |
| `oplus_camera_algo_switch_config` | X9U 明文 | 原厂是密文，`aps_algo_color_palette` 无法启用 |
| `oplus_camera_aps_config` | **原厂** | 换成 X9U 版会触发下面的 usecase 崩溃 |

### 为什么必须补 `sat_photo_none_yuv*`

X9U 的 `oplus_camera_config` 会让 `PhotoMode` 选择 `sat_photo_none_yuv_full_size_case` 这条拍摄路径，而一加 15 的原厂 `camera_unit_config` **没有定义这个 usecase**。结果：

```
RuntimeException: getUseCaseValues, sat_photo_none_yuv_full_size_case's
usecase_info are not configured!
  at BaseMode.getUseCaseValues -> buildTargetSurface -> createRequestTag
  -> ProducerImpl.startPreview
```

表现为相机进入即卡死。解法是从 X9U 配置移植这两个 usecase（`sat_photo_none_yuv_case`、`sat_photo_none_yuv_full_size_case`），并**剔除其中引用 `rear_ultra_tele` 的流**——本机没有这颗镜头（`camera_id_list` 是 0-4，`/odm/lib64/camera` 只有 `infiniti*` 调校）。

## 受限的功能

### 相册调色盘（暂缓）

相册编辑里的「色彩风格」调色盘**当前不可用**，选用后照片整体变绿。

实测失败链路（相册进程 logcat）：

```
X10ToneRoute: dlopen /odm/lib64/libBasicTonePhotoX9.so:
  dlopen failed: library "/odm/lib64/libBasicTonePhotoX9.so" not found
ipuColorPaletteRegister() [palette][ipu] basicToneRegisterV1 failed ret=1
getLmtParamsV1() get com.oplus.frame.avgluma meta failed!
getLmtParamsV1() get com.oplus.pf.colortemperature is null
doBasicToneProcessV1() do 3dlut process failed
ipuColorPaletteProcess() [palette][ipu] BasicTone stage failed
```

两个原因叠加：

1. **后端库缺失。** `libBasicTonePhoto.so` 是个 8 KB 路由桩，按固定路径 dlopen `/odm/lib64/libBasicTonePhotoX9.so` 或 `...X10.so`。本机 `/odm/lib64/` 下这两个文件都不存在。
2. **拍摄期 metadata 缺失。** `avgluma`、`brightluma`、`fDarkRatio`、`colortemperature` 由 ISP 在拍照时写入请求，相册编辑静态照片时没有这些值；X9U 后端库里有兜底，本机没有。

3DLUT 合成失败后，IPU 仍然导出 P010（`resultCode=0`），所以输出的是错误数据，表现为绿屏。

#### 为什么不能直接补库

`/odm` 是只读挂载，KernelSU 的模块挂载**只覆盖已存在的文件**，不会为新增文件创建挂载点。把 `libBasicTonePhotoX9.so` 放进模块的 `system/odm/lib64/` 后，`/odm/lib64/` 上依然不出现该文件。

已评估但**不采用**的方案：

| 方案 | 不采用的原因 |
| --- | --- |
| overlayfs 覆盖 `/odm/lib64` | 该目录有 459 个文件（384 个 .so、69 个 .bin、6 个子目录），**46 个进程**正在映射其中的库，含 `libui.so`。挂载失败会导致系统级故障，不只是相机。 |
| 暂存到 `/data/local/tmp` 并改桩路径 | 需要改 SELinux 标签才能被应用进程读取，这会让目录暴露在 root 检测面前 |
| 改路由桩的固定路径 | 路径槽 34 字节，模块路径放不下；且日志显示实际走的是 X9 分支，需要同时处理两个槽位 |

后续若要做，可行方向是**反汇编桩、修改其 dlopen 调用逻辑**（本地可访问路径优先），避免触碰系统目录和 SELinux。

### 未适配的符号

相机进程 4 个、相册进程 2 个符号在 7.006.295 上解析不到。影响范围都不涉及调色盘、滤镜列表和 GR/POP 主体：

| 符号 | 影响 |
| --- | --- |
| `FilterPresenter.menus` | 快速滤镜条（长按/上滑弹出的全屏滤镜列表） |
| `FilterPresenter.storeStyle` | 同上，选页时保存样式索引 |
| `FilterPresenter.syncPalette` | 同上，同步调色盘状态 |
| `WatermarkYuv.bundle` | 视频水印 |
| `Personalized.style` | 相册 GR 水印编辑的样式参数 |
| `Personalized.labels` | 相册 GR 水印编辑的标签参数 |

另有一个已知问题：`FilterGroups: app NORMAL sFilterGroup +0`，app 层滤镜组注入为空，SDK 层的 `+39` 不受影响。

## 库文件的处理

| 文件 | 处理 | 说明 |
| --- | --- | --- |
| `libAlgoInterface.so` | **保留，已打补丁** | 本机原版 78916072 字节，改 2 处 `tbz`→`nop`（`0x2457ea8`、`0x246526c`），md5 `fd863a62`。因体积超过 git blob API 上限，仓库里以 `.so.gz`（8.5 MB）存放，构建时解压并校验 md5 |
| `libBasicTonePhoto.so` | 保留 | 与本机原版字节相同（`e9cca775`），改桩的尝试已回滚 |
| `libBasicTonePhotoX10.so` | 保留 | 相册调色盘备用，当前未绑定 |
| `libBasicTonePhotoX9.so` | 移除 | 本机无对应路径，无法注入 |
| `libmsnativefilter.so` | 移除 | X9U 版本，从未被脚本绑定，相机一直用本机原版 |

## 挂载机制

配置和库的挂载分两处，因为时机不同：

- **`post-fs-data.sh`**：配置文件和 `libAlgoInterface.so`。此阶段 zygote 尚未启动，应用进程 fork 时天然继承挂载。
- **`service.sh`**：通过 `nsenter` 进入 zygote 命名空间再做一次绑定。若不这样做，在 zygote 启动后才做的挂载不会传播到应用进程（实测 zygote 的 mountinfo 里为 0 条，而 init 命名空间里正常）。

脚本权限必须是 `755`。644 会导致 KernelSU 不执行脚本，这一点曾导致补丁库长时间未生效。

## 排查要点

- 判断库是否真的生效：比对**相机进程视角**的 md5，不是 root shell 的。`md5sum /proc/<pid>/root/odm/lib64/libAlgoInterface.so`。
- 相机日志：`/data/vendor/cam_alog/`，进程名对应 pid。
- LSPosed 模块日志：`/data/adb/lspd/log/modules_*.log`。
- 库补丁偏移只适用于本机版本。`.text` 起始 `0x150c000`，与 X9U 的 `0x1504000` 不同，偏移不能照搬。
