import { randomUUID } from 'node:crypto';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { existsSync, statSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import express from 'express';
import { WebSocket, WebSocketServer } from 'ws';
import type {
  ClientToServerMessage,
  HealthResponse,
  HostInfo,
  LiveStreamState,
  NodeSummary,
  PlaybackState,
  ServerToClientMessage,
  SpeakerRole,
} from '@synctheater/shared';
import { detectLanNetwork } from './network.js';
import { TrackStore } from './tracks.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const SERVER_PORT = Number(process.env.PORT ?? 3001);
const IS_PRODUCTION = process.env.NODE_ENV === 'production';
const CLIENT_PORT = Number(
  process.env.CLIENT_PORT ?? (IS_PRODUCTION ? SERVER_PORT : 5173),
);

const DEFAULT_LEAD_MS = 600;
const DEFAULT_BEEP_FREQ_HZ = 880;
const DEFAULT_BEEP_DURATION_MS = 1000;

const app = express();
const trackStore = new TrackStore();

let playbackState: PlaybackState = {
  status: 'stopped',
  trackId: null,
  trackOffsetSec: 0,
  anchorServerTime: null,
};

let liveStreamState: LiveStreamState = {
  active: false,
  hostClientId: null,
};

app.get('/api/health', (_req, res) => {
  const payload: HealthResponse = {
    status: 'ok',
    timestamp: Date.now(),
  };
  res.json(payload);
});

app.get('/api/host-info', (req, res) => {
  const { primaryIp, candidates } = detectLanNetwork();
  const requestedIp =
    typeof req.query.ip === 'string' && req.query.ip.trim().length > 0
      ? req.query.ip.trim()
      : primaryIp;

  const portSuffix = CLIENT_PORT === 80 ? '' : `:${CLIENT_PORT}`;
  const payload: HostInfo = {
    lanIp: requestedIp,
    clientPort: CLIENT_PORT,
    serverPort: SERVER_PORT,
    guestUrl: `http://${requestedIp}${portSuffix}/guest`,
    candidates,
    hostname: os.hostname(),
  };

  res.json(payload);
});

const REPO_ROOT = path.resolve(__dirname, '../..');

function resolveMacArchivePath(): string | null {
  const candidates = [
    path.join(REPO_ROOT, 'native/host-mac/dist/SyncTheaterHost-macOS.zip'),
  ];
  return candidates.find((p) => existsSync(p)) ?? null;
}

function resolveAndroidApkPath(): string | null {
  const candidates = [
    path.join(REPO_ROOT, 'native/client-android/dist/SyncTheater-1.0.0-mvp.apk'),
    path.join(REPO_ROOT, 'native/client-android/app/build/outputs/apk/release/app-release.apk'),
  ];
  return candidates.find((p) => existsSync(p)) ?? null;
}

app.get('/api/downloads', (_req, res) => {
  const macPath = resolveMacArchivePath();
  const androidPath = resolveAndroidApkPath();
  const macSize = macPath ? statSync(macPath).size : null;
  const androidSize = androidPath ? statSync(androidPath).size : null;

  res.json({
    mac: {
      available: macPath !== null,
      filename: 'SyncTheaterHost-macOS.zip',
      sizeBytes: macSize,
      version: '1.0.0',
      url: '/api/downloads/mac',
      platform: 'macOS 14.2+ (Apple Silicon)',
    },
    android: {
      available: androidPath !== null,
      filename: 'SyncTheater-1.0.0-mvp.apk',
      sizeBytes: androidSize,
      version: '1.0.0-mvp',
      url: '/api/downloads/android',
      platform: 'Android 9+ (arm64-v8a / armeabi-v7a)',
    },
  });
});

app.get('/api/downloads/mac', (_req, res) => {
  const macPath = resolveMacArchivePath();
  if (!macPath) {
    res.status(404).json({ error: 'macOS archive not built yet.' });
    return;
  }
  res.setHeader('Content-Type', 'application/zip');
  res.download(macPath, 'SyncTheaterHost-macOS.zip');
});

app.get('/api/downloads/android', (_req, res) => {
  const androidPath = resolveAndroidApkPath();
  if (!androidPath) {
    res.status(404).json({ error: 'Android APK not built yet.' });
    return;
  }
  res.setHeader('Content-Type', 'application/vnd.android.package-archive');
  res.download(androidPath, 'SyncTheater-1.0.0-mvp.apk');
});

app.post(
  '/api/tracks',
  express.raw({ type: '*/*', limit: '150mb' }),
  (req, res) => {
    const body = req.body;
    if (!Buffer.isBuffer(body) || body.byteLength === 0) {
      res.status(400).json({ error: 'Empty audio upload' });
      return;
    }

    const rawName = req.header('x-file-name');
    const fileName = rawName ? decodeURIComponent(rawName) : 'track.mp3';
    const mimeType = req.header('content-type') || 'audio/mpeg';

    const track = trackStore.saveTrack({
      name: fileName,
      mimeType,
      buffer: body,
    });

    playbackState = {
      status: 'stopped',
      trackId: track.id,
      trackOffsetSec: 0,
      anchorServerTime: null,
    };

    for (const client of clients.values()) {
      client.summary.loadedTrackId = null;
      client.summary.driftMs = null;
    }

    broadcastJson({ type: 'TRACK_READY', track });
    broadcastRoomState();
    res.status(201).json(track);
  },
);

app.get('/api/tracks/:trackId', (req, res) => {
  const stored = trackStore.getTrackFile(req.params.trackId);
  if (!stored) {
    res.status(404).json({ error: 'Track not found' });
    return;
  }

  res.setHeader('Content-Type', stored.info.mimeType);
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(stored.filePath);
});

app.use(express.json());

const clientDistDir = path.resolve(__dirname, '../../client/dist');
if (IS_PRODUCTION && existsSync(clientDistDir)) {
  app.use(express.static(clientDistDir));
  app.get('/{*splat}', (_req, res) => {
    res.sendFile(path.join(clientDistDir, 'index.html'));
  });
}

const server = http.createServer(app);
const wss = new WebSocketServer({ server, path: '/ws' });

interface ConnectedClient {
  socket: WebSocket;
  summary: NodeSummary;
}

const clients = new Map<string, ConnectedClient>();

function sendJson(socket: WebSocket, message: ServerToClientMessage): void {
  if (socket.readyState === WebSocket.OPEN) {
    socket.send(JSON.stringify(message));
  }
}

function broadcastJson(message: ServerToClientMessage): void {
  const serialized = JSON.stringify(message);
  for (const client of clients.values()) {
    if (client.socket.readyState === WebSocket.OPEN) {
      client.socket.send(serialized);
    }
  }
}

function broadcastRoomState(): void {
  const nodes = Array.from(clients.values()).map((client) => client.summary);
  broadcastJson({
    type: 'ROOM_STATE',
    nodes,
    activeTrack: trackStore.getActiveTrack(),
    playback: playbackState,
    liveStream: liveStreamState,
  });
}

function computeCurrentTrackOffsetSec(nowServerTime: number): number {
  if (
    playbackState.status === 'playing' &&
    playbackState.anchorServerTime !== null
  ) {
    return Math.max(
      0,
      playbackState.trackOffsetSec +
        (nowServerTime - playbackState.anchorServerTime) / 1000,
    );
  }
  return Math.max(0, playbackState.trackOffsetSec);
}

const VALID_SPEAKER_ROLES = new Set<SpeakerRole>([
  'FULL',
  'LEFT',
  'RIGHT',
  'REAR-LEFT',
  'REAR-RIGHT',
]);

wss.on('connection', (socket) => {
  const clientId = randomUUID();
  const guestNumber = clients.size + 1;

  clients.set(clientId, {
    socket,
    summary: {
      id: clientId,
      role: 'guest',
      label: `Device ${guestNumber}`,
      rttMs: null,
      offsetMs: null,
      audioUnlocked: false,
      loadedTrackId: null,
      driftMs: null,
      iceState: 'idle',
      speakerRole: 'FULL',
      volume: 1,
      highPass: false,
      connectedAt: Date.now(),
    },
  });

  sendJson(socket, {
    type: 'CONNECTED',
    clientId,
    serverTime: performance.now(),
  });
  broadcastRoomState();

  socket.on('message', (raw) => {
    const client = clients.get(clientId);
    if (!client) return;

    const serverReceiveTime = performance.now();
    let msg: ClientToServerMessage;

    try {
      msg = JSON.parse(raw.toString()) as ClientToServerMessage;
    } catch {
      return;
    }

    switch (msg.type) {
      case 'SYNC_PING': {
        sendJson(socket, {
          type: 'SYNC_PONG',
          seq: msg.seq,
          clientSendTime: msg.clientSendTime,
          serverReceiveTime,
          serverSendTime: performance.now(),
        });
        break;
      }

      case 'REGISTER': {
        client.summary.role = msg.role;
        if (msg.label && msg.label.trim().length > 0) {
          client.summary.label = msg.label.trim();
        } else {
          client.summary.label =
            msg.role === 'host' ? 'Host Laptop' : `Guest ${clientId.slice(0, 4)}`;
        }
        broadcastRoomState();
        break;
      }

      case 'CLIENT_STATUS': {
        client.summary.audioUnlocked = msg.audioUnlocked;
        client.summary.rttMs = msg.rttMs;
        client.summary.offsetMs = msg.offsetMs;
        if (msg.loadedTrackId !== undefined) {
          client.summary.loadedTrackId = msg.loadedTrackId;
        }
        if (msg.driftMs !== undefined) {
          client.summary.driftMs = msg.driftMs;
        }
        if (msg.iceState !== undefined) {
          client.summary.iceState = msg.iceState;
        }
        broadcastRoomState();
        break;
      }

      case 'CLIENT_LOADED': {
        client.summary.loadedTrackId = msg.trackId;
        broadcastRoomState();
        break;
      }

      case 'TRIGGER_BEEP': {
        if (client.summary.role !== 'host') return;
        const leadTimeMs = Math.max(200, msg.leadTimeMs ?? DEFAULT_LEAD_MS);
        const frequencyHz = msg.frequencyHz ?? DEFAULT_BEEP_FREQ_HZ;
        const durationMs = msg.durationMs ?? DEFAULT_BEEP_DURATION_MS;
        const targetServerTime = performance.now() + leadTimeMs;

        broadcastJson({
          type: 'PLAY_BEEP',
          beepId: randomUUID(),
          targetServerTime,
          frequencyHz,
          durationMs,
        });
        break;
      }

      case 'HOST_PLAY': {
        if (client.summary.role !== 'host') return;
        const activeTrack = trackStore.getActiveTrack();
        if (!activeTrack) return;

        const leadTimeMs = Math.max(300, msg.leadTimeMs ?? DEFAULT_LEAD_MS);
        const targetServerTime = performance.now() + leadTimeMs;
        const offsetSec =
          typeof msg.trackOffsetSec === 'number'
            ? Math.max(0, msg.trackOffsetSec)
            : playbackState.status === 'paused'
              ? playbackState.trackOffsetSec
              : 0;

        playbackState = {
          status: 'playing',
          trackId: activeTrack.id,
          trackOffsetSec: offsetSec,
          anchorServerTime: targetServerTime,
        };

        broadcastJson({
          type: 'PLAYBACK_COMMAND',
          action: 'play',
          trackId: activeTrack.id,
          trackOffsetSec: offsetSec,
          targetServerTime,
        });
        broadcastRoomState();
        break;
      }

      case 'HOST_PAUSE': {
        if (client.summary.role !== 'host') return;
        const activeTrack = trackStore.getActiveTrack();
        if (!activeTrack) return;

        const now = performance.now();
        const pausedOffsetSec = computeCurrentTrackOffsetSec(now);

        playbackState = {
          status: 'paused',
          trackId: activeTrack.id,
          trackOffsetSec: pausedOffsetSec,
          anchorServerTime: null,
        };

        broadcastJson({
          type: 'PLAYBACK_COMMAND',
          action: 'pause',
          trackId: activeTrack.id,
          trackOffsetSec: pausedOffsetSec,
          targetServerTime: now,
        });
        broadcastRoomState();
        break;
      }

      case 'HOST_SEEK': {
        if (client.summary.role !== 'host') return;
        const activeTrack = trackStore.getActiveTrack();
        if (!activeTrack) return;

        const targetOffset = Math.max(0, msg.trackOffsetSec);
        if (playbackState.status === 'playing') {
          const leadTimeMs = Math.max(300, msg.leadTimeMs ?? DEFAULT_LEAD_MS);
          const targetServerTime = performance.now() + leadTimeMs;
          playbackState = {
            status: 'playing',
            trackId: activeTrack.id,
            trackOffsetSec: targetOffset,
            anchorServerTime: targetServerTime,
          };

          broadcastJson({
            type: 'PLAYBACK_COMMAND',
            action: 'seek',
            trackId: activeTrack.id,
            trackOffsetSec: targetOffset,
            targetServerTime,
          });
        } else {
          playbackState = {
            status: 'paused',
            trackId: activeTrack.id,
            trackOffsetSec: targetOffset,
            anchorServerTime: null,
          };
          broadcastJson({
            type: 'PLAYBACK_COMMAND',
            action: 'pause',
            trackId: activeTrack.id,
            trackOffsetSec: targetOffset,
            targetServerTime: performance.now(),
          });
        }

        broadcastRoomState();
        break;
      }

      case 'HOST_STOP': {
        if (client.summary.role !== 'host') return;
        const activeTrack = trackStore.getActiveTrack();
        if (!activeTrack) return;

        playbackState = {
          status: 'stopped',
          trackId: activeTrack.id,
          trackOffsetSec: 0,
          anchorServerTime: null,
        };

        broadcastJson({
          type: 'PLAYBACK_COMMAND',
          action: 'stop',
          trackId: activeTrack.id,
          trackOffsetSec: 0,
          targetServerTime: performance.now(),
        });
        broadcastRoomState();
        break;
      }

      case 'HOST_SET_DEVICE_CONFIG': {
        if (client.summary.role !== 'host') return;
        const target = clients.get(msg.targetClientId);
        if (!target) return;

        if (msg.speakerRole && VALID_SPEAKER_ROLES.has(msg.speakerRole)) {
          target.summary.speakerRole = msg.speakerRole;
        }
        if (typeof msg.volume === 'number' && Number.isFinite(msg.volume)) {
          target.summary.volume = Math.max(0, Math.min(1, msg.volume));
        }
        if (typeof msg.highPass === 'boolean') {
          target.summary.highPass = msg.highPass;
        }

        sendJson(target.socket, {
          type: 'DEVICE_CONFIG',
          speakerRole: target.summary.speakerRole,
          volume: target.summary.volume,
          highPass: target.summary.highPass,
        });
        broadcastRoomState();
        break;
      }

      case 'LIVE_STATUS': {
        if (client.summary.role !== 'host') return;

        if (msg.active) {
          if (playbackState.status === 'playing' && playbackState.trackId) {
            const stoppedTrackId = playbackState.trackId;
            playbackState = {
              status: 'stopped',
              trackId: stoppedTrackId,
              trackOffsetSec: 0,
              anchorServerTime: null,
            };
            broadcastJson({
              type: 'PLAYBACK_COMMAND',
              action: 'stop',
              trackId: stoppedTrackId,
              trackOffsetSec: 0,
              targetServerTime: performance.now(),
            });
          }

          liveStreamState = {
            active: true,
            hostClientId: clientId,
          };
          broadcastJson({
            type: 'LIVE_STATUS',
            active: true,
            hostId: clientId,
          });
        } else {
          liveStreamState = {
            active: false,
            hostClientId: null,
          };
          for (const node of clients.values()) {
            node.summary.iceState = 'idle';
          }
          broadcastJson({
            type: 'LIVE_STATUS',
            active: false,
            hostId: null,
          });
        }
        broadcastRoomState();
        break;
      }

      case 'RTC_OFFER': {
        const target = clients.get(msg.targetId);
        if (!target) return;
        sendJson(target.socket, {
          type: 'RTC_OFFER',
          targetId: msg.targetId,
          fromId: clientId,
          sdp: msg.sdp,
        });
        break;
      }

      case 'RTC_ANSWER': {
        const target = clients.get(msg.targetId);
        if (!target) return;
        sendJson(target.socket, {
          type: 'RTC_ANSWER',
          targetId: msg.targetId,
          fromId: clientId,
          sdp: msg.sdp,
        });
        break;
      }

      case 'RTC_ICE_CANDIDATE': {
        const target = clients.get(msg.targetId);
        if (!target) return;
        sendJson(target.socket, {
          type: 'RTC_ICE_CANDIDATE',
          targetId: msg.targetId,
          fromId: clientId,
          candidate: msg.candidate,
        });
        break;
      }
    }
  });

  socket.on('close', () => {
    clients.delete(clientId);
    if (liveStreamState.hostClientId === clientId) {
      liveStreamState = {
        active: false,
        hostClientId: null,
      };
      for (const node of clients.values()) {
        node.summary.iceState = 'idle';
      }
      broadcastJson({
        type: 'LIVE_STATUS',
        active: false,
        hostId: null,
      });
    }
    broadcastRoomState();
  });
});

process.on('exit', () => {
  trackStore.clearCurrent();
});

server.listen(SERVER_PORT, '0.0.0.0', () => {
  const { primaryIp } = detectLanNetwork();
  const portSuffix = CLIENT_PORT === 80 ? '' : `:${CLIENT_PORT}`;
  console.log(
    `[SyncTheater Server] Listening on http://0.0.0.0:${SERVER_PORT}`,
  );
  console.log(
    `[SyncTheater Server] Guest URL: http://${primaryIp}${portSuffix}/guest`,
  );
});
