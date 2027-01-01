// part of state.dart —— P6 按区拆分，extension 包装零逻辑改动。
part of '../state.dart';

/// 音频处理模式核心（跨平台共用）+ 范式切换入口。
///
/// Windows 管线/VAIO/APO/ASIO 大块已迁 state_audio_pipeline.dart（B3，
/// 2026-12-03，纯搬移零行为变更）；本文件只保留模式 id 分发、范式
/// 类别、分模式声道能力与显示声道收敛——这些在三个平台共用。

extension AudioModesState on AppModel {
  /// VB 启动/切换时随 vbmode 下发的期望工作声道数（能力钳制后）。
  /// 自动档取统一生效值（VB 为协商宽，默认 8），手动档按用户档位钳制；
  /// 非 VB 模式返回 null。
  int? _vbDesiredChannels() {
    if (audioMode != 'vbcallback') return null;
    final cap = _capabilityChForMode();
    if (channelsCountMode == 1) {
      return clampChannelsToCapability(channelsCount, cap ?? 8);
    }
    return autoEffectiveChannelCount ?? AudioModesState._normCh(cap ?? 8);
  }

  /// 音频处理模式切换：非法 id 直接忽略；合法即落盘 + 通知。
  /// vbcallback/asio 切入/切出时联动 isolate 启停对应桥（WASAPI 路径随之
  /// 暂停/恢复）；其余模式当前仅持久化选择（引擎接线待后续版本，重启生效）。
  ///
  /// 离开 sysapo 的前置（业主 2026-11-12）：仍有端点附加时先把
  /// APO 全部卸载再切换——卸载是提权异步操作，本函数在此拦截：
  /// 置 apoDetachBlocking（UI 禁选 + 等待动画）、吞掉等待期间的
  /// 一切切换请求，卸载成功后以原目标续行本函数；失败则留在
  /// sysapo 并回滚各 setter 预写的范式/附加字段 + 错误通知。
  /// 无端点附加时（从未附加/已手动卸载）不等待、直接切换。
  void setAudioMode(String id) {
    _displayGen++; // S3：模式变更 → 显示合成可覆盖
    final valid = AudioModes.normalize(id);
    // Android 形态切换（B5c/M-A4）：停当前 → 切目标。
    // 离开 Root 时释放全局效果；切入 Root 时停掉捕获泵——否则会出现
    // "模式已切、旧通道仍在处理"的双通道假象。按用户选择的目标 id
    // （归一前）判意图：非 Android 宿主的归一会在测试/桌面把 id 折回
    // 平台默认，用归一后的值判会丢掉"切去 Root"的意图。
    final requestedAndroidMode = AndroidProcessingMode.fromId(id);
    final enteringRoot = requestedAndroidMode?.requiresRoot ?? false;
    final enteringSystemFx =
        requestedAndroidMode == AndroidProcessingMode.systemFx;
    // 第 9 轮 owner 反馈：切换处理模式自动关闭引擎（旁路 + 电源灭）。
    // 同族内切（Root 经典 ↔ 增强）也必须释放旧效果/停守望，不能沿用
    // 旧模式的 attached 状态让电源保持亮着。
    final fromAndroidMode = AndroidProcessingMode.fromId(audioMode);
    final switchingAndroidMode = fromAndroidMode != null &&
        requestedAndroidMode != null &&
        fromAndroidMode != requestedAndroidMode;
    // 系统全局模式的效果白名单（2026-12-04）：进入时把不可映射的效果真正
    // 关掉（UI 里它们的开关已置灰），离开时按快照恢复。快照只在进入时
    // 建立，重复点选同一模式不会重复关闭/恢复。
    final wasSystemFx = audioMode == AndroidProcessingMode.systemFx.id;
    if (!enteringRoot || switchingAndroidMode) {
      if (rootEffectAttached) {
        unawaited(_detachRootEffectQuiet());
      } else {
        // 作废尚未完成的 attach 请求，避免切出后异步完成又改写状态
        _rootEffectOpGen++;
      }
    }
    if (!enteringSystemFx || switchingAndroidMode) {
      if (systemFxAttached) {
        unawaited(_detachSystemFxQuiet());
      } else {
        _systemFxOpGen++;
      }
    }
    final enteringCaptureMode = valid == 'rootless' ||
        valid == 'rootless_attach' ||
        valid == 'rootless_shizuku';
    if (enteringRoot ||
        enteringSystemFx ||
        switchingAndroidMode ||
        (enteringCaptureMode && audioMode != valid)) {
      if (captureOn || _captureStarting) {
        unawaited(_stopCaptureQuiet());
      } else {
        _captureOpGen++;
      }
    }
    if (audioMode == 'sysapo' && valid != 'sysapo') {
      if (apoDetachBlocking) return; // 卸载在途：吞掉反复切换
      if (apoAnyAttached || apoInstalledEndpoints.isNotEmpty) {
        apoDetachBlocking = true;
        _pendingModeAfterDetach = valid;
        _notifyUi();
        _runApoDetachThenMode();
        return;
      }
    }
    if (audioMode == 'asio' && valid != 'asio') {
      _invalidateAsioVirtualChannelRequest();
    }
    config.modeCategory = AudioModes.categoryForMode(valid);
    if (config.modeCategory == AudioModes.categoryAttachment) {
      config.attachmentMode = (valid == 'vbcallback')
          ? AudioModes.attachVoicemeeterApi
          : AudioModes.attachSysApo;
    } else {
      if (config.modeCategory == AudioModes.categoryPipeline) {
        if (config.pipelineInput == AudioModes.inputAsioDriver) {
          config.pipelineInput = AudioModes.inputVaio;
        }
        if (config.pipelineOutput == AudioModes.outputAsioClient) {
          config.pipelineOutput = AudioModes.outputVaio;
        }
      }
      // 模式↔输出端多对一：覆写口径收敛在
      // AudioModes.pipelineOutputForMode（非损，见其注释）。
      // Linux 不写（细审 R-D L8）：该纯函数是 Windows 管线
      // 口径，Linux 下会把 pipelineOutput 覆写成 'wasapi'
      // 惰性落盘（Linux 无消费者，污染配置无收益）。
      // 只有 Windows 管线模式维护 pipelineOutput；Linux/Android 不改写。
      if (PlatformProfile.isWindows) {
        config.pipelineOutput =
            AudioModes.pipelineOutputForMode(valid, config.pipelineOutput);
      }
    }
    if (valid == audioMode && config.audioMode == valid) return;
    // P2 边界：模式切换会重建引擎链路（插件重挂）——先把各槽 A/B 预设
    // 落盘并清理编辑器状态，避免调音丢失/锁定卡死。
    pluginManager.onAudioModeSwitching();
    final wasVb = audioMode == 'vbcallback';
    final isVb = valid == 'vbcallback';
    final wasAsio = audioMode == 'asio';
    final isAsio = valid == 'asio';
    final wasVaio = audioMode == 'vaio';
    final isVaio = valid == 'vaio';
    final wasSysApo = audioMode == 'sysapo';
    final isSysApo = valid == 'sysapo';
    final linuxModeBefore = audioMode;
    audioMode = valid;
    config.audioMode = valid;
    // F-3：VB 多总线标志随模式切换更新。必须在 onAudioModeSwitching
    // （用旧语义落盘）之后、重挂恢复（异步事件）之前——恢复路径据此
    // 决定 -1 路是否合法。
    pluginManager.setVbMultiBus(isVb);
    pluginManager.setApoShadow(
        AudioModes.capsFor(valid).pluginProcessing == PluginProcessing.apo);
    persistRoutingChange();
    // 系统全局模式的效果白名单（2026-12-04）：模式落定后，进入时快照并
    // 真正关闭不可映射效果（UI 里它们的开关已置灰），离开时按快照恢复。
    // 放在 persistRoutingChange 之后：保持「模式类 setter 必须经它落盘」
    // 的源码不变量窗口不变。
    if (PlatformProfile.isAndroid && enteringSystemFx && !wasSystemFx) {
      _suspendEffectsForSystemFx();
    } else if (PlatformProfile.isAndroid &&
        !enteringSystemFx &&
        wasSystemFx) {
      _resumeEffectsAfterSystemFx();
    }
    if (wasVb != isVb) {
      // 进桥先推掩码（isolate 记 session 变量，start 时同步进桥；桥未起时仅记录）。
      if (isVb) {
        _toIso?.send({'cmd': 'setBusMask', 'mask': vbBusMask});
        _toIso?.send({'cmd': 'setPluginGroupMask', 'mask': vbPluginGroupMask});
        _toIso?.send({'cmd': 'setPluginAutoProtect', 'on': config.vbAutoProtect});
      }
      _sendVizProducerCommand({
        'cmd': 'vbmode',
        'on': isVb,
        if (isVb) 'channels': _vbDesiredChannels(),
      });
      if (!isVb) {
        vbActive = false;
        vbInfo = {};
        // 契约（state.dart vbNegotiatedCh）：null = 桥未运行。离开 VB
        // 必须清掉上次协商宽，否则再次进入 VB 的瞬间会拿旧宽当能力
        // （旧会话若协商过 2，engine 会被钳在 2，直到心跳改变才回升）。
        vbNegotiatedCh = null;
      }
    }
    if (wasAsio != isAsio) {
      // 切入 ASIO 即停测试源（第四十九轮 S3）：ASIO 链路
      // 下测试源无效，状态先清干净，不留假播放态。
      if (isAsio && sourceKind.isNotEmpty) setSource('stop');
      // asiomode 内部自带 detect（无论能否启动都回 asiodrivers 事件给设置页）。
      // 第七轮 S2：开关总闸压过模式直发起桥（见 _pipelineIoSuppressed）。
      if (!(isAsio && _pipelineIoSuppressed)) {
        _sendVizProducerCommand({
          'cmd': 'asiomode',
          'on': isAsio,
          'driver': config.asioDriver,
          'bufSize': config.asioBufSize,
          'outPair': config.asioOutPair,
          'flavor': config.asioFlavor,
          'muted': _asioVirtualMuted,
        });
      }
      if (!isAsio) {
        asioActive = false;
        asioInfo = {};
      }
    }
    if (wasVaio != isVaio) {
      // 全接线：Windows 管线类别下链路由 composeChain 决定——
      // 合成链为 capture/asio 时不按模式发 vaiomode，统一由
      // 本函数末尾的 applyPipelineChain 分发（防先起 VAIO 桥
      // 再被捕获链/ASIO 桥拆掉的空转）。
      final chainBlocksVaio = isVaio &&
          PlatformProfile.supportsBridges &&
          config.modeCategory == AudioModes.categoryPipeline &&
          (pipelineChain != PipelineChain.vaio || _pipelineIoSuppressed);
      if (!chainBlocksVaio) {
        _sendVizProducerCommand({
          'cmd': 'vaiomode',
          'on': isVaio,
          'outputEndpoint': config.vaioOutputEndpoint,
          'monitorMirror': config.monitorMirroring,
          'outputVaio': vaioBridgeOutputVaio,
        });
        // 崩溃断路器联动：手动进入 VAIO = 知情接管，解除跳过；
        // 离开 VAIO（桥干净停）= 解除布防。布防不在此处——
        // 2026-12-02 改为桥真跑起来（vaiostatus 上升沿）才布
        // 防：旧口径在下发启动命令时就布防，驱动未装/启动必
        // 失败时也落标记，App 再被外力杀掉就凭空跳闸。
        if (isVaio) {
          vaioBootGuardTripped = false;
        } else {
          _disarmVaioGuard();
        }
      }
      if (!isVaio) {
        vaioActive = false;
        vaioInfo = {};
      }
    }
    if (PlatformProfile.isLinux && linuxModeBefore != valid) {
      // ADR-012 D-5：Linux 模式变化时让 isolate 重组管线（virtual 建
      // 虚拟 sink + monitor 采集；driver 接 snd-aloop 源）。
      _sendVizProducerCommand({'cmd': 'linuxmode', 'mode': valid});
    }
    // APO 真处理通道（P1）：sysapo 生效期间让 isolate 轮询 APO
    // 回传块（电平/频谱合成 viz），并在进入时全量重发参数块；
    // 离开 sysapo 即停读。isolate 侧非 Windows 永久静默，无副作用。
    _sendVizProducerCommand({
      'cmd': 'apotelemetry',
      'on': valid == 'sysapo',
      'endpointId': selectedApoEndpointId,
    });
    if (valid == 'sysapo') {
      applyApoFileEffectPolicy();
      _toIso?.send({'cmd': 'apopublish'});
    } else if (apoEngineActive || apoEngineFault) {
      // 离开 sysapo：引擎状态面复位（读者已停，不再有事件回填）。
      apoEngineActive = false;
      apoEngineFault = false;
      apoEngineRate = 0;
      apoEngineChannels = 0;
      apoParamsApplied = 0;
      apoLoadStage = 0;
      apoLoadErr = 0;
    }
    applyPipelineChain();
    _sendChCap(); // S2：模式变更 → 按新模式重算能力下发
    // ENG-03 流边界：桥/APO 模式进出无 isolate 内嵌调用点，
    // 在此收口补发；capture 链由 capturemode 内嵌、Linux 由
    // linuxmode 内嵌覆盖，不重复发（见 _sendStreamBoundary）。
    if ((wasVb != isVb ||
            wasAsio != isAsio ||
            wasVaio != isVaio ||
            wasSysApo != isSysApo) &&
        pipelineChain != PipelineChain.capture) {
      _sendStreamBoundary();
    }
    _notifyUi();
    // 全面复审 S4（ENG-2）：桥模式期间改过的采样率只落了盘，
    // isolate 仍按生成率运行——切回进程内模式（含 sysapo 影子
    // 引擎）时对账：生成率 != 配置率则重启 isolate 使新率生效
    // （此前永不生效：面板显示新率、引擎跑旧率）。
    if (valid != 'vbcallback' && valid != 'asio' && valid != 'vaio' &&
        isolateSpawnSampleRate != 0 &&
        isolateSpawnSampleRate != config.sampleRate) {
      _pendingRestartPush = true;
      _restartIsolate();
    }
  }

