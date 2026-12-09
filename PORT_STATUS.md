# OnePlus 15 (PLK110) 适配状态

本文记录一加 15（PLK110，ColorOS 17.0.1.201，相机 7.006.295）的适配结论：哪些功能可用、哪些受限、以及受限的技术原因。描述的是**实测结果**，不是推测。

## 设备基线

| 项目 | 值 |
| --- | --- |
| 机型 | PLK110 / OP60FFL1 / 一加 15 |
| 系统 | ColorOS 17.0.1.201(CN01)，Android 17 (SDK 37) |
| 相机 | com.oplus.camera 7.006.295 |
| 相册 | com.coloros.gallery3d 17.24.84 |
| 内核 | 6.12.69-android16，KernelSU + SusFS |

与原项目目标机型（Find X9 Ultra，PMA110，相机 7.006.119）相比，镜头组、配置加密方式、原生库布局都不同。

## 支持范围

保留：**理光 GR 模式、调色盘、大师模式与大师滤镜**。

移除：**POP 复古模式**。它移植自 Reno16，需要自己的 usecase 和本机不产生的拍摄期 metadata，打开即卡在 `startPreview`。大师模式覆盖同样的使用场景，因此整体删除。

## 配置文件的取舍

本机原厂的相机配置是**密文**（`01 01` 开头），X9U 的是明文。这决定每个文件能不能改。

| 文件 | 使用版本 | 原因 |
| --- | --- | --- |
| `camera_unit_config` | 原厂 + 追加 | 以本机 19366 字节为基底，补 `gr_mode` 与 7 个缺失 usecase，再删掉 POP 相关项 |
| `camera_unit_feature_config.protobuf` | **原厂** | X9U 副本会让 `CameraConfigHelper.getFeatureOperationMode` 拿到 null Map 而崩溃 |
| `oplus_camera_config` | X9U 明文 | 原厂是密文，读不到 `com.oplus.feature.color.palette.support` |
| `oplus_camera_algo_switch_config` | X9U 明文 | 原厂是密文，`aps_algo_color_palette` 无法启用 |
| `oplus_camera_aps_config` | **原厂** | 换成 X9U 版会触发 usecase 崩溃 |

### usecase 必须补全

`BaseMode.getUseCaseValues` 在模式选择了一个配置中不存在的 usecase 时直接抛异常：

```
RuntimeException: getUseCaseValues, <name>'s usecase_info are not configured!
  at BaseMode.getUseCaseValues -> buildTargetSurface -> createRequestTag
  -> ProducerImpl.startPreview
```

表现是**相机进入即卡死**。本机原厂缺少 X9U 拥有的 7 个 usecase，全部从 X9U 配置移植，并剔除其中引用 `rear_ultra_tele` 的流（本机 `camera_id_list` 是 0-4，`/odm/lib64/camera` 只有 `infiniti*` 调校，没有这颗镜头）：

`portrait_bokeh_3dol_case`、`telephoto_capture_case`、`telephoto_video_case`、`gr_mode_case`、`gr_mode_hq_raw_case`、`front_high_pixel_case`，以及 `sat_photo_none_yuv_case` / `sat_photo_none_yuv_full_size_case`。

### 移除 POP 的完整清单

只关开关不够，`mode_data.db` 是按特性标志**建库后缓存**的，改开关不会刷新已有记录。全部处理：

1. `mode_operation_mode` 删除 `retro_camera_mode`
2. `mode_type_list` 从各镜头组删除 `retro_camera_mode`
3. `capture_stream_number` 删除 `retro_camera_mode`
4. `usecase_info` 删除 `retro_camera_case`
5. `override_config_data.xml` 的 `com.oplus.feature.retro.camera.support` 设为 0
6. `service.sh` 不再把 `retroCamera` 写进 HDR 名单
7. **删除 `mode_data.db` 让其按当前开关重建**，否则 POP 入口仍然存在

## 受限的功能

### 相册调色盘

相册编辑里的「色彩风格」调色盘不可用，选用后照片整体变绿。

失败链路（相册进程 logcat）：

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

1. **后端库缺失。** `libBasicTonePhoto.so` 是 8 KB 路由桩，按固定路径 dlopen `/odm/lib64/libBasicTonePhotoX9.so` 或 `...X10.so`，本机两个都没有。
2. **拍摄期 metadata 缺失。** `avgluma`、`brightluma`、`fDarkRatio`、`colortemperature` 由 ISP 在拍照时写入请求，相册编辑静态照片时没有；X9U 后端库里有兜底，本机没有。

3DLUT 合成失败后 IPU 仍然导出 P010（`resultCode=0`），所以输出错误数据，表现为绿屏。

#### 为什么不能直接补库

`/odm` 是只读挂载，KernelSU 的模块挂载**只覆盖已存在的文件**，不会为新增文件创建挂载点。把库放进模块的 `system/odm/lib64/` 后，`/odm/lib64/` 上依然不出现。

