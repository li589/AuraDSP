| APP2-84 | 确认 | 中 | 否 | S | 现有可钉 | 离线 sink 回落 '' 显「跟随默认」(sections.dart:231-234)，存量虚拟 sink 不在可选集(244-245)却被 linuxEffectiveOutputSink 原样返回(state_audio_linux.dart:39-42)且 isolate 按配置直开(audio_isolate.dart:3428)，反馈环被 UI 掩盖 |
| APP2-85 | 确认 | 中 | 否 | S | 需新建 | 四 chip onTap 均 async 无禁用(hardware_drivers.dart:720,738,846,862)，状态层 installVaioDriver 等亦无在途守卫(state_audio_pipeline.dart:1115,1606)，连点并发提权脚本 |
| APP2-86 | 确认 | 中 | 是 | S | 现有可钉 | 两 chip 单点即执行(settings_system_tab.dart:61-72)，SessionMemory.clear() 返回 bool(session_memory.dart:465)被忽略无条件报成功，resetConfig 连带清会话(state.dart:2258) |
| APP2-87 | 确认 | 中 | 否 | S | 现有可钉 | GestureDetector 无 onHorizontalDragCancel(settings_test_tab.dart:64-78)，取消时 _seeking 永不复位(372-383)进度冻结，dragEnd 用 build 捕获 v(77) |
| APP2-88 | 确认 | 中 | 否 | S | 现有可钉 | 注释明言已附加后禁用(sections.dart:1045-1047)，代码 onTap 仅 isApoOperating 时为 null(1056-1058)，setApoCompositeMode 无守卫(state_audio_pipeline.dart:1724) |
| APP2-89 | 确认 | 低 | 否 | S | 现有可钉 | as int? 强转在(hardware_drivers.dart:557,559)，但仓内生产者以 %d/%lu 产 int(AsioBridge.cpp:862)，当前不可达，仅类型漂移维护陷阱故降低 |
| APP2-90 | 确认 | 中 | 否 | M | 现有可钉 | ASIO 总闸顺序调两 setter(hardware_io_asio.dart:47-48)，各自 applyPipelineChain+落盘(state_audio_pipeline.dart:713-726)，中间组合被真实拆建；声道档同型(settings_audio_tab.dart:361-362) |
| APP2-91 | 误报 | - | 否 | S | 现有可钉 | 归一全覆盖：启动 normalize(state.dart:1868)、会话回放 normalize(session_memory.dart:200)，linux 档集仅 virtual/driver(audio_modes.dart:96)，残留 system 必归 virtual，仅两处注释过时 |
| APP2-92 | 确认 | 低 | 否 | S | 现有可钉 | locale 直读 config 无归一(state.dart:1918)、sampleRate 直读(config.dart:233)可落档外无高亮(settings_appearance_tab.dart:95、settings_audio_tab.dart:209)；channelsCount 子项已被归一(state.dart:1866)不成立 |
| APP2-93 | 确认 | 低 | 否 | S | 现有可钉 | _icons 固定 5 个(sections.dart:17-23)而循环按 labels.length 索引 _icons[i]（39,76），无断言，唯一调用方传 5 个故仅维护陷阱 |
| APP2-94 | 确认 | 低 | 否 | S | 现有可钉 | 两面板在 ListenableBuilder 前捕获快照(hardware_io_output.dart:287-296、hardware_drivers.dart:389-398)，内层重建用旧值，靠祖先全页重建掩盖 |
| APP2-95 | 确认 | 低 | 否 | S | 现有可钉 | fmtResyncs/phaseResyncs/paramsFailed 内部键名直显(hardware_io_output.dart:438,445,450)，Mono/Stereo 硬编码(hardware_io_input.dart:276-277)，均无 l10n-ignore |
| APP2-96 | 确认 | 低 | 是 | S | 现有可钉 | initState 无条件 requestEngineValues(hardware_drivers.dart:176-178)而块默认折叠(172)，展开又请求一次(190) |
| APP2-97 | 确认 | 低 | 否 | S | 现有可钉 | widget 直写 model.config.rootlessExclusiveNoticeSeen 再借 persistRoutingChange 落盘(settings_audio_tab.dart:598-599)，绕过 model setter 口径 |
| APP2-98 | 确认 | 低 | 否 | S | 现有可钉 | 钳制说明分支在 settings_audio_tab.dart:398-409，grep channelCountClampedDesc 于 test/ 无命中，仅 model 层数值有测 |
| APP2-99 | 误报 | - | 否 | S | 现有可钉 | 说明框为模态 showDialog 且 barrierDismissible:false(settings_audio_tab.dart:590-595)，barrier 挡住磁贴无法连点叠加；Shizuku chip 重复拉起仅琐碎重复 |
| APP2-100 | 确认 | 低 | 否 | S | 现有可钉 | clamp(0,bands.length-1) 在判空前(style_cyber_grid.dart:106、style_pulse_orb.dart:94)，空表必抛；但生产 spectrum 恒 32 带(viz_hub.dart:330-331,144)不可达，降为潜伏低 |
| APP2-101 | 确认 | 低 | 否 | S | 现有可钉 | 守卫 >=16 却读 bands[28] (style_pulse_orb.dart:76-79 等三处)，但生产 barCount 钉死 32/64(visualizer_types.dart:402)不可达，契约潜伏降低 |
| APP2-102 | 确认 | 中 | 否 | S | 现有可钉 | _flow 单调累积(style_tornado.dart:328)，hue 用 clamp 而非取模(575-583)，约一分钟后 _flow*0.025>1 全部粒子恒 LUT 末端峰值色 |
| APP2-103 | 确认 | 中 | 否 | S | 现有可钉 | StaticGridPainter _gridPaint 未设 stroke(visualizer_static_grid.dart:24)默认 fill，drawCircle×4(140-143)画成实心盘，内联版明确设 stroke(style_goniometer.dart:62-64) |
| APP2-104 | 确认 | 中 | 否 | S | 现有可钉 | bands/sensitivity 已上游清洗(viz_hub.dart:144、visualizer_types.dart:381)，但电平 _num 不查有限性(viz_hub.dart:123-124)，NaN 电平毒化 Waveform _smoothedAmp 永不恢复(waveform_synthesizer.dart:85-96) |
| APP2-105 | 确认 | 中 | 是 | M | 现有可钉 | CAVA _framerate=60 写死(cava_feature_engine.dart:19)、Peak hold 16 帧按 60fps 标定(peak_physics_engine.dart:22)，实际 spectrum 默认 20fps(config.dart:26)逐调用步进，物理慢约 3 倍 |
| APP2-106 | 确认 | 中 | 是 | M | 现有可钉 | bands 已在 viewport 过 CAVA sensitivity(visualizer_viewport.dart:650-653)，dispatcher 又给 gpu/tornado/milkdrop 二次传 sensitivity(visualizer_painter_dispatcher.dart:90,143,171)，其余风格只吃一次 |
| APP2-107 | 确认 | 中 | 否 | S | 现有可钉 | 三频索引写死至 28(style_pulse_orb.dart:76-79、waveform_synthesizer.dart:101-118)，64 段档下 treble 实取中频，barCount 两档见 visualizer_types.dart:402 |
| APP2-108 | 确认 | 中 | 否 | S | 现有可钉 | 旧代次 finally 无条件 _loading=null、catch 无条件 _failed=true(visualizer_sprite_atlas.dart:132-136)，release 后新代次可被清标记/永久毒化(102-108) |
| APP2-109 | 确认 | 中 | 是 | M | 现有可钉 | 图集非 Listenable 无就绪通知(visualizer_sprite_atlas.dart:60-92)，Fluid 无图集直接 return 不画底色(style_fluid.dart:919-921)且无 backdrop(visualizer_viewport.dart:606-611)，失败永久 |
| APP2-110 | 确认 | 中 | 是 | M | 现有可钉 | ensureCompiled 见 failed 永不重试(gpu_shader_service.dart:97-99)，shaderFor 失败改状态不 notify(72-85)，_shaderCache 从不 dispose(49)，isReady 与按需编译口径矛盾(51-55) |
