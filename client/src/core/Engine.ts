import type {
  DeviceAudioConfig,
  DriftCorrectionMode,
  SpeakerRole,
} from '@synctheater/shared';

export type WakeLockStatus = 'idle' | 'active' | 'unsupported' | 'blocked';
export type LiveOutputMode = 'idle' | 'host-delay' | 'guest-spatial' | 'guest-direct';

export interface EngineState extends DeviceAudioConfig {
  unlocked: boolean;
  wakeLockStatus: WakeLockStatus;
  sampleRate: number | null;
  baseLatencyMs: number | null;
  outputLatencyMs: number | null;
  compensatedLatencyMs: number;
  manualOffsetMs: number;
  loadedTrackId: string | null;
  trackDurationSec: number | null;
  isPlaying: boolean;
  playbackRate: number;
  lastDriftMs: number | null;
  lastCorrection: DriftCorrectionMode;
  liveMode: LiveOutputMode;
  liveMuted: boolean;
  hostDelayMs: number;
  directAudioMode: boolean;
}

export interface BeepScheduleResult {
  scheduled: boolean;
  delayMs: number;
  compensatedLatencyMs: number;
  reason?: 'audio_locked' | 'missed_window';
}

export interface DriftDecision {
  mode: DriftCorrectionMode;
  playbackRate: number;
}

export interface ChannelMixGains {
  ll: number;
  lr: number;
  rl: number;
  rr: number;
}

const SCHEDULE_SAFETY_SEC = 0.025;
const HIGH_PASS_CUTOFF_HZ = 220;

/**
 * Computes the stereo routing matrix from ChannelSplitter(2) outputs
 * into ChannelMerger(2) inputs for each home theater speaker role.
 */
export function getChannelMixGains(role: SpeakerRole): ChannelMixGains {
  switch (role) {
    case 'LEFT':
      return { ll: 1, lr: 1, rl: 0, rr: 0 };
    case 'RIGHT':
      return { ll: 0, lr: 0, rl: 1, rr: 1 };
    case 'REAR-LEFT':
      return { ll: 0.85, lr: 0.85, rl: 0, rr: 0 };
    case 'REAR-RIGHT':
      return { ll: 0, lr: 0, rl: 0.85, rr: 0.85 };
    case 'FULL':
    default:
      return { ll: 1, lr: 0, rl: 0, rr: 1 };
  }
}

/**
 * Pure drift correction policy:
 * - |drift| < 5 ms: ignore (playbackRate = 1.0)
 * - 5 ms <= |drift| <= 30 ms: gently nudge playbackRate in [0.995, 1.005]
 * - |drift| > 30 ms: hard-reschedule
 */
export function computeDriftDecision(driftMs: number): DriftDecision {
  const absDrift = Math.abs(driftMs);
  if (absDrift < 5) {
    return { mode: 'none', playbackRate: 1.0 };
  }
  if (absDrift > 30) {
    return { mode: 'reschedule', playbackRate: 1.0 };
  }

  const delta = Math.max(-0.005, Math.min(0.005, -driftMs / 2500));
  return {
    mode: 'nudge',
    playbackRate: Math.round((1.0 + delta) * 10000) / 10000,
  };
}

interface SpatialGraph {
  input: GainNode;
  splitter: ChannelSplitterNode;
  gainLL: GainNode;
  gainLR: GainNode;
  gainRL: GainNode;
  gainRR: GainNode;
  merger: ChannelMergerNode;
  masterGain: GainNode;
  eqFilter: BiquadFilterNode;
}

/**
 * Transport-agnostic Web Audio scheduling, buffer playback, drift correction,
 * spatial channel routing, EQ, and WebRTC MediaStream routing engine.
 * Zero WebSocket or HTTP dependencies.
 */
export class AudioEngine {
  private ctx: AudioContext | null = null;
  private keepAliveNode: ConstantSourceNode | null = null;
  private keepAliveGain: GainNode | null = null;
  private spatialGraph: SpatialGraph | null = null;
  private wakeLock: WakeLockSentinel | null = null;
  private listeners = new Set<(state: EngineState) => void>();

  private loadedTrackId: string | null = null;
  private audioBuffer: AudioBuffer | null = null;

  private activeSource: AudioBufferSourceNode | null = null;
  private activeGain: GainNode | null = null;
  private anchorServerTimeMs: number | null = null;
  private anchorTrackOffsetSec = 0;
  private lastRateChangeCtxTime = 0;
  private playedOffsetAtLastChange = 0;
  private currentPlaybackRate = 1.0;
  private lastGetServerNow: (() => number) | null = null;