  /// ADR-009: 切换音频范式（附加模式 vs 普通管线模式）；
  /// 2026-11-20 ASIO 重构起第三范式 ASIO（子形态见 setAsioFlavor）。
  void setModeCategory(String category) {
    if (category != AudioModes.categoryAttachment &&
        category != AudioModes.categoryPipeline &&
        category != AudioModes.categoryAsio) {
      return;
    }
    config.modeCategory = category;
    if (category == AudioModes.categoryPipeline) {
      // 回管线范式：管线对里的 ASIO 残留已无对应选项（ASIO
      // 已升独立范式、管线选择器不再提供），按既有口径降为
      // VAIO（pipelineOutputForMode 对模式直切的同款处理）。
      if (config.pipelineInput == AudioModes.inputAsioDriver) {
        config.pipelineInput = AudioModes.inputVaio;
      }
      if (config.pipelineOutput == AudioModes.outputAsioClient) {
        config.pipelineOutput = AudioModes.outputVaio;
      }
    }
    if (category == AudioModes.categoryAsio) {
      // 进入 ASIO 范式先按已存子形态把管线对拨到位，合成链
      // 才恒为 asio（composeChain 仍以管线对为真相，S1 行为
      // 等价搬家；新卡呈现留 S2）。
      _applyAsioFlavorToPair();
    }
    final composed = AudioModes.composeMode(
      category: category,
      attachmentMode: config.attachmentMode,
      pipelineOut: config.pipelineOutput,
    );
    if (composed != audioMode) {
      setAudioMode(composed);
    } else {
      persistRoutingChange();
      _notifyUi();
    }
  }

