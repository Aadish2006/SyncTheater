import { useCallback, useEffect, useRef, useState } from 'react';
import type {
  ClientRole,
  DeviceAudioConfig,
  LiveStreamState,
  NodeSummary,
  PlaybackState,
  SpeakerRole,
  TrackInfo,
  WebRtcIceState,
} from '@synctheater/shared';
import { AudioEngine, type EngineState } from './Engine';
import { LiveAudioCapturer } from './LiveCapture';
import { ClockSyncEngine, type SyncStats } from './Sync';
import type { SyncTransport, TransportStatus } from './Transport';
import { WebRtcGuestReceiver } from './WebRtcGuest';
import { WebRtcHostManager } from './WebRtcHost';
import { WebSocketTransport } from './WebSocketTransport';

const OFFSET_STORAGE_KEY = 'synctheater:manualOffsetMs';

function loadSavedManualOffset(): number {
  try {
    const raw = window.localStorage.getItem(OFFSET_STORAGE_KEY);
    if (!raw) return 0;
    const parsed = Number(raw);
    return Number.isFinite(parsed)
      ? Math.max(-150, Math.min(150, Math.round(parsed)))
      : 0;
  } catch {
    return 0;
  }
}

export type TrackLoadStatus =
  | 'idle'
  | 'downloading'
  | 'decoding'
  | 'loaded'
  | 'error';

export interface BeepEventLog {
  beepId: string;
  scheduled: boolean;
  delayMs: number;
  compensatedLatencyMs: number;
  reason?: string;
  receivedAt: number;
}

export function normalizeIceLabel(state: WebRtcIceState): {
  label: 'idle' | 'connecting' | 'connected' | 'failed';
  raw: WebRtcIceState;
} {
  if (state === 'connected' || state === 'completed') {
    return { label: 'connected', raw: state };
  }
  if (state === 'new' || state === 'checking') {
    return { label: 'connecting', raw: state };
  }
  if (state === 'failed' || state === 'disconnected' || state === 'closed') {
    return { label: 'failed', raw: state };
  }
  return { label: 'idle', raw: state };
}