  // Phase 4 WebRTC MediaStream / Host DelayNode live state
  private liveStreamSource: MediaStreamAudioSourceNode | null = null;
  private hostDelayNode: DelayNode | null = null;
  private liveOutputGain: GainNode | null = null;

  private state: EngineState = {
    unlocked: false,
    wakeLockStatus: 'idle',
    sampleRate: null,
    baseLatencyMs: null,
    outputLatencyMs: null,
    compensatedLatencyMs: 0,
    manualOffsetMs: 0,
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
  };

  constructor(initialManualOffsetMs = 0) {
    this.state.manualOffsetMs = initialManualOffsetMs;
  }

  onStateChange(listener: (state: EngineState) => void): () => void {
    this.listeners.add(listener);
    listener(this.state);
    return () => {
      this.listeners.delete(listener);
    };
  }

  getState(): EngineState {
    return this.state;
  }

  setManualOffsetMs(offsetMs: number): void {
    const clamped = Math.max(-150, Math.min(150, Math.round(offsetMs)));
    if (clamped === this.state.manualOffsetMs) return;
    this.updateState({
      ...this.state,
      manualOffsetMs: clamped,
    });

    if (this.state.isPlaying && this.lastGetServerNow) {
      this.checkAndCorrectDrift(this.lastGetServerNow);
    }
  }

  setDeviceConfig(config: DeviceAudioConfig): void {
    const clampedVolume = Math.max(0, Math.min(1, config.volume));
    this.updateState({
      ...this.state,
      speakerRole: config.speakerRole,
      volume: clampedVolume,
      highPass: config.highPass,
    });
    this.applySpatialParams();
  }

  setLiveMuted(muted: boolean): void {
    if (muted === this.state.liveMuted) return;
    this.updateState({
      ...this.state,
      liveMuted: muted,
    });
    this.applyLiveGain();
  }

  setHostDelayMs(delayMs: number): void {
    const clamped = Math.max(0, Math.min(350, Math.round(delayMs)));
    if (clamped === this.state.hostDelayMs) return;
    this.updateState({
      ...this.state,
      hostDelayMs: clamped,
    });
    if (this.ctx && this.hostDelayNode) {
      this.hostDelayNode.delayTime.setTargetAtTime(
        clamped / 1000,
        this.ctx.currentTime,
        0.015,
      );
    }
  }

  setDirectAudioMode(enabled: boolean): void {
    if (enabled === this.state.directAudioMode) return;
    const nextLiveMode: LiveOutputMode =
      this.state.liveMode === 'guest-spatial' ||
      this.state.liveMode === 'guest-direct'
        ? enabled
          ? 'guest-direct'
          : 'guest-spatial'
        : this.state.liveMode;

    this.updateState({
      ...this.state,
      directAudioMode: enabled,
      liveMode: nextLiveMode,
    });
    this.applyLiveGain();
  }

  private ensureContext(): AudioContext {
    if (!this.ctx) {
      const AudioCtx =
        window.AudioContext ||
        (window as unknown as { webkitAudioContext: typeof AudioContext })
          .webkitAudioContext;
      this.ctx = new AudioCtx({ latencyHint: 'interactive' });
    }
    return this.ctx;
  }

  private ensureSpatialGraph(): SpatialGraph {
    const ctx = this.ensureContext();
    if (this.spatialGraph) {
      return this.spatialGraph;
    }

    const input = ctx.createGain();
    input.channelCount = 2;
    input.channelCountMode = 'explicit';
    input.channelInterpretation = 'speakers';

    const splitter = ctx.createChannelSplitter(2);
    const gainLL = ctx.createGain();
    const gainLR = ctx.createGain();
    const gainRL = ctx.createGain();
    const gainRR = ctx.createGain();
    const merger = ctx.createChannelMerger(2);
    const masterGain = ctx.createGain();
    const eqFilter = ctx.createBiquadFilter();

    input.connect(splitter);

    splitter.connect(gainLL, 0);
    splitter.connect(gainLR, 0);
    splitter.connect(gainRL, 1);
    splitter.connect(gainRR, 1);

    gainLL.connect(merger, 0, 0);
    gainRL.connect(merger, 0, 0);
    gainLR.connect(merger, 0, 1);
    gainRR.connect(merger, 0, 1);

    merger.connect(masterGain);
    masterGain.connect(eqFilter);
    eqFilter.connect(ctx.destination);

    this.spatialGraph = {
      input,
      splitter,
      gainLL,
      gainLR,
      gainRL,
      gainRR,
      merger,
      masterGain,
      eqFilter,
    };

    this.applySpatialParams();
    return this.spatialGraph;
  }

