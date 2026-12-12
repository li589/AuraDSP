# -*- coding: utf-8 -*-
"""早期 vm-linux 文件同步工具（paramiko，文件清单为旧布局快照）。

凭据：密码走 VM_PASS 环境变量。主机密钥由 VM_KNOWN_HOSTS 指定受控
known_hosts，未知或变更即拒绝。2026-11-24（审查 F-2）：删除曾
硬编码在源码里的 VM_PASS 默认值——该口令已随仓库与 git 历史
分发，按已泄露对待，VM 侧应轮换。
"""
import os
import sys
import paramiko

# TLS-01: pin UTF-8 so Chinese status output cannot crash on
# cp1252/GBK consoles.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

FILES_TO_SYNC = [
    "README.md",
    "docs/40-回顾/插件健壮性治理与多通道拓扑优化-2026-11-05.md",
    "app/auradsp_app/lib/core/plugins/plugin_manager_slots.dart",
    "app/auradsp_app/lib/core/plugins/plugin_models.dart",
    "engine/plugins/api/plugin_host.h",
    "engine/plugins/driver/plugin_host_manager.cpp",
    "engine/plugins/driver/plugin_json.cpp",
    "engine/plugins/formats/clap/clap_instance.cpp",
    "engine/plugins/formats/vst2/vst2_instance.cpp",
    "engine/plugins/formats/vst2/vst2_metadata.cpp",
    "engine/plugins/formats/vst3/vst3_instance.cpp",
    "engine/plugins/platform/posix/host/plugin_host_client_posix.cpp",
    "engine/plugins/platform/posix/plugin_gui_x11.cpp",
    "engine/plugins/platform/posix/win32_compat.h",
    "engine/plugins/platform/win32/host/plugin_host_client.cpp",
    "engine/plugins/platform/win32/plugin_gui_win32.cpp",
    "test/smoke/test_iem_and_fabfilter.py",
    "app/auradsp_app/lib/core/state.dart",
    "app/auradsp_app/lib/features/chain_page.dart",
    "app/auradsp_app/lib/features/chain/chain_spectrum_analyzer.dart",
    "app/auradsp_app/lib/features/chain/chain_order_card.dart",
    "app/auradsp_app/lib/features/chain/chain_plugin_slots_card.dart",
    "app/auradsp_app/lib/features/chain/chain_scifi_flow_panel.dart",
    "app/auradsp_app/test/chain_spectrum_analyzer_test.dart",
    "app/auradsp_app/test/chain_scifi_flow_panel_test.dart",
    "app/auradsp_app/lib/core/state/state_events.dart",
    "app/auradsp_app/lib/features/shell.dart",
    "app/auradsp_app/lib/ui/widgets.dart",
    "app/auradsp_app/test/master_status_console_test.dart",
    "app/auradsp_app/lib/features/effects/arbmag_card.dart",
    "app/auradsp_app/lib/features/effects/bass_card.dart",
    "app/auradsp_app/lib/features/effects/bass_shaping_card.dart",
    "app/auradsp_app/lib/features/effects/comp_card.dart",
    "app/auradsp_app/lib/features/effects/convolver_card.dart",
    "app/auradsp_app/lib/features/effects/crossfeed_card.dart",
    "app/auradsp_app/lib/features/effects/ddc_card.dart",
    "app/auradsp_app/lib/features/effects/dyneq_card.dart",
    "app/auradsp_app/lib/features/effects/eq_card.dart",
    "app/auradsp_app/lib/features/effects/exciter_card.dart",
    "app/auradsp_app/lib/features/effects/filter_card.dart",
    "app/auradsp_app/lib/features/effects/gate_card.dart",
    "app/auradsp_app/lib/features/effects/haas_card.dart",
    "app/auradsp_app/lib/features/effects/loudness_card.dart",
    "app/auradsp_app/lib/features/effects/post_card.dart",
    "app/auradsp_app/lib/features/effects/reverb_card.dart",
    "app/auradsp_app/lib/features/effects/spatial_card.dart",
    "app/auradsp_app/lib/features/effects/stereo_card.dart",
    "app/auradsp_app/lib/features/effects/tube_card.dart",
]

def main():
    host = os.environ.get("VM_HOST", "192.168.204.130")
    user = os.environ.get("VM_USER", "li")
    password = os.environ.get("VM_PASS")
    if not password:
        raise SystemExit("VM_PASS 环境变量未设置（源码不再内置默认口令）")
    known_hosts = os.environ.get("VM_KNOWN_HOSTS")
    if not known_hosts:
        raise SystemExit("VM_KNOWN_HOSTS 环境变量未设置")
    if not os.path.isfile(known_hosts):
        raise SystemExit(f"known_hosts 不存在：{known_hosts}")
    remote_base = "/home/li/Workspace/AuraDSP"
    local_base = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

    ssh = paramiko.SSHClient()
    ssh.load_host_keys(known_hosts)
    ssh.set_missing_host_key_policy(paramiko.RejectPolicy())
    ssh.connect(hostname=host, username=user, password=password, timeout=10)
    sftp = ssh.open_sftp()

    print(f"Syncing {len(FILES_TO_SYNC)} files to {host}:{remote_base}...")
    failures = []
    for rel_path in FILES_TO_SYNC:
        local_path = os.path.join(local_base, *rel_path.split("/"))
        remote_path = f"{remote_base}/{rel_path}"
        remote_dir = os.path.dirname(remote_path)
        
        # Ensure remote dir
        try:
            sftp.stat(remote_dir)
        except IOError:
            ssh.exec_command(f"mkdir -p '{remote_dir}'")
            
        try:
            sftp.put(local_path, remote_path)
            print(f"  [OK] {rel_path}")
        except Exception as e:
            failures.append(rel_path)
            print(f"  [FAIL] {rel_path}: {e}")

    sftp.close()
    ssh.close()
    if failures:
        print(f"{len(failures)} file(s) failed to sync: {', '.join(failures)}")
        sys.exit(1)
    print("All files synced successfully.")

if __name__ == "__main__":
    main()
