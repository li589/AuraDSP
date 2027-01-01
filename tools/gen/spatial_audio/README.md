# tools/gen/spatial_audio — 空间音频测试资产工具套件

> 面向 HRIR / BRIR / 头部 3D / 混响与 WAV 测试资产的 **JSON 生成器、格式转换器、
> 音频/3D 处理与可视化、数据集打包器**。除 SOFA 转换外**全部纯 Python 标准库**
>（无 numpy / h5py / matplotlib 依赖），输出 JSON + SVG。

入口统一走 `tools/run.py <name>`（注册见 `tools/registry.json`），也可直接
`python tools/gen/spatial_audio/<script>.py ...`。运行产物默认落
`tools/data/spatial_audio/`（gitignore）；包落 `dist/`（gitignore）。

## 1. 工具一览

| 注册名 | 脚本 | 作用 |
| :--- | :--- | :--- |
| `spatial-hrir` | `hrir_tools.py` | `build`（数据集→AuraDSP 导入 profile）、`ahr1`（profile→AHR1 二进制）、`analyze`（ITD/ILD/起始延迟 JSON + SVG 报告） |
| `spatial-sofa` | `sofa_convert.py` | SOFA（HDF5）→ profile 转换器；`--check` 检查 h5py/numpy 依赖 |
| `spatial-wav-json` | `wav_json.py` | WAV 技术元数据清单 JSON（RIFF 头探测，`--stats` 加峰值/RMS/DC，`--hash` 加 SHA-256） |
| `spatial-reverb-json` | `reverb_json.py` | 混响 IR 的 Schroeder EDC / EDT / T20 / T30 JSON + EDC SVG |
| `spatial-head3d` | `head3d_json.py` | `mesh`（OBJ/PLY→JSON + 正/侧/顶三视图 SVG）、`anthropometry`（测量 CSV→JSON） |
| `spatial-catalog` | `catalog_json.py` | `test/data/Spatial Sound Test Audio/` 数据集目录 JSON（许可/体积/格式/清单） |
| `spatial-pack` | `package_dataset.py` | 把数据集打成可复现 zip + manifest JSON（排除 `__MACOSX`/`._*`） |
| `spatial-bench` | `spatial_bench.py` | 基准/回归：`oracle`（SADIE SOFA↔WAV 逐样本）、`sidecheck`（10 个 SOFA 数据集左右耳符号回归）、`param-gap`（参数化模型 vs 密集 SOFA 的 ITD/ILD/LSD/前后对比）、`calibrate`（远耳增益/低通/后向衰减网格标定 + 前后对比/SVG） |
| `spatial-abx` | `abx_bench.py` | ABX 盲听：`render`（旧/新引擎 DLL 离线渲染 7.1 定向×素材 A/B 刺激 + manifest，RMS 对齐）、`test`（终端 ABX，均衡随机、重放、练习、dry-run）、`report`（二项检验/Wilson CI/d′ Markdown） |

共享库 `audio_common.py`（不注册）：WAV 读写、radix-2 FFT、ITD/ILD 测量、
manifest 校验、AHR1 编解码、SHA-256。

## 2. 常用命令

