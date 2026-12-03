#!/system/bin/sh
# service.sh — late_start fallback. Normal boots finish everything in
# post-fs-data.sh; this only heals a partially-failed boot (missing tmpfs or
# bind mount) by re-running it and restarting the audio services so they
# dlopen the overlay / re-read the patched xml.

MODDIR=${0%/*}
LOGDIR=/data/adb/auradsp
LOG=$LOGDIR/boot.log

{
  SFX=/vendor/lib64/soundfx
  XML_DST=/odm/etc/audio_effects_config.xml

  NEED_RESTART=0

  if ! grep -q " $SFX tmpfs" /proc/mounts; then
    echo "=== service.sh: tmpfs missing, healing ==="
    NEED_RESTART=1
  fi
  if ! grep -q " $XML_DST " /proc/mounts; then
    echo "=== service.sh: xml bind missing, healing ==="
    NEED_RESTART=1
  fi

  if [ "$NEED_RESTART" = "1" ]; then
    "$MODDIR/post-fs-data.sh"
    killall audioserver 2>/dev/null
    killall audiohalservice.qti 2>/dev/null
    echo "=== service.sh: healed and audio services restarted ==="
  else
    echo "=== service.sh: deployment intact, no action ==="
  fi
} >> "$LOG" 2>&1 &

exit 0
