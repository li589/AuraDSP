import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/error_sink.dart';
import '../../core/media_track.dart';
import '../platform_profile.dart';
import '../port/media_session.dart';

/// Windows 宿主 SMTC (System Media Transport Controls) 媒体会话提供者
///
/// 通过 Windows.Media.Control 实时监听系统所有正在播放音频的应用（网易云音乐、QQ音乐、Spotify、Chrome等），
/// 提取实时曲目名称、艺术家、专辑及播放时序状态。
class WindowsSmtcProvider implements MediaSessionProvider {
  final StreamController<MediaTrackMetadata> _controller =
      StreamController<MediaTrackMetadata>.broadcast();

  Process? _process;
  StreamSubscription<String>? _stdoutSub;
  MediaTrackMetadata _lastTrack = MediaTrackMetadata.empty;
  bool _disposed = false;

  /// 主动停止标记：stop() 后不得再由 exitCode 回调自动重启（旧实现只在
  /// dispose 时检查 _disposed，关闭歌词后子进程仍每秒轮询且被自动拉起）。
  bool _stopped = true;

  /// 启动中标记：Process.start 是异步的，防止并发 start() 拉起两个进程。
  bool _starting = false;

  /// 启停代际（APP3-19）：每次 start/stop 递增。stop 后立刻
  /// start 时，先到的旧进程按代际不符被杀、不得冒充新进程；
  /// exit 回调只清理自身代际，不误清新进程簿记。
  int _generation = 0;

  @override
  Stream<MediaTrackMetadata> get trackStream => _controller.stream;

  /// 启动系统媒体监听进程
  @override
  void start() {
    if (_disposed || _starting || _process != null) return;
    if (PlatformProfile.os != 'windows') return;
    _stopped = false;
    _starting = true;
    final gen = ++_generation;

    try {
      const psScript = r'''
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]

function AwaitOp($op, $t) {
    $task = $asTaskGeneric.MakeGenericMethod($t).Invoke($null, @($op))
    $task.Wait(-1) | Out-Null
    return $task.Result
}

[Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media, ContentType=WindowsRuntime] | Out-Null
[Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media, ContentType=WindowsRuntime] | Out-Null

try {
    $mgrOp = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()
    $mgr = AwaitOp $mgrOp ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])

    # [用户实测 2026-11-30] App 被强杀/直接关窗时 Dart 侧 dispose 不会执行，
    # 本常驻进程会变成孤儿：继续每秒轮询，并持有 App 目录作为工作目录，
    # 导致退出后目录删不掉（PowerShell 占用）。记录父 PID，循环里每 5 秒
    # 轻量校验一次，父死即退。
    $parentPid = 0
    try {
        $parentPid = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
    } catch { }
    $tick = 0

    while ($true) {
        try {
            $tick++
            if (($tick % 5) -eq 1 -and $parentPid -gt 0) {
                $alive = $false
                try {
                    $pp = [System.Diagnostics.Process]::GetProcessById($parentPid)
                    $alive = ($null -ne $pp) -and (-not $pp.HasExited)
                } catch { $alive = $false }
                if (-not $alive) { exit }
            }
            $session = $mgr.GetCurrentSession()
            if ($session) {
                $propsOp = $session.TryGetMediaPropertiesAsync()
                $props = AwaitOp $propsOp ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
                $tl = $session.GetTimelineProperties()
                $pb = $session.GetPlaybackInfo()
                $isPlaying = ($pb.PlaybackStatus -eq [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus]::Playing)
                [PSCustomObject]@{
                    title = $props.Title
                    artist = $props.Artist
                    album = $props.AlbumTitle
                    isPlaying = $isPlaying
                    positionSec = $tl.Position.TotalSeconds - $tl.StartTime.TotalSeconds
                    durationSec = $tl.EndTime.TotalSeconds - $tl.StartTime.TotalSeconds
                } | ConvertTo-Json -Compress
            } else {
                '{"empty":true}'
            }
        } catch {
            '{"empty":true}'
        }
        [System.Threading.Thread]::Sleep(1000)
    }
} catch {
    '{"empty":true}'
}
''';

      Process.start(
        'powershell',
        [
          '-WindowStyle',
          'Hidden',
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          psScript,
        ],
        // [用户实测 2026-11-30] 子进程工作目录固定到系统临时目录：即使
        // 本常驻进程意外残留，也不会把 App 安装目录当 CWD 锁住（此前
        // 继承父进程 CWD，退出后整个发行目录删不掉）。
        workingDirectory: Directory.systemTemp.path,
        mode: ProcessStartMode.normal,
      ).then((proc) {
        if (gen == _generation) _starting = false;
        if (_disposed || _stopped || gen != _generation) {
          proc.kill();
          return;
        }
        _process = proc;

        _stdoutSub = proc.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(
          _handleOutputLine,
          onError: (e, st) => swallow(e, st),
          cancelOnError: false,
        );
        // 持续清空 stderr：否则管道缓冲区写满会让监听子进程阻塞
        proc.stderr.listen(
          (_) {},
          onError: (e, st) => swallow(e, st),
          cancelOnError: false,
        );

        proc.exitCode.then((_) {
          // APP3-19：只清理自身代际；旧进程退出不得清掉新进程
          // 簿记或为新进程安排重复重启。
          if (gen != _generation) return;
          if (identical(_process, proc)) _process = null;
          if (!_disposed && !_stopped) {
            Future.delayed(const Duration(seconds: 10), () {
              if (!_disposed && !_stopped && gen == _generation) start();
            });
          }
        });
      }).catchError((e, st) {
        if (gen == _generation) _starting = false;
        swallow(e, st);
      });
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 解析一行 SMTC JSON（纯函数，APP3-19）：empty/坏行返回
  /// null；负时长/位置钳制为 0；字段类型漂移不抛错。
  @visibleForTesting
  static MediaTrackMetadata? parseSmtcLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return null;
    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (e) {
      // swallow: SMTC 行格式漂移/截断是预期输入，解析失败即无元数据
      return null;
    }
    if (decoded is! Map) return null;
    final json = decoded;
    if (json['empty'] == true) return null;
    String str(String key) {
      final v = json[key];
      return v is String ? v.trim() : '';
    }

    double secs(String key) {
      final v = json[key];
      final d = v is num ? v.toDouble() : 0.0;
      return d.isFinite && d > 0 ? d : 0.0;
    }

    return MediaTrackMetadata(
      title: str('title'),
      artist: str('artist'),
      album: str('album'),
      isPlaying: json['isPlaying'] == true,
      position: Duration(milliseconds: (secs('positionSec') * 1000).round()),
      duration: Duration(milliseconds: (secs('durationSec') * 1000).round()),
    );
  }

  void _handleOutputLine(String line) {
    final track = parseSmtcLine(line);
    if (track == null) {
      if (_lastTrack.hasContent) {
        _lastTrack = MediaTrackMetadata.empty;
        if (!_controller.isClosed) _controller.add(_lastTrack);
      }
      return;
    }
    _lastTrack = track;
    if (!_controller.isClosed) _controller.add(track);
  }

  /// 主动停止监听子进程（关闭歌词 / 离开可视化页）。可再次 start() 恢复。
  @override
  void stop() {
    _stopped = true;
    _starting = false;
    _generation++;
    _stdoutSub?.cancel();
    _stdoutSub = null;
    _process?.kill();
    _process = null;
    // APP3-19：stop 发 empty 并清状态，消费方不留旧曲目。
    if (_lastTrack.hasContent) {
      _lastTrack = MediaTrackMetadata.empty;
      if (!_controller.isClosed) _controller.add(_lastTrack);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    _controller.close();
  }
}

