// ApoShared.h — System APO 真处理的两块跨进程共享布局（设计 D4/D7）
//
// docs/10-架构/SystemAPO引擎嵌入设计-2026-11-10.md
//   参数块   Global\AuraDSP_ApoParams    App 写 → APO worker 读
//   回传块   Global\AuraDSP_ApoTelemetry APO 写 → App 读
// 两块都用心跳同款穿透 DACL 创建（LocalService + LPAC 可穿透，
// 见 AuraApo.cpp 心跳映射的 SDDL 先例）。
//
// 数值槽的「序号↔参数 id」映射不在本文件：由
// tools/gen_apo_param_layout.py 从 engine/engine_param_table.h
// 机械生成到 ApoParamIndex.h（C）与 lib/engine/apo_param_index.dart
// （Dart），漂移由 smoke_apo_param_layout 守门。本文件的布局常量
// 必须与生成器一致（同一 smoke 交叉断言）。
#pragma once

#include <cstddef>
#include <cstdint>
#include <windows.h>

// ---- 共享块类型（决定创建时套用的 DACL，见下 SDDL 定义） ----
enum class SharedBlockKind { params, telemetry, heartbeat, plugins };

// ---- 共享对象名与安全描述符 ----
#define AURA_APO_PARAMS_NAME L"Global\\AuraDSP_ApoParams"
#define AURA_APO_TELEMETRY_NAME L"Global\\AuraDSP_ApoTelemetry"
#define AURA_APO_PLUGINS_NAME L"Global\\AuraDSP_ApoPlugins"
// 与心跳映射同一 SDDL（LS=LocalService / IU=Interactive User /
// 两个 LPAC 包 SID 全 GA）：audiodg 的 LPAC 沙箱只能穿透显式授
// 权的对象。2026-11-22 审查 N1 裁定：原 WD=Everyone 全权过宽——
// 任意本地进程（含低完整性/其它用户）可写插件块令 audiodg 加载
// 任意 DLL（提权面）；收紧为 IU（本机交互登录用户，即 App 的
// 运行身份），跨用户/服务身份写入面关闭。2026-11-23 补 OW
// （OWNER RIGHTS）：SSH/CI 等网络登录令牌不含 IU，创建者连自
// 己建的对象都打不开（apo_engine_test 实测 err=5）；OW 只授
// 对象所有者本人，不恢复 Everyone 面。
// WIN-07（2026-12-12 裁定）：参数块必须让 App（IU）写，但两个 LPAC 包
// SID 只需读——旧口径对 LPAC 全 GA，任意沙箱应用可写参数块、注入
// liveprog.code/graph.order 等字符串槽，等于向 audiodg 内引擎注入 EEL。
// 现收紧：参数块 IU/OW 保持 GA（App 写 + 所有者），LPAC 降 GR（audiodg
// 读参数即可）。写权限面只剩交互用户与 LocalService。
#define AURA_APO_PARAMS_SDDL L"D:(A;;GA;;;LS)(A;;GA;;;IU)(A;;GA;;;OW)(A;;GR;;;S-1-15-2-1)(A;;GR;;;S-1-15-2-2)"

// telemetry 块：真正的威胁是「任意沙箱应用（LPAC）抢占座位/伪造 fault」。
// 把两个 LPAC 包 SID 从 GA 降 GR 即关闭该面；IU（App 自身运行身份）与
// OW（所有者）保留 GA——App 需要写座位 CAS、受控测试宿主也以 IU 身份
// 读写回传块。APO 侧 LS 保留 GA。
#define AURA_APO_TELEMETRY_SDDL L"D:(A;;GA;;;LS)(A;;GA;;;IU)(A;;GA;;;OW)(A;;GR;;;S-1-15-2-1)(A;;GR;;;S-1-15-2-2)"

// 心跳块同为 APO 写、App 读；LPAC 降 GR，IU/OW 保留 GA（同 telemetry）。
#define AURA_APO_HEARTBEAT_SDDL L"D:(A;;GA;;;LS)(A;;GA;;;IU)(A;;GA;;;OW)(A;;GR;;;S-1-15-2-1)(A;;GR;;;S-1-15-2-2)"

