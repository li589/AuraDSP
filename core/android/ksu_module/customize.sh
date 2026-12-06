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
  # 当前 soundfx 已是本模块的 tmpfs 叠加层：此时快照会抓到我方 .so 与
  # 非 stock 内容。沿用旧模块目录里的 soundfx_orig，不存在则拒绝安装。
  if [ ! -d "$MODPATH/soundfx_orig" ] || [ -z "$(ls -A "$MODPATH/soundfx_orig" 2>/dev/null)" ]; then
    abort "! soundfx is tmpfs-mounted without a previous stock snapshot — reboot to stock and retry"
  fi
  ui_print "- soundfx already tmpfs-mounted; reusing previous snapshot"
else
  rm -rf "$MODPATH/soundfx_orig"
  mkdir -p "$MODPATH/soundfx_orig"
  # -a 保留子目录与符号链接（裸 cp 会丢结构，五域 G4-2）。
  cp -a /vendor/lib64/soundfx/. "$MODPATH/soundfx_orig/" || abort "! failed to snapshot soundfx"
  SNAP_COUNT=$(ls -A "$MODPATH/soundfx_orig" | wc -l)
  [ "$SNAP_COUNT" -gt 0 ] || abort "! snapshot empty — refusing to install"
  ui_print "  $SNAP_COUNT files snapshotted"
fi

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