  /// 对账入口保留即时清屏；实际 source/mode/restart 命令在各自下发点推进
  /// 代际。空对账只清屏、不推进，避免 UI 与 isolate 代际分裂。
  void _syncVizSourceOnSwitch() {
    final expected = expectedVizBackend;
    if (_vizSourceBaseline != expected) _vizSourceBaseline = expected;
    vizSource = null;
    _vizLastFrameAt = null;
    _vizSilentSince = null;
    _clearVizState();
  }

  /// 第四十五轮 S2：分模式声道能力（**设备事实**，状态侧唯一
  /// 权威计算点；user 裁定 2026-11-17）。返回 null = 状态侧无
  /// 确知量、不下发——由 isolate 侧真源决定（ASIO 起桥预置 /
  /// 本地泵 devCh 连续喂入）。非 Windows 恒 null（Linux 链不
  /// 消费 chcap，泵 devCh 自行喂入）。
  ///
  /// - sysapo：选中端点 mix 声道（未知 → 8 不钳）；
  /// - vbcallback：VB 协商声道（S3，未协商 → 8）；
  /// - 管线 capture 链：WASAPI 入 + WASAPI 出取 min{入，出}；
  ///   输出轴为 VAIO 时取 min{入，VAIO 端点}（WASAPI 输出字段此时
  ///   只是镜像目标，不参与钳制），单侧未知取已知侧，全未知 → 8；
  /// - 管线 vaio 链：VAIO 本体 8，上限 = VAIO 端点自身格式声道；
  ///   VAIO→WASAPI 另与 vaioOutputEndpoint 扫描声道取 min，镜像
  ///   端点（VAIO→VAIO）不参与钳制，未扫到/未知 → 8；
  /// - 管线 asio 链：虚拟形态取驱动档位宽度（遥测活跃时以 dawCh
  ///   回读为准，见 [_asioVirtualWorkCh]），Client 形态 null
  ///   （isolate 起桥预置）；
  /// - auto：null。
  int? _capabilityChForMode() {
    // Linux（2026-12-09 7.1 走带实测修订，取代 2026-12-08 补线
    // 口径）：只有用户显式选定的实体 sink 提供能力（见
    // linuxOutputCapabilityCh）。跟随默认时默认 sink 可能就是
    // 虚拟 sink 本人，旧口径拿它的宽度当能力 = 量自己，与 sink
    // 重建赛跑读到旧宽即把输出流钳死（实测 user=8 能力成 6、
    // 输出流只开 6ch）。跟随默认返回 null 不钳：引擎宽由用户
    // 设置决定、输出流在 isolate 侧随引擎宽跟随重开。
    if (PlatformProfile.isLinux) {
      return linuxOutputCapabilityCh(
        selectedSink: config.linuxOutputSink,
        virtualSinkName: linuxVirtualSinkName,
        sinkChannels: linuxSinkChannels,
      );
    }
    if (!PlatformProfile.isWindows) return null;
    if (audioMode == 'sysapo') return _selectedApoEndpointCh() ?? 8;
    if (audioMode == 'vbcallback') return vbNegotiatedCh ?? 8;
    // ASIO 范式与管线范式共用同一合成链（ASIO 只是管线形态的一对
    // 特例值）。此前只判 categoryPipeline，ASIO 范式整块被跳过 →
    // 能力恒 null、chcap 从不下发，isolate 侧保留上一模式的旧值。
    if (modeCategory == AudioModes.categoryPipeline ||
        modeCategory == AudioModes.categoryAsio) {
      final chain = AudioModes.composeChain(
          input: config.pipelineInput, output: config.pipelineOutput);
      // ASIO 范式只认 asio 链：启动早期管线对尚未按子形态拨形时，
      // 旧存量值可能合成出 capture/vaio，此时不越权给能力（等
      // setAsioFlavor 拨形后自会重算）。
      if (modeCategory == AudioModes.categoryAsio &&
          chain != PipelineChain.asio) {
        return null;
      }
      switch (chain) {
        case PipelineChain.capture:
          // 输出轴为 VAIO 时主输出是 VAIO 端点（8 宽能力，镜像可
          // 下混），不能再拿 WASAPI 输出字段（此时是镜像目标）的
          // 声道数钳制引擎——第 9 轮：镜像/系统默认输出为立体声时
          // 虚拟麦克风被钳成 2ch，多声道与电平异常。
          final i = _scanChForCapability(config.pipelineInputDevice);
          if (config.pipelineOutput == AudioModes.outputVaio) {
            final v = vaioRenderEndpoint?.ch ?? 0;
            if (i != null && v > 0) return i < v ? i : v;
            return i ?? (v > 0 ? v : 8);
          }
          final o = _scanChForCapability(config.pipelineOutputDevice);
          if (i != null && o != null) return i < o ? i : o;
          return i ?? o ?? 8;
        case PipelineChain.vaio:
          // 生效声道 = min{输入（VAIO 端点自身系统格式）, 输出
          // （WASAPI 物理主路端点扫描）, 8} 再与用户设置钳。
          // 输出轴为 VAIO（处理后环 + 可选镜像）时主输出仍是 VAIO，
          // 镜像端点不参与能力钳制；vaioRenderEndpoint 未扫到（未装
          // 驱动）时该项不入 min。
          final v = vaioRenderEndpoint?.ch ?? 0;
          var cap = 8;
          if (v > 0 && v < cap) cap = v;
          if (config.pipelineOutput != AudioModes.outputVaio) {
            final o = _scanChOf(config.vaioOutputEndpoint);
            if (o != null && o < cap) cap = o;
          }
          return cap;
        case PipelineChain.asio:
          return _asioVirtualWorkCh();
      }
    }
    return null;
  }