```bash
# 从 MIT KEMAR compact 构建 32 方向导入 profile → test/data/my_hrir_profile/
#   默认 --layout farthest（球面最远点采样）；--layout classic 保留原手工环带布局
python tools/run.py spatial-hrir build --dataset mit-kemar

# SADIE II H3（48K/24bit，256 tap → 公共偏移裁剪到 128 tap）全周天 32 方向（含南北极）
python tools/run.py spatial-hrir build --dataset sadie-h3 --out test/data/my_hrir_profile_spherical

# 覆盖误差（最近邻角误差统计）；analyze 的 summary 也带 coverage_deg
python tools/run.py spatial-hrir coverage --profile test/data/my_hrir_profile --step 5
python tools/run.py spatial-hrir coverage --profile test/data/my_hrir_profile --el-min -40 --el-max 90

# profile → AHR1 二进制（App 持久化格式）与可视化分析
python tools/run.py spatial-hrir ahr1
python tools/run.py spatial-hrir analyze

# 基准（需项目 Python 3.12 的 h5py+numpy；缺依赖时 oracle/sidecheck/param-gap 退出码 2）
"C:\Program Files\Python\Python312\python.exe" tools/run.py spatial-bench oracle
"C:\Program Files\Python\Python312\python.exe" tools/run.py spatial-bench sidecheck
"C:\Program Files\Python\Python312\python.exe" tools/run.py spatial-bench param-gap
# 受控标定网格搜索（基线=当前引擎模型；输出标定前后对比 JSON/SVG）
"C:\Program Files\Python\Python312\python.exe" tools/run.py spatial-bench calibrate

# ABX 盲听（Windows，耳机）：旧 DLL 放 tools/data/spatial_audio/abx/engine_old/auradsp_engine.dll
python tools/run.py spatial-abx render
python tools/run.py spatial-abx test --listener owner --practice 6
python tools/run.py spatial-abx test --dry-run --trials 8 --out .tmp/abx_dry.json
python tools/run.py spatial-abx report --results tools/data/spatial_audio/abx/results --out .tmp/abx_report.md

# 数据集目录 JSON / WAV 清单 / 混响 IR 指标
python tools/run.py spatial-catalog
python tools/run.py spatial-wav-json test/data --stats --out tools/data/spatial_audio/test_data_wavs.json
python tools/run.py spatial-reverb-json test/data/auradsp_test.wav --out tools/data/spatial_audio/reverb_ir.json

# 头部 3D 扫描 + 人体测量（mesh 同时支持 .obj 与 .ply：ascii/binary LE/BE）
python tools/run.py spatial-head3d mesh "test/data/Spatial Sound Test Audio/01_SADIE_II_Apache-2.0/WAV_Sample_Subject_H3/H3/H3_Scans/H3_3DScan.obj"
python tools/run.py spatial-head3d mesh "test/data/Spatial Sound Test Audio/04_HUTUBS_CC-BY-4.0/3D_Head_Meshes/pp1_3DheadMesh.ply"
python tools/run.py spatial-head3d anthropometry "test/data/Spatial Sound Test Audio/04_HUTUBS_CC-BY-4.0/Anthropometry/Antrhopometric measures/AntrhopometricMeasures.csv"

# SOFA 转换（需项目 toolchain Python 3.12 的 h5py+numpy；缺依赖时退出码 2）
# 注意：WorkBuddy 沙箱自带的 python 可能是 3.13 无 h5py，请用：
#   "C:\Program Files\Python\Python312\python.exe" tools/run.py spatial-sofa ...
python tools/run.py spatial-sofa --check
python tools/run.py spatial-sofa <file.sofa> --out .tmp/sofa_profile --trim-onset
# BRIR（SingleRoomSRIR）默认拒绝（rc=3）；仅想取前段直接声时加 --allow-brir

# 打包整个数据集（≈4.1GB；默认 deflate level 1；--store 最快）
python tools/run.py spatial-pack
```

## 3. 与 AuraDSP 的契约（务必对齐）

- **导入格式**：`<dir>/manifest.json` + WAV；`version=1`，方向 1–32，
  `az∈[-180,180]`、`el∈[-90,90]`，`file` 需双声道（ch0=L、ch1=R），
  WAV 支持 PCM 16/24/32 与 float 32/64，采样率 8k–192k 且全方向一致，
  taps 8–128（超出取前 128 帧）。详见
  [`docs/10-架构/HRIR用户导入格式-2026-12-17.md`](../../../docs/10-架构/HRIR用户导入格式-2026-12-17.md)。
- **方位角符号**（实测确认）：AuraDSP `az<0`=左、`az>0`=右；
  MIT KEMAR `az=90` 右耳领先 → 同号，左半区用左右耳互换镜像补齐；
  SADIE II `az=90` 左耳领先 → 取负映射。工具内 `audio_common.estimate_itd_ild`
  以 `ITD>0 / ILD>0 = 左耳领先（声源偏左）` 输出，`azimuth_hint()` 转成
  AuraDSP 侧别。
- **MIT KEMAR compact** 天然 128 tap / 44.1k / 16bit / 2ch，起始延迟约 12 采样，
  是当前 `test/data/my_hrir_profile/` 的来源（默认最远点布局 32 方向：覆盖带
  el∈[-40,90] 平均 13.38°/最大 26.81°；数据集无 el<-40，全球面统计会受南极缺口限制）。
- **SADIE H3** 原生 256 tap / 48k / 24bit，起始延迟约 86–126 采样；`build --dataset sadie-h3`
  用**公共偏移**裁剪（保留方向间相对 ITD），最远点布局含 ±90° 极点，全球面覆盖
  平均 13.69°/最大 27.77°；产物 `test/data/my_hrir_profile_spherical/` 已被忽略。
- **参数化模型基准**（`spatial-bench param-gap`）：Python 参照实现严格按 `spatial_math.{h,cpp}`/
  `dsp_spatial.cpp` 公式（ITD、远耳增益+一阶低通、两级 RBJ peaking、折叠对称混合、前后/仰角线索），
  对照密集 SOFA；输出 `tools/data/spatial_audio/param_gap.{json,svg}`（运行产物，不入库）。
