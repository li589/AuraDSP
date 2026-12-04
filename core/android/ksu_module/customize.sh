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
rm -rf "$MODPATH/soundfx_orig"
mkdir -p "$MODPATH/soundfx_orig"
cp /vendor/lib64/soundfx/* "$MODPATH/soundfx_orig/" || abort "! failed to snapshot soundfx"
ui_print "  $(ls "$MODPATH/soundfx_orig" | wc -l) files snapshotted"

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