// 插件块不再信任同用户写入：生产 App/OWNER RIGHTS 只读，LocalService
// 保留创建与读取所需全权。参数块与 telemetry 块继续使用上面的协议
// SDDL；只有显式受控测试宿主可用旧写权限预建 fixture 块。
#define AURA_APO_PLUGINS_SDDL L"D:(A;;GA;;;LS)(A;;GR;;;IU)(A;;GR;;;OW)(A;;GR;;;S-1-15-2-1)(A;;GR;;;S-1-15-2-2)"

// Win7 退路口径：AppContainer 机构（S-1-15-2-*）为 Win8+ 概念
// （微软 WELL_KNOWN_SID_TYPE 文档标 Win7 不可用；含该 ACE 的
// SDDL 在 Win7 上的解析成败文档未载）。转换失败时退回本口径
// ——LS/IU 两条在 Win7 语义完整，功能不受影响。
#define AURA_APO_PARAMS_SDDL_FALLBACK L"D:(A;;GA;;;LS)(A;;GA;;;IU)(A;;GA;;;OW)"
// telemetry/heartbeat 的 Win7 退路：无 LPAC ACE，IU/OW 保留 GA（与主口径
// 的非 LPAC 部分一致，App 侧仍可读写自己的回传/心跳）。
#define AURA_APO_READONLY_SDDL_FALLBACK L"D:(A;;GA;;;LS)(A;;GA;;;IU)(A;;GA;;;OW)"
#define AURA_APO_PLUGINS_SDDL_FALLBACK L"D:(A;;GA;;;LS)(A;;GR;;;IU)(A;;GR;;;OW)"

// ---- 参数块（App → APO） ----
// 写协议（seqlock）：写者先令 writeSeq 为奇数（写入中），写完全部
// 内容后令其为偶数（稳定）；读者读前读后各取一次 writeSeq，两次
// 相同且为偶数才采信快照。bypass 置位时 APO 跳过引擎（等价透传）。
#define APO_PARAMS_MAGIC 0x41504152u  // 'APAR'
// v2（全面复审 S3 / APO-1）：数值槽 325→339——自定义 setter 家族
// 的 14 个数值参数（comp.mode / channels.mode / reverb.preset 等）
// 追加在存量序号之后，存量序号不移位。消费端版本全等校验使旧
// DLL 对 v2 块整体拒绝（安全降级），永不按错位序号误用参数。
// v4（第四十七轮 S3）：数值槽 339→340——channels.count 自生成器
// 豁免移入白名单（旧「几何由流格式决定」口径已被生效宽口径推
// 翻），序号 335 插入、尾段 5 槽移位一格；版本全等校验保证新
// 旧 App/APO 混搭时旧侧整体拒绝（透传降级），不按错位序号误用。
// v5（2026-11-24 审查 Dart-F1）：字符串槽 4→6——convolver.ir.path /
// ddc.load 追加在字符串区末尾（存量槽偏移不变），头部 strUsed
// 扩为 [6]、reserved 相应缩为 [5]（头仍 64B）；分端点覆写表偏移
// 随字符串区扩大后移（见 ApoParamIndex.h 生成值）。
// v6（Task 18 / H10）：convolver.enable 与 ddc.enable 追加为数值槽
// 340/341，存量序号不移位。
// v7（动态压缩器 Task 1）：comp.threshold 与 comp.ratio 追加为数值槽
// 342/343；版本全等门继续让异版 App/APO 整体拒绝。
// v22（2026-12-21，稳定槽位清单 B1/B2）：数值区按 APO_VALUES_CAPACITY 预留
// （字符串区偏移固定，新增参数不再移动），字符串 valid 位基址固定为
// APO_VALUES_CAPACITY；槽号改由 tools/gen/apo_numeric_slots.json 显式分配。
// 这是一次布局协议变更：旧 21 版块与新 22 版块互不兼容（双方全等比拒绝）。
// v23（2027-01-01，W-08）：liveprog.code 字符串槽随引擎上限从 16KiB 扩到
// 1MiB，字符串区后移、映射扩到 2MiB；版本全等门拒绝 v22 及更旧块。
#define APO_PARAMS_VERSION 23u

