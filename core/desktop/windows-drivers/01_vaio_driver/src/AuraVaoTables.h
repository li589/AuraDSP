/*++

Module Name:

    AuraVaoTables.h

Abstract:

    KS filter / pin / node / connection descriptors for the AuraVAIO render
    endpoint.

    Minimal render-only topology (see the milestone note in AuraVaio.h):

        Wave filter                          Topology filter
        -----------                          ---------------
        pin0  Render sink  (DATAFLOW_IN)     pin0  Bridge    (DATAFLOW_IN)
          |                                    |
          |  (internal connection)              |  (internal connection)
          v                                    v
        pin1  Bridge       (DATAFLOW_OUT)    pin1  Speaker   (DATAFLOW_OUT)
                     \                      /
                      `-- PcRegisterPhysicalConnection --'

    Neither filter declares nodes yet, so no automation table beyond the empty
    placeholder is required.  KSPROPSETID_Audio (volume / mute / peak meter)
    and the 7.1 format matrix are follow-up increments.

--*/

#ifndef _AURA_VAO_TABLES_H_
#define _AURA_VAO_TABLES_H_

//=============================================================================
// Empty automation table.
//
// PortCls only requires that the item pointers be NULL when the matching
// counts are zero.  Referenced from the filter descriptors so they are never
// NULL (some PortCls paths dereference the filter's table unconditionally).
//=============================================================================
static
PCAUTOMATION_TABLE AuraNullAutomation =
{
    0, 0, NULL,     // Property
    0, 0, NULL,     // Method
    0, 0, NULL,     // Event
    0               // Reserved
};

//=============================================================================
// Speaker automation table (KSPROPERTY_AUDIO_CHANNEL_CONFIG)
//=============================================================================
NTSTATUS
PropertyHandler_ChannelConfig(
    _In_ PPCPROPERTY_REQUEST PropertyRequest
    );

static
PCPROPERTY_ITEM AuraSpeakerProperties[] =
{
    {
        &KSPROPSETID_Audio,
        KSPROPERTY_AUDIO_CHANNEL_CONFIG,
        KSPROPERTY_TYPE_GET | KSPROPERTY_TYPE_SET | KSPROPERTY_TYPE_BASICSUPPORT,
        PropertyHandler_ChannelConfig
    }
};

static
PCAUTOMATION_TABLE AuraSpeakerAutomation =
{
    sizeof(PCPROPERTY_ITEM),
    SIZEOF_ARRAY(AuraSpeakerProperties),
    AuraSpeakerProperties,
    0, 0, NULL,     // Method
    0, 0, NULL,     // Event
    0               // Reserved
};

//=============================================================================
// Wave filter - streaming (host) pin
//=============================================================================