  private applySpatialParams(): void {
    if (!this.ctx || !this.spatialGraph) return;

    const now = this.ctx.currentTime;
    const mix = getChannelMixGains(this.state.speakerRole);
    const g = this.spatialGraph;

    g.gainLL.gain.setTargetAtTime(mix.ll, now, 0.015);
    g.gainLR.gain.setTargetAtTime(mix.lr, now, 0.015);
    g.gainRL.gain.setTargetAtTime(mix.rl, now, 0.015);
    g.gainRR.gain.setTargetAtTime(mix.rr, now, 0.015);

    g.masterGain.gain.setTargetAtTime(this.state.volume, now, 0.015);

    if (this.state.highPass) {
      g.eqFilter.type = 'highpass';
      g.eqFilter.frequency.setTargetAtTime(HIGH_PASS_CUTOFF_HZ, now, 0.015);
      g.eqFilter.Q.setTargetAtTime(0.707, now, 0.015);
    } else {
      g.eqFilter.type = 'lowshelf';
      g.eqFilter.gain.setTargetAtTime(0, now, 0.015);
    }
  }

  private applyLiveGain(): void {
    if (!this.ctx || !this.liveOutputGain) return;
    const shouldMuteWebAudio =
      this.state.liveMuted ||
      (this.state.liveMode === 'guest-direct' && this.state.directAudioMode);
    this.liveOutputGain.gain.setTargetAtTime(
      shouldMuteWebAudio ? 0 : 1,
      this.ctx.currentTime,
      0.01,
    );
  }

  async unlock(): Promise<EngineState> {
    const ctx = this.ensureContext();

    if (ctx.state === 'suspended') {
      await ctx.resume();
    }

    this.ensureSpatialGraph();

    const silentBuffer = ctx.createBuffer(1, 1, ctx.sampleRate);
    const silentSource = ctx.createBufferSource();
    silentSource.buffer = silentBuffer;
    silentSource.connect(ctx.destination);
    silentSource.start(0);

    this.startKeepAlive();

    const wakeLockStatus = await this.acquireWakeLock();
    const baseLatencyMs =
      typeof ctx.baseLatency === 'number'
        ? Math.round(ctx.baseLatency * 1000 * 10) / 10
        : null;
    const outputLatencyMs =
      typeof ctx.outputLatency === 'number'
        ? Math.round(ctx.outputLatency * 1000 * 10) / 10
        : null;
    const compensatedLatencyMs = this.computeHardwareLatencyMs();

    const nextState: EngineState = {
      ...this.state,
      unlocked: ctx.state === 'running',
      wakeLockStatus,
      sampleRate: ctx.sampleRate,
      baseLatencyMs,
      outputLatencyMs,
      compensatedLatencyMs,
    };

    this.updateState(nextState);
    return nextState;
  }

  /**
   * Host-as-a-Node monitor: routes Host's captured MediaStream through a DelayNode
   * (0–350 ms) into the Phase 3 spatial graph so laptop and phones align.
   */
  startHostLiveMonitor(stream: MediaStream): void {
    if (!this.ctx || this.ctx.state !== 'running') return;
    this.stopLiveMonitor();

    const graph = this.ensureSpatialGraph();
    const source = this.ctx.createMediaStreamSource(stream);
    const delay = this.ctx.createDelay(1.0);
    delay.delayTime.value = this.state.hostDelayMs / 1000;

    const gain = this.ctx.createGain();
    gain.gain.value = this.state.liveMuted ? 0 : 1;

    source.connect(delay);
    delay.connect(gain);
    gain.connect(graph.input);

    this.liveStreamSource = source;
    this.hostDelayNode = delay;
    this.liveOutputGain = gain;

    this.updateState({
      ...this.state,
      liveMode: 'host-delay',
    });
  }

