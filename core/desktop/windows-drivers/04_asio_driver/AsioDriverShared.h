// AsioDriverShared.h — AuraDSP 虚拟 ASIO 驱动跨进程契约（单一真相）
//
// ASIO 模式重构方案（docs/20-执行/ASIO模式重构方案-2026-11-20.md）
// §三的跨进程三线之二在此定型：
//   配置面：HKCU\SOFTWARE\AuraDSP\AsioDriver
//     - Channels       REG_DWORD  声道档位（既有，App 写、驱动读）
//     - RenderEndpoint REG_SZ     后端 WASAPI 汇的渲染端点 id
//                                 （S3 新增：App 写、驱动汇 Open 读；
//                                 空/缺失/失效 → 回落系统默认端点）
//   遥测面：Local\AuraDSP_AsioDriverTelemetry（S3 新增，
//     v2 于 S4 扩频谱；v3 于 r65 尾加逐声道峰值；v4 尾加请求代号；
//     v5 尾加引擎侧活动几何/就绪状态）
//     驱动泵写 → ASIO 桥在 asiostatus 中转读 → App 展示。解决
//     「DAW 侧真实例与 App 侧实例互不可见」：DAW 在场、已处理帧、
//     峰值与汇实际生效端点/格式自此有真数据源。
//   参数面：Local\AuraDSP_AsioDriverParams（S4 新增）
//     App 写 → 驱动泵读：seq 变化即把参数串应用到 DAW 进程内
//     的引擎实例（此前该引擎恒跑默认参数）；bypass 同块下发。
//     App 在虚拟形态下不再自开驱动会话（去假会话），本块与
//     遥测块即虚拟形态的全部跨进程通道。
//
// 命名空间口径（2026-12-02 定罪修正）：两块原用 Global\ 前缀，但
// Global 对象的创建只许服务/管理员令牌——参数块由 App（普通用户
// 进程）创建、遥测块由 DAW 内的驱动（同为 UAC 过滤令牌）创建，
// 两处 CreateFileMapping 在真实用户会话里恒失败（开发机日志连环
// 实证：asio publisher: cannot create param block），参数永不下
// 发、遥测永不存在。App 与 DAW 恒同处一个交互会话，改用 Local\
// 即足；只有 APO 因 audiodg 在 session 0 才必须 Global\，不在
// 此列。块布局/版本不变，纯命名空间迁移。
#pragma once

#include <cstddef>
#include <cstdint>

#define ASIO_DRIVER_REG_KEY L"SOFTWARE\\AuraDSP\\AsioDriver"
#define ASIO_DRIVER_REG_CHANNELS L"Channels"
#define ASIO_DRIVER_REG_RENDER_ENDPOINT L"RenderEndpoint"

#define ASIO_DRIVER_TELEMETRY_NAME L"Local\\AuraDSP_AsioDriverTelemetry"
#define ASIO_DRIVER_TELEMETRY_MAGIC 0x54444141u  // 'AADT'
#define ASIO_DRIVER_TELEMETRY_VERSION 5u
#define ASIO_DRIVER_TELEMETRY_BYTES 4096u