  /// 设备值（id/名/空=默认回录）对应端点扫描声道数（未知 = null）。
  /// 空值解析为系统默认渲染端点（默认输入是回录，默认输出是渲染）。
  int? _scanChForCapability(String value) {
    if (value.isEmpty) {
      for (final d in wasapiDevices) {
        if (d.id == defaultRenderId && d.ch > 0) return d.ch;
      }
      return null;
    }
    for (final d in wasapiDevices) {
      if (d.id == value || d.name == value) {
        return d.ch > 0 ? d.ch : null;
      }
    }
    return null;
  }

  /// 当前尚未被驱动实例精确 token 确认的虚拟 ASIO 请求宽度。
  int? get _pendingAsioVirtualRequestCh {
    if (audioMode != 'asio') return null;
    if (config.asioFlavor != AudioModes.asioVirtual) return null;
    final request = _asioVirtualChannelRequests[this];
    final requested = request?.requestedCh;
    if (request == null ||
        requested == null ||
        request.acknowledgedRequestSeq == request.requestSeq) {
      return null;
    }
    return requested;
  }

  /// T5（2026-12-17，owner 裁定 B）：待确认的虚拟 ASIO 档位宽度。
  ///
  /// UI 用它显式呈现「已请求、驱动尚未确认」的状态；语义仍是 sticky——
  /// 不因超时自动回落（与 asio_virtual_channels_test 的既有断言一致）。
  int? get asioVirtualPendingChannels => _pendingAsioVirtualRequestCh;