//
// Data ranges.  One range per (channel count, sample type) combination; the
// channel count in a range is an exact-match requirement for
// DataRangeIntersection (the class handler does the rest).
//
static
KSDATARANGE_AUDIO AuraWavePinDataRangesStream[] =
{
    {   // 0 : 32-bit IEEE float (stereo, 2 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,                                              // Flags
            0,                                              // SampleSize (don't care)
            0,                                              // Reserved
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_IEEE_FLOAT),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        AURA_DEFAULT_CHANNELS,                              // MaximumChannels (2)
        32, 32,                                             // Min/Max bits per sample
        44100, 192000                                       // Min/Max sample rate
    },
    {   // 1 : 16-bit PCM (stereo, 2 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        AURA_DEFAULT_CHANNELS,                              // 2
        16, 16,
        44100, 192000
    },
    {   // 2 : 32-bit IEEE float (Quad, 4 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_IEEE_FLOAT),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        4,                                                  // MaximumChannels (4)
        32, 32,
        44100, 192000
    },
    {   // 3 : 16-bit PCM (Quad, 4 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        4,                                                  // MaximumChannels (4)
        16, 16,
        44100, 192000
    },
    {   // 4 : 32-bit IEEE float (5.1 surround, 6 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_IEEE_FLOAT),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        6,                                                  // MaximumChannels (6)
        32, 32,
        44100, 192000
    },
    {   // 5 : 16-bit PCM (5.1 surround, 6 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        6,                                                  // MaximumChannels (6)
        16, 16,
        44100, 192000
    },
    {   // 6 : 32-bit IEEE float (7.1 surround, 8 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_IEEE_FLOAT),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        8,                                                  // MaximumChannels (8)
        32, 32,
        44100, 192000
    },
    {   // 7 : 16-bit PCM (7.1 surround, 8 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        8,                                                  // MaximumChannels (8)
        16, 16,
        44100, 192000
    },
    // 格式升级一期（2026-11-12）：24 位支持。每声道数两条 PCM 范围——
    // 24 紧密（3 字节/样本）与 32 容器（24-in-32 与真 int32 都落此条，
    // 由协商格式的 ValidBitsPerSample 区分，范围层不区分）。交集处理
    // 器按容器位深校验、按有效位深回写 resultant（MiniportWaveRT.cpp）。
    {   // 8 : 24-bit PCM packed (stereo, 2 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        AURA_DEFAULT_CHANNELS,                              // 2
        24, 24,
        44100, 192000
    },
    {   // 9 : 32-bit PCM container (stereo, 2 channels; incl. 24-in-32)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        AURA_DEFAULT_CHANNELS,                              // 2
        32, 32,
        44100, 192000
    },
    {   // 10 : 24-bit PCM packed (Quad, 4 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        4,                                                  // MaximumChannels (4)
        24, 24,
        44100, 192000
    },
    {   // 11 : 32-bit PCM container (Quad, 4 channels; incl. 24-in-32)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        4,                                                  // MaximumChannels (4)
        32, 32,
        44100, 192000
    },
    {   // 12 : 24-bit PCM packed (5.1 surround, 6 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        6,                                                  // MaximumChannels (6)
        24, 24,
        44100, 192000
    },
    {   // 13 : 32-bit PCM container (5.1 surround, 6 channels; incl. 24-in-32)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        6,                                                  // MaximumChannels (6)
        32, 32,
        44100, 192000
    },
    {   // 14 : 24-bit PCM packed (7.1 surround, 8 channels)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        8,                                                  // MaximumChannels (8)
        24, 24,
        44100, 192000
    },
    {   // 15 : 32-bit PCM container (7.1 surround, 8 channels; incl. 24-in-32)
        {
            sizeof(KSDATARANGE_AUDIO),
            0,
            0,
            0,
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_PCM),
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX)
        },
        8,                                                  // MaximumChannels (8)
        32, 32,
        44100, 192000
    }
};

static
PKSDATARANGE AuraWavePinDataRangePointersStream[] =
{
    PKSDATARANGE(&AuraWavePinDataRangesStream[0]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[1]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[2]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[3]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[4]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[5]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[6]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[7]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[8]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[9]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[10]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[11]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[12]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[13]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[14]),
    PKSDATARANGE(&AuraWavePinDataRangesStream[15])
};

//=============================================================================
// Wave filter - capture (host read) pin
//=============================================================================

//
// WIN-21 (2026-12-13): the capture pin publishes only the formats the read
// path can encode, but the rate/channel set is deliberately wider than the
// render default:
//   rates    : 44100 / 48000 / 96000
//   channels : 2 / 8
//   depths   : PCM16 / PCM24 / PCM32 / float32
// The first entry (48k / 2ch / PCM16) is the endpoint-builder default.
//
// Why 8 channels: the App can switch the engine to 4/6/8 channels and the
// VAIO mic should be able to follow (VB / DAW multi-track capture).  The
// read path maps ring channel c -> capture channel c; a 2ch capture of an 8ch
// ring keeps FL/FR, an 8ch capture of a 2ch ring zero-fills the extra channels.
//
// Why the bit depth is not float-only: the Windows capture-endpoint builder
// proposes a PCM format (typically 16-bit) when it creates a microphone
// endpoint.  A float-only table makes endpoint creation fail outright (the
// endpoint key appears with DeviceState=NOTPRESENT and no default format).
//
// The installer prefers float32 and falls back to PCM16/24 if the audio
// service refuses to set a float device format.
//
#define AURA_CAPTURE_RANGE(Ch, Rate, MinBits, MaxBits, Sub) \
    { \
        { \
            sizeof(KSDATARANGE_AUDIO), \
            0, \
            0, \
            0, \
            STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO), \
            STATICGUIDOF(KSDATAFORMAT_SUBTYPE_##Sub), \
            STATICGUIDOF(KSDATAFORMAT_SPECIFIER_WAVEFORMATEX) \
        }, \
        (Ch), (MinBits), (MaxBits), (Rate), (Rate) \
    }