struct ApoParamBlockHeader {
    uint32_t magic;        // APO_PARAMS_MAGIC
    uint32_t version;      // APO_PARAMS_VERSION
    uint32_t writeSeq;     // seqlock 序号（奇=写入中）
    uint32_t bypass;       // 0/1
    uint32_t numCount;     // 已分配数值槽数（≤ APO_VALUES_CAPACITY）
    uint32_t strUsed[6];   // 各字符串槽已用字节（不含 NUL）
    // reserved[0]/[1]: convolver.ir.path / ddc.load 各自的发布序号。
    // 只在 App 真实写对应字符串时递增；host 据此区分「同一路径新发布」
    // 与 50ms 轮询到同一失败快照。其余 reserved 仍保持零/预留。
    uint32_t reserved[5];
};
// 头之后：valid 位图区（64B，bit i ↔ 数值槽 i、bit APO_VALUES_CAPACITY+s ↔
// 字符串槽 s；只有置位槽会被 worker 应用——未被 App 写过的
// 参数必须保留引擎默认值，见生成器头注）→ values[APO_VALUES_CAPACITY]
// （u32/槽，容量预留；numCount 之后的槽为空闲）→ 字符串槽区（定长，
// 偏移与容量见 ApoParamIndex.h）。
static_assert(sizeof(ApoParamBlockHeader) == 64, "param block header must be 64B");

// 参数块 v3 尾段（第四十一轮，偏移 APO_EP_OVERRIDE_OFFSET 起）：
// 分端点声道覆写表。App 按端点 id 哈希写入期望值，APO worker 在
// ApplySnapshot 时以本端点条目为最优先覆写（压过参数块全局值与
// FX 属性集初值）——mode/fill 的实时变更通道（FX 覆写在实例
// Initialize 时才读，改值不重启音频服务就靠本表）。flags:
// bit0=mode 有效，bit1=fill 有效；idHash=0 为空条目。
struct ApoEndpointOverride {
    uint64_t idHash;
    int32_t mode;
    int32_t fill;
    uint32_t flags;
};
static_assert(sizeof(ApoEndpointOverride) == 24, "ep override entry must be 24B");

// 测试通道名选择（与心跳 AURAAPO_HEARTBEAT_LOCAL 同先例）：
// 进程内宿主冒烟在无 SeCreateGlobalPrivilege 的普通 shell 中
// 运行时置 AURAAPO_CHANNELS_LOCAL=1，两块改走 Local\ 名；
// 生产进程（audiodg / App）从不设置，恒用 Global\ 名。
inline int AuraApoChannelsLocal() {
    static int v = -1;
    if (v < 0) {
        char b[2] = {0};
        DWORD n = GetEnvironmentVariableA("AURAAPO_CHANNELS_LOCAL", b, 2);
        v = (n == 1 && b[0] == '1') ? 1 : 0;
    }
    return v;
}
inline const wchar_t* AuraApoParamsName() {
    return AuraApoChannelsLocal() ? L"Local\\AuraDSP_ApoParams"
                                  : AURA_APO_PARAMS_NAME;
}
inline const wchar_t* AuraApoTelemetryName() {
    return AuraApoChannelsLocal() ? L"Local\\AuraDSP_ApoTelemetry"
                                  : AURA_APO_TELEMETRY_NAME;
}
// 分端点 telemetry 块名（第四十一轮多端点 v2）：
// Global\AuraDSP_ApoTelemetry_<端点 id 的 FNV-1a 64 十六进制>。
// 无身份令牌的端点仍用上面的全局名（v1 回落，见 ApoEngineHost）。
inline void AuraApoTelemetryNameFor(unsigned long long endpointHash,
                                    wchar_t* buf, size_t cap) {
    const wchar_t* prefix = AuraApoChannelsLocal()
                                ? L"Local\\AuraDSP_ApoTelemetry_"
                                : L"Global\\AuraDSP_ApoTelemetry_";
    size_t n = 0;
    for (const wchar_t* p = prefix; *p && n + 1 < cap; ++p) buf[n++] = *p;
    const wchar_t* hex = L"0123456789abcdef";
    for (int shift = 60; shift >= 0 && n + 1 < cap; shift -= 4)
        buf[n++] = hex[(endpointHash >> shift) & 0xF];
    buf[n] = 0;
}
inline const wchar_t* AuraApoPluginsName() {
    return AuraApoChannelsLocal() ? L"Local\\AuraDSP_ApoPlugins"
                                  : AURA_APO_PLUGINS_NAME;
}