  /// ENG-03 流边界下发（普通 send，不走 _sendVizProducerCommand：
  /// 边界不清屏、不推进 viz 代际，生产者未换时误清会闪屏）。
  /// 分工防重复：本地源切换、capturemode/capturerestart attach、
  /// linuxmode applyMode、linuxreopen reopen 已在 isolate 内嵌
  /// 调用 streamBoundary，state 侧只补无内嵌点的收口——桥/APO
  /// 模式进出（setAudioMode）、管线输入/输出改选落到桥链、
  /// ASIO 子形态/驱动参数、VAIO 输出端点/镜像、APO 目标端点。
  /// 重复调用本身无害（仅置请求位、RT 块首消费），分工只是
  /// 避免语义噪与无谓命令流量。桥/APO 期间本地 handle 是影子，
  /// 请求位在本地链恢复处理时消费，清掉进桥前的粘滞。
  void _sendStreamBoundary() {
    send({'cmd': 'streamBoundary'});
  }

  /// 把分模式能力发给 isolate 钳制器（第四十二轮 S1 立 chcap，
  /// 第四十五轮 S2 泛化到全模式）。触发集 = 模式/选择/扫描/
  /// 协商变化（各 setter、设备刷新、vbstatus、isolate ready）。
  void _sendChCap() {
    final cap = _capabilityChForMode();
    // APP1-06：cap=null（不钳制）也要下发（按上限 8），否则 isolate
    // 保留上一模式的旧能力，切回后仍被旧值钳死。
    _toIso?.send({'cmd': 'chcap', 'ch': capabilityCommandChannels(cap)});
    if (cap != null && channelsCountMode == 1) {
      // 取证（2026-12-10 偶发「切声道数无效」）：设置值高于当前
      // 输出路径能力时留痕，下次复现可直接从日志读出钳制来源。
      final eff = clampChannelsToCapability(channelsCount, cap);
      if (eff < channelsCount) {
        dbgLog('chcap: user=$channelsCount clamped to $eff '
            '(cap=$cap mode=$audioMode)');
      }
    }
    // 自动档统一生效值下发（2026-12-03）：capture/vaio 链在
    // 自动档把 eff 作为工作声道真正下发。此前 chcap 只喂钳
    // 制器、自动档引擎宽由泵自选——状态层 min 不生效、选项
    // 块文案读无人回写的镜像恒停 2 而实际跑 7.1（真机实报）。
    // 只经 setInt 派发，不回写 channelsCount：手动镜像保持
    // 用户上次手动值，切回手动时按它恢复（setChannelsCountMode）。
    final eff = autoEffectiveChannelCount;
    if (eff == null) {
      _autoEffChSent = 0;
    } else if (eff != _autoEffChSent) {
      _autoEffChSent = eff;
      setInt('channels.count', eff);
    }
  }