// ---- 参数块（S4；v2 奇偶 seqlock；v4 字符串槽扩容）：App 写、驱动读 ----
// App（isolate 内的 AsioParamPublisher）是唯一写者：把数值参数镜像
// 序列化为引擎 ApplyParamsString 同格式的 "id=value;..." 载荷，并把
// 分隔格式承载不了的任意文本（脚本代码、EQ/arbmag 曲线、文件路径）
// 写入块尾的定长字符串槽。v2 写协议与 APO 参数块一致（03_system_apo/
// ApoShared.h）：
//   写者：writeSeq 置奇数（写入中）→ 写 payload/字节数/bypass/mute/
//         字符串槽与槽元数据 → writeSeq 置偶数（稳定）。
//   读者：读前取一次 writeSeq，必须为偶数且未变；拷完全部字段后
//         再取一次，两次相同才采信——写者中途改写必被识破。
// v1 是"写毕才递增、读者前后复核"的单向序号：写者未进入写入态时
// 读者已开始拷贝，载荷与 seq 可被读成半新半旧。v2 由版本全等校验
// 隔离（旧 App 的 v1 块被驱动整体拒绝，安全降级为默认参数）。
// v3（2026-12-24，ENG-14）：新增 6 个定长字符串槽，承载 eq.curve /
// arbmag.string / liveprog.code / liveprogmc.code / convolver.ir.path /
// ddc.load；payload 仍只放 graph.order / comp.bandpack / 数值参数。
// v4（2026-12-27，RV27-B-05）：字符串槽扩到引擎上限（arbmag/liveprog/
// liveprogmc 各 256KiB，其余 4KiB），参数块扩到 1MiB；消除超限静默
// 截断。版本全等拒绝 v3 及更旧块，旧 App/驱动组合安全降级为默认参数。
// v5（2027-01-01，W-08）：liveprog.code / liveprogmc.code 引擎上限提到
// 1MiB（支持 20 万字符以上大脚本），两槽扩到 1MiB，参数块扩到 4MiB；
// 其余槽与载荷区不变，版本全等拒绝 v4 及更旧块。
// bypass 独立成字段（不经参数串）。mute 同为独立字段（r61 验收
// 修复）：App 在 ASIO 模式内关链路总闸时置 1，驱动泵整体静音——
// 与 bypass 分工（bypass 是处理直通，mute 是无声）。
#define ASIO_DRIVER_PARAMS_NAME L"Local\\AuraDSP_AsioDriverParams"
#define ASIO_DRIVER_PARAMS_MAGIC 0x50444141u  // 'AADP'
#define ASIO_DRIVER_PARAMS_VERSION 5u
#define ASIO_DRIVER_PARAMS_BYTES 4194304u
#define ASIO_DRIVER_PARAMS_PAYLOAD_OFFSET 64u
#define ASIO_DRIVER_PARAMS_PAYLOAD_CAP 8127u
#define ASIO_DRIVER_PARAMS_STRINGS_OFFSET 8192u
#define ASIO_DRIVER_PARAMS_STR_SLOT_COUNT 6u
// reserved1[2] = 字符串槽有效位图；reserved1[3 + s] = 槽 s 有效字节数。
#define ASIO_DRIVER_PARAMS_STR_MASK_SLOT 2u
#define ASIO_DRIVER_PARAMS_STR_LEN_SLOT_BASE 3u

// 字符串槽顺序/容量/块内偏移由 tools/gen/gen_asio_string_params.py 从
// tools/gen/asio_string_params.json 生成（与 Dart audio_isolate_asio.dart
// 及 smoke_asio_string_params.py 同源）。容量含结尾 NUL；有效文本最长
// cap-1 字节（UTF-8 边界截断）。RV27-B-05：全部取引擎上限——
// eq.curve / convolver.ir.path / ddc.load 4096；arbmag.string 262144
// （256KiB）；liveprog.code / liveprogmc.code 各 1048576（1MiB）。
#include "AsioStringSlots.generated.h"