已评估但**不采用**的方案：

| 方案 | 不采用的原因 |
| --- | --- |
| overlayfs 覆盖 `/odm/lib64` | 该目录 459 个文件（384 个 .so、69 个 .bin、6 个子目录），**46 个进程**在映射其中的库，含 `libui.so`。挂载失败会导致系统级故障 |
| 暂存到 `/data/local/tmp` 并改桩路径 | 需要改 SELinux 标签才能被应用进程读取，会让目录暴露在 root 检测面前 |
| 改路由桩的固定路径 | 路径槽 34 字节，模块路径放不下 |

后续方向：反汇编桩、修改其 dlopen 调用逻辑（优先本地可访问路径），避免触碰系统目录和 SELinux。

### GR 影调的 STD 无效（待查）

GR 模式里的 STD 按钮可以点，但没有任何效果。调试日志显示点击后 `tone`、`STD`、`GrEffect`、`GrStylePanel` 全部 **0 次出现**，说明点击没有进入业务层。

`GrEffectTransport` 的三处钩子（`GR preview LUT` 挂 `Lut3d.load`、`GR capture stage`、`GR SDK request`）都已安装成功，符号也能解析。但 `Lut3d.load` 只在进入 GR 模式时被调用过（22:58:41–50），之后点 STD 再没有触发。

怀疑与 `CaptureParams` 链路有关，而那三个 `FilterPresenter.*` 符号解析失败（见下）。正在通过一次新的构建验证。

### 未适配的符号

相机进程 4 个、相册进程 2 个符号在 7.006.295 上解析不到：

| 符号 | 影响 |
| --- | --- |
| `FilterPresenter.menus` | 快速滤镜条（长按/上滑弹出的全屏滤镜列表） |
| `FilterPresenter.storeStyle` | 同上，选页时保存样式索引 |
| `FilterPresenter.syncPalette` | 同上，同步调色盘状态 |
| `WatermarkYuv.bundle` | 视频水印 |
| `Personalized.style` | 相册 GR 水印编辑的样式参数 |
| `Personalized.labels` | 相册 GR 水印编辑的标签参数 |

`FilterPresenter.menus` 已改为指向 `Lag/q.c`（`Lcg/l` 类型，被读取 54 次），`FilterMenuHolder` 改用 `typeOf` 从该字段推导，保持三者自洽。此修正尚未在真机验证。

另一个已知问题：`FilterGroups: app NORMAL sFilterGroup +0`，app 层滤镜组注入为空，SDK 层的 `+39` 不受影响。

## 库文件的处理

| 文件 | 处理 | 说明 |
| --- | --- | --- |
| `libAlgoInterface.so` | **保留，已打补丁** | 本机原版 78916072 字节，改 2 处 `tbz`→`nop`（`0x2457ea8`、`0x246526c`），md5 `fd863a62`。体积超过 git blob API 上限，仓库里以 `.so.gz`（8.5 MB）存放，构建时解压并校验 md5 |
| `libBasicTonePhoto.so` | 保留 | 与本机原版字节相同（`e9cca775`） |
| `libBasicTonePhotoX10.so` | 保留 | 相册调色盘备用，当前未绑定 |
| `libBasicTonePhotoX9.so` | 不打包 | 本机无对应路径，无法注入 |
| `libmsnativefilter.so` | 不打包 | X9U 版本，从未被脚本绑定，相机一直用本机原版 |

## 挂载机制

配置和库的挂载分两处，因为时机不同：

- **`post-fs-data.sh`**：配置文件和 `libAlgoInterface.so`。此阶段 zygote 尚未启动，应用进程 fork 时天然继承挂载。
- **`service.sh`**：通过 `nsenter` 进入 zygote 命名空间再做一次绑定。若不这样做，在 zygote 启动后才做的挂载不会传播到应用进程（实测 zygote 的 mountinfo 里为 0 条，而 init 命名空间里正常）。

脚本权限必须是 `755`。644 会导致 KernelSU 不执行脚本，这一点曾导致补丁库长时间未生效。

## 排查要点

- 判断库是否真的生效：比对**相机进程视角**的 md5，不是 root shell 的。`md5sum /proc/<pid>/root/odm/lib64/libAlgoInterface.so`。
- 相机日志：`/data/vendor/cam_alog/`，文件名带 pid。
- 详细日志：`setprop oplus.autotest.camera.debug.forcelog true` 后重启相机，日志量大很多。
- LSPosed 模块日志：`/data/adb/lspd/log/modules_*.log`。注意 `Log.guard` **只在失败时记录**，成功时无输出。
- 模式相关的缓存：`files/mmkv/com.oplus.camera_preferences_0`、`files/snapshot_ui_last_exit.dat`、`databases/mode_data.db`。清掉后相机会重建。
- 库补丁偏移只适用于本机版本。`.text` 起始 `0x150c000`，与 X9U 的 `0x1504000` 不同，偏移不能照搬。
