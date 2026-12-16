import { useEffect, useState, type ChangeEvent } from 'react';
import { QRCodeSVG } from 'qrcode.react';
import type {
  HealthResponse,
  HostInfo,
  SpeakerRole,
  WebRtcIceState,
} from '@synctheater/shared';
import { normalizeIceLabel, useSyncNode } from '../core/useSyncNode';

const SPEAKER_ROLES: SpeakerRole[] = [
  'FULL',
  'LEFT',
  'RIGHT',
  'REAR-LEFT',
  'REAR-RIGHT',
];

function formatTime(sec: number): string {
  const safe = Math.max(0, Math.floor(sec));
  const mins = Math.floor(safe / 60);
  const rem = safe % 60;
  return `${mins}:${rem.toString().padStart(2, '0')}`;
}

export function HostPage() {
  const [hostInfo, setHostInfo] = useState<HostInfo | null>(null);
  const [selectedIp, setSelectedIp] = useState<string>('');
  const [serverOk, setServerOk] = useState<boolean>(false);
  const [copied, setCopied] = useState<boolean>(false);
  const [pulseActive, setPulseActive] = useState<boolean>(false);
  const [showMetronome, setShowMetronome] = useState<boolean>(false);
  const [error, setError] = useState<string | null>(null);

  const {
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
    hostPeerIceStates,
    trackLoadStatus,
    trackError,
    positionSec,
    isUploading,
    lastBeep,
    unlockAudio,
    reSync,
    uploadTrack,
    play,
    pause,
    seek,
    stop,
    setDeviceConfig,
    setHostDelayMs,
    setHostLiveMuted,
    startLiveStream,
    stopLiveStream,
    triggerBeep,
  } = useSyncNode({ role: 'host', label: 'Host Laptop' });

  useEffect(() => {
    let active = true;

    async function loadHostData() {
      try {
        const query = selectedIp ? `?ip=${encodeURIComponent(selectedIp)}` : '';
        const [infoRes, healthRes] = await Promise.all([
          fetch(`/api/host-info${query}`),
          fetch('/api/health'),
        ]);

        if (!infoRes.ok || !healthRes.ok) {
          throw new Error('Failed to reach SyncTheater backend');
        }

        const info: HostInfo = await infoRes.json();
        const health: HealthResponse = await healthRes.json();

        if (!active) return;
        setHostInfo(info);
        setSelectedIp((prev) => prev || info.lanIp);
        setServerOk(health.status === 'ok');
        setError(null);
      } catch (err) {
        if (!active) return;
        setError(err instanceof Error ? err.message : 'Connection error');
        setServerOk(false);
      }
    }

    loadHostData();
    return () => {
      active = false;
    };
  }, [selectedIp]);

  useEffect(() => {
    if (!pulseActive) return;

    void triggerBeep({ leadTimeMs: 600, frequencyHz: 1000, durationMs: 75 });
    const intervalId = window.setInterval(() => {
      void triggerBeep({ leadTimeMs: 600, frequencyHz: 1000, durationMs: 75 });
    }, 1000);

    return () => {
      window.clearInterval(intervalId);
    };
  }, [pulseActive, triggerBeep]);

  async function handleCopyUrl() {
    if (!hostInfo) return;
    await navigator.clipboard.writeText(hostInfo.guestUrl);
    setCopied(true);
    setTimeout(() => setCopied(false), 1800);
  }

  async function handleFileChange(e: ChangeEvent<HTMLInputElement>) {
    const file = e.target.files?.[0];
    if (!file) return;
    if (!engineState.unlocked) {
      await unlockAudio();
    }
    await uploadTrack(file);
    e.target.value = '';
  }

  const durationSec = engineState.trackDurationSec ?? 0;
  const loadedGuests = nodes.filter(
    (n) => n.role === 'guest' && activeTrack && n.loadedTrackId === activeTrack.id,
  ).length;
  const totalGuests = nodes.filter((n) => n.role === 'guest').length;
  const canControlPlayback =
    Boolean(activeTrack) &&
    trackLoadStatus === 'loaded' &&
    transportStatus === 'connected' &&
    syncStats.isSynced;

  return (
    <main className="min-h-screen bg-slate-950 px-4 py-8 text-slate-100">
      <div className="mx-auto max-w-4xl space-y-6">
        <header className="flex flex-wrap items-center justify-between gap-4 border-b border-slate-800 pb-5">
          <div>
            <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">
              SyncTheater · Phase 4
            </p>
            <h1 className="mt-1 text-3xl font-bold tracking-tight">
              Live &amp; File Theater Console
            </h1>
          </div>

          <div className="flex flex-wrap items-center gap-2">
            <StatusPill
              ok={serverOk && transportStatus === 'connected'}
              label={
                serverOk && transportStatus === 'connected'
                  ? 'Host WS Online'
                  : 'Connecting...'
              }
            />
            <StatusPill
              ok={syncStats.isSynced}
              label={
                syncStats.isSynced
                  ? `Synced (${syncStats.medianRttMs?.toFixed(1)} ms RTT)`
                  : 'Syncing Clock...'
              }
            />
          </div>
        </header>

        {(error || trackError || liveError) && (
          <div className="rounded-xl border border-rose-500/40 bg-rose-950/40 p-4 text-sm text-rose-200">
            {error ?? liveError ?? trackError}
          </div>
        )}

        {/* Phase 4: Live Audio Streaming via P2P WebRTC (Opus Stereo) */}
        <section className="space-y-4 rounded-2xl border border-emerald-500/30 bg-slate-900/80 p-6 shadow-lg">
          <div className="flex flex-col justify-between gap-4 md:flex-row md:items-center">
            <div>
              <div className="flex items-center gap-2">
                <h2 className="text-xl font-semibold text-white">
                  Live Tab / System Audio Stream (WebRTC Opus)
                </h2>
                {liveCaptureActive && (
                  <span className="inline-flex items-center gap-1.5 rounded-full bg-emerald-500/20 px-2.5 py-0.5 text-xs font-semibold text-emerald-300">
                    <span className="h-2 w-2 animate-pulse rounded-full bg-emerald-400" />
                    LIVE P2P
                  </span>
                )}
              </div>
              <p className="mt-1 text-sm text-slate-300">
                Streams tab/system audio directly over local Wi-Fi using native
                UDP + 128 kbps stereo Opus. Host audio routes through a tunable{' '}
                <code className="text-emerald-300">DelayNode</code> to match
                phones.
              </p>
            </div>

            <div className="shrink-0">
              {liveCaptureActive ? (
                <button
                  type="button"
                  onClick={stopLiveStream}
                  className="rounded-xl bg-rose-500 px-5 py-3 text-sm font-bold text-white shadow-md transition hover:bg-rose-400"
                >
                  Stop Live Stream
                </button>
              ) : (
                <button
                  type="button"
                  onClick={() => void startLiveStream()}
                  disabled={transportStatus !== 'connected'}
                  className="rounded-xl bg-emerald-400 px-5 py-3 text-sm font-bold text-slate-950 shadow-md transition hover:bg-emerald-300 disabled:opacity-40"
                >
                  Share Tab / System Audio
                </button>
              )}
            </div>
          </div>

          <div className="grid gap-4 rounded-xl border border-slate-800 bg-slate-950/70 p-4 md:grid-cols-2">
            <div>
              <div className="flex items-center justify-between text-xs">
                <span className="font-semibold uppercase tracking-wider text-slate-300">
                  Host Monitor Delay (DelayNode)
                </span>
                <span className="font-mono font-semibold text-emerald-300">
                  {engineState.hostDelayMs} ms
                </span>
              </div>
              <input
                type="range"
                min={0}
                max={350}
                step={5}
                value={engineState.hostDelayMs}
                onChange={(e) => setHostDelayMs(Number(e.target.value))}
                className="mt-2 w-full accent-emerald-400"
              />
              <div className="mt-1 flex items-center justify-between text-[11px] text-slate-400">
                <span>0 ms</span>
                <span>Default 45 ms · increase up to 350 ms if phones lag</span>
              </div>
            </div>

            <div className="flex flex-col justify-center space-y-2 text-xs text-slate-300">
              <div>
                Source:{' '}
                <strong className="text-slate-100">
                  {liveCaptureLabel ?? (liveStreamState.active ? 'Remote Host' : 'Idle')}
                </strong>
              </div>
              <div className="flex flex-wrap items-center justify-between gap-2">
                <span>
                  Host Output:{' '}
                  <strong className="font-mono text-emerald-300">
                    {engineState.liveMode}
                  </strong>
                </span>
                <button
                  type="button"
                  onClick={() => setHostLiveMuted(!engineState.liveMuted)}
                  className={`rounded-lg px-2.5 py-1 text-xs font-medium transition ${
                    engineState.liveMuted
                      ? 'bg-amber-500/20 text-amber-200 ring-1 ring-amber-500/40'
                      : 'border border-slate-700 text-slate-200 hover:bg-slate-800'
                  }`}
                >
                  {engineState.liveMuted
                    ? 'Host Playback: Muted'
                    : 'Host Playback: Active'}
                </button>
              </div>
            </div>
          </div>

          {liveEchoWarning && (
            <div className="rounded-xl border border-amber-500/40 bg-amber-950/30 p-3 text-xs text-amber-200">
              {liveEchoWarning}
            </div>
          )}
        </section>

        {/* Phase 2: Track Upload & Synchronized Transport */}
        <section className="space-y-5 rounded-2xl border border-cyan-500/30 bg-slate-900/80 p-6 shadow-lg">
          <div className="flex flex-col justify-between gap-4 md:flex-row md:items-center">
            <div>
              <h2 className="text-xl font-semibold text-white">
                {activeTrack ? activeTrack.name : 'Upload Audio Track (MP3 / WAV)'}
              </h2>
              <p className="mt-1 text-sm text-slate-300">
                {activeTrack ? (
                  <>
                    Host buffer: <strong className="text-cyan-300">{trackLoadStatus}</strong>
                    {' · '}
                    Guests decoded: <strong className="text-cyan-300">{loadedGuests}/{totalGuests}</strong>
                  </>
                ) : (
                  'Upload an MP3, WAV, or M4A file. Every connected device downloads and decodes it to memory before playback.'
                )}
              </p>
            </div>

            <div className="flex flex-wrap items-center gap-3">
              {!engineState.unlocked && (
                <button
                  type="button"
                  onClick={() => void unlockAudio()}
                  className="rounded-xl border border-amber-400/50 bg-amber-500/15 px-4 py-2.5 text-sm font-semibold text-amber-200 transition hover:bg-amber-500/25"
                >
                  Unlock Host Audio
                </button>
              )}

              <label className="cursor-pointer rounded-xl bg-slate-800 px-4 py-2.5 text-sm font-semibold text-slate-100 transition hover:bg-slate-700">
                {isUploading ? 'Uploading...' : activeTrack ? 'Change Track' : 'Choose Audio File'}
                <input
                  type="file"
                  accept="audio/*"
                  onChange={handleFileChange}
                  disabled={isUploading}
                  className="hidden"
                />
              </label>
            </div>
          </div>

          {/* Seek Bar & Play/Pause/Stop Controls */}
          <div className="space-y-3 rounded-xl border border-slate-800 bg-slate-950/70 p-4">
            <div className="flex items-center gap-3">
              <span className="w-11 font-mono text-xs text-slate-400">
                {formatTime(positionSec)}
              </span>
              <input
                type="range"
                min={0}
                max={Math.max(1, durationSec)}
                step={0.25}
                value={Math.min(positionSec, Math.max(1, durationSec))}
                disabled={!canControlPlayback || durationSec <= 0}
                onChange={(e) => seek(Number(e.target.value))}
                className="w-full accent-cyan-400 disabled:opacity-40"
              />
              <span className="w-11 text-right font-mono text-xs text-slate-400">
                {formatTime(durationSec)}
              </span>
            </div>

            <div className="flex flex-wrap items-center justify-between gap-3">
              <div className="flex flex-wrap gap-2.5">
                {playbackState.status === 'playing' ? (
                  <button
                    type="button"
                    onClick={pause}
                    disabled={!canControlPlayback}
                    className="rounded-xl bg-amber-400 px-5 py-2.5 text-sm font-bold text-slate-950 transition hover:bg-amber-300 disabled:opacity-40"
                  >
                    Pause All
                  </button>
                ) : (
                  <button
                    type="button"
                    onClick={() => void play()}
                    disabled={!canControlPlayback}
                    className="rounded-xl bg-cyan-500 px-5 py-2.5 text-sm font-bold text-slate-950 transition hover:bg-cyan-400 disabled:opacity-40"
                  >
                    {playbackState.status === 'paused' ? 'Resume Sync Play' : 'Play Synced'}
                  </button>
                )}

                <button
                  type="button"
                  onClick={stop}
                  disabled={!canControlPlayback || playbackState.status === 'stopped'}
                  className="rounded-xl border border-slate-700 px-4 py-2.5 text-sm font-medium text-slate-200 transition hover:bg-slate-800 disabled:opacity-40"
                >
                  Stop
                </button>
              </div>

              <div className="flex flex-wrap items-center gap-3 text-xs text-slate-400">
                <span>
                  Rate:{' '}
                  <strong className="font-mono text-slate-200">
                    {engineState.playbackRate.toFixed(4)}x
                  </strong>
                </span>
                {engineState.lastDriftMs !== null && (
                  <span>
                    Host Drift:{' '}
                    <strong className="font-mono text-slate-200">
                      {engineState.lastDriftMs >= 0 ? '+' : ''}
                      {engineState.lastDriftMs} ms ({engineState.lastCorrection})
                    </strong>
                  </span>
                )}
              </div>
            </div>
          </div>
        </section>

        {/* Connected Devices Table */}
        <section className="rounded-2xl border border-slate-800 bg-slate-900/70 p-6">
          <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
            <h2 className="text-lg font-semibold text-white">
              Connected Nodes ({nodes.length})
            </h2>
            <div className="flex items-center gap-3">
              <span className="text-xs text-slate-400">
                5s background drift checks active during playback
              </span>
              <button
                type="button"
                onClick={() => void reSync()}
                disabled={syncStats.isSyncing}
                className="rounded-lg border border-slate-700 px-3 py-1 text-xs font-medium text-slate-200 hover:bg-slate-800 disabled:opacity-40"
              >
                {syncStats.isSyncing ? 'Syncing...' : 'Re-sync'}
              </button>
            </div>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left text-sm">
              <thead className="border-b border-slate-800 text-xs uppercase tracking-wider text-slate-400">
                <tr>
                  <th className="pb-2 pr-4">Device</th>
                  <th className="pb-2 pr-4">Status / WebRTC ICE</th>
                  <th className="pb-2 pr-4">Speaker Role</th>
                  <th className="pb-2 pr-4">Volume</th>
                  <th className="pb-2 pr-4">Bass EQ</th>
                  <th className="pb-2">RTT / Drift</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-800/70">
                {nodes.map((node) => {
                  const trackReady =
                    activeTrack !== null && node.loadedTrackId === activeTrack.id;
                  const effectiveIce: WebRtcIceState =
                    node.role === 'host'
                      ? liveCaptureActive
                        ? 'connected'
                        : 'idle'
                      : hostPeerIceStates[node.id] ?? node.iceState;
                  const iceBadge = normalizeIceLabel(effectiveIce);

                  return (
                    <tr key={node.id} className="text-slate-200">
                      <td className="py-3 pr-4 font-medium">
                        <div>{node.label}</div>
                        <span className="mt-0.5 inline-block rounded bg-slate-800 px-1.5 py-0.5 text-[10px] uppercase text-slate-400">
                          {node.role}
                        </span>
                      </td>
                      <td className="py-3 pr-4">
                        <div className="flex flex-col gap-1">
                          <span
                            className={`inline-block w-fit rounded-md px-2 py-0.5 text-xs font-medium ${
                              node.audioUnlocked
                                ? 'bg-emerald-500/15 text-emerald-300'
                                : 'bg-amber-500/15 text-amber-300'
                            }`}
                          >
                            {node.audioUnlocked ? 'Unlocked' : 'Tap Needed'}
                          </span>
                          {node.role === 'guest' &&
                            (liveCaptureActive || effectiveIce !== 'idle') && (
                              <span
                                className={`inline-block w-fit rounded-md px-2 py-0.5 font-mono text-[11px] font-medium ${
                                  iceBadge.label === 'connected'
                                    ? 'bg-emerald-500/15 text-emerald-300'
                                    : iceBadge.label === 'failed'
                                      ? 'bg-rose-500/15 text-rose-300'
                                      : 'bg-amber-500/15 text-amber-300'
                                }`}
                              >
                                ICE: {iceBadge.label}
                                {iceBadge.raw !== iceBadge.label
                                  ? ` (${iceBadge.raw})`
                                  : ''}
                              </span>
                            )}
                          {activeTrack && (
                            <span
                              className={`inline-block w-fit rounded-md px-2 py-0.5 text-[11px] font-medium ${
                                trackReady
                                  ? 'bg-cyan-500/15 text-cyan-300'
                                  : 'bg-amber-500/15 text-amber-300'
                              }`}
                            >
                              {trackReady ? 'Decoded' : 'Loading...'}
                            </span>
                          )}
                        </div>
                      </td>
                      <td className="py-3 pr-4">
                        <select
                          aria-label={`Speaker role for ${node.label}`}
                          value={node.speakerRole}
                          onChange={(e) =>
                            setDeviceConfig(node.id, {
                              speakerRole: e.target.value as SpeakerRole,
                            })
                          }
                          className="rounded-lg border border-slate-700 bg-slate-950 px-2.5 py-1.5 text-xs font-medium text-slate-100 focus:border-cyan-400 focus:outline-none"
                        >
                          {SPEAKER_ROLES.map((sr) => (
                            <option key={sr} value={sr}>
                              {sr}
                            </option>
                          ))}
                        </select>
                      </td>
                      <td className="py-3 pr-4">
                        <div className="flex items-center gap-2">
                          <input
                            type="range"
                            aria-label={`Volume for ${node.label}`}
                            min={0}
                            max={100}
                            step={5}
                            value={Math.round(node.volume * 100)}
                            onChange={(e) =>
                              setDeviceConfig(node.id, {
                                volume: Number(e.target.value) / 100,
                              })
                            }
                            className="w-24 accent-cyan-400"
                          />
                          <span className="w-9 font-mono text-xs text-slate-300">
                            {Math.round(node.volume * 100)}%
                          </span>
                        </div>
                      </td>
                      <td className="py-3 pr-4">
                        <button
                          type="button"
                          onClick={() =>
                            setDeviceConfig(node.id, {
                              highPass: !node.highPass,
                            })
                          }
                          className={`rounded-lg px-2.5 py-1 text-xs font-medium transition ${
                            node.highPass
                              ? 'bg-cyan-500/20 text-cyan-200 ring-1 ring-cyan-500/40'
                              : 'border border-slate-700 text-slate-300 hover:bg-slate-800'
                          }`}
                        >
                          {node.highPass ? 'HPF 220Hz On' : 'Full Bass'}
                        </button>
                      </td>
                      <td className="py-3 font-mono text-xs text-slate-300">
                        <div>
                          {node.rttMs !== null
                            ? `${node.rttMs.toFixed(1)} ms`
                            : '—'}
                        </div>
                        <div className="text-[11px] text-slate-400">
                          {node.driftMs !== null
                            ? `${node.driftMs >= 0 ? '+' : ''}${node.driftMs.toFixed(1)} ms`
                            : '0.0 ms'}
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </section>

        {/* Collapsible Phase 1 Metronome Calibration Tool */}
        <section className="rounded-2xl border border-slate-800 bg-slate-900/50 p-4">
          <div className="flex items-center justify-between">
            <span className="text-sm font-medium text-slate-300">
              Speaker Calibration Tool (Phase 1 Metronome)
            </span>
            <button
              type="button"
              onClick={() => setShowMetronome((v) => !v)}
              className="text-xs font-medium text-cyan-400 hover:underline"
            >
              {showMetronome ? 'Hide' : 'Show'}
            </button>
          </div>

          {showMetronome && (
            <div className="mt-4 flex flex-wrap items-center gap-3 border-t border-slate-800 pt-4">
              <button
                type="button"
                onClick={() => void triggerBeep()}
                disabled={transportStatus !== 'connected' || !syncStats.isSynced}
                className="rounded-lg bg-cyan-500 px-4 py-2 text-xs font-bold text-slate-950 hover:bg-cyan-400 disabled:opacity-40"
              >
                Trigger 1s Sync Beep
              </button>
              <button
                type="button"
                onClick={() => setPulseActive((prev) => !prev)}
                disabled={transportStatus !== 'connected' || !syncStats.isSynced}
                className={`rounded-lg px-4 py-2 text-xs font-semibold disabled:opacity-40 ${
                  pulseActive
                    ? 'bg-rose-500 text-white'
                    : 'border border-cyan-500/40 text-cyan-200'
                }`}
              >
                {pulseActive ? 'Stop 1 Hz Pulse' : 'Start 1 Hz Pulse'}
              </button>
              {lastBeep && (
                <span className="text-xs text-slate-400">
                  Last beep: +{lastBeep.delayMs} ms (HW -{lastBeep.compensatedLatencyMs} ms)
                </span>
              )}
            </div>
          )}
        </section>

        {/* QR Code & Network Section */}
        {hostInfo && (
          <section className="grid gap-6 rounded-2xl border border-slate-800 bg-slate-900/70 p-6 md:grid-cols-[auto,1fr]">
            <div className="flex flex-col items-center justify-center rounded-xl bg-white p-4">
              <QRCodeSVG
                value={hostInfo.guestUrl}
                size={180}
                level="M"
                includeMargin={false}
              />
            </div>

            <div className="flex flex-col justify-between space-y-4">
              <div className="space-y-3">
                <h2 className="text-lg font-semibold text-white">
                  Invite Guest Phones & Laptops
                </h2>
                <p className="text-sm text-slate-300">
                  Scan on phones connected to the same Wi-Fi as{' '}
                  <span className="font-mono text-slate-100">
                    {hostInfo.hostname}
                  </span>
                  , then tap <strong>&ldquo;Tap to Join&rdquo;</strong>.
                </p>

                <div className="rounded-lg border border-slate-800 bg-slate-950/80 p-3">
                  <p className="text-xs uppercase tracking-wider text-slate-400">
                    Guest URL
                  </p>
                  <p className="mt-1 break-all font-mono text-sm text-cyan-300">
                    {hostInfo.guestUrl}
                  </p>
                </div>

                {hostInfo.candidates.length > 1 && (
                  <div>
                    <label
                      htmlFor="lan-interface"
                      className="block text-xs font-medium uppercase tracking-wider text-slate-400"
                    >
                      Network Interface
                    </label>
                    <select
                      id="lan-interface"
                      value={selectedIp}
                      onChange={(e) => setSelectedIp(e.target.value)}
                      className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100 focus:border-cyan-400 focus:outline-none"
                    >
                      {hostInfo.candidates.map((candidate) => (
                        <option
                          key={`${candidate.interfaceName}-${candidate.address}`}
                          value={candidate.address}
                        >
                          {candidate.interfaceName} — {candidate.address}
                        </option>
                      ))}
                    </select>
                  </div>
                )}
              </div>

              <div className="flex flex-wrap gap-3 pt-2">
                <button
                  type="button"
                  onClick={handleCopyUrl}
                  className="rounded-lg bg-slate-800 px-4 py-2 text-sm font-semibold text-slate-100 transition hover:bg-slate-700"
                >
                  {copied ? 'Copied URL' : 'Copy Guest URL'}
                </button>
                <a
                  href="/guest"
                  className="rounded-lg border border-slate-700 px-4 py-2 text-sm font-medium text-slate-200 transition hover:border-slate-500 hover:bg-slate-800"
                >
                  Open Guest View Locally
                </a>
              </div>
            </div>
          </section>
        )}
      </div>
    </main>
  );
}

function StatusPill({ ok, label }: { ok: boolean; label: string }) {
  return (
    <span
      className={`inline-flex items-center gap-2 rounded-full px-3 py-1 text-xs font-medium ${
        ok
          ? 'bg-emerald-500/15 text-emerald-300 ring-1 ring-emerald-500/30'
          : 'bg-amber-500/15 text-amber-300 ring-1 ring-amber-500/30'
      }`}
    >
      <span
        className={`h-2 w-2 rounded-full ${
          ok ? 'bg-emerald-400' : 'bg-amber-400'
        }`}
      />
      {label}
    </span>
  );
}