struct AsioDriverParamsBlock {
    uint32_t magic;          // ASIO_DRIVER_PARAMS_MAGIC
    uint32_t version;        // ASIO_DRIVER_PARAMS_VERSION
    volatile long writeSeq;  // seqlock：奇=写入中，偶=稳定
    volatile long bypass;    // 0 = 处理中，1 = 旁路
    uint32_t payloadBytes;   // payload 有效字节数（不含 NUL）
    volatile long mute;      // 1 = 链路总闸静音（原 reserved0）
    // reserved1[0]（offset 24，Dart i32[6]）自 W7 起为输出端点序号：
    // App 每次切换 RenderEndpoint 递增；驱动泵看到变化即 Close/Open
    // WASAPI 汇（Open 内重读注册表），免重开 DAW。旧 App 恒 0 不触发。
    // reserved1[1]（offset 28，Dart u32[7]）为声道档位请求代号：
    // App 每次请求递增；驱动只在 init() 与注册表档位同一时点捕获，
    // 同实例 stop/start 不重捕，并经 telemetry v4 回显供 App 精确确认。
    // reserved1[2]（offset 32，Dart u32[8]）为字符串槽有效位图；
    // reserved1[3..8]（offset 36..56，Dart u32[9..14]）为各槽字节数。
    uint32_t reserved1[10];  // 凑 payload 偏移至 64
    // char payload[PAYLOAD_CAP + 1]：NUL 结尾的 UTF-8 参数串，
    // 位于偏移 ASIO_DRIVER_PARAMS_PAYLOAD_OFFSET（64..8191）。
    // 字符串槽从 ASIO_DRIVER_PARAMS_STRINGS_OFFSET（8192）起，
    // 每槽 NUL 结尾，偏移/容量见 kAsioStrSlotOffsets/Caps。
};

static_assert(ASIO_DRIVER_PARAMS_PAYLOAD_OFFSET == 64u,
              "params payload offset contract");
static_assert(ASIO_DRIVER_PARAMS_PAYLOAD_OFFSET +
                  ASIO_DRIVER_PARAMS_PAYLOAD_CAP + 1u ==
              ASIO_DRIVER_PARAMS_STRINGS_OFFSET,
              "payload region must end at strings offset");
static_assert(kAsioStrSlotOffsets[0] == ASIO_DRIVER_PARAMS_STRINGS_OFFSET,
              "first string slot offset contract");
static_assert(kAsioStrSlotOffsets[ASIO_DRIVER_PARAMS_STR_SLOT_COUNT - 1] +
                  kAsioStrSlotCaps[ASIO_DRIVER_PARAMS_STR_SLOT_COUNT - 1] <=
              ASIO_DRIVER_PARAMS_BYTES,
              "string slots must fit params block");
static_assert(offsetof(AsioDriverParamsBlock, reserved1) == 24u,
              "params endpoint/request token slot offset");
static_assert(offsetof(AsioDriverParamsBlock, reserved1) + sizeof(uint32_t) == 28u,
              "params channel request token offset");
static_assert(offsetof(AsioDriverParamsBlock, reserved1) + 2u * sizeof(uint32_t) == 32u,
              "params string mask slot offset");
static_assert(offsetof(AsioDriverParamsBlock, reserved1) +
                  (ASIO_DRIVER_PARAMS_STR_LEN_SLOT_BASE +
                   ASIO_DRIVER_PARAMS_STR_SLOT_COUNT - 1u) * sizeof(uint32_t) ==
              56u,
              "params string length slots end offset");

