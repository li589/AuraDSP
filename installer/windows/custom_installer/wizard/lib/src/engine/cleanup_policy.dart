/// 退出后清理脚本生成（纯逻辑，可单测）。
///
/// 背景：原实现用可见 cmd 窗口执行 `ping -n 3 & rmdir /s /q`，
/// 用户一点击/选中窗口文字就进入 QuickEdit「选择」模式，控制台挂起，
/// 窗口永远关不掉。改为由 ShellExecute(SW_HIDE) 启动的隐藏 PowerShell
/// 脚本：先等向导进程退出，再重试删除被占用文件、清理会话目录、自删。
library;

/// PowerShell 单引号字符串字面量转义。
String psQuote(String value) => "'${value.replaceAll("'", "''")}'";

String buildCleanupScript({
  required String session,
  required List<String> leftovers,
  bool selfDelete = true,
  int? waitPid,
  String? removeDir,
}) {
  final lines = <String>[
    '# AuraDSP Setup post-exit cleanup (hidden window)',
    // 清理脚本不得继承安装目录/会话目录作为当前目录，否则 PowerShell
    // 自身会占用目录导致后续删除失败。
    'Set-Location -LiteralPath \$env:TEMP -ErrorAction SilentlyContinue',
    if (waitPid != null) ...[
      // 等待向导进程真正退出：静默/交互出口都在退出前启动本脚本。
      '\$waitPid = $waitPid',
      'for (\$i = 0; \$i -lt 120; \$i++) {',
      '  if (-not (Get-Process -Id \$waitPid -ErrorAction SilentlyContinue)) { break }',
      '  Start-Sleep -Milliseconds 250',
      '}',
    ],
    // 先删会话目录：提权 bootstrapper 等它消失后才退出，从而释放
    // 正在运行的 uninstall.exe 映像锁，后面的残留重试才能成功。
    if (session.isNotEmpty)
      'Remove-Item -LiteralPath ${psQuote(session)} -Recurse -Force '
          '-Confirm:\$false -ErrorAction SilentlyContinue',
    // PowerShell 数组字面量不接受尾随逗号（会报「',' 后缺少表达式」），
    // 用单行 join；空列表自然得到 @()。
    '\$targets = @(${leftovers.map(psQuote).join(', ')})',
    'foreach (\$t in \$targets) {',
    '  for (\$i = 0; \$i -lt 40; \$i++) {',
    // INS-59：目录型 leftover（数据根整删失败入列）无 -Recurse 会在
    // 隐藏窗口触发确认提示无限挂起；-Recurse + -Confirm:\$false 封死
    // 交互，启动侧再带 -NonInteractive（spawnHiddenCleanup*）。
    '    try { Remove-Item -LiteralPath \$t -Recurse -Force -Confirm:\$false -ErrorAction Stop; break }',
    '    catch { Start-Sleep -Milliseconds 500 }',
    '  }',
    '}',
    // 卸载后回收空安装目录；非空（保留用户数据）时静默失败。
    if (removeDir != null && removeDir.isNotEmpty)
      'Remove-Item -LiteralPath ${psQuote(removeDir)} -Force '
          '-Confirm:\$false -ErrorAction SilentlyContinue',
    // -EncodedCommand 形态无脚本文件，selfDelete=false 省略自删行。
    if (selfDelete)
      'Remove-Item -LiteralPath \$PSCommandPath -Force -Confirm:\$false '
          '-ErrorAction SilentlyContinue',
  ];
  return '${lines.join('\n')}\n';
}