- **受控标定**（`spatial-bench calibrate`）：网格搜索远耳增益/远耳低通下限/后向耳廓衰减
  （3420 点，目标 = ILD MAE + 谱 LSD + 前后差误差），输出 `calibration.{json,svg}`。
  2026-12-31 结果已落引擎：`far_gain 10 dB`、`far_lp_min 5000 Hz`、`rear_atten 0 dB`
  （原 6.02 dB / 2500 Hz / 6.2 dB），详见
  [`docs/20-执行/空间音频测试资产工具套件与HRIR导入包-2026-12-31.md`](../../../docs/20-执行/空间音频测试资产工具套件与HRIR导入包-2026-12-31.md) §9。
  `DEFAULT_MODEL` 与引擎常量保持同值；标定 ILD 误差排除 `|az|<30°` 折叠对称混合区。
- **ABX 盲听**（`spatial-abx`）：`render` 生成 4 方向（0°/−30°/−110°/−150°，7.1 布局单声道激活）
  × 3 素材（粉噪/白噪/宽带短脉冲）共 12 条件 × A/B = 24 个 48 kHz 16-bit WAV，
  活动区 RMS 对齐 0.100，前后各留 0.15 s 静音；默认会话 3 条件 × 20 题。
  旧参数 DLL 在 `tools/data/spatial_audio/abx/engine_old/`（可用旧提交 `0490d4893` 重建）；
  结果 JSON 默认写 `tools/data/spatial_audio/abx/results/`。统计口径：单侧精确二项检验、
  Wilson 95% CI、`d′=√2·Φ⁻¹(acc)`；20 题 ≥15 正确才 p<0.05。详见执行文档 §10。
- **SOFA 转换**（`spatial-sofa`，已在 6 套数据集实转验证）：
  - 兼容 HDF5 分组命名 `Data/IR` 与 netCDF4 扁平命名 `Data.IR`（本批 52 个文件均为后者）；
  - `SourcePosition` 按其 `Type` 属性解析：`spherical`（`[az, el, r]`，本批全部）或 `cartesian`；
  - SOFA az `+90°`=左（实测左耳领先）→ 取负映射到 AuraDSP；`--trim-onset` 按公共最小起始点裁剪
    （保留方向间相对 ITD，SADIE/KEMAR/HUTUBS 等带前导延迟的数据建议开启）；
  - `SimpleFreeFieldHRIR`（43 个）可转；`SingleRoomSRIR`（9 个 BRIR，16384/32768 tap）默认拒绝
    （rc=3），`--allow-brir` 可强取前段，混响衰减分析请用 `spatial-reverb-json`；
  - 实测 SADIE H3 44K SOFA 与同源 WAV 32/32 方向逐样本一致（前 128 帧最大差 3.05e-5 ≈ 1 LSB）。
- **仓库策略**：不内置任何第三方 HRIR/SOFA。`test/data/Spatial Sound Test Audio/`
  与 `test/data/my_hrir_profile/` 均被 `.gitignore` 忽略，本地按需重建。
- **注入 App 前**：`manifest.json` 里 `directions` 通常需要 handwritten 或由
  `spatial-hrir build` 生成；App 仅本地引擎模式支持导入（System APO/Root 不支持）。

## 4. 许可提醒

| 目录 | 许可 | 分发义务 |
| :--- | :--- | :--- |
| `01_SADIE_II_Apache-2.0` | Apache-2.0 | 保留署名与 NOTICE |
| `02_MIT_KEMAR_Permissive` | Permissive (MIT-style) | 引用作者 |
| `03_Meta_SS2_CC-BY-4.0` | CC BY 4.0 | 署名 + 许可链接 |
| `04_HUTUBS_CC-BY-4.0` | CC BY 4.0 | 署名 + 许可链接 |
| `05_SONICOM_MIT` | MIT | 保留版权/许可声明 |
| `06_TH_Koeln_KU100_CC-BY-SA` | CC BY-SA 3.0/4.0 | **传染性 Share-Alike**：衍生分发须同许可 |

工具只做本地测试资产处理，不改变数据许可；`spatial-pack` 的 manifest 会原样列出各集许可。

## 5. 测试

`python tools/run.py test tools`（用例在 `tools/tests/test_spatial_audio.py`）：
WAV 读写（PCM16/24/float32）、FFT、ITD/ILD 符号、manifest 校验与 AHR1 往返、
混响 T30 估算、OBJ/PLY（含二进制 PLY）与 CSV 解析、SVG 输出、zip 打包排除规则、SOFA 依赖闸门、
最远点布局/覆盖误差、参数化模型辅助函数；
有 h5py+numpy 时另跑 3 项（SOFA 转换球/笛卡尔/裁剪/BRIR 拒绝、SADIE oracle 与 param-gap 实数据）。