struct AsioDriverTelemetryBlock {
    uint32_t magic;              // ASIO_DRIVER_TELEMETRY_MAGIC
    uint32_t version;            // ASIO_DRIVER_TELEMETRY_VERSION
    uint32_t writerPid;          // 写者（DAW 宿主）进程 pid
    volatile long running;       // 1 = 泵运行中
    volatile long heartbeat;     // 泵逐块递增（读者判活）
    uint32_t sampleRate;         // DAW 协商采样率
    uint32_t channels;           // DAW 协商声道数
    uint32_t bufferSize;         // DAW 协商块长（帧）
    uint64_t processedFrames;    // 泵累计过带帧数
    float peakIn;                // 最近一块 DAW 输入峰值（ch0/1 线性）
    float peakOut;               // 最近一块处理后立体声峰值（线性）
    uint32_t updateSeq;          // 写入序号
    // ---- 汇段（汇 Open 时写定，运行期不变）----
    uint32_t sinkOpen;           // 1 = WASAPI 汇已打开
    uint32_t sinkRate;           // 汇端点混音采样率
    uint32_t sinkChannels;       // 汇端点声道数
    uint32_t sinkBits;           // 汇端点有效位深（valid bits）
    uint32_t sinkUsedConfigured; // 1 = 注册表指定端点生效；0 = 系统默认/回落
    wchar_t sinkEndpointId[96];  // 汇实际生效端点 id（App 侧映射友好名）
    // ---- v2（S4）：引擎 viz 频谱 ----
    // 与 auradsp_viz_frame 同口径（32 段对数频带、[0,1] 归一
    // 化）。旁路或引擎未装载时驱动写全零——无处理即无处理后
    // 频谱，诚实呈现。
    float spectrum[32];          // 处理链最终输出谱
    float eqInSpectrum[32];      // EQ 入口谱
    // ---- v3（r65）：逐声道峰值 ----
    // peakIn/peakOut 只有立体声折叠单值，主页电平在多声道协商下
    // 恒显示 2 格同值（r64 验收定罪）。尾加入/出逐声道峰值（线
    // 性，按引擎声道序紧凑排列，索引 < engineChannels 有效，其余
    // 为 0；v5 起读侧用 engineChannels 而非流宽 channels 解释）。
    // 旧字段语义不变，读者按 version 分支：v2 走立体声合成回落。
    float peakInCh[8];           // 处理前逐声道峰值（引擎序）
    float peakOutCh[8];          // 处理后（折叠前）逐声道峰值（引擎序）
    // ---- v4：声道档位请求代号 ----
    // 驱动实例在 init() 捕获参数块 reserved1[1]，与注册表 Channels
    // 同一生命周期快照；此后只回显，不随 pump/start 重捕。旧版本无此字段。
    uint32_t requestSeq;
    // ---- v5：引擎侧活动几何/就绪 ----
    // channels 仍是 DAW 协商的流宽（m_channels）；App 手动声道档位可
    // 让 DAW 进程内引擎以不同宽度工作（驱动 chmap 适配）。逐声道峰值
    // 按 engineChannels 紧凑排列，UI 按 engineChannels 取数才能避免
    // 4.0 取到 8 宽引擎前四位把 C/LFE 当 BL/BR（2026-12-31 第 8 轮）。
    uint32_t engineChannels;     // 活动引擎声道数（2/4/6/8；未就绪为 0）
    uint32_t engineMode;         // 活动引擎模式（0=矩阵 1=离散）
    uint32_t engineReady;        // 1 = geometryReady 且引擎在场无 fault
};

static_assert(sizeof(AsioDriverTelemetryBlock) <= ASIO_DRIVER_TELEMETRY_BYTES,
              "asio driver telemetry block must fit one page");
static_assert(offsetof(AsioDriverTelemetryBlock, spectrum) == 264u,
              "v2 spectrum offset must not move");
static_assert(offsetof(AsioDriverTelemetryBlock, eqInSpectrum) == 392u,
              "v2 eqInSpectrum offset must not move");
static_assert(offsetof(AsioDriverTelemetryBlock, peakInCh) == 520u,
              "v3 peakInCh tail offset");
static_assert(offsetof(AsioDriverTelemetryBlock, peakOutCh) == 552u,
              "v3 peakOutCh tail offset");
static_assert(offsetof(AsioDriverTelemetryBlock, requestSeq) == 584u,
              "v4 requestSeq tail offset");
static_assert(offsetof(AsioDriverTelemetryBlock, engineChannels) == 588u,
              "v5 engineChannels tail offset");
static_assert(offsetof(AsioDriverTelemetryBlock, engineMode) == 592u,
              "v5 engineMode tail offset");
static_assert(offsetof(AsioDriverTelemetryBlock, engineReady) == 596u,
              "v5 engineReady tail offset");
// uint64_t 成员使结构按 8 字节对齐；v5 有效尾字段止于 600，
// sizeof 包含到 600（已是 8 的倍数），映射/清零都必须使用真实结构大小。
static_assert(sizeof(AsioDriverTelemetryBlock) == 600u,
              "v5 telemetry block size including tail padding");