  /**
   * Guest WebRTC receiver: routes the remote P2P MediaStream into the
   * Phase 3 Spatial Graph (or stays muted when Direct Audio Mode is enabled).
   */
  attachGuestLiveStream(stream: MediaStream): void {
    if (!this.ctx || this.ctx.state !== 'running') return;
    this.stopLiveMonitor();

    const graph = this.ensureSpatialGraph();
    const source = this.ctx.createMediaStreamSource(stream);
    const gain = this.ctx.createGain();
    gain.gain.value = this.state.directAudioMode ? 0 : 1;

    source.connect(gain);
    gain.connect(graph.input);

    this.liveStreamSource = source;
    this.liveOutputGain = gain;

    this.updateState({
      ...this.state,
      liveMode: this.state.directAudioMode ? 'guest-direct' : 'guest-spatial',
    });
  }

  stopLiveMonitor(): void {
    if (this.liveStreamSource) {
      try {
        this.liveStreamSource.disconnect();
      } catch {
        // Ignore teardown errors
      }
      this.liveStreamSource = null;
    }
    if (this.hostDelayNode) {
      try {
        this.hostDelayNode.disconnect();
      } catch {
        // Ignore
      }
      this.hostDelayNode = null;
    }
    if (this.liveOutputGain) {
      try {
        this.liveOutputGain.disconnect();
      } catch {
        // Ignore
      }
      this.liveOutputGain = null;
    }

    if (this.state.liveMode !== 'idle') {
      this.updateState({
        ...this.state,
        liveMode: 'idle',
      });
    }
  }

  async loadTrackBuffer(
    trackId: string,
    arrayBuffer: ArrayBuffer,
  ): Promise<{ trackId: string; durationSec: number }> {
    const ctx = this.ensureContext();
    this.stopSourceNode();

    const decoded = await ctx.decodeAudioData(arrayBuffer.slice(0));
    this.loadedTrackId = trackId;
    this.audioBuffer = decoded;

    this.updateState({
      ...this.state,
      loadedTrackId: trackId,
      trackDurationSec: decoded.duration,
      isPlaying: false,
      playbackRate: 1.0,
      lastDriftMs: null,
      lastCorrection: 'none',
    });

    return { trackId, durationSec: decoded.duration };
  }

  playTrack(params: {
    trackId: string;
    trackOffsetSec: number;
    targetServerTime: number;
    getServerNow: () => number;
  }): boolean {
    if (!this.ctx || this.ctx.state !== 'running') {
      return false;
    }
    if (!this.audioBuffer || this.loadedTrackId !== params.trackId) {
      return false;
    }

    this.lastGetServerNow = params.getServerNow;
    this.anchorServerTimeMs = params.targetServerTime;
    this.anchorTrackOffsetSec = Math.max(0, params.trackOffsetSec);

    const started = this.scheduleSourceFromAnchor(params.getServerNow);
    if (!started) {
      this.stopTrack();
      return false;
    }

    this.updateState({
      ...this.state,
      isPlaying: true,
      playbackRate: 1.0,
      lastDriftMs: 0,
      lastCorrection: 'none',
    });
    return true;
  }

  pauseTrack(): void {
    this.stopSourceNode();
    this.anchorServerTimeMs = null;
    this.updateState({
      ...this.state,
      isPlaying: false,
      playbackRate: 1.0,
    });
  }

  stopTrack(): void {
    this.stopSourceNode();
    this.anchorServerTimeMs = null;
    this.anchorTrackOffsetSec = 0;
    this.updateState({
      ...this.state,
      isPlaying: false,
      playbackRate: 1.0,
      lastDriftMs: null,
      lastCorrection: 'none',
    });
  }

  checkAndCorrectDrift(getServerNow: () => number): {
    driftMs: number;
    mode: DriftCorrectionMode;
  } | null {
    if (
      !this.ctx ||
      !this.state.isPlaying ||
      !this.activeSource ||
      this.anchorServerTimeMs === null
    ) {
      return null;
    }

    const nowCtx = this.ctx.currentTime;
    if (nowCtx <= this.lastRateChangeCtxTime) {
      return null;
    }

    const actualPosSec =
      this.playedOffsetAtLastChange +
      (nowCtx - this.lastRateChangeCtxTime) * this.currentPlaybackRate;

    const hwLatencyMs = this.computeHardwareLatencyMs();
    const serverNowMs = getServerNow();
    const expectedPosSec =
      this.anchorTrackOffsetSec +
      (serverNowMs -
        this.anchorServerTimeMs +
        hwLatencyMs -
        this.state.manualOffsetMs) /
        1000;

    const driftMs = (actualPosSec - expectedPosSec) * 1000;
    const decision = computeDriftDecision(driftMs);

    if (decision.mode === 'reschedule') {
      this.scheduleSourceFromAnchor(getServerNow);
    } else {
      this.playedOffsetAtLastChange = actualPosSec;
      this.lastRateChangeCtxTime = nowCtx;
      this.currentPlaybackRate = decision.playbackRate;
      this.activeSource.playbackRate.setValueAtTime(
        decision.playbackRate,
        nowCtx,
      );
    }

    this.updateState({
      ...this.state,
      playbackRate: this.currentPlaybackRate,
      lastDriftMs: Math.round(driftMs * 10) / 10,
      lastCorrection: decision.mode,
    });

    return { driftMs, mode: decision.mode };
  }

