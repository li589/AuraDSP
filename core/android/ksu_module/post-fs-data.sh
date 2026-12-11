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

  # AND-34：快照与当前系统 fingerprint 不符（OTA/厂商更新后旧快照）
  # 或快照无绑定记录（旧版模块）时，整段跳过 overlay 与 xml 注入——
  # 宁可效果不挂，也不用旧 vendor 库覆盖新系统。重装模块刷新快照。
  SNAP_FP=$(cat "$MODDIR/soundfx_orig.fingerprint" 2>/dev/null)
  CUR_FP=$(getprop ro.build.fingerprint)
  if [ -z "$SNAP_FP" ] || [ "$SNAP_FP" != "$CUR_FP" ]; then
    echo "WARN: snapshot fingerprint mismatch (snap='$SNAP_FP' cur='$CUR_FP')"
    echo "WARN: skipping overlay; reinstall module to refresh snapshot"
    echo "=== post-fs-data done (skipped) ==="
    exit 0
  fi

  # ---- 1. tmpfs overlay on soundfx ----
  if ! grep -q " $SFX tmpfs" /proc/mounts; then
    # 不用 context= 挂载：Enforcing 下 context=vendor_file 会让 HAL 对该
    # 文件系统 fstatfs 被拒（2026-12-06 D2 实测，连原厂库都 dlopen 失败）。
    # 改为默认 tmpfs + 拷完后逐文件 chcon（下方已有），目录同样 chcon。
    if ! mount -t tmpfs -o size=64m,mode=755 tmpfs "$SFX"; then
      echo "FATAL: tmpfs mount on $SFX failed" >&2
      exit 1
    fi
    echo "tmpfs mounted on $SFX"
  else
    echo "tmpfs already mounted on $SFX"
  fi

  # Restore stock soundfx + libauradsp_effect (idempotent)
  # AND-33：清/拷都保结构——子目录、隐藏文件、符号链接一个不丢
  # （此前 glob rm/cp 丢非平坦结构，chmod 644 还剥目录 x 位）。
  for entry in "$SFX"/* "$SFX"/.[!.]* "$SFX"/..?*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    rm -rf "$entry"
  done
  # 恢复失败必须卸载 tmpfs 再退出，否则留下半空的 soundfx 目录
  # （service.sh 见 tmpfs 已挂载不会自愈，五域 G4-2）。
  if ! cp -a "$MODDIR/soundfx_orig/." "$SFX/"; then
    echo "FATAL: soundfx restore failed" >&2
    umount "$SFX" 2>/dev/null
    exit 1
  fi
  if ! cp "$MODDIR/files/libauradsp_effect.so" "$SFX/"; then
    echo "FATAL: libauradsp_effect copy failed" >&2
    umount "$SFX" 2>/dev/null
    exit 1
  fi
  # 文件 644 / 目录 755（X 只给目录与本就可执行者加 x）。
  chmod -R u=rwX,go=rX "$SFX"
  chcon -R u:object_r:vendor_file:s0 "$SFX" 2>/dev/null
  echo "soundfx restored: $(ls -A "$SFX" | wc -l) entries"

  # ---- 2. patch stock odm xml (library + effect entries only) ----
  # 已挂载时 $XML_PATCHED 与 $XML_DST 是同一 inode（service.sh 会重跑本脚本）：
  # 再 cp 源到目标会截断整机效果配置（toybox cp 同 inode 行为依赖版本，
  # 五域 G4-1）。已挂载即跳过拷贝/补丁/重复 bind。
  if grep -q " $XML_DST " /proc/mounts; then
    echo "xml already bind-mounted"
  else
    cp "$XML_DST" "$XML_PATCHED" || { echo "FATAL: cannot read $XML_DST" >&2; exit 1; }
    if ! grep -q auradsp "$XML_PATCHED"; then
      sed -i 's#</libraries>#<library name="auradsp" path="libauradsp_effect.so"/></libraries>#' "$XML_PATCHED"
      sed -i 's#</effects>#<effect name="auradsp" library="auradsp" uuid="a1c9d2e4-7f3b-4b8e-9d21-6e5a4c3b2f10" type="0bed4300-ddd6-11db-8f34-0002a5d5c51b"/></effects>#' "$XML_PATCHED"
      # 注入必须校验：sed 未命中（非标准 XML 布局）时不得假装成功并 bind。
      if ! grep -q 'name="auradsp"' "$XML_PATCHED"; then
        echo "WARN: xml patch did not apply (unexpected layout) — skip bind-mount"
        echo "=== post-fs-data done ==="
        exit 0
      fi
      echo "xml patched (auradsp entries injected)"
    else
      echo "xml already contains auradsp"
    fi

    # ---- 3. bind-mount patched xml ----
    chcon u:object_r:vendor_configs_file:s0 "$XML_PATCHED" 2>/dev/null
    if mount --bind "$XML_PATCHED" "$XML_DST"; then
      echo "xml bind-mounted: $XML_PATCHED -> $XML_DST"
    else
      echo "WARN: xml bind-mount failed (rc=$?) — continuing"
    fi
  fi

  echo "=== post-fs-data done ==="
} >> "$LOG" 2>&1

exit 0
