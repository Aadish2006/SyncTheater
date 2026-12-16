import type {
  ClientToServerMessage,
  ServerToClientMessage,
} from '@synctheater/shared';

export type TransportStatus = 'disconnected' | 'connecting' | 'connected';

export type MessageListener = (message: ServerToClientMessage) => void;
export type StatusListener = (status: TransportStatus) => void;

/**
 * Abstract network transport contract so Sync.ts and Engine.ts remain
 * 100% independent of WebSockets (reusable with WebRTC DataChannels later).
 */
export interface SyncTransport {
  connect(): void;
  disconnect(): void;
  send(message: ClientToServerMessage): void;
  onMessage(listener: MessageListener): () => void;
  onStatusChange(listener: StatusListener): () => void;
  getStatus(): TransportStatus;
}