// ---- 回传块（APO → App） ----
// seatState 是「引擎座位」（设计 D3）：LockForProcess 时以
// InterlockedCompareExchange 抢占（0→1），UnlockForProcess 释放。
// 第四十一轮多端点 v2 起座位按端点分：带身份令牌的端点各用自己
// 的分块（块名带端点哈希），同端点三实例仍只一跑引擎、不同端点
// 各跑各的；无令牌端点回落全局块/全局座位（v1 语义不变）。抢座
// 失败累加 seatTaken（供面板/诊断区分「没抢到」与「没附加」）。
#define APO_TELEMETRY_MAGIC 0x4154454Cu  // 'ATEL'
// v2（2026-11-10）：尾部追加 eqIn/stage 分级回传（处理流显示
// 用）；既有字段偏移一律不变，读者按 version 分级取用。
// v3（2026-11-10，Part I Q2）：尾部再追加插件段（每槽 32B×4）；
// v1/v2 字段偏移仍不变，读者按 version>=3 取插件段。
// v5（2026-11-13，多声道计划 W3）：尾部再追加逐声道电平段
// （channelCount/channelLevels/stageChLevels）；v4 及以前字段偏移
// 仍不变，读者按 version>=5 取逐声道段，否则按立体声口径上报。
// v6（2026-11-14，第三十五轮）：尾部追加引擎生效值回读段
// （effChannelsMode/effUpmixFill/effValid）；读者按 version>=6 取。
// v7（2026-11-16，第四十一轮）：尾部追加端点身份段
// （endpointHash/endpointId）——分块后块内自证身份，读者据此防
// 哈希碰撞串扰；读者按 version>=7 取。全局块（无令牌回落）同样
// 升 v7，身份段恒空。
// v8（2026-11-27，Task 18 / H10）：尾部追加实际引擎路径哈希/加载代际、
// IR/DDC 引擎 ready、Stop 等待结局与最近文件错误。既有偏移不变；
// Dart 仅在 version>=8 时读取，旧宿主不会被解释为假 ready。
// v9（2026-12-21，M-4）：尾部追加 deesser(stage 21) 的 per-channel 行；
// 既有 21 行 stageChLevels 与 v6/v7/v8 偏移全部不变（v8 读者止步于此）。
#define APO_TELEMETRY_VERSION 9u
#define APO_TELEMETRY_BYTES 4096u