static
KSDATARANGE_AUDIO AuraWaveCaptureDataRangesStream[] =
{
    /* 48000 Hz: 2ch and 8ch, each PCM16/PCM24/PCM32/float32 */
    AURA_CAPTURE_RANGE(2, 48000, 16, 16, PCM),
    AURA_CAPTURE_RANGE(2, 48000, 24, 24, PCM),
    AURA_CAPTURE_RANGE(2, 48000, 32, 32, PCM),
    AURA_CAPTURE_RANGE(2, 48000, 32, 32, IEEE_FLOAT),
    AURA_CAPTURE_RANGE(8, 48000, 16, 16, PCM),
    AURA_CAPTURE_RANGE(8, 48000, 24, 24, PCM),
    AURA_CAPTURE_RANGE(8, 48000, 32, 32, PCM),
    AURA_CAPTURE_RANGE(8, 48000, 32, 32, IEEE_FLOAT),
    /* 44100 Hz */
    AURA_CAPTURE_RANGE(2, 44100, 16, 16, PCM),
    AURA_CAPTURE_RANGE(2, 44100, 24, 24, PCM),
    AURA_CAPTURE_RANGE(2, 44100, 32, 32, PCM),
    AURA_CAPTURE_RANGE(2, 44100, 32, 32, IEEE_FLOAT),
    AURA_CAPTURE_RANGE(8, 44100, 16, 16, PCM),
    AURA_CAPTURE_RANGE(8, 44100, 24, 24, PCM),
    AURA_CAPTURE_RANGE(8, 44100, 32, 32, PCM),
    AURA_CAPTURE_RANGE(8, 44100, 32, 32, IEEE_FLOAT),
    /* 96000 Hz */
    AURA_CAPTURE_RANGE(2, 96000, 16, 16, PCM),
    AURA_CAPTURE_RANGE(2, 96000, 24, 24, PCM),
    AURA_CAPTURE_RANGE(2, 96000, 32, 32, PCM),
    AURA_CAPTURE_RANGE(2, 96000, 32, 32, IEEE_FLOAT),
    AURA_CAPTURE_RANGE(8, 96000, 16, 16, PCM),
    AURA_CAPTURE_RANGE(8, 96000, 24, 24, PCM),
    AURA_CAPTURE_RANGE(8, 96000, 32, 32, PCM),
    AURA_CAPTURE_RANGE(8, 96000, 32, 32, IEEE_FLOAT)
};

static
PKSDATARANGE AuraWaveCaptureDataRangePointersStream[] =
{
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[0]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[1]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[2]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[3]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[4]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[5]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[6]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[7]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[8]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[9]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[10]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[11]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[12]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[13]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[14]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[15]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[16]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[17]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[18]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[19]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[20]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[21]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[22]),
    PKSDATARANGE(&AuraWaveCaptureDataRangesStream[23])
};

//=============================================================================
// Wave filter / topology filter - bridge (analog) pins
//=============================================================================

static
KSDATARANGE AuraPinDataRangesBridge[] =
{
    {
        sizeof(KSDATARANGE),
        0,
        0,
        0,
        STATICGUIDOF(KSDATAFORMAT_TYPE_AUDIO),
        STATICGUIDOF(KSDATAFORMAT_SUBTYPE_ANALOG),
        STATICGUIDOF(KSDATAFORMAT_SPECIFIER_NONE)
    }
};

static
PKSDATARANGE AuraPinDataRangePointersBridge[] =
{
    PKSDATARANGE(&AuraPinDataRangesBridge[0])
};

//=============================================================================
// Wave filter pins
//=============================================================================

