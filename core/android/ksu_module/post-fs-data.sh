#!/system/bin/sh
# post-fs-data.sh — AuraDSP effect library deployment (early boot, blocking).
#
# Runs BEFORE audioserver / audiohalservice.qti start, so no service restart
# is needed:
#   1. tmpfs overlay on /vendor/lib64/soundfx (stock libs + libauradsp_effect.so)
#   2. patch the stock odm audio_effects_config.xml in place (add library +
#      effect entries only — NO <postprocess> default chain, fail-safe by design)
#   3. bind-mount the patched xml over /odm/etc
#
# The xml is patched on-device from the stock file so the module works on any
# device with a standard odm audio_effects_config.xml.
#
# SELinux rules come from sepolicy.rule (applied by ksud before this stage).
# Logs: /data/adb/auradsp/boot.log

MODDIR=${0%/*}
LOGDIR=/data/adb/auradsp
LOG=$LOGDIR/boot.log

mkdir -p "$LOGDIR"
{
  echo "=== post-fs-data $(date) ==="

  SFX=/vendor/lib64/soundfx
  XML_DST=/odm/etc/audio_effects_config.xml
  XML_PATCHED=$LOGDIR/audio_effects_config.xml

  # ---- 1. tmpfs overlay on soundfx ----
  if ! grep -q " $SFX tmpfs" /proc/mounts; then
    if ! mount -t tmpfs -o size=64m,mode=755 tmpfs "$SFX"; then
      echo "FATAL: tmpfs mount on $SFX failed" >&2
      exit 1
    fi
    echo "tmpfs mounted on $SFX"
  else
    echo "tmpfs already mounted on $SFX"
  fi

  # Restore stock soundfx + libauradsp_effect (idempotent)
  rm -f "$SFX"/*
  cp "$MODDIR/soundfx_orig/"* "$SFX/" || { echo "FATAL: soundfx restore failed"; exit 1; }
  cp "$MODDIR/files/libauradsp_effect.so" "$SFX/" || { echo "FATAL: libauradsp_effect copy failed"; exit 1; }
  chmod 644 "$SFX"/*
  chcon u:object_r:vendor_file:s0 "$SFX"/* 2>/dev/null
  echo "soundfx restored: $(ls "$SFX" | wc -l) files"

  # ---- 2. patch stock odm xml (library + effect entries only) ----
  cp "$XML_DST" "$XML_PATCHED" || { echo "FATAL: cannot read $XML_DST"; exit 1; }
  if ! grep -q auradsp "$XML_PATCHED"; then
    sed -i 's#</libraries>#<library name="auradsp" path="libauradsp_effect.so"/></libraries>#' "$XML_PATCHED"
    sed -i 's#</effects>#<effect name="auradsp" library="auradsp" uuid="a1c9d2e4-7f3b-4b8e-9d21-6e5a4c3b2f10" type="0bed4300-ddd6-11db-8f34-0002a5d5c51b"/></effects>#' "$XML_PATCHED"
    echo "xml patched (auradsp entries injected)"
  else
    echo "xml already contains auradsp"
  fi

  # ---- 3. bind-mount patched xml ----
  if ! grep -q " $XML_DST " /proc/mounts; then
    chcon u:object_r:vendor_configs_file:s0 "$XML_PATCHED" 2>/dev/null
    if mount --bind "$XML_PATCHED" "$XML_DST"; then
      echo "xml bind-mounted: $XML_PATCHED -> $XML_DST"
    else
      echo "WARN: xml bind-mount failed (rc=$?) — continuing"
    fi
  else
    echo "xml already bind-mounted"
  fi

  echo "=== post-fs-data done ==="
} >> "$LOG" 2>&1

exit 0