struct ApoTelemetryBlock {
    uint32_t magic;         // APO_TELEMETRY_MAGIC
    uint32_t version;       // APO_TELEMETRY_VERSION
    volatile long seatState;  // 0=空 1=已被某实例占用
    uint32_t ownerPid;      // 座位实例所在进程（audiodg）pid
    uint32_t sampleRate;    // 座位引擎采样率
    uint32_t channels;      // 座位流声道数
    uint32_t paramsApplied; // 座位 worker 累计应用的参数项次
    uint32_t fault;         // 1=引擎故障闩锁（本会话透传中）
    uint32_t seatTaken;     // 累计「抢座失败」次数（其他实例在透传）
    uint32_t updateSeq;     // 电平/频谱更新序号（App 侧判新）
    // 注记（全面复审 S6 / APO-12)：peakIn* 当前由 worker 以 peakOut
    // 同值回填（引擎 viz 无独立输入峰值口径），App 亦不读这四字段
    // ——保留占位但禁止当作真实输入峰值消费，要用先补真口径。
    float peakInL, peakInR, peakOutL, peakOutR;  // 线性峰值
    float levelLDb, levelRDb;                    // 输出电平 dBFS
    float spectrum[32];                          // 输出频谱（引擎 viz 口径，[0,1]）
    // ---- v2 追加（offset 192 起；v1 读者止步于此）----
    float eqInSpectrum[32];                      // EQ 前频谱（引擎 viz 口径）
    float stageLevelsL[32];                      // 分级电平 L（dBFS，引擎 stage 序）
    float stageLevelsR[32];                      // 分级电平 R（dBFS）
    // 第四十七轮 S3：声道决议三段回显（借 v2 预留位，布局不变）：
    // engChHost=宿主决议生效宽、userChSeen=参数块所见 count、
    // engChEngine=引擎 channels.count 回读。三者对照定位
    // 「设置→参数块→宿主决议→引擎」链的断点（r47 定罪即因
    // 参数块无 channels.count 槽、四段链断在第二段）。
    uint32_t engChHost;
    uint32_t userChSeen;
    uint32_t engChEngine;
    uint32_t reserved[5];
    // ---- v3 追加（offset 608 起；v2 读者止步于此）----
    // 每槽 32B：loaded/bypass 为有效值（bypass 已含故障旁路），
    // faultCategory 取引擎 PluginFaultCategory 数值（0=none）。
    struct PluginSlot {
        uint8_t loaded;
        uint8_t bypass;
        uint8_t fault;
        uint8_t faultCategory;
        uint32_t latencySamples;
        float inRms;
        float outRms;
        uint32_t processCalls;
        uint32_t appliedLoadGen;
        uint32_t appliedStateGen;
        uint32_t reserved;
    };
    PluginSlot plugins[4];
    // ---- v4 追加（offset 736 起；v3 读者止步于此）----
    // 引擎加载诊断（第五轮 S3）：最近一次 TryStart 的加载结局。
    // loadStage 取 APO_LOAD_STAGE_*；loadErr 为关键步的 Win32
    // 错误码（stage=LOAD_FAILED 时为首候选的 GetLastError）。
    uint32_t loadStage;
    uint32_t loadErr;
    // ---- v5 追加（offset 744 起；v4 读者止步于此）----
    // 多声道电平回传（多声道计划 W3）：座位引擎最近一帧 viz 的逐
    // 声道数据，由 ApoEngineHost 的 viz 泵与 L/R 段同帧写入。
    // channelCount 为帧来源块声道数（2/4/6/8；0 = 尚无帧）；channelLevels
    // 为最终输出 per-channel 峰值 dBFS（未用路 -120）；stageChLevels
    // 为 stage 0..20（遥测子集，与 Dart kVizStageTelemetry 对齐；
    // v9 起 deesser(21) 行见尾部 stageChLevelsDeesser）
    // × 8 声道的 per-stage per-channel 峰值，有效性口径与引擎 viz
    // 帧 stage_ch_levels 完全一致（矩阵模式仅 [0]/[1] 有效、离散
    // 模式按各效果器真实作用域，见 auradsp_engine.h 的限定说明）。
    uint32_t channelCount;
    float channelLevels[8];
    float stageChLevels[21][8];
    // ---- v6 追加（offset 1452 起；v5 读者止步于此）----
    // 引擎生效值回读（第三十五轮）：座位 worker 应用参数后经
    // auradsp_get_param 回读引擎真实值（非 App 下发镜像），供
    // App「引擎生效值」面板展示。effValid=1 后两值才可信。
    uint32_t effChannelsMode;  // channels.mode 回读（0=矩阵 1=离散）
    uint32_t effUpmixFill;     // channels.upmix_fill 回读（0/1）
    uint32_t effValid;         // 1=已至少成功回读一次
    // ---- v7 追加（offset 1464 起；v6 读者止步于此）----
    // 端点身份段：分块发布者写入自身端点 id 与其哈希。读者校验
    // 「块名哈希 == endpointHash 且 endpointId 与目标端点全串一
    // 致」才消费本块（防 FNV 碰撞串扰）；全局回落块恒为 0/空。
    uint64_t endpointHash;     // 端点 id 的 FNV-1a 64
    wchar_t endpointId[80];    // 端点 id 全串（超长截断至 79 + NUL）
    // ---- v8 追加（offset 1632 起；v7 读者止步于此）----
    uint64_t enginePathHash;   // GetModuleFileNameW 实际路径的 FNV-1a 64
    uint32_t engineLoadGen;    // 本宿主成功 LoadLibrary 的单调代际，从 1 起
    uint32_t convReady;        // 引擎 convolver.ready 回读，非 App 镜像
    uint32_t ddcReady;         // 引擎 ddc.ready 回读，非 App 镜像
    uint32_t stopStatus;       // 0=正常/运行 1=Stop 超时保活 2=等待失败保活
    char lastFileError[256];   // 最近 IR/DDC 围栏或引擎错误，UTF-8/NUL
    // ---- v9 追加（offset 1912 起；v8 读者止步于此）----
    // deesser（stage 21）per-channel 行：既有多声道 21 行表保持原位，
    // 新行追加尾部，v6/v7/v8 偏移不变；Dart 在 version>=9 时读取本行。
    float stageChLevelsDeesser[8];
};