static
PCPIN_DESCRIPTOR AuraWaveMiniportPins[] =
{
    // KSPIN_WAVE_RENDER_SINK (0) : the host render stream pin.
    {
        1,                                          // MaxGlobalInstanceCount
        1,                                          // MaxFilterInstanceCount
        0,                                          // MinFilterInstanceCount
        &AuraNullAutomation,                        // AutomationTable
        {
            0,                                      // InterfacesCount
            NULL,                                   // Interfaces
            0,                                      // MediumsCount
            NULL,                                   // Mediums
            SIZEOF_ARRAY(AuraWavePinDataRangePointersStream),
            AuraWavePinDataRangePointersStream,     // DataRanges
            KSPIN_DATAFLOW_IN,                      // DataFlow
            KSPIN_COMMUNICATION_SINK,               // Communication
            &KSCATEGORY_AUDIO,                      // Category
            NULL,                                   // Name
            0                                       // Reserved
        }
    },
    // KSPIN_WAVE_RENDER_BRIDGE (1) : toward the topology filter (render).
    {
        0,                                          // MaxGlobalInstanceCount (not instantiable)
        0,
        0,
        &AuraNullAutomation,
        {
            0,
            NULL,
            0,
            NULL,
            SIZEOF_ARRAY(AuraPinDataRangePointersBridge),
            AuraPinDataRangePointersBridge,
            KSPIN_DATAFLOW_OUT,
            KSPIN_COMMUNICATION_NONE,
            &KSCATEGORY_AUDIO,
            NULL,
            0
        }
    },
    // KSPIN_WAVE_CAPTURE_BRIDGE (2) : from the topology filter (capture).
    {
        0,
        0,
        0,
        &AuraNullAutomation,
        {
            0,
            NULL,
            0,
            NULL,
            SIZEOF_ARRAY(AuraPinDataRangePointersBridge),
            AuraPinDataRangePointersBridge,
            KSPIN_DATAFLOW_IN,
            KSPIN_COMMUNICATION_NONE,
            &KSCATEGORY_AUDIO,
            NULL,
            0
        }
    },
    // KSPIN_WAVE_CAPTURE_SINK (3) : the host capture stream pin.
    {
        1,                                          // MaxGlobalInstanceCount
        1,                                          // MaxFilterInstanceCount
        0,                                          // MinFilterInstanceCount
        &AuraNullAutomation,
        {
            0,
            NULL,
            0,
            NULL,
            SIZEOF_ARRAY(AuraWaveCaptureDataRangePointersStream),
            AuraWaveCaptureDataRangePointersStream,
            KSPIN_DATAFLOW_OUT,                     // Host reads from here
            KSPIN_COMMUNICATION_SINK,
            &KSCATEGORY_AUDIO,
            NULL,
            0
        }
    }
};

//
// Internal connections:
//   render sink    -> render bridge
//   capture bridge -> capture sink
//
static
PCCONNECTION_DESCRIPTOR AuraWaveMiniportConnections[] =
{
    { PCFILTER_NODE, KSPIN_WAVE_RENDER_SINK,    PCFILTER_NODE, KSPIN_WAVE_RENDER_BRIDGE },
    { PCFILTER_NODE, KSPIN_WAVE_CAPTURE_BRIDGE, PCFILTER_NODE, KSPIN_WAVE_CAPTURE_SINK   }
};

static
PCFILTER_DESCRIPTOR AuraWaveMiniportFilterDescriptor =
{
    0,                                          // Version
    &AuraNullAutomation,                        // AutomationTable
    sizeof(PCPIN_DESCRIPTOR),                   // PinSize
    SIZEOF_ARRAY(AuraWaveMiniportPins),         // PinCount
    AuraWaveMiniportPins,                       // Pins
    sizeof(PCNODE_DESCRIPTOR),                  // NodeSize
    0,                                          // NodeCount
    NULL,                                       // Nodes
    SIZEOF_ARRAY(AuraWaveMiniportConnections),  // ConnectionCount
    AuraWaveMiniportConnections,                // Connections
    0,                                          // CategoryCount
    NULL                                        // Categories (class defaults)
};

//=============================================================================
// Topology filter pins
//=============================================================================

