| APP2-29 | 确认 | 低 | 否 | S | 现有可钉 | 多处 initState 绑 model 且无 didUpdateWidget（home_page.dart:39、notice_host.dart:33），仅 _SpectrumCard 迁移（home_page.dart:384）；生产单例（main.dart:250）不触发，属潜伏不一致 |
| APP2-30 | 误报 | - | 否 | S | 现有可钉 | 生产 _notifyUi 为 microtask 合并非同步唤醒（state.dart:1804），且 setGraphOrder 入口规范化（state_chain.dart:108）后本地序经 _onModelChanged 重同步（chain_order_card.dart:72），无现行背离 |
| APP2-31 | 误报 | - | 否 | S | 现有可钉 | effectsCategory 不持久化、仅下拉写入已知值（state.dart:1183、effects_page.dart:207），未知值时 AuraDropdown 自愈到首项 front 与内容回落一致（ui/chrome.dart:1513、effects_page.dart:218），未知卡 id 无数据入口 |
| APP2-32 | 确认 | 低 | 否 | S | 现有可钉 | _cat 魔法数 0-4 与 default 静默落音频页（settings_page.dart:62、89），文件头仍称四类实际五类（settings_page.dart:4、86） |
| APP2-33 | 确认 | 低 | 否 | M | 需新建 | grep 测试目录无 shelf 异常 Q、pan cancel、probeTimeout、空草稿、全屏焦点等覆盖，chain_spectrum_analyzer_test.dart:130 仅测 vbBusMask 固定值非总线集收缩 |
| APP2-34 | 确认 | 中 | 否 | S | 现有可钉 | 三段共用 defaultValue/重置写死 2.0/120.0（dyneq_card.dart:318、348），与真值 B1=20/120、B2=10/100 不符（state_models.dart:205），ValueSlider 以此判 isCustom（effects_page.dart:304） |
| APP2-35 | 确认 | 中 | 是 | S | 现有可钉 | 卡片/setter attack 下限 0.1、midFreq 上限 8000（dyneq_card.dart:54、149），ParamSpec 为 1.0/5000（param_schema.dart:940、1049）且 spec write 会钳制（param_schema.dart:89） |
| APP2-36 | 确认 | 中 | 否 | S | 现有可钉 | 预设 chip 以当前布局子集 targetMask 整掩码覆盖（channel_routing_selector.dart:253、359），2ch 点「全部」清掉 bit2-7，isCurrent 亦全掩码相等（:356） |
| APP2-37 | 确认 | 中 | 否 | S | 现有可钉 | shelf 路由行按 vizChannelCount 渲染（bass_shaping_card.dart:112），同卡 bassmono 已明示须用 effectiveChannelCount（:201）；toggle 异或保留掩码位（:174），窄写仅无镜像值时成立 |
| APP2-38 | 确认 | 中 | 否 | S | 现有可钉 | optionLabels 以 'HQ' 测宽（exciter_card.dart:42），实际徽标为图标+'2x HQ Oversampling'（gain_reduction_meter.dart:546），LabeledChoiceRow 单行判定低估约 90px（cards_common.dart:265、295） |
| APP2-39 | 确认 | 低 | 是 | S | 现有可钉 | 控件按负 dB 判读（gain_reduction_meter.dart:446），引擎 gr_db 为正幅度（engine/dsp/dsp_gate.cpp:127），且全仓无调用方，属错误死代码无现行用户影响 |
| APP2-40 | 确认 | 中 | 是 | S | 现有可钉 | 拖动以 freeFrequency 门控频率（comp_band_editor.dart:190），双击无门控同时重置频率与增益（:211），freeFrequency 默认关（comp_card.dart:21） |
| APP2-41 | 确认 | 中 | 是 | S | 现有可钉 | 预检只数有效点、坏点原样下发（arbmag_card.dart:70、98），parseArbmagNodes 不滤越界（:255），引擎仅查有限性与节点数、999dB 可通过（engine/engine_param_table.h:620） |
| APP2-42 | 确认 | 中 | 否 | M | 需新建 | 模型值变化即整段覆盖编辑框、不查脏状态（arbmag_card.dart:36），与注释宣称相反；导入同步读上限 8MB（arbmag_card.dart:114、resource_gate.dart:50） |
| APP2-43 | 确认 | 低 | 否 | S | 需新建 | 两控件 initState 绑 listenable/model 无 didUpdateWidget（gain_reduction_meter.dart:47、comp_card.dart:428）；单例下不触发且 setState 有 mounted 守卫（comp_card.dart:552），降为潜伏泄漏 |
| APP2-44 | 确认 | 低 | 否 | S | 需新建 | 峰值保持/衰减按帧计数（gain_reduction_meter.dart:41、80），不可见停 ticker 后无可见性监听重启（:60、70），恢复可见可停在旧峰值 |
| APP2-45 | 确认 | 低 | 否 | S | 现有可钉 | _onModelChanged 与 _updateTarget 末尾双 setState（comp_card.dart:466、552），电平监听逐个触发含 graphOrder split 解析（:483） |
| APP2-46 | 误报 | - | 否 | S | 现有可钉 | vizChannelCount 全部来源经 _normCh/effectiveChannelCount 归桶 2/4/6/8（state_audio_modes.dart:460、state.dart:1213），奇数流宽进不了这五处归一化（input_card.dart:75 等），虚构声道不可达 |
| APP2-47 | 确认 | 低 | 否 | M | 现有可钉 | 未知枚举静默冒充合法项（compressor_ui_contract.dart:27、crossfeed_card.dart:74、eq_card.dart:53），部分事件入口未钳制（state_events.dart:466、887），reverb Off 徽标仍 success 绿（reverb_card.dart:124） |
| APP2-48 | 确认 | 低 | 否 | S | 现有可钉 | 时长除法无零守卫（convolver_card.dart:85），deviceRate 在 info 到达但设备率为 0 时如实回 0（state.dart:171），convPeak NaN 时 log 得 NaN（convolver_card.dart:142） |
| APP2-49 | 确认 | 低 | 否 | S | 现有可钉 | +∞ 时读数显 -∞（input_card.dart:654）、LED _norm 归零（:723），与 isClip 红灯矛盾（:653）；刻度尺 spaceBetween 与 52px LED 标度无公式对应（:617） |
| APP2-50 | 确认 | 低 | 否 | M | 现有可钉 | 硬编码英文成片属实，如 ACOUSTIC CAVITY MODEL（cards_common.dart:1445）、VIRTUAL 5.0 SOUNDSTAGE（spatial_card.dart:250）、AGC ON/OFF 摘要（eq_card.dart:56），属文案卫生降为低 |
| APP2-51 | 确认 | 低 | 否 | S | 现有可钉 | ParamSlider 发 uiControl(param.id)（cards_common.dart:69），ValueSlider 又发 uiControl(label)（effects_page.dart:386），DebugTrace 无去重（debug_trace.dart:285） |
| APP2-52 | 确认 | 低 | 否 | S | 无 | 无状态 Stateful 与不可达 !isAvail 分支属实（pair_route_selector.dart:8、86、reverb_card.dart:4），input 残留订阅 inputMeterOutL/R（input_card.dart:479）；但 typedef _BassShapingCard 实际被用（effects_page.dart:82）该子项不成立 |
| APP2-53 | 确认 | 低 | 是 | M | 需新建 | GR painter shouldRepaint 漏 maxDb（gain_reduction_meter.dart:335），dyneq 曲线不入 shelf Q/threshold（dyneq_card.dart:400），comp 曲线 clamp 到 +6dB 超出 y 标度且无 clip（comp_card.dart:672、700） |
| APP2-54 | 确认 | 低 | 否 | S | 需新建 | 旋钮仅 GestureDetector 双击+竖拖、无 Semantics 与 onVerticalDragCancel（input_card.dart:139），且为 inputGain 唯一 UI 入口（input_card.dart:25） |
| APP2-55 | 确认 | 低 | 否 | S | 现有可钉 | labels 写死 8 个按 curated 长度索引 labels[i] 无断言（reverb_card.dart:22、88、state.dart:107）；但 headAzim 关闭跟踪仍可手动调属设计，引擎恒消费（engine/dsp/dsp_spatial.cpp:10），该半条不成立 |
