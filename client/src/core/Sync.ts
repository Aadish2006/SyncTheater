export interface SyncSample {
  seq: number;
  rttMs: number;
  offsetMs: number;
}

export interface SyncStats {
  isSynced: boolean;
  isSyncing: boolean;
  offsetMs: number;
  medianRttMs: number | null;
  minRttMs: number | null;
  rttSpreadMs: number | null;
  samplesTotal: number;
  samplesKept: number;
  lastSyncedAt: number | null;
}

export interface PongPayload {
  seq: number;
  clientSendTime: number;
  serverReceiveTime: number;
  serverSendTime: number;
}

const WARMUP_PINGS = 2;
const BURST_SIZE = 15;
const PING_INTERVAL_MS = 40;
const OUTLIER_TRIM_RATIO = 0.3;
const BURST_TIMEOUT_MS = 2500;

function median(values: number[]): number {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  if (sorted.length % 2 === 1) {
    return sorted[mid];
  }
  return (sorted[mid - 1] + sorted[mid]) / 2;
}

/**
 * Discards the top 30% highest-RTT outlier samples and computes the median
 * clock offset (serverTime - clientTime) from the remaining samples.
 */
export function computeMedianOffset(samples: SyncSample[]): {
  offsetMs: number;
  medianRttMs: number;
  minRttMs: number;
  rttSpreadMs: number;
  samplesKept: number;
} {
  if (samples.length === 0) {
    throw new Error('Cannot compute offset from zero sync samples');
  }

  const sortedByRtt = [...samples].sort((a, b) => a.rttMs - b.rttMs);
  const keepCount = Math.max(
    1,
    Math.floor(sortedByRtt.length * (1 - OUTLIER_TRIM_RATIO)),
  );
  const kept = sortedByRtt.slice(0, keepCount);

  return {
    offsetMs: median(kept.map((s) => s.offsetMs)),
    medianRttMs: median(kept.map((s) => s.rttMs)),
    minRttMs: kept[0].rttMs,
    rttSpreadMs: kept[kept.length - 1].rttMs - kept[0].rttMs,
    samplesKept: kept.length,
  };
}

/**
 * Transport-agnostic NTP-style clock synchronization engine.
 * Works identically over WebSockets, WebRTC DataChannels, or any message bus.
 */
export class ClockSyncEngine {
  private stats: SyncStats = {
    isSynced: false,
    isSyncing: false,
    offsetMs: 0,
    medianRttMs: null,
    minRttMs: null,
    rttSpreadMs: null,
    samplesTotal: 0,
    samplesKept: 0,
    lastSyncedAt: null,
  };

  private burstId = 0;
  private activeSamples: SyncSample[] = [];
  private timers: number[] = [];
  private activeResolve: ((stats: SyncStats) => void) | null = null;
  private listeners = new Set<(stats: SyncStats) => void>();

  constructor(
    private readonly sendPing: (seq: number, clientSendTime: number) => void,
  ) {}

  onStatsChange(listener: (stats: SyncStats) => void): () => void {
    this.listeners.add(listener);
    listener(this.stats);
    return () => {
      this.listeners.delete(listener);
    };
  }

  getStats(): SyncStats {
    return this.stats;
  }

  getServerNow(): number {
    return performance.now() + this.stats.offsetMs;
  }

  startBurst(options?: { background?: boolean }): Promise<SyncStats> {
    if (options?.background && this.stats.isSyncing) {
      return Promise.resolve(this.stats);
    }

    this.clearTimers();
    this.burstId += 1;
    const currentBurstId = this.burstId;
    this.activeSamples = [];

    if (!options?.background) {
      this.updateStats({
        ...this.stats,
        isSyncing: true,
      });
    }

    const totalPings = WARMUP_PINGS + BURST_SIZE;

    return new Promise((resolve) => {
      this.activeResolve = resolve;

      for (let i = 0; i < totalPings; i += 1) {
        const timer = window.setTimeout(() => {
          if (this.burstId !== currentBurstId) return;
          const seq =
            i < WARMUP_PINGS
              ? -(currentBurstId * 100 + i + 1)
              : currentBurstId * 100 + (i - WARMUP_PINGS);
          this.sendPing(seq, performance.now());
        }, i * PING_INTERVAL_MS);
        this.timers.push(timer);
      }

      const timeoutTimer = window.setTimeout(() => {
        if (this.burstId !== currentBurstId) return;
        this.finalizeBurst(Boolean(options?.background));
      }, totalPings * PING_INTERVAL_MS + BURST_TIMEOUT_MS);
      this.timers.push(timeoutTimer);
    });
  }

  handlePong(pong: PongPayload): void {
    if (pong.seq < 0) return;

    const clientReceiveTime = performance.now();
    const expectedPrefix = this.burstId * 100;
    if (pong.seq < expectedPrefix || pong.seq >= expectedPrefix + BURST_SIZE) {
      return;
    }

    const rttMs = Math.max(0, clientReceiveTime - pong.clientSendTime);
    const offsetMs =
      (pong.serverReceiveTime -
        pong.clientSendTime +
        (pong.serverSendTime - clientReceiveTime)) /
      2;

    this.activeSamples.push({ seq: pong.seq, rttMs, offsetMs });

    if (this.activeSamples.length >= BURST_SIZE) {
      this.finalizeBurst(this.stats.isSynced && !this.stats.isSyncing);
    }
  }

  dispose(): void {
    this.clearTimers();
    this.activeResolve = null;
    this.listeners.clear();
  }

  private finalizeBurst(isBackground: boolean): void {
    this.clearTimers();

    if (this.activeSamples.length > 0) {
      const result = computeMedianOffset(this.activeSamples);

      // Smooth small background jitter to avoid unnecessary playbackRate oscillation
      let nextOffsetMs = result.offsetMs;
      if (isBackground && this.stats.isSynced) {
        const delta = result.offsetMs - this.stats.offsetMs;
        if (Math.abs(delta) < 20) {
          nextOffsetMs = this.stats.offsetMs + delta * 0.4;
        }
      }

      this.updateStats({
        isSynced: true,
        isSyncing: false,
        offsetMs: nextOffsetMs,
        medianRttMs: result.medianRttMs,
        minRttMs: result.minRttMs,
        rttSpreadMs: result.rttSpreadMs,
        samplesTotal: this.activeSamples.length,
        samplesKept: result.samplesKept,
        lastSyncedAt: Date.now(),
      });
    } else {
      this.updateStats({
        ...this.stats,
        isSyncing: false,
      });
    }

    if (this.activeResolve) {
      const resolve = this.activeResolve;
      this.activeResolve = null;
      resolve(this.stats);
    }
  }

  private clearTimers(): void {
    for (const timer of this.timers) {
      window.clearTimeout(timer);
    }
    this.timers = [];
  }

  private updateStats(next: SyncStats): void {
    this.stats = next;
    for (const listener of this.listeners) {
      listener(next);
    }
  }
}
