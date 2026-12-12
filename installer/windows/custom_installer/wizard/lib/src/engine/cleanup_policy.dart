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
}) {
  final lines = <String>[
    '# AuraDSP Setup post-exit cleanup (hidden window)',
    'Start-Sleep -Seconds 2',
    // PowerShell 数组字面量不接受尾随逗号（会报「',' 后缺少表达式」），
    // 用单行 join；空列表自然得到 @()。
    '\$targets = @(${leftovers.map(psQuote).join(', ')})',
    'foreach (\$t in \$targets) {',
    '  for (\$i = 0; \$i -lt 8; \$i++) {',
    // INS-59：目录型 leftover（数据根整删失败入列）无 -Recurse 会在
    // 隐藏窗口触发确认提示无限挂起；-Recurse + -Confirm:$false 封死
    // 交互，启动侧再带 -NonInteractive（spawnHiddenCleanup*）。
    '    try { Remove-Item -LiteralPath \$t -Recurse -Force -Confirm:\$false -ErrorAction Stop; break }',
    '    catch { Start-Sleep -Milliseconds 500 }',
    '  }',
    '}',
    if (session.isNotEmpty)
      'Remove-Item -LiteralPath ${psQuote(session)} -Recurse -Force '
          '-Confirm:\$false -ErrorAction SilentlyContinue',
    // -EncodedCommand 形态无脚本文件，selfDelete=false 省略自删行。
    if (selfDelete)
      'Remove-Item -LiteralPath \$PSCommandPath -Force -Confirm:\$false '
          '-ErrorAction SilentlyContinue',
  ];
  return '${lines.join('\n')}\n';
}
