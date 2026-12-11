#!/bin/bash
# Multichannel walk test (Linux / PipeWire-Pulse): plays the per-channel
# walk file test/data/chwalk_7.1.wav into an 8ch sink and records the
# sink monitor with mc_monitor_rec.py, printing per-second per-channel
# RMS so channel routing can be verified numerically — no 7.1 hardware
# or ears required.
#
# Usage:
#   run_mc_walk.sh              self-test: creates its own engine-order
#                               8ch null sink (auradsp_gate8), walks it,
#                               then unloads it.
#   run_mc_walk.sh <sink-name>  walk an existing sink (e.g. auradsp_virtual
#                               while the app runs at 7.1) and record its
#                               monitor. The sink is left untouched.
#
# Expected dominant-channel sequence (engine order FL FR C LFE SL SR BL BR):
#   [0, 1, 2, 3, 6, 7, 4, 5]  (file order FL FR FC LFE BL BR SL SR is
#   routed by channel name into engine order)
#
# Do NOT substitute paplay/parecord for pw-play / mc_monitor_rec.py:
# on PipeWire's Pulse server those tools zero the volume of every
# non-FL/FR channel of the streams they open (verified on Kali,
# 2026-12-09), so any multichannel check through them reads silence.
set -euo pipefail
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WAV="$ROOT/test/data/chwalk_7.1.wav"
REC="$HERE/mc_monitor_rec.py"
MAP="front-left,front-right,front-center,lfe,side-left,side-right,rear-left,rear-right"

TARGET="${1:-}"
IDX=""
RECPID=""
OUT="$(mktemp)"
cleanup() {
  # TLS-142: trap cleanup - only own module / own recorder process
  if [ -n "$RECPID" ] && kill -0 "$RECPID" 2>/dev/null; then
    kill "$RECPID" 2>/dev/null || true
  fi
  if [ -n "$IDX" ]; then
    pactl unload-module "$IDX" 2>/dev/null || true
  fi
  rm -f "$OUT"
}
trap cleanup EXIT

if [ -z "$TARGET" ]; then
  TARGET=auradsp_gate8
  for idx in $(pactl list short modules | grep -E "module-null-sink.*$TARGET" | cut -f1); do
    pactl unload-module "$idx" 2>/dev/null || true
  done
  IDX=$(pactl load-module module-null-sink "sink_name=$TARGET sink_properties=device.description=AuraDSP-Gate8 channels=8 channel_map=$MAP")
  echo "gate sink module idx=$IDX"
  sleep 1
fi

/usr/bin/python3 "$REC" "$TARGET.monitor" 10 >"$OUT" 2>&1 &
RECPID=$!
sleep 1
pw-play --target "$TARGET" "$WAV"
wait $RECPID
RECPID=""
cat "$OUT"
echo "expected walk (engine idx): [0, 1, 2, 3, 6, 7, 4, 5]"
# TLS-142: compare measured sequence against expected, fail loudly
# (old version only printed both and always exited 0).
/usr/bin/python3 - "$OUT" <<'WALKCHECK'
import ast
import sys

expected = [0, 1, 2, 3, 6, 7, 4, 5]
seq = None
for line in open(sys.argv[1], encoding="utf-8", errors="replace"):
    if line.startswith("walk sequence"):
        seq = ast.literal_eval(line.split(":", 1)[1].strip())
if seq is None:
    print("WALK-FAIL: no walk sequence line in recorder output")
    sys.exit(1)
# Recording includes lead-in silence seconds: expected must appear
# as a contiguous subsequence.
ok = any(seq[i:i + len(expected)] == expected
         for i in range(len(seq) - len(expected) + 1))
print("measured walk:", seq)
if not ok:
    print("WALK-FAIL: channel sequence mismatch")
    sys.exit(1)
print("WALK-PASS")
WALKCHECK