  // ── 第四十二轮 S3：显示声道数即时合成 ────────────────────
  // 主页电平布局/链输入级等显示面只认 vizChannelCount，而它
  // 此前仅由 viz 事件（音频流动时）更新：静默改声道设置/端点
  // 改格式后显示纹丝不动、要等出声（user 实测）。现改为：流
  // 活跃（2 秒内有声道事件）用流真值，其余时刻由配置 + 设备
  // 格式 + S1 钳制即时合成，并经 _notifyUi 收敛推入。

  /// viz 声道事件到达时登记流真值（state_events 调用）。
  /// 登记的是经生效宽钳制后的显示宽（第四十六轮 S1），
  /// 不是原始流宽。
  bool noteStreamChannelCount(int cc, {int? eventTimestampMs}) {
    if (_asioStreamInvalidatedAtMs > 0 &&
        eventTimestampMs != null &&
        eventTimestampMs < _asioStreamInvalidatedAtMs) {
      return false;
    }
    _streamCh = clampStreamChForDisplay(cc);
    _lastVizChAt = DateTime.now();
    return true;
  }

  /// 第四十六轮 S1：流宽进显示前按生效宽钳制。APO 遥测的
  /// chCount 是端点流格式宽（设 5.1 放 7.1 仍报 8），主页
  /// 直认 vizChannelCount——不钳则显示跟着内容走，且播放
  /// 中改声道数量会被恒活跃的流真值钉死不变（user 实测
  /// 两例）。口径：手动 = min{流宽， clamp（设置， 能力）}；
  /// 自动 = min{流宽， 能力（已知时）}。原始流宽仍由事件
  /// 侧用于 stageCh 切片等来源真相用途，不经此处。
  int clampStreamChForDisplay(int cc) {
    if (cc <= 0) return cc;
    final pending = _pendingAsioVirtualRequestCh;
    if (pending != null) return _normCh(pending);
    var eff = cc;
    final cap = _displayCapCh();
    if (channelsCountMode == 1) {
      var want = channelsCount;
      if (cap != null) want = clampChannelsToCapability(want, cap);
      if (eff > want) eff = want;
    } else if (cap != null && eff > cap) {
      eff = cap;
    }
    return _normCh(eff);
  }

