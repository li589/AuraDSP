#!/system/bin/sh
# customize.sh — runs on-device during module install (ksud).
# Snapshot the stock soundfx directory so boot-time overlay can restore it.
# (The tmpfs overlay replaces the directory contents; without this snapshot
#  the stock vendor effect libs would vanish after reboot.)
# The audio_effects_config.xml is patched on-device at boot from the stock
# odm file — nothing device-specific ships inside the zip.

ui_print "- AuraDSP effect library module"

if [ ! -d /vendor/lib64/soundfx ]; then
  abort "! /vendor/lib64/soundfx not found — unsupported device"
fi
if [ ! -f /odm/etc/audio_effects_config.xml ]; then
  abort "! /odm/etc/audio_effects_config.xml not found — unsupported device"
fi

ui_print "- Snapshotting stock /vendor/lib64/soundfx"
if grep -q " /vendor/lib64/soundfx tmpfs" /proc/mounts; then
  # R16（2026-12-06 审查）：原实现想「沿用旧模块目录里的 soundfx_orig」，
  # 但检查的是 $MODPATH/soundfx_orig —— 安装期 MODPATH 是**新模块**的暂存
  # 目录，新包又不带 stock 快照，该分支必然 abort，注释与行为不符。旧模块
  # 目录在 /data/adb/modules/<旧 id>/ 下，不在 MODPATH 里；且覆盖安装时
  # ksud 可能已把旧目录挪走，读它同样不可靠。
  # 结论：这里没有可信的旧快照可复用，直接给出可执行指引，不再假装能复用。
  abort "! soundfx is already tmpfs-mounted by AuraDSP — uninstall the old module, reboot to restore stock, then install this package"
fi
rm -rf "$MODPATH/soundfx_orig"
mkdir -p "$MODPATH/soundfx_orig"
# -a 保留子目录与符号链接（裸 cp 会丢结构，五域 G4-2）。
cp -a /vendor/lib64/soundfx/. "$MODPATH/soundfx_orig/" || abort "! failed to snapshot soundfx"
SNAP_COUNT=$(ls -A "$MODPATH/soundfx_orig" | wc -l)
[ "$SNAP_COUNT" -gt 0 ] || abort "! snapshot empty — refusing to install"
ui_print "  $SNAP_COUNT files snapshotted"
# AND-34：快照绑定 build fingerprint。模块跨 OTA 存续时 post-fs-data
# 比对不符即跳过 overlay，旧 vendor 库不得覆盖新系统。
getprop ro.build.fingerprint > "$MODPATH/soundfx_orig.fingerprint" \
  || abort "! cannot record build fingerprint"
[ -s "$MODPATH/soundfx_orig.fingerprint" ] \
  || abort "! empty build fingerprint — refusing to install"

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/post-fs-data.sh"  0 0 0755
set_perm "$MODPATH/service.sh"       0 0 0755
set_perm "$MODPATH/uninstall.sh"     0 0 0755

# Apply SELinux rules immediately so an attach test works without a reboot.
# (On every boot ksud re-applies sepolicy.rule anyway; this closes the gap.)
if [ -x /data/adb/ksu/bin/ksud ]; then
  /data/adb/ksu/bin/ksud sepolicy apply "$MODPATH/sepolicy.rule" \
    && ui_print "- SELinux rules applied (live)" \
    || ui_print "! sepolicy apply failed — rules take effect after reboot"
fi

ui_print "- Installed. Takes effect after reboot."
ui_print "  (Manual tmpfs deployment, if any, is replaced on reboot.)"