static
PCPIN_DESCRIPTOR AuraTopoMiniportPins[] =
{
    // KSPIN_TOPO_RENDER_BRIDGE (0) : receives from the wave render bridge.
    {
        0,
        0,
        0,
        &AuraNullAutomation,
        {
            0,
            NULL,
            0,
            NULL,
            SIZEOF_ARRAY(AuraPinDataRangePointersBridge),
            AuraPinDataRangePointersBridge,
            KSPIN_DATAFLOW_IN,
            KSPIN_COMMUNICATION_NONE,
            &KSCATEGORY_AUDIO,
            NULL,
            0
        }
    },
    // KSPIN_TOPO_SPEAKER (1) : the endpoint-facing ("physical") speaker output.
    {
        0,
        0,
        0,
        &AuraSpeakerAutomation,
        {
            0,
            NULL,
            0,
            NULL,
            SIZEOF_ARRAY(AuraPinDataRangePointersBridge),
            AuraPinDataRangePointersBridge,
            KSPIN_DATAFLOW_OUT,
            KSPIN_COMMUNICATION_NONE,
            &KSNODETYPE_SPEAKER,
            NULL,
            0
        }
    },
    // KSPIN_TOPO_MIC (2) : the endpoint-facing ("physical") mic/line input.
    {
        0,
        0,
        0,
        &AuraNullAutomation,
        {
            0,
            NULL,
            0,
            NULL,
            SIZEOF_ARRAY(AuraPinDataRangePointersBridge),
            AuraPinDataRangePointersBridge,
            KSPIN_DATAFLOW_IN,
            KSPIN_COMMUNICATION_NONE,
            &KSNODETYPE_MICROPHONE,
            NULL,
            0
        }
    },
    // KSPIN_TOPO_CAPTURE_BRIDGE (3) : sends to the wave capture bridge.
    {
        0,
        0,
        0,
        &AuraNullAutomation,
        {
            0,
            NULL,
            0,
            NULL,
            SIZEOF_ARRAY(AuraPinDataRangePointersBridge),
            AuraPinDataRangePointersBridge,
            KSPIN_DATAFLOW_OUT,
            KSPIN_COMMUNICATION_NONE,
            &KSCATEGORY_AUDIO,
            NULL,
            0
        }
    }
};

static
PCCONNECTION_DESCRIPTOR AuraTopoMiniportConnections[] =
{
    { PCFILTER_NODE, KSPIN_TOPO_RENDER_BRIDGE, PCFILTER_NODE, KSPIN_TOPO_SPEAKER        },
    { PCFILTER_NODE, KSPIN_TOPO_MIC,           PCFILTER_NODE, KSPIN_TOPO_CAPTURE_BRIDGE }
};

static
PCFILTER_DESCRIPTOR AuraTopoMiniportFilterDescriptor =
{
    0,
    &AuraSpeakerAutomation,
    sizeof(PCPIN_DESCRIPTOR),
    SIZEOF_ARRAY(AuraTopoMiniportPins),
    AuraTopoMiniportPins,
    sizeof(PCNODE_DESCRIPTOR),
    0,
    NULL,
    SIZEOF_ARRAY(AuraTopoMiniportConnections),
    AuraTopoMiniportConnections,
    0,
    NULL
};

//=============================================================================
// Wave <-> topology physical connections.
//
// Registered with PcRegisterPhysicalConnection(DeviceObject,
// FromUnknown, FromPin, ToUnknown, ToPin).
// For render : wave-bridge (OUT) -> topo-bridge (IN)
// For capture: topo-bridge (OUT) -> wave-bridge (IN)
//=============================================================================

typedef struct _AURA_PHYSICAL_CONNECTION
{
    ULONG   WavePin;        // pin on the wave (sub)device
    ULONG   TopologyPin;    // pin on the topology (sub)device
    BOOLEAN WaveIsFrom;     // TRUE: Wave -> Topo, FALSE: Topo -> Wave
} AURA_PHYSICAL_CONNECTION;

static
AURA_PHYSICAL_CONNECTION AuraPhysicalConnections[] =
{
    { KSPIN_WAVE_RENDER_BRIDGE,  KSPIN_TOPO_RENDER_BRIDGE,  TRUE  },
    { KSPIN_WAVE_CAPTURE_BRIDGE, KSPIN_TOPO_CAPTURE_BRIDGE, FALSE }
};

#endif // _AURA_VAO_TABLES_H_
