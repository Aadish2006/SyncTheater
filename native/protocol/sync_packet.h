#ifndef SYNCTHEATER_SYNC_PACKET_H
#define SYNCTHEATER_SYNC_PACKET_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SYNC_PACKET_MAGIC 0x53544E31u /* "STN1" */
#define SYNC_PROTOCOL_VERSION 1u
#define SYNC_DEFAULT_PORT 9000u
#define SYNC_HEADER_BYTES 28u
#define SYNC_MAX_PAYLOAD_BYTES 1200u
#define SYNC_MAX_DEVICE_LABEL_BYTES 64u

#define SYNC_HEARTBEAT_INTERVAL_MS 2000u
#define SYNC_HEARTBEAT_TIMEOUT_MS 6000u

typedef enum SyncPacketType {
  /* Phase N0: Registration & Keep-Alive */
  SYNC_PKT_REGISTER = 0x01,
  SYNC_PKT_REGISTER_ACK = 0x02,
  SYNC_PKT_HEARTBEAT = 0x03,
  SYNC_PKT_HEARTBEAT_ACK = 0x04,
  SYNC_PKT_UNREGISTER = 0x05,

  /* Phase M2: Nearby LAN Host Discovery */
  SYNC_PKT_DISCOVER = 0x06,
  SYNC_PKT_DISCOVER_ACK = 0x07,

  /* Phase N1: Clock Sync & Timed Pulse (Reserved) */
  SYNC_PKT_SYNC_PING = 0x10,
  SYNC_PKT_SYNC_PONG = 0x11,
  SYNC_PKT_TEST_TONE = 0x12,

  /* Phase N2: Live Opus Audio (Reserved) */
  SYNC_PKT_AUDIO_OPUS = 0x20,

  /* Phase N3: Spatial Role & EQ Config (Reserved) */
  SYNC_PKT_DEVICE_CONFIG = 0x30
} SyncPacketType;

typedef enum SyncPacketFlags {
  SYNC_FLAG_NONE = 0,
  SYNC_FLAG_STEREO = 1 << 0,
  SYNC_FLAG_HIGH_PASS = 1 << 1,
  SYNC_FLAG_MUTED = 1 << 2
} SyncPacketFlags;

#pragma pack(push, 1)

/**
 * Canonical 28-byte little-endian binary UDP packet header shared across
 * macOS Host (Swift), Android Client (C++ NDK), and Windows Host (Phase N4).
 */
typedef struct SyncPacketHeader {
  uint32_t magic;       /* 0x53544E31 ("STN1") */
  uint8_t version;      /* Protocol version (1) */
  uint8_t packetType;   /* SyncPacketType */
  uint16_t flags;       /* SyncPacketFlags bitfield */
  uint32_t nodeId;      /* Host-assigned client ID (0 on initial REGISTER) */
  uint32_t seq;         /* Monotonic sequence number */
  int64_t timestampUs;  /* Monotonic microseconds */
  uint16_t payloadLen;  /* Payload length in bytes (0..1200) */
  uint16_t meta;        /* Packet-specific metadata (e.g. frame ms / role) */
} SyncPacketHeader;

/**
 * Payload returned inside SYNC_PKT_REGISTER_ACK (8 bytes).
 */
typedef struct SyncRegisterAckPayload {
  uint32_t assignedNodeId;
  uint16_t heartbeatIntervalMs;
  uint16_t heartbeatTimeoutMs;
} SyncRegisterAckPayload;

/**
 * Payload returned inside SYNC_PKT_SYNC_PONG (16 bytes).
 * Header.timestampUs carries the client's original clientSendUs.
 */
typedef struct SyncPongPayload {
  int64_t serverReceiveUs;
  int64_t serverSendUs;
} SyncPongPayload;

/**
 * Payload carried inside SYNC_PKT_TEST_TONE (8 bytes).
 * Header.timestampUs carries targetPlayTimeUs in Host monotonic microseconds.
 */
typedef enum SyncSpeakerRole {
  SYNC_ROLE_FULL = 0,
  SYNC_ROLE_LEFT = 1,
  SYNC_ROLE_RIGHT = 2,
  SYNC_ROLE_REAR_LEFT = 3,
  SYNC_ROLE_REAR_RIGHT = 4
} SyncSpeakerRole;

typedef enum SyncHostPlatform {
  SYNC_PLATFORM_UNKNOWN = 0,
  SYNC_PLATFORM_MACOS = 1,
  SYNC_PLATFORM_ANDROID = 2,
  SYNC_PLATFORM_WINDOWS = 3
} SyncHostPlatform;

typedef struct SyncTestTonePayload {
  uint16_t frequencyHz;
  uint16_t durationMs;
  uint32_t reserved;
} SyncTestTonePayload;

typedef struct SyncDeviceConfigPayload {
  uint8_t speakerRole;       // SyncSpeakerRole (0..4)
  uint8_t highPassEnabled;   // 0 = off, 1 = 2nd-order Butterworth HPF
  uint16_t highPassCutoffHz; // e.g., 220 Hz
  uint16_t volumePermille;   // 0..1000 (1000 = 100%)
  int16_t latencyOffsetMs;   // -150..+150 ms
  uint32_t reserved;
} SyncDeviceConfigPayload;

typedef struct SyncDiscoverAckPayload {
  uint16_t hostPort;   // listening UDP port (e.g., 9000)
  uint8_t isStreaming; // 0 = idle, 1 = live audio active
  uint8_t nodeCount;   // connected speakers count (clamped 0..255)
  char hostName[32];   // UTF-8 zero-padded host name
} SyncDiscoverAckPayload;

#pragma pack(pop)

#if defined(__cplusplus)
static_assert(sizeof(SyncPacketHeader) == SYNC_HEADER_BYTES,
              "SyncPacketHeader must be exactly 28 bytes");
static_assert(sizeof(SyncRegisterAckPayload) == 8,
              "SyncRegisterAckPayload must be exactly 8 bytes");
static_assert(sizeof(SyncPongPayload) == 16,
              "SyncPongPayload must be exactly 16 bytes");
static_assert(sizeof(SyncTestTonePayload) == 8,
              "SyncTestTonePayload must be exactly 8 bytes");
static_assert(sizeof(SyncDeviceConfigPayload) == 12,
              "SyncDeviceConfigPayload must be exactly 12 bytes");
static_assert(sizeof(SyncDiscoverAckPayload) == 36,
              "SyncDiscoverAckPayload must be exactly 36 bytes");
#elif defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert(sizeof(SyncPacketHeader) == SYNC_HEADER_BYTES,
               "SyncPacketHeader must be exactly 28 bytes");
_Static_assert(sizeof(SyncRegisterAckPayload) == 8,
               "SyncRegisterAckPayload must be exactly 8 bytes");
_Static_assert(sizeof(SyncPongPayload) == 16,
               "SyncPongPayload must be exactly 16 bytes");
_Static_assert(sizeof(SyncTestTonePayload) == 8,
               "SyncTestTonePayload must be exactly 8 bytes");
_Static_assert(sizeof(SyncDeviceConfigPayload) == 12,
               "SyncDeviceConfigPayload must be exactly 12 bytes");
_Static_assert(sizeof(SyncDiscoverAckPayload) == 36,
               "SyncDiscoverAckPayload must be exactly 36 bytes");
#endif

#ifdef __cplusplus
}
#endif

#endif /* SYNCTHEATER_SYNC_PACKET_H */