  getEstimatedPositionSec(getServerNow: () => number): number | null {
    if (!this.state.isPlaying || this.anchorServerTimeMs === null) {
      return null;
    }
    const elapsedSec = (getServerNow() - this.anchorServerTimeMs) / 1000;
    const pos = Math.max(0, this.anchorTrackOffsetSec + elapsedSec);
    if (this.audioBuffer) {
      return Math.min(this.audioBuffer.duration, pos);
    }
    return pos;
  }

  scheduleBeep(params: {
    targetServerTime: number;
    getServerNow: () => number;
    frequencyHz?: number;
    durationMs?: number;
    gainLevel?: number;
  }): BeepScheduleResult {
    if (!this.ctx || this.ctx.state !== 'running') {
      return {
        scheduled: false,
        delayMs: 0,
        compensatedLatencyMs: 0,
        reason: 'audio_locked',
      };
    }

    const hwLatencyMs = this.computeHardwareLatencyMs();
    const rawDelayMs = params.targetServerTime - params.getServerNow();
    const adjustedDelayMs =
      rawDelayMs - hwLatencyMs + this.state.manualOffsetMs;

    if (adjustedDelayMs < -40) {
      return {
        scheduled: false,
        delayMs: adjustedDelayMs,
        compensatedLatencyMs: hwLatencyMs,
        reason: 'missed_window',
      };
    }

    const safeDelayMs = Math.max(0, adjustedDelayMs);
    const startTime = this.ctx.currentTime + safeDelayMs / 1000;
    const durationSec = (params.durationMs ?? 1000) / 1000;
    const endTime = startTime + durationSec;
    const frequencyHz = params.frequencyHz ?? 880;
    const peakGain = params.gainLevel ?? 0.35;

    const osc = this.ctx.createOscillator();
    const gain = this.ctx.createGain();

    osc.type = 'sine';
    osc.frequency.setValueAtTime(frequencyHz, startTime);

    const attackSec = Math.min(0.008, durationSec * 0.1);
    const releaseSec = Math.min(0.025, durationSec * 0.2);

    gain.gain.setValueAtTime(0.0001, startTime);
    gain.gain.exponentialRampToValueAtTime(peakGain, startTime + attackSec);
    gain.gain.setValueAtTime(
      peakGain,
      Math.max(startTime + attackSec, endTime - releaseSec),
    );
    gain.gain.exponentialRampToValueAtTime(0.0001, endTime);

    const graph = this.ensureSpatialGraph();
    osc.connect(gain);
    gain.connect(graph.input);

    osc.start(startTime);
    osc.stop(endTime + 0.01);

    return {
      scheduled: true,
      delayMs: safeDelayMs,
      compensatedLatencyMs: hwLatencyMs,
    };
  }

  async dispose(): Promise<void> {
    this.stopLiveMonitor();
    this.stopSourceNode();
    if (this.spatialGraph) {
      const g = this.spatialGraph;
      try {
        g.input.disconnect();
        g.splitter.disconnect();
        g.gainLL.disconnect();
        g.gainLR.disconnect();
        g.gainRL.disconnect();
        g.gainRR.disconnect();
        g.merger.disconnect();
        g.masterGain.disconnect();
        g.eqFilter.disconnect();
      } catch {
        // Ignore teardown errors
      }
      this.spatialGraph = null;
    }
    if (this.keepAliveNode) {
      try {
        this.keepAliveNode.stop();
        this.keepAliveNode.disconnect();
      } catch {
        // Ignore teardown errors
      }
      this.keepAliveNode = null;
    }
    if (this.keepAliveGain) {
      this.keepAliveGain.disconnect();
      this.keepAliveGain = null;
    }
    if (this.wakeLock) {
      try {
        await this.wakeLock.release();
      } catch {
        // Ignore release errors during teardown
      }
      this.wakeLock = null;
    }
    if (this.ctx) {
      try {
        await this.ctx.close();
      } catch {
        // Ignore close errors
      }
      this.ctx = null;
    }
    this.listeners.clear();
  }