  bool get _streamChLive =>
      _lastVizChAt != null &&
      _streamCh > 0 &&
      DateTime.now().difference(_lastVizChAt!) <
          const Duration(seconds: 2);

  static int _normCh(int ch) => ch >= 8 ? 8 : (ch >= 6 ? 6 : (ch >= 4 ? 4 : 2));

  /// 显示侧钳制能力：与 isolate 生效口径同源——直接取 S2 的
  /// 分模式能力计算（第四十五轮起单一真相；r44 版只覆盖
  /// sysapo 与管线输出侧，现含管线入侧 min 与 VAIO/VB）。
  /// 流活跃时 _streamCh 真值优先于合成；唯一例外是尚未确认的虚拟
  /// ASIO 档位请求，它必须压过旧实例的预确认流宽。
  int? _displayCapCh() => _capabilityChForMode();

  /// 显示用工作声道数（合成口径见上）。
  int get displayChannelCount {
    // P3（2026-12-06）：Root 模式下音频不在本进程跑，`_streamChLive` 永不
    // 为真、手动档也只是「请求值」——HAL 的 `session.state` 报的数据面
    // 宽度才是唯一真值。有真值先于一切合成分支；无真值（Rootless /
    // 桌面 / 未读到）完全走原逻辑。
    final session = _rootSessionDisplayChannels;
    if (session != null) return session;
    final pending = _pendingAsioVirtualRequestCh;
    if (pending != null) return _normCh(pending);
    if (_streamChLive) return _streamCh;
    if (channelsCountMode == 1) {
      var want = channelsCount;
      final cap = _displayCapCh();
      if (cap != null) {
        want = clampChannelsToCapability(want, cap);
      }
      return _normCh(want);
    }
    // 虚拟 ASIO：自动档不再看 App 自身引擎镜像（该引擎不参与处理，
    // 镜像常年是 2）——直接采用驱动档位宽度（遥测活跃时经 dawCh 回读）。
    final asioCh = _asioVirtualWorkCh();
    if (asioCh != null) return _normCh(asioCh);
    if (audioMode == 'sysapo') {
      final devCh = _selectedApoEndpointCh();
      if (devCh != null) return _normCh(devCh);
    }
    // 自动档管线链：显示读统一生效值（2026-12-03），不再读
    // channelsCount 镜像——WASAPI 链无人回写该镜像、恒停默
    // 认 2 而实际跑 7.1，正是真机实报的脱节根源。
    final aec = autoEffectiveChannelCount;
    if (aec != null) return aec;
    return effectiveChannelCount;
  }