// loadStage 取值（ApoTelemetryBlock.loadStage）。
#define APO_LOAD_STAGE_NONE 0u        // 尚未尝试（块初建）
#define APO_LOAD_STAGE_NO_DIR 1u      // 取 APO 自身目录失败
#define APO_LOAD_STAGE_LOAD_FAILED 2u // 纪律版引擎 DLL 加载失败
#define APO_LOAD_STAGE_ABI 3u         // 有 DLL 加载成功但符号/ABI 不符
#define APO_LOAD_STAGE_CREATE 4u      // auradsp_create 返回空
#define APO_LOAD_STAGE_READY 5u       // 引擎就绪（座位实例处理中/曾就绪）
// v2 布局钉死：既有字段偏移与 v1 完全一致，追加段自 192 起。
// v3：插件段自 608 起，块总 736B（映射仍 4096B 整页口径）。
// v4：加载诊断自 736 起，块总 744B。
// v5：逐声道段自 744 起，块总 1452B。
// v6：生效值回读段自 1452 起，块总 1464B。
// v7：端点身份段自 1464 起，块总 1632B（映射仍 4096B）。
// v8：引擎/文件效果诊断自 1632 起，块总 1912B。
// v9：deesser 逐声道行自 1912 起，块总 1944B（映射仍 4096B）。
static_assert(sizeof(ApoTelemetryBlock) == 1944, "telemetry block layout");
static_assert(offsetof(ApoTelemetryBlock, stageChLevelsDeesser) == 1912,
              "telemetry v9 offsets");
static_assert(offsetof(ApoTelemetryBlock, endpointHash) == 1464, "telemetry v7 offsets");
static_assert(offsetof(ApoTelemetryBlock, endpointId) == 1472, "telemetry v7 offsets");
static_assert(offsetof(ApoTelemetryBlock, enginePathHash) == 1632, "telemetry v8 offsets");
static_assert(offsetof(ApoTelemetryBlock, engineLoadGen) == 1640, "telemetry v8 offsets");
static_assert(offsetof(ApoTelemetryBlock, convReady) == 1644, "telemetry v8 offsets");
static_assert(offsetof(ApoTelemetryBlock, ddcReady) == 1648, "telemetry v8 offsets");
static_assert(offsetof(ApoTelemetryBlock, stopStatus) == 1652, "telemetry v8 offsets");
static_assert(offsetof(ApoTelemetryBlock, lastFileError) == 1656, "telemetry v8 offsets");
static_assert(offsetof(ApoTelemetryBlock, spectrum) == 64, "telemetry v1 offsets");
static_assert(offsetof(ApoTelemetryBlock, eqInSpectrum) == 192, "telemetry v2 offsets");
static_assert(offsetof(ApoTelemetryBlock, stageLevelsL) == 320, "telemetry v2 offsets");
static_assert(offsetof(ApoTelemetryBlock, stageLevelsR) == 448, "telemetry v2 offsets");
static_assert(offsetof(ApoTelemetryBlock, plugins) == 608, "telemetry v3 offsets");
static_assert(offsetof(ApoTelemetryBlock, loadStage) == 736, "telemetry v4 offsets");
static_assert(offsetof(ApoTelemetryBlock, effChannelsMode) == 1452, "telemetry v6 offsets");
static_assert(offsetof(ApoTelemetryBlock, channelCount) == 744, "telemetry v5 offsets");
static_assert(offsetof(ApoTelemetryBlock, channelLevels) == 748, "telemetry v5 offsets");
static_assert(offsetof(ApoTelemetryBlock, stageChLevels) == 780, "telemetry v5 offsets");
static_assert(sizeof(ApoTelemetryBlock::PluginSlot) == 32, "telemetry plugin slot");