  private scheduleSourceFromAnchor(getServerNow: () => number): boolean {
    if (!this.ctx || !this.audioBuffer || this.anchorServerTimeMs === null) {
      return false;
    }

    this.stopSourceNode();
    const graph = this.ensureSpatialGraph();

    const hwLatencyMs = this.computeHardwareLatencyMs();
    const effectivePlayServerTimeMs =
      this.anchorServerTimeMs - hwLatencyMs + this.state.manualOffsetMs;
    const serverNowMs = getServerNow();
    const idealDelaySec = (effectivePlayServerTimeMs - serverNowMs) / 1000;

    let when = this.ctx.currentTime + idealDelaySec;
    let startOffset = this.anchorTrackOffsetSec;

    if (when < this.ctx.currentTime + SCHEDULE_SAFETY_SEC) {
      const targetWhen = this.ctx.currentTime + SCHEDULE_SAFETY_SEC;
      startOffset += targetWhen - when;
      when = targetWhen;
    }

    if (startOffset >= this.audioBuffer.duration) {
      return false;
    }

    const source = this.ctx.createBufferSource();
    source.buffer = this.audioBuffer;
    const gain = this.ctx.createGain();

    gain.gain.setValueAtTime(0.0001, when);
    gain.gain.linearRampToValueAtTime(1.0, when + 0.008);

    source.connect(gain);
    gain.connect(graph.input);

    source.onended = () => {
      if (this.activeSource !== source) return;
      this.activeSource = null;
      this.activeGain = null;
      this.anchorServerTimeMs = null;
      this.updateState({
        ...this.state,
        isPlaying: false,
        playbackRate: 1.0,
      });
    };

    source.start(when, Math.max(0, startOffset));

    this.activeSource = source;
    this.activeGain = gain;
    this.lastRateChangeCtxTime = when;
    this.playedOffsetAtLastChange = Math.max(0, startOffset);
    this.currentPlaybackRate = 1.0;

    return true;
  }

  private stopSourceNode(): void {
    if (this.activeSource) {
      try {
        this.activeSource.onended = null;
        this.activeSource.stop();
        this.activeSource.disconnect();
      } catch {
        // Ignore already-stopped source errors
      }
      this.activeSource = null;
    }
    if (this.activeGain) {
      try {
        this.activeGain.disconnect();
      } catch {
        // Ignore disconnect errors
      }
      this.activeGain = null;
    }
  }

  private computeHardwareLatencyMs(): number {
    if (!this.ctx) return 0;
    const outputMs =
      typeof this.ctx.outputLatency === 'number' && this.ctx.outputLatency > 0
        ? this.ctx.outputLatency * 1000
        : 0;
    const baseMs =
      typeof this.ctx.baseLatency === 'number' && this.ctx.baseLatency > 0
        ? this.ctx.baseLatency * 1000
        : 0;
    return Math.round((outputMs > 0 ? outputMs : baseMs) * 10) / 10;
  }

  private startKeepAlive(): void {
    if (!this.ctx || this.keepAliveNode) return;
    try {
      const source = this.ctx.createConstantSource();
      source.offset.value = 0;
      const gain = this.ctx.createGain();
      gain.gain.value = 0;
      source.connect(gain);
      gain.connect(this.ctx.destination);
      source.start();
      this.keepAliveNode = source;
      this.keepAliveGain = gain;
    } catch {
      // Fallback safely if ConstantSourceNode is unavailable
    }
  }

  private async acquireWakeLock(): Promise<WakeLockStatus> {
    if (typeof navigator === 'undefined' || !('wakeLock' in navigator)) {
      return 'unsupported';
    }
    try {
      if (!this.wakeLock) {
        this.wakeLock = await navigator.wakeLock.request('screen');
        this.wakeLock.addEventListener('release', () => {
          this.wakeLock = null;
          if (this.state.wakeLockStatus === 'active') {
            this.updateState({ ...this.state, wakeLockStatus: 'idle' });
          }
        });
      }
      return 'active';
    } catch {
      return 'blocked';
    }
  }

  private updateState(next: EngineState): void {
    this.state = next;
    for (const listener of this.listeners) {
      listener(next);
    }
  }
}
