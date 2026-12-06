#!/system/bin/sh
# uninstall.sh — module removal is self-healing: all mounts (tmpfs overlay,
# xml bind-mount) live in memory only and vanish on next reboot; sepolicy
# rules are injected at runtime only. Nothing persisted on disk to revert.
#
# Best-effort immediate restoration without reboot (五域 G4-3)：先卸载
# xml 绑定与 soundfx tmpfs，再重启音频服务；卸载失败用 -l 标记延迟卸载，
# 最后清理运行日志目录。
echo "AuraDSP: removing runtime mounts before restarting audio services."
umount /odm/etc/audio_effects_config.xml 2>/dev/null \
  || umount -l /odm/etc/audio_effects_config.xml 2>/dev/null
umount /vendor/lib64/soundfx 2>/dev/null \
  || umount -l /vendor/lib64/soundfx 2>/dev/null
rm -rf /data/adb/auradsp
killall audioserver 2>/dev/null
killall audiohalservice.qti 2>/dev/null
exit 0