// ---- 插件块（App → APO，Part I Q2 / 计划书 D2/D3、Q0-3） ----
// 独立第三映射（AuraDSP_ApoPlugins），不并入参数块：参数块布局
// 由生成器钉死且余量放不下状态 blob。写协议同参数块 seqlock。
// 每槽身份 {格式， 路径， 插件 id， 插入级， 声道掩码， 旁路} +
// 状态字节（savePreset 产物，上限 APO_PLUGIN_STATE_BYTES）；
// loadGen/stateGen 由发布者单调递增，worker 按代次应用（身份
// 变→重载；状态代次单独变→仅 loadPreset 应用状态）。
// 格式码仅作发布侧自述（引擎按路径找驱动）：0 无 / 1 VST3 /
// 2 CLAP / 3 VST2。
#define APO_PLUGINS_MAGIC 0x47505541u  // 'AUPG'
#define APO_PLUGINS_VERSION 1u
#define APO_PLUGIN_SLOTS 4u
#define APO_PLUGIN_PATH_BYTES 1024u
#define APO_PLUGIN_ID_BYTES 256u
#define APO_PLUGIN_STATE_BYTES 524288u  // 512KiB（D3 取舍点 1）
#define APO_PLUGIN_BLOCK_HEADER_BYTES 64u
#define APO_PLUGIN_SLOT_HEADER_BYTES 64u
#define APO_PLUGIN_SLOT_STRIDE \
    (APO_PLUGIN_SLOT_HEADER_BYTES + APO_PLUGIN_PATH_BYTES + \
     APO_PLUGIN_ID_BYTES + APO_PLUGIN_STATE_BYTES)
#define APO_PLUGIN_BLOCK_USED_BYTES \
    (APO_PLUGIN_BLOCK_HEADER_BYTES + APO_PLUGIN_SLOTS * APO_PLUGIN_SLOT_STRIDE)
#define APO_PLUGIN_BLOCK_BYTES 2105344u  // 514 页（used 向上取整）

struct ApoPluginBlockHeader {
    uint32_t magic;         // APO_PLUGINS_MAGIC
    uint32_t version;       // APO_PLUGINS_VERSION
    uint32_t writeSeq;      // seqlock（奇=写入中）
    uint32_t blockBytes;    // == APO_PLUGIN_BLOCK_BYTES
    uint32_t chainEnabled;  // 插件链总开关
    uint32_t pdcEnabled;    // PDC 开关
    uint32_t reserved[10];  // 凑满 64B 头
};
static_assert(sizeof(ApoPluginBlockHeader) == 64, "plugin block header");

struct ApoPluginSlotHeader {
    uint32_t format;      // 0 无 / 1 VST3 / 2 CLAP / 3 VST2
    uint32_t insertStage; // 0..4
    uint32_t channelMask;
    uint32_t bypass;      // 期望旁路（挂载即旁路口径由发布侧给出）
    uint32_t loadGen;     // 身份代次（变→worker 重载该槽）
    uint32_t stateGen;    // 状态代次（变→worker 应用状态）
    uint32_t pathBytes;   // 路径 UTF-8 已用字节（不含 NUL）
    uint32_t stateBytes;  // 状态已用字节（<= APO_PLUGIN_STATE_BYTES）
    uint32_t reserved[8];
};
static_assert(sizeof(ApoPluginSlotHeader) == 64, "plugin slot header");
// 槽内布局：[ApoPluginSlotHeader 64][路径 1024][id 256][状态 512K]，
// 槽 s 起始 = APO_PLUGIN_BLOCK_HEADER_BYTES + s * APO_PLUGIN_SLOT_STRIDE。
