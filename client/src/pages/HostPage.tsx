import { useEffect, useState, type ChangeEvent } from 'react';
import { QRCodeSVG } from 'qrcode.react';
import type {
  HealthResponse,
  HostInfo,
  SpeakerRole,
  WebRtcIceState,
} from '@synctheater/shared';
import { CalmScenicHero, MedallionCard } from '../components/CalmChrome';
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
    <div className="min-h-screen bg-[#283C3E] text-[#1D2E30]">
      <CalmScenicHero
        eyebrow="WEBSITE MODE · BROWSER HOST CONSOLE"
        title="Theater Console"
        subtitle="Broadcast browser tab audio over WebRTC Opus or upload MP3/WAV tracks for synchronized multi-browser playback."
        rightSlot={
          <div className="flex flex-wrap items-center gap-2">
            <StatusPill
              ok={serverOk && transportStatus === 'connected'}
              label={
                serverOk && transportStatus === 'connected'
                  ? 'WS Online'
                  : 'Connecting...'
              }
            />
            <StatusPill
              ok={syncStats.isSynced}
              label={
                syncStats.isSynced
                  ? `Synced (${syncStats.medianRttMs?.toFixed(1)} ms)`
                  : 'Syncing...'
              }
            />
          </div>
        }
      />

      {/* Deep Pine Upper Stage */}
      <section className="bg-[#283C3E] px-4 pb-10 pt-2 sm:px-6">
        <div className="mx-auto max-w-5xl space-y-6">
          {(error || trackError || liveError) && (
            <div className="rounded-2xl border border-rose-300/40 bg-rose-950/60 p-4 text-sm text-rose-100">
              {error ?? liveError ?? trackError}
            </div>
          )}

          {/* Phase 4: Live Audio Streaming via P2P WebRTC */}
          <MedallionCard
            badge={liveCaptureActive ? 'LIVE P2P WEBRTC STREAM' : 'Live Tab / System Audio'}
            title={liveCaptureActive ? 'Streaming WebRTC Opus' : 'Share Tab or System Audio'}
            description="Streams browser tab audio over local Wi-Fi using native UDP + 128 kbps stereo Opus. Host audio passes through a tunable DelayNode."
            medallionColor={liveCaptureActive ? '#84C38B' : '#EE9B8C'}
          >
            <div className="flex flex-wrap items-center gap-3">
              {liveCaptureActive ? (
                <button
                  type="button"
                  onClick={stopLiveStream}
                  className="rounded-xl bg-[#E11D48] px-5 py-2.5 text-sm font-bold text-white shadow-sm transition hover:bg-rose-600"
                >
                  Stop Live Stream
                </button>
              ) : (
                <button
                  type="button"
                  onClick={() => void startLiveStream()}
                  disabled={transportStatus !== 'connected'}
                  className="rounded-xl bg-[#283C3E] px-5 py-2.5 text-sm font-bold text-white shadow-sm transition hover:bg-[#1D2E30] disabled:opacity-40"
                >
                  Share Tab / System Audio
                </button>
              )}

              <button
                type="button"
                onClick={() => setHostLiveMuted(!engineState.liveMuted)}
                className={`rounded-xl px-4 py-2.5 text-xs font-bold transition ${
                  engineState.liveMuted
                    ? 'bg-[#FFF4E5] text-[#B45309]'
                    : 'border border-[#E2E8E7] bg-[#F6F8F7] text-[#1D2E30] hover:bg-[#E2E8E7]'
                }`}
              >
                {engineState.liveMuted
                  ? 'Host Playback: Muted'
                  : 'Host Playback: Active'}
              </button>
            </div>

            <div className="mt-4 grid gap-4 rounded-2xl border border-[#E2E8E7] bg-[#F6F8F7] p-4 md:grid-cols-2">
              <div>
                <div className="flex items-center justify-between text-xs">
                  <span className="font-bold uppercase tracking-wider text-[#607476]">
                    Host Monitor Delay (DelayNode)
                  </span>
                  <span className="font-mono font-bold text-[#216778]">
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
                  className="mt-2 w-full accent-[#4F8E57]"
                />
                <div className="mt-1 flex items-center justify-between text-[11px] text-[#607476]">
                  <span>0 ms</span>
                  <span>Default 45 ms · increase up to 350 ms if phones lag</span>
                </div>
              </div>

              <div className="flex flex-col justify-center space-y-1.5 text-xs text-[#607476]">
                <div>
                  Source:{' '}
                  <strong className="text-[#1D2E30]">
                    {liveCaptureLabel ?? (liveStreamState.active ? 'Remote Host' : 'Idle')}
                  </strong>
                </div>
                <div>
                  Host Output Mode:{' '}
                  <strong className="font-mono text-[#216778]">
                    {engineState.liveMode}
                  </strong>
                </div>
              </div>
            </div>

            {liveEchoWarning && (
              <div className="mt-3 rounded-xl border border-[#F59E0B]/40 bg-[#FFF4E5] p-3 text-xs text-[#92400E]">
                {liveEchoWarning}
              </div>
            )}
          </MedallionCard>

          {/* Pastel Tiles: Track File Upload & Calibration */}
          <div className="grid gap-4 sm:grid-cols-2">
            {/* File Sync Tile */}
            <div className="rounded-[24px] bg-[#A2CFDC] p-6 text-[#17363E] shadow-sm">
              <p className="text-[11px] font-bold uppercase tracking-wider opacity-80">
                Synchronized File Playback
              </p>
              <h2 className="mt-1 font-serif text-xl font-bold text-white">
                {activeTrack ? activeTrack.name : 'Upload Audio Track'}
              </h2>
              <p className="mt-1 text-xs">
                {activeTrack
                  ? `Host: ${trackLoadStatus} · Guests decoded: ${loadedGuests}/${totalGuests}`
                  : 'Upload MP3/WAV/M4A for sample-accurate multi-device playback.'}
              </p>

              <div className="mt-4 flex flex-wrap items-center gap-2.5">
                {!engineState.unlocked && (
                  <button
                    type="button"
                    onClick={() => void unlockAudio()}
                    className="rounded-xl bg-[#FFF4E5] px-4 py-2.5 text-xs font-bold text-[#92400E] transition hover:bg-amber-100"
                  >
                    Unlock Host Audio
                  </button>
                )}

                <label className="cursor-pointer rounded-xl bg-white px-4 py-2.5 text-xs font-bold text-[#216778] shadow-xs transition hover:bg-[#F6F8F7]">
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

            {/* File Transport Controls Tile */}
            <div className="flex flex-col justify-between rounded-[24px] bg-[#9BC99D] p-6 text-[#17381C] shadow-sm">
              <div>
                <p className="text-[11px] font-bold uppercase tracking-wider opacity-80">
                  Track Transport
                </p>
                <div className="mt-2 flex items-center gap-3">
                  <span className="w-10 font-mono text-xs font-bold">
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
                    className="w-full accent-[#1D2E30] disabled:opacity-40"
                  />
                  <span className="w-10 text-right font-mono text-xs font-bold">
                    {formatTime(durationSec)}
                  </span>
                </div>
              </div>

              <div className="mt-4 flex flex-wrap items-center justify-between gap-2">
                <div className="flex flex-wrap gap-2">
                  {playbackState.status === 'playing' ? (
                    <button
                      type="button"
                      onClick={pause}
                      disabled={!canControlPlayback}
                      className="rounded-xl bg-[#283C3E] px-4 py-2 text-xs font-bold text-white transition hover:bg-[#1D2E30] disabled:opacity-40"
                    >
                      Pause All
                    </button>
                  ) : (
                    <button
                      type="button"
                      onClick={() => void play()}
                      disabled={!canControlPlayback}
                      className="rounded-xl bg-white px-4 py-2 text-xs font-bold text-[#376F3E] shadow-xs transition hover:bg-[#F6F8F7] disabled:opacity-40"
                    >
                      {playbackState.status === 'paused' ? 'Resume Sync Play' : 'Play Synced'}
                    </button>
                  )}

                  <button
                    type="button"
                    onClick={stop}
                    disabled={!canControlPlayback || playbackState.status === 'stopped'}
                    className="rounded-xl bg-white/70 px-3.5 py-2 text-xs font-bold text-[#17381C] transition hover:bg-white disabled:opacity-40"
                  >
                    Stop
                  </button>
                </div>

                <span className="font-mono text-[11px] font-semibold">
                  {engineState.playbackRate.toFixed(4)}x
                  {engineState.lastDriftMs !== null
                    ? ` · ${engineState.lastDriftMs >= 0 ? '+' : ''}${engineState.lastDriftMs} ms`
                    : ''}
                </span>
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* Crisp White Rounded Lower Sheet */}
      <section className="rounded-t-[32px] bg-[#F6F8F7] px-4 py-10 sm:px-6">
        <div className="mx-auto max-w-5xl space-y-6">
          {/* Connected Devices Table */}
          <div className="rounded-[24px] border border-[#E2E8E7] bg-white p-6 shadow-xs">
            <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
              <h2 className="font-serif text-xl font-bold text-[#1D2E30]">
                Connected Nodes ({nodes.length})
              </h2>
              <div className="flex items-center gap-3">
                <span className="text-xs text-[#607476]">
                  5s background drift checks active during playback
                </span>
                <button
                  type="button"
                  onClick={() => void reSync()}
                  disabled={syncStats.isSyncing}
                  className="rounded-xl border border-[#E2E8E7] bg-[#F6F8F7] px-3 py-1.5 text-xs font-bold text-[#1D2E30] hover:bg-[#E2E8E7] disabled:opacity-40"
                >
                  {syncStats.isSyncing ? 'Syncing...' : 'Re-sync'}
                </button>
              </div>
            </div>

            <div className="overflow-x-auto">
              <table className="w-full text-left text-sm">
                <thead className="border-b border-[#E2E8E7] text-xs uppercase tracking-wider text-[#607476]">
                  <tr>
                    <th className="pb-2 pr-4">Device</th>
                    <th className="pb-2 pr-4">Status / WebRTC ICE</th>
                    <th className="pb-2 pr-4">Speaker Role</th>
                    <th className="pb-2 pr-4">Volume</th>
                    <th className="pb-2 pr-4">Bass EQ</th>
                    <th className="pb-2">RTT / Drift</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[#E2E8E7]">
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
                      <tr key={node.id} className="text-[#1D2E30]">
                        <td className="py-3 pr-4 font-medium">
                          <div className="font-semibold">{node.label}</div>
                          <span className="mt-0.5 inline-block rounded bg-[#F6F8F7] px-1.5 py-0.5 text-[10px] font-bold uppercase text-[#607476]">
                            {node.role}
                          </span>
                        </td>
                        <td className="py-3 pr-4">
                          <div className="flex flex-col gap-1">
                            <span
                              className={`inline-block w-fit rounded-md px-2 py-0.5 text-xs font-semibold ${
                                node.audioUnlocked
                                  ? 'bg-[#EAF4F2] text-[#376F3E]'
                                  : 'bg-[#FFF4E5] text-[#B45309]'
                              }`}
                            >
                              {node.audioUnlocked ? 'Unlocked' : 'Tap Needed'}
                            </span>
                            {node.role === 'guest' &&
                              (liveCaptureActive || effectiveIce !== 'idle') && (
                                <span
                                  className={`inline-block w-fit rounded-md px-2 py-0.5 font-mono text-[11px] font-semibold ${
                                    iceBadge.label === 'connected'
                                      ? 'bg-[#EAF4F2] text-[#376F3E]'
                                      : iceBadge.label === 'failed'
                                        ? 'bg-rose-50 text-[#E11D48]'
                                        : 'bg-[#FFF4E5] text-[#B45309]'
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
                                className={`inline-block w-fit rounded-md px-2 py-0.5 text-[11px] font-semibold ${
                                  trackReady
                                    ? 'bg-[#EAF4F2] text-[#216778]'
                                    : 'bg-[#FFF4E5] text-[#B45309]'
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
                            className="rounded-xl border border-[#E2E8E7] bg-[#F6F8F7] px-2.5 py-1.5 text-xs font-semibold text-[#1D2E30] focus:border-[#216778] focus:outline-none"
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
                              className="w-24 accent-[#4F8E57]"
                            />
                            <span className="w-9 font-mono text-xs text-[#607476]">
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
                            className={`rounded-xl px-2.5 py-1 text-xs font-bold transition ${
                              node.highPass
                                ? 'bg-[#216778] text-white'
                                : 'border border-[#E2E8E7] bg-[#F6F8F7] text-[#1D2E30] hover:bg-[#E2E8E7]'
                            }`}
                          >
                            {node.highPass ? 'HPF 220Hz On' : 'Full Bass'}
                          </button>
                        </td>
                        <td className="py-3 font-mono text-xs text-[#607476]">
                          <div className="font-semibold text-[#1D2E30]">
                            {node.rttMs !== null
                              ? `${node.rttMs.toFixed(1)} ms`
                              : '—'}
                          </div>
                          <div className="text-[11px]">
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
          </div>

          {/* Collapsible Phase 1 Metronome Calibration Tool */}
          <div className="rounded-[22px] border border-[#E2E8E7] bg-white p-5 shadow-xs">
            <div className="flex items-center justify-between">
              <span className="font-serif text-base font-bold text-[#1D2E30]">
                Speaker Calibration Tool (Metronome Beep)
              </span>
              <button
                type="button"
                onClick={() => setShowMetronome((v) => !v)}
                className="text-xs font-bold text-[#216778] hover:underline"
              >
                {showMetronome ? 'Hide' : 'Show'}
              </button>
            </div>

            {showMetronome && (
              <div className="mt-4 flex flex-wrap items-center gap-3 border-t border-[#E2E8E7] pt-4">
                <button
                  type="button"
                  onClick={() => void triggerBeep()}
                  disabled={transportStatus !== 'connected' || !syncStats.isSynced}
                  className="rounded-xl bg-[#4F8E57] px-4 py-2 text-xs font-bold text-white hover:bg-[#3F7746] disabled:opacity-40"
                >
                  Trigger 1s Sync Beep
                </button>
                <button
                  type="button"
                  onClick={() => setPulseActive((prev) => !prev)}
                  disabled={transportStatus !== 'connected' || !syncStats.isSynced}
                  className={`rounded-xl px-4 py-2 text-xs font-bold disabled:opacity-40 ${
                    pulseActive
                      ? 'bg-[#E11D48] text-white'
                      : 'border border-[#E2E8E7] bg-[#F6F8F7] text-[#1D2E30]'
                  }`}
                >
                  {pulseActive ? 'Stop 1 Hz Pulse' : 'Start 1 Hz Pulse'}
                </button>
                {lastBeep && (
                  <span className="text-xs text-[#607476]">
                    Last beep: +{lastBeep.delayMs} ms (HW -{lastBeep.compensatedLatencyMs} ms)
                  </span>
                )}
              </div>
            )}
          </div>

          {/* QR Code & Network Section */}
          {hostInfo && (
            <div className="grid gap-6 rounded-[24px] border border-[#E2E8E7] bg-white p-6 shadow-xs md:grid-cols-[auto,1fr]">
              <div className="flex flex-col items-center justify-center rounded-2xl border border-[#E2E8E7] bg-[#F6F8F7] p-4">
                <div className="rounded-xl bg-white p-3">
                  <QRCodeSVG
                    value={hostInfo.guestUrl}
                    size={176}
                    level="M"
                    includeMargin={false}
                  />
                </div>
              </div>

              <div className="flex flex-col justify-between space-y-4">
                <div className="space-y-3">
                  <h2 className="font-serif text-xl font-bold text-[#1D2E30]">
                    Invite Web Guest Phones &amp; Laptops
                  </h2>
                  <p className="text-sm text-[#607476]">
                    Scan on phones connected to the same Wi-Fi as{' '}
                    <span className="font-mono text-[#1D2E30]">
                      {hostInfo.hostname}
                    </span>
                    , then tap <strong>&ldquo;Tap to Join&rdquo;</strong>.
                  </p>

                  <div className="rounded-xl border border-[#E2E8E7] bg-[#F6F8F7] p-3">
                    <p className="text-[11px] font-bold uppercase tracking-wider text-[#607476]">
                      Guest URL
                    </p>
                    <p className="mt-1 break-all font-mono text-xs text-[#216778]">
                      {hostInfo.guestUrl}
                    </p>
                  </div>

                  {hostInfo.candidates.length > 1 && (
                    <div>
                      <label
                        htmlFor="lan-interface"
                        className="block text-xs font-bold uppercase tracking-wider text-[#607476]"
                      >
                        Network Interface
                      </label>
                      <select
                        id="lan-interface"
                        value={selectedIp}
                        onChange={(e) => setSelectedIp(e.target.value)}
                        className="mt-1 w-full rounded-xl border border-[#E2E8E7] bg-[#F6F8F7] px-3 py-2 text-sm text-[#1D2E30] focus:border-[#216778] focus:outline-none"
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
                    className="rounded-xl bg-[#4F8E57] px-4 py-2 text-xs font-bold text-white transition hover:bg-[#3F7746]"
                  >
                    {copied ? 'Copied URL' : 'Copy Guest URL'}
                  </button>
                  <a
                    href="/guest"
                    className="rounded-xl border border-[#E2E8E7] bg-[#F6F8F7] px-4 py-2 text-xs font-bold text-[#1D2E30] transition hover:bg-[#E2E8E7]"
                  >
                    Open Guest View Locally
                  </a>
                </div>
              </div>
            </div>
          )}
        </div>
      </section>
    </div>
  );
}

function StatusPill({ ok, label }: { ok: boolean; label: string }) {
  return (
    <span
      className={`inline-flex items-center gap-2 rounded-full px-3 py-1 text-xs font-bold shadow-xs ${
        ok
          ? 'bg-white/90 text-[#376F3E]'
          : 'bg-[#FFF4E5] text-[#B45309]'
      }`}
    >
      <span
        className={`h-2 w-2 rounded-full ${
          ok ? 'bg-[#4F8E57]' : 'bg-[#F59E0B]'
        }`}
      />
      {label}
    </span>
  );
}
