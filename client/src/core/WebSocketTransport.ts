import type {
  ClientToServerMessage,
  ServerToClientMessage,
} from '@synctheater/shared';
import type {
  MessageListener,
  StatusListener,
  SyncTransport,
  TransportStatus,
} from './Transport';

export class WebSocketTransport implements SyncTransport {
  private ws: WebSocket | null = null;
  private status: TransportStatus = 'disconnected';
  private messageListeners = new Set<MessageListener>();
  private statusListeners = new Set<StatusListener>();
  private shouldReconnect = false;
  private reconnectTimer: number | null = null;

  constructor(private readonly url: string) {}

  connect(): void {
    if (
      this.ws &&
      (this.ws.readyState === WebSocket.OPEN ||
        this.ws.readyState === WebSocket.CONNECTING)
    ) {
      return;
    }

    this.shouldReconnect = true;
    this.setStatus('connecting');

    const socket = new WebSocket(this.url);
    this.ws = socket;

    socket.onopen = () => {
      if (this.ws !== socket) return;
      this.setStatus('connected');
    };

    socket.onmessage = (event) => {
      let parsed: ServerToClientMessage;
      try {
        parsed = JSON.parse(String(event.data)) as ServerToClientMessage;
      } catch {
        return;
      }
      for (const listener of this.messageListeners) {
        listener(parsed);
      }
    };

    socket.onclose = () => {
      if (this.ws !== socket) return;
      this.ws = null;
      this.setStatus('disconnected');

      if (this.shouldReconnect) {
        this.reconnectTimer = window.setTimeout(() => {
          this.connect();
        }, 1500);
      }
    };

    socket.onerror = () => {
      // onclose handles cleanup and reconnect scheduling
    };
  }

  disconnect(): void {
    this.shouldReconnect = false;
    if (this.reconnectTimer !== null) {
      window.clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    if (this.ws) {
      this.ws.close();
      this.ws = null;
    }
    this.setStatus('disconnected');
  }

  send(message: ClientToServerMessage): void {
    if (this.ws?.readyState === WebSocket.OPEN) {
      this.ws.send(JSON.stringify(message));
    }
  }

  onMessage(listener: MessageListener): () => void {
    this.messageListeners.add(listener);
    return () => {
      this.messageListeners.delete(listener);
    };
  }

  onStatusChange(listener: StatusListener): () => void {
    this.statusListeners.add(listener);
    listener(this.status);
    return () => {
      this.statusListeners.delete(listener);
    };
  }

  getStatus(): TransportStatus {
    return this.status;
  }

  private setStatus(next: TransportStatus): void {
    if (this.status === next) return;
    this.status = next;
    for (const listener of this.statusListeners) {
      listener(next);
    }
  }
}
