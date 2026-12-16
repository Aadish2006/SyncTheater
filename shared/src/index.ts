export interface NetworkCandidate {
  interfaceName: string;
  address: string;
  priority: number;
}

export interface HostInfo {
  /** Primary LAN IPv4 address chosen for guest QR codes */
  lanIp: string;
  /** Port guests should connect to (UI + proxied API/WS) */
  clientPort: number;
  /** Backend Express + WebSocket port */
  serverPort: number;
  /** Ready-to-scan Guest join URL */
  guestUrl: string;
  /** All detected external IPv4 candidates on this machine */
  candidates: NetworkCandidate[];
  /** Host machine hostname */
  hostname: string;
}

export interface HealthResponse {
  status: 'ok';
  timestamp: number;
}

export type ClientRole = 'host' | 'guest';

export type SpeakerRole =
  | 'FULL'
  | 'LEFT'
  | 'RIGHT'
  | 'REAR-LEFT'
  | 'REAR-RIGHT';

export type WebRtcIceState =
  | 'idle'
  | 'new'
  | 'checking'
  | 'connected'
  | 'completed'
  | 'failed'
  | 'disconnected'
  | 'closed';

export interface DeviceAudioConfig {
  speakerRole: SpeakerRole;
  /** Linear gain in [0, 1] */
  volume: number;
  /** Optional 220 Hz high-pass filter to prevent bass distortion on phone speakers */
  highPass: boolean;
}

export interface TrackInfo {
  id: string;
  name: string;
  mimeType: string;
  sizeBytes: number;
  url: string;
}

export type PlaybackStatus = 'stopped' | 'playing' | 'paused';

export interface PlaybackState {
  status: PlaybackStatus;
  trackId: string | null;
  /** Position in seconds at anchorServerTime (or static position when paused) */
  trackOffsetSec: number;
  /** Server monotonic timestamp when trackOffsetSec applies (when playing) */
  anchorServerTime: number | null;
}

export interface LiveStreamState {
  active: boolean;
  hostClientId: string | null;
}

export interface RtcSessionDescriptionPayload {
  type: 'offer' | 'answer' | 'pranswer' | 'rollback';
  sdp?: string;
}

export interface RtcIceCandidatePayload {
  candidate?: string;
  sdpMid?: string | null;
  sdpMLineIndex?: number | null;
  usernameFragment?: string | null;
}

export type DriftCorrectionMode = 'none' | 'nudge' | 'reschedule';

export interface NodeSummary extends DeviceAudioConfig {
  id: string;
  role: ClientRole;
  label: string;
  rttMs: number | null;
  offsetMs: number | null;
  audioUnlocked: boolean;
  loadedTrackId: string | null;
  driftMs: number | null;
  iceState: WebRtcIceState;
  connectedAt: number;
}

export type ClientToServerMessage =
  | {
      type: 'REGISTER';
      role: ClientRole;
      label?: string;
    }
  | {
      type: 'SYNC_PING';
      seq: number;
      clientSendTime: number;
    }
  | {
      type: 'CLIENT_STATUS';
      audioUnlocked: boolean;
      rttMs: number | null;
      offsetMs: number | null;
      loadedTrackId?: string | null;
      driftMs?: number | null;
      iceState?: WebRtcIceState;
    }
  | {
      type: 'CLIENT_LOADED';
      trackId: string;
      durationSec: number;
    }
  | {
      type: 'TRIGGER_BEEP';
      leadTimeMs?: number;
      frequencyHz?: number;
      durationMs?: number;
    }
  | {
      type: 'HOST_PLAY';
      trackOffsetSec?: number;
      leadTimeMs?: number;
    }
  | {
      type: 'HOST_PAUSE';
    }
  | {
      type: 'HOST_SEEK';
      trackOffsetSec: number;
      leadTimeMs?: number;
    }
  | {
      type: 'HOST_STOP';
    }
  | {
      type: 'HOST_SET_DEVICE_CONFIG';
      targetClientId: string;
      speakerRole?: SpeakerRole;
      volume?: number;
      highPass?: boolean;
    }
  | {
      type: 'LIVE_STATUS';
      active: boolean;
    }
  | {
      type: 'RTC_OFFER';
      targetId: string;
      fromId?: string;
      sdp: RtcSessionDescriptionPayload;
    }
  | {
      type: 'RTC_ANSWER';
      targetId: string;
      fromId?: string;
      sdp: RtcSessionDescriptionPayload;
    }
  | {
      type: 'RTC_ICE_CANDIDATE';
      targetId: string;
      fromId?: string;
      candidate: RtcIceCandidatePayload;
    };

export type ServerToClientMessage =
  | {
      type: 'CONNECTED';
      clientId: string;
      serverTime: number;
    }
  | {
      type: 'SYNC_PONG';
      seq: number;
      clientSendTime: number;
      serverReceiveTime: number;
      serverSendTime: number;
    }
  | {
      type: 'ROOM_STATE';
      nodes: NodeSummary[];
      activeTrack: TrackInfo | null;
      playback: PlaybackState;
      liveStream: LiveStreamState;
    }
  | {
      type: 'PLAY_BEEP';
      beepId: string;
      targetServerTime: number;
      frequencyHz: number;
      durationMs: number;
    }
  | {
      type: 'TRACK_READY';
      track: TrackInfo;
    }
  | {
      type: 'PLAYBACK_COMMAND';
      action: 'play' | 'pause' | 'seek' | 'stop';
      trackId: string;
      trackOffsetSec: number;
      targetServerTime: number;
    }
  | ({
      type: 'DEVICE_CONFIG';
    } & DeviceAudioConfig)
  | {
      type: 'LIVE_STATUS';
      active: boolean;
      hostId: string | null;
    }
  | {
      type: 'RTC_OFFER';
      targetId: string;
      fromId: string;
      sdp: RtcSessionDescriptionPayload;
    }
  | {
      type: 'RTC_ANSWER';
      targetId: string;
      fromId: string;
      sdp: RtcSessionDescriptionPayload;
    }
  | {
      type: 'RTC_ICE_CANDIDATE';
      targetId: string;
      fromId: string;
      candidate: RtcIceCandidatePayload;
    };