  /// 手动档的生效声道数（能力钳制后）。UI 用它在设置值高于当前
  /// 输出路径能力时给出诚实说明；与 isolate 的生效口径同源。
  int get effectiveManualChannelCount {
    if (channelsCountMode != 1) return channelsCount;
    final cap = _capabilityChForMode();
    return cap == null
        ? channelsCount
        : clampChannelsToCapability(channelsCount, cap);
  }

  /// 把合成值推入 vizChannelCount（流活跃时不推，免与真值打架；
  /// 未确认的虚拟 ASIO 请求例外，必须覆盖旧实例流宽）。
  ///
  /// 覆盖门（收口复验修正）：vizChannelCount 的现值若非零、且
  /// 从未有过流事件、且自上次合成以来无显示相关变更，则它
  /// 只能是外部刚写入的真值（如测试注入的流声道数），合成值
  /// 不得覆盖——合成只接管三类情形：从未写入（0）、流已停
  /// （有过流事件）、显示相关状态变更之后（代际递增）。
  void refreshDisplayChannelCount() {
    // 复核（2026-12-17）：与 _notifyUi 同口径，dispose 后不得再写 viz notifier。
    if (_disposed) return;
    final pending = _pendingAsioVirtualRequestCh;
    if (pending == null && _streamChLive) return;
    if (pending == null &&
        vizChannelCount.value != 0 &&
        _lastVizChAt == null &&
        _displayGen == _displayGenConsumed) {
      return;
    }
    final d = displayChannelCount;
    if (vizChannelCount.value != d) vizChannelCount.value = d;
    _displayGenConsumed = _displayGen;
  }
}
