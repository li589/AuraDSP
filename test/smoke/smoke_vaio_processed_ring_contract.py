#!/usr/bin/env python3
"""Source contract for the VAIO processed write-back ring (2026-11-23,
2x2 combination model S1).

The VAIO-in + VAIO-out cell needs processed audio delivered to the
capture endpoint without rendering back into the render endpoint that
is serving as the input. The driver grows a second shared ring (the
processed ring): the bridge produces into it, the driver's capture
read consumes from it. The render header's CaptureSource field picks
the capture source three ways: loopback (0, with the r64 mute flag
still honored), muted (1), processed ring (2). Mapping the processed
ring is restricted to the render-ring holder process, and every
teardown path (mapping cleanup of either ring, driver destroy) clears
CaptureSource so a dead bridge can never leave the capture endpoint
reading a producer-less ring.
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
FAIL = []


def check(cond, label):
    print(("PASS " if cond else "FAIL ") + label)
    if not cond:
        FAIL.append(label)


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8", errors="replace")


ipc = read("core/desktop/windows-drivers/common/AuraVaioIpc.h")
check("volatile ULONG      CaptureSource;" in ipc,
      "shared header carries the CaptureSource field")
check("ULONG               ChannelMask;" in ipc and "Reserved[10]" in ipc,
      "header size preserved (ChannelMask promoted from Reserved, 10 left)")
check("IOCTL_AURAVAIO_MAP_PROCESSED_RING" in ipc and "0x805" in ipc,
      "MAP_PROCESSED_RING ioctl defined (0x805)")
check("IOCTL_AURAVAIO_UNMAP_PROCESSED_RING" in ipc and "0x806" in ipc,
      "UNMAP_PROCESSED_RING ioctl defined (0x806)")
check("AURA_VAIO_CAPTURE_PROCESSED     2" in ipc,
      "capture source constant for the processed ring is 2")

drv = read("core/desktop/windows-drivers/01_vaio_driver/src/ControlDevice.cpp")
check("g_pProcRingBuffer" in drv and "AuraAllocatePool" in drv,
      "driver allocates the processed ring")
check("case IOCTL_AURAVAIO_MAP_PROCESSED_RING:" in drv,
      "driver handles MAP_PROCESSED_RING")
check("case IOCTL_AURAVAIO_UNMAP_PROCESSED_RING:" in drv,
      "driver handles UNMAP_PROCESSED_RING")
mapfn = drv.split("case IOCTL_AURAVAIO_MAP_PROCESSED_RING:", 1)[1].split(
    "case IOCTL_AURAVAIO_UNMAP_PROCESSED_RING:", 1)[0]
check("g_pMappedProcess != currentProc" in mapfn,
      "processed mapping restricted to the render-ring holder")
fn = drv.split("AuraControlDevice_ReadCaptureSamples", 1)[1].split(
    "AuraControlDevice_", 1)[0]
check("pHeader->CaptureSource" in fn,
      "capture read selects its source from CaptureSource")
check("AURA_VAIO_CAPTURE_PROCESSED" in fn and "ReadProcessedCaptureSamples" in fn,
      "processed source dispatches to the processed-ring reader")
check("static VOID\nReadProcessedCaptureSamples" in drv
      or "ReadProcessedCaptureSamples(" in drv,
      "processed-ring reader exists in the driver")
check(drv.count("->CaptureSource = 0") >= 3,
      "driver clears CaptureSource on cleanup paths and destroy")

# --- bridge side (r65 S2): processed-ring production + source switch ---
brg = read("core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp")
start = brg.split("int vaio_start(", 1)[1].split("DWORD WINAPI", 1)[0]
check("IOCTL_AURAVAIO_MAP_PROCESSED_RING" in start,
      "bridge maps the processed ring at start when outputVaio")
check("CaptureSource = AURA_VAIO_CAPTURE_PROCESSED" in start,
      "bridge switches the capture source to the processed ring")
check('"outvaio"' in brg,
      "start config parses the outvaio key")
unmap = brg.split("void UnmapAndCloseRing()", 1)[1].split("void FreeScratchBuffers", 1)[0]
check("CaptureSource = 0" in unmap
      and unmap.index("CaptureSource = 0") < unmap.index("IOCTL_AURAVAIO_UNMAP_PROCESSED_RING"),
      "bridge clears CaptureSource before unmapping the processed ring")
pump = brg.split("DWORD WINAPI VaioPumpThreadProc", 1)[1]
check("WriteProcessedRingBlock" in pump,
      "pump produces into the processed ring on the VAIO-out path")
check("chmap_mask_remap" in brg.split("static void WriteProcessedRingBlock", 1)[1].split("DWORD WINAPI VaioPumpThreadProc", 1)[0],
      "processed ring writes in capture endpoint Windows mask order")
check("AUDCLNT_BUFFERFLAGS_SILENT" not in brg,
      "r64 main-path silence gate retired (2x2 S-B re-scope)")
# --- 第 9 轮：非 7.1 系统配置切换（渲染环换几何）后的游标对齐 ---
fmt_change = drv.split("AuraControlDevice_OnFormatChange", 1)[1].split(
    "AuraControlDevice_SetCaptureFormat", 1)[0]
check("shapeChanged" in fmt_change and
      "pProcHeader->ReadOffset = pProcHeader->WriteOffset" in fmt_change and
      "pProcHeader->TotalBytesRead = pProcHeader->TotalBytesWritten" in fmt_change,
      "driver realigns processed-ring read cursor on render format change")
check("g_bCaptureXformValid = FALSE" in fmt_change,
      "driver resets capture converter state on render format change")
shape = pump.split("if (frameShapeChanged)", 1)[1].split("if (snapRate", 1)[0]
check("g_vaio.procBytesWritten = 0" in shape and
      "g_vaio.pProcHeader->TotalBytesWritten = 0" in shape and
      "g_vaio.pProcHeader->TotalBytesRead = 0" in shape and
      "g_vaio.procPhase = 0.0" in shape,
      "bridge resets processed-ring counters on render format change")
conv = read("core/desktop/windows-drivers/bridge/vaio_bridge/VaioSampleConvert.h")
check("VaioConvertFloatToRing" in conv,
      "float-to-ring inverse converter exists")

print("FAILURES:", len(FAIL))
sys.exit(1 if FAIL else 0)