export function useSyncNode(options: { role: ClientRole; label?: string }) {
  const { role, label } = options;

  const transportRef = useRef<SyncTransport | null>(null);
  const syncRef = useRef<ClockSyncEngine | null>(null);
  const engineRef = useRef<AudioEngine | null>(null);
  const capturerRef = useRef<LiveAudioCapturer | null>(null);
  const webrtcHostRef = useRef<WebRtcHostManager | null>(null);
  const webrtcGuestRef = useRef<WebRtcGuestReceiver | null>(null);

  const nodesRef = useRef<NodeSummary[]>([]);
  const liveCaptureActiveRef = useRef<boolean>(false);
  const guestIceRef = useRef<WebRtcIceState>('idle');
  const playbackRef = useRef<PlaybackState>({
    status: 'stopped',
    trackId: null,
    trackOffsetSec: 0,
    anchorServerTime: null,
  });
  const liveStreamRef = useRef<LiveStreamState>({
    active: false,
    hostClientId: null,
  });
  const loadingTrackIdRef = useRef<string | null>(null);

  const [transportStatus, setTransportStatus] =
    useState<TransportStatus>('disconnected');
  const [clientId, setClientId] = useState<string | null>(null);
  const [syncStats, setSyncStats] = useState<SyncStats>({
    isSynced: false,
    isSyncing: false,
    offsetMs: 0,
    medianRttMs: null,
    minRttMs: null,
    rttSpreadMs: null,
    samplesTotal: 0,
    samplesKept: 0,
    lastSyncedAt: null,
  });
  const [engineState, setEngineState] = useState<EngineState>(() => ({
    unlocked: false,
    wakeLockStatus: 'idle',
    sampleRate: null,
    baseLatencyMs: null,
    outputLatencyMs: null,
    compensatedLatencyMs: 0,
    manualOffsetMs: loadSavedManualOffset(),
    loadedTrackId: null,
    trackDurationSec: null,
    isPlaying: false,
    playbackRate: 1.0,
    lastDriftMs: null,
    lastCorrection: 'none',
    speakerRole: 'FULL',
    volume: 1,
    highPass: false,
    liveMode: 'idle',
    liveMuted: false,
    hostDelayMs: 45,
    directAudioMode: false,
  }));
  const [nodes, setNodes] = useState<NodeSummary[]>([]);
  const [activeTrack, setActiveTrack] = useState<TrackInfo | null>(null);
  const [playbackState, setPlaybackState] = useState<PlaybackState>(
    playbackRef.current,
  );
  const [liveStreamState, setLiveStreamState] = useState<LiveStreamState>(
    liveStreamRef.current,
  );
  const [liveCaptureActive, setLiveCaptureActive] = useState<boolean>(false);
  const [liveCaptureLabel, setLiveCaptureLabel] = useState<string | null>(null);
  const [liveEchoWarning, setLiveEchoWarning] = useState<string | null>(null);
  const [liveError, setLiveError] = useState<string | null>(null);
  const [guestIceState, setGuestIceState] = useState<WebRtcIceState>('idle');
  const [hostPeerIceStates, setHostPeerIceStates] = useState<
    Record<string, WebRtcIceState>
  >({});
  const [trackLoadStatus, setTrackLoadStatus] =
    useState<TrackLoadStatus>('idle');
  const [trackError, setTrackError] = useState<string | null>(null);
  const [positionSec, setPositionSec] = useState<number>(0);
  const [isUploading, setIsUploading] = useState<boolean>(false);
  const [lastBeep, setLastBeep] = useState<BeepEventLog | null>(null);

  const publishStatus = useCallback(() => {
    const transport = transportRef.current;
    const sync = syncRef.current;
    const engine = engineRef.current;
    if (!transport || !sync || !engine) return;

    const currentSync = sync.getStats();
    const currentEngine = engine.getState();

    transport.send({
      type: 'CLIENT_STATUS',
      audioUnlocked: currentEngine.unlocked,
      rttMs: currentSync.medianRttMs,
      offsetMs: currentSync.isSynced ? currentSync.offsetMs : null,
      loadedTrackId: currentEngine.loadedTrackId,
      driftMs: currentEngine.lastDriftMs,
      iceState: guestIceRef.current,
    });
  }, []);

  const syncPlaybackIfReady = useCallback(() => {
    const engine = engineRef.current;
    const sync = syncRef.current;
    const pb = playbackRef.current;
    if (!engine || !sync) return;

    const engState = engine.getState();
    const remoteStream = webrtcGuestRef.current?.getRemoteStream();
    if (liveStreamRef.current.active && remoteStream && engState.unlocked) {
      engine.attachGuestLiveStream(remoteStream);
      void webrtcGuestRef.current?.ensureElementPlaying();
      return;
    }

    if (
      pb.status === 'playing' &&
      pb.trackId &&
      pb.anchorServerTime !== null &&
      engState.unlocked &&
      engState.loadedTrackId === pb.trackId &&
      !engState.isPlaying
    ) {
      engine.playTrack({
        trackId: pb.trackId,
        trackOffsetSec: pb.trackOffsetSec,
        targetServerTime: pb.anchorServerTime,
        getServerNow: () => sync.getServerNow(),
      });
    }
  }, []);

  const fetchAndDecodeTrack = useCallback(
    async (track: TrackInfo) => {
      const engine = engineRef.current;
      const transport = transportRef.current;
      if (!engine || !transport) return;
      if (
        engine.getState().loadedTrackId === track.id ||
        loadingTrackIdRef.current === track.id
      ) {
        return;
      }

      loadingTrackIdRef.current = track.id;
      setTrackLoadStatus('downloading');
      setTrackError(null);

      try {
        const res = await fetch(track.url);
        if (!res.ok) {
          throw new Error(`HTTP ${res.status} fetching track`);
        }
        const buffer = await res.arrayBuffer();
        if (loadingTrackIdRef.current !== track.id) return;

        setTrackLoadStatus('decoding');
        const decoded = await engine.loadTrackBuffer(track.id, buffer);
        if (loadingTrackIdRef.current !== track.id) return;

        setTrackLoadStatus('loaded');
        transport.send({
          type: 'CLIENT_LOADED',
          trackId: decoded.trackId,
          durationSec: decoded.durationSec,
        });
        publishStatus();
        syncPlaybackIfReady();
      } catch (err) {
        if (loadingTrackIdRef.current !== track.id) return;
        loadingTrackIdRef.current = null;
        setTrackLoadStatus('error');
        setTrackError(
          err instanceof Error ? err.message : 'Failed to load track',
        );
      }
    },
    [publishStatus, syncPlaybackIfReady],
  );

  useEffect(() => {
    const protocol = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
    const wsUrl = `${protocol}//${window.location.host}/ws`;

    const transport = new WebSocketTransport(wsUrl);
    const sync = new ClockSyncEngine((seq, clientSendTime) => {
      transport.send({ type: 'SYNC_PING', seq, clientSendTime });
    });
    const engine = new AudioEngine(loadSavedManualOffset());
    const capturer = new LiveAudioCapturer();

    const webrtcHost = new WebRtcHostManager({
      sendOffer: (targetId, sdp) => {
        transport.send({ type: 'RTC_OFFER', targetId, sdp });
      },
      sendIceCandidate: (targetId, candidate) => {
        transport.send({ type: 'RTC_ICE_CANDIDATE', targetId, candidate });
      },
      onPeerStatesChange: (states) => {
        setHostPeerIceStates(states);
      },
    });

    const webrtcGuest = new WebRtcGuestReceiver({
      sendAnswer: (targetId, sdp) => {
        transport.send({ type: 'RTC_ANSWER', targetId, sdp });
      },
      sendIceCandidate: (targetId, candidate) => {
        transport.send({ type: 'RTC_ICE_CANDIDATE', targetId, candidate });
      },
      onIceStateChange: (state) => {
        guestIceRef.current = state;
        setGuestIceState(state);
        publishStatus();
      },
      onRemoteStream: (stream) => {
        if (!stream) {
          engine.stopLiveMonitor();
          return;
        }
        if (engine.getState().unlocked) {
          engine.attachGuestLiveStream(stream);
        }
      },
    });

    transportRef.current = transport;
    syncRef.current = sync;
    engineRef.current = engine;
    capturerRef.current = capturer;
    webrtcHostRef.current = webrtcHost;
    webrtcGuestRef.current = webrtcGuest;

    const unsubStatus = transport.onStatusChange((status) => {
      setTransportStatus(status);
      if (status === 'connected') {
        transport.send({ type: 'REGISTER', role, label });
      }
    });

    const unsubSync = sync.onStatsChange((stats) => {
      setSyncStats(stats);
    });

    const unsubEngine = engine.onStateChange((state) => {
      setEngineState(state);
    });

    const unsubMessages = transport.onMessage((msg) => {
      switch (msg.type) {
        case 'CONNECTED': {
          setClientId(msg.clientId);
          void sync.startBurst().then(() => {
            publishStatus();
            syncPlaybackIfReady();
          });
          break;
        }
        case 'SYNC_PONG': {
          sync.handlePong(msg);
          break;
        }
        case 'ROOM_STATE': {
          nodesRef.current = msg.nodes;
          setNodes(msg.nodes);
          setActiveTrack(msg.activeTrack);
          playbackRef.current = msg.playback;
          setPlaybackState(msg.playback);
          liveStreamRef.current = msg.liveStream;
          setLiveStreamState(msg.liveStream);

          if (role === 'host' && liveCaptureActiveRef.current) {
            const guestIds = msg.nodes
              .filter((n) => n.role === 'guest')
              .map((n) => n.id);
            webrtcHost.syncGuests(guestIds);
          }

          if (!msg.liveStream.active && role === 'guest') {
            webrtcGuest.close();
          }

          if (msg.playback.status !== 'playing') {
            setPositionSec(msg.playback.trackOffsetSec);
          }
          if (msg.activeTrack) {
            void fetchAndDecodeTrack(msg.activeTrack);
          } else {
            loadingTrackIdRef.current = null;
            setTrackLoadStatus('idle');
          }
          break;
        }
        case 'LIVE_STATUS': {
          liveStreamRef.current = {
            active: msg.active,
            hostClientId: msg.hostId,
          };
          setLiveStreamState(liveStreamRef.current);
          if (!msg.active && role === 'guest') {
            webrtcGuest.close();
          }
          break;
        }
        case 'RTC_OFFER': {
          if (role === 'guest') {
            void webrtcGuest.handleOffer(msg.fromId, msg.sdp);
          }
          break;
        }
        case 'RTC_ANSWER': {
          if (role === 'host') {
            void webrtcHost.handleAnswer(msg.fromId, msg.sdp);
          }
          break;
        }
        case 'RTC_ICE_CANDIDATE': {
          if (role === 'host') {
            void webrtcHost.handleIceCandidate(msg.fromId, msg.candidate);
          } else {
            void webrtcGuest.handleIceCandidate(msg.fromId, msg.candidate);
          }
          break;
        }
        case 'TRACK_READY': {
          setActiveTrack(msg.track);
          void fetchAndDecodeTrack(msg.track);
          break;
        }
        case 'DEVICE_CONFIG': {
          engine.setDeviceConfig({
            speakerRole: msg.speakerRole,
            volume: msg.volume,
            highPass: msg.highPass,
          });
          break;
        }
        case 'PLAYBACK_COMMAND': {
          if (msg.action === 'play' || msg.action === 'seek') {
            playbackRef.current = {
              status: 'playing',
              trackId: msg.trackId,
              trackOffsetSec: msg.trackOffsetSec,
              anchorServerTime: msg.targetServerTime,
            };
            setPlaybackState(playbackRef.current);
            engine.playTrack({
              trackId: msg.trackId,
              trackOffsetSec: msg.trackOffsetSec,
              targetServerTime: msg.targetServerTime,
              getServerNow: () => sync.getServerNow(),
            });
          } else if (msg.action === 'pause') {
            playbackRef.current = {
              status: 'paused',
              trackId: msg.trackId,
              trackOffsetSec: msg.trackOffsetSec,
              anchorServerTime: null,
            };
            setPlaybackState(playbackRef.current);
            setPositionSec(msg.trackOffsetSec);
            engine.pauseTrack();
          } else if (msg.action === 'stop') {
            playbackRef.current = {
              status: 'stopped',
              trackId: msg.trackId,
              trackOffsetSec: 0,
              anchorServerTime: null,
            };
            setPlaybackState(playbackRef.current);
            setPositionSec(0);
            engine.stopTrack();
          }
          break;
        }
        case 'PLAY_BEEP': {
          const result = engine.scheduleBeep({
            targetServerTime: msg.targetServerTime,
            getServerNow: () => sync.getServerNow(),
            frequencyHz: msg.frequencyHz,
            durationMs: msg.durationMs,
          });
          setLastBeep({
            beepId: msg.beepId,
            scheduled: result.scheduled,
            delayMs: Math.round(result.delayMs * 10) / 10,
            compensatedLatencyMs: result.compensatedLatencyMs,
            reason: result.reason,
            receivedAt: Date.now(),
          });
          break;
        }
      }
    });

    transport.connect();

    return () => {
      unsubMessages();
      unsubEngine();
      unsubSync();
      unsubStatus();
      liveCaptureActiveRef.current = false;
      webrtcHost.stop();
      webrtcGuest.close();
      capturer.stop();
      transport.disconnect();
      sync.dispose();
      void engine.dispose();
    };
  }, [fetchAndDecodeTrack, label, publishStatus, role, syncPlaybackIfReady]);

  // Continuous 5s background sync & drift correction during Phase 2 file playback
  useEffect(() => {
    if (playbackState.status !== 'playing') return;

    const intervalId = window.setInterval(() => {
      const sync = syncRef.current;
      const engine = engineRef.current;
      if (!sync || !engine) return;

      void sync.startBurst({ background: true }).then(() => {
        engine.checkAndCorrectDrift(() => sync.getServerNow());
        publishStatus();
      });
    }, 5000);

    return () => {
      window.clearInterval(intervalId);
    };
  }, [playbackState.status, publishStatus]);

  // Smooth timeline progress ticker while playing file tracks
  useEffect(() => {
    if (playbackState.status !== 'playing') return;

    const timerId = window.setInterval(() => {
      const engine = engineRef.current;
      const sync = syncRef.current;
      if (!engine || !sync) return;
      const est = engine.getEstimatedPositionSec(() => sync.getServerNow());
      if (est !== null) {
        setPositionSec(est);
      } else if (playbackRef.current.anchorServerTime !== null) {
        const elapsed =
          (sync.getServerNow() - playbackRef.current.anchorServerTime) / 1000;
        setPositionSec(Math.max(0, playbackRef.current.trackOffsetSec + elapsed));
      }
    }, 200);

    return () => {
      window.clearInterval(timerId);
    };
  }, [playbackState.status]);

  const unlockAudio = useCallback(async () => {
    const engine = engineRef.current;
    if (!engine) return null;
    const state = await engine.unlock();
    publishStatus();
    syncPlaybackIfReady();
    return state;
  }, [publishStatus, syncPlaybackIfReady]);

  const reSync = useCallback(async () => {
    const sync = syncRef.current;
    if (!sync) return;
    await sync.startBurst();
    publishStatus();
  }, [publishStatus]);

  const setManualOffsetMs = useCallback((offsetMs: number) => {
    const clamped = Math.max(-150, Math.min(150, Math.round(offsetMs)));
    try {
      window.localStorage.setItem(OFFSET_STORAGE_KEY, String(clamped));
    } catch {
      // Ignore storage errors
    }
    engineRef.current?.setManualOffsetMs(clamped);
  }, []);

  const uploadTrack = useCallback(async (file: File) => {
    setIsUploading(true);
    setTrackError(null);
    try {
      const res = await fetch('/api/tracks', {
        method: 'POST',
        headers: {
          'Content-Type': file.type || 'audio/mpeg',
          'X-File-Name': encodeURIComponent(file.name),
        },
        body: file,
      });
      if (!res.ok) {
        throw new Error(`Upload failed (HTTP ${res.status})`);
      }
      return (await res.json()) as TrackInfo;
    } catch (err) {
      setTrackError(err instanceof Error ? err.message : 'Upload failed');
      throw err;
    } finally {
      setIsUploading(false);
    }
  }, []);

  const play = useCallback(
    async (trackOffsetSec?: number) => {
      if (engineRef.current && !engineRef.current.getState().unlocked) {
        await engineRef.current.unlock();
        publishStatus();
      }
      transportRef.current?.send({
        type: 'HOST_PLAY',
        trackOffsetSec,
        leadTimeMs: 600,
      });
    },
    [publishStatus],
  );

  const pause = useCallback(() => {
    transportRef.current?.send({ type: 'HOST_PAUSE' });
  }, []);

  const seek = useCallback((trackOffsetSec: number) => {
    transportRef.current?.send({
      type: 'HOST_SEEK',
      trackOffsetSec,
      leadTimeMs: 600,
    });
  }, []);

  const stop = useCallback(() => {
    transportRef.current?.send({ type: 'HOST_STOP' });
  }, []);

  const setDeviceConfig = useCallback(
    (
      targetClientId: string,
      patch: Partial<DeviceAudioConfig> & { speakerRole?: SpeakerRole },
    ) => {
      transportRef.current?.send({
        type: 'HOST_SET_DEVICE_CONFIG',
        targetClientId,
        speakerRole: patch.speakerRole,
        volume: patch.volume,
        highPass: patch.highPass,
      });
    },
    [],
  );

  const setHostDelayMs = useCallback((delayMs: number) => {
    engineRef.current?.setHostDelayMs(delayMs);
  }, []);

  const setHostLiveMuted = useCallback((muted: boolean) => {
    engineRef.current?.setLiveMuted(muted);
  }, []);

  const setDirectAudioMode = useCallback((enabled: boolean) => {
    webrtcGuestRef.current?.setDirectAudioMode(enabled);
    engineRef.current?.setDirectAudioMode(enabled);
  }, []);

  const stopLiveStream = useCallback(() => {
    liveCaptureActiveRef.current = false;
    webrtcHostRef.current?.stop();
    capturerRef.current?.stop();
    engineRef.current?.stopLiveMonitor();
    engineRef.current?.setLiveMuted(false);
    setLiveCaptureActive(false);
    setLiveCaptureLabel(null);
    setLiveEchoWarning(null);
    transportRef.current?.send({ type: 'LIVE_STATUS', active: false });
  }, []);

  const startLiveStream = useCallback(async () => {
    const transport = transportRef.current;
    const engine = engineRef.current;
    const capturer = capturerRef.current;
    const webrtcHost = webrtcHostRef.current;
    if (!transport || !engine || !capturer || !webrtcHost) return;

    setLiveError(null);
    setLiveEchoWarning(null);
    if (!engine.getState().unlocked) {
      await engine.unlock();
      publishStatus();
    }

    try {
      const session = await capturer.start(() => {
        stopLiveStream();
      });

      const autoMuteHost =
        session.displaySurface !== 'browser' ||
        !session.suppressLocalAudioPlayback;

      engine.setLiveMuted(autoMuteHost);
      engine.startHostLiveMonitor(session.stream);

      if (autoMuteHost) {
        setLiveEchoWarning(
          `Browser did not suppress direct playback (${session.displaySurface}). Host monitor was auto-muted to prevent echo—guests still receive live Opus audio.`,
        );
      }

      liveCaptureActiveRef.current = true;
      setLiveCaptureActive(true);
      setLiveCaptureLabel(session.trackLabel);
      transport.send({ type: 'LIVE_STATUS', active: true });

      const guestIds = nodesRef.current
        .filter((n) => n.role === 'guest')
        .map((n) => n.id);
      webrtcHost.start(session.stream, guestIds);
    } catch (err) {
      liveCaptureActiveRef.current = false;
      setLiveCaptureActive(false);
      setLiveCaptureLabel(null);
      setLiveError(
        err instanceof Error ? err.message : 'Failed to start live audio capture',
      );
    }
  }, [publishStatus, stopLiveStream]);

  const triggerBeep = useCallback(
    async (opts?: {
      leadTimeMs?: number;
      frequencyHz?: number;
      durationMs?: number;
    }) => {
      if (engineRef.current && !engineRef.current.getState().unlocked) {
        await engineRef.current.unlock();
        publishStatus();
      }
      transportRef.current?.send({
        type: 'TRIGGER_BEEP',
        leadTimeMs: opts?.leadTimeMs ?? 600,
        frequencyHz: opts?.frequencyHz ?? 880,
        durationMs: opts?.durationMs ?? 1000,
      });
    },
    [publishStatus],
  );

  return {
    clientId,
    transportStatus,
    syncStats,
    engineState,
    nodes,
    activeTrack,
    playbackState,
    liveStreamState,
    liveCaptureActive,
    liveCaptureLabel,
    liveEchoWarning,
    liveError,
    guestIceState,
    hostPeerIceStates,
    trackLoadStatus,
    trackError,
    positionSec,
    isUploading,
    lastBeep,
    unlockAudio,
    reSync,
    setManualOffsetMs,
    uploadTrack,
    play,
    pause,
    seek,
    stop,
    setDeviceConfig,
    setHostDelayMs,
    setHostLiveMuted,
    setDirectAudioMode,
    startLiveStream,
    stopLiveStream,
    triggerBeep,
  };
}
