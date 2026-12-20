import { CalmScenicHero, MedallionCard } from '../components/CalmChrome';
import { normalizeIceLabel, useSyncNode } from '../core/useSyncNode';

function formatTime(sec: number): string {
  const safe = Math.max(0, Math.floor(sec));
  const mins = Math.floor(safe / 60);
  const rem = safe % 60;
  return `${mins}:${rem.toString().padStart(2, '0')}`;
}

export function GuestPage() {
  const {
    transportStatus,
    syncStats,
    engineState,
    activeTrack,
    playbackState,
    liveStreamState,
    guestIceState,
    trackLoadStatus,
    trackError,
    positionSec,
    unlockAudio,
    reSync,
    setManualOffsetMs,
    setDirectAudioMode,
  } = useSyncNode({ role: 'guest' });

  const iceBadge = normalizeIceLabel(guestIceState);

  const wakeLockLabel =
    engineState.wakeLockStatus === 'active'
      ? 'Active'
      : engineState.wakeLockStatus === 'blocked'
        ? 'Blocked (HTTP LAN)'
        : engineState.wakeLockStatus === 'unsupported'
          ? 'Unsupported'
          : 'Idle';

  const durationSec = engineState.trackDurationSec ?? 0;

  return (
    <div className="min-h-screen bg-[#283C3E] text-[#1D2E30]">
      <CalmScenicHero
        eyebrow="WEBSITE MODE · GUEST SPEAKER"
        title={
          engineState.unlocked
            ? liveStreamState.active
              ? 'Live Stream Playing'
              : playbackState.status === 'playing'
                ? 'Playing in Sync'
                : 'Synced & Ready'
            : 'Tap to Join Room'
        }
        subtitle={
          engineState.unlocked
            ? liveStreamState.active
              ? 'Receiving live synchronized WebRTC Opus audio from the Web Host.'
              : activeTrack
                ? `Loaded track: ${activeTrack.name}`
                : 'Waiting for the Host to share live audio or upload a track.'
            : 'Tap Unlock Audio below to enable mobile/browser Web Audio and join the synchronized array.'
        }
      />

      {/* Deep Pine Stage */}
      <section className="bg-[#283C3E] px-4 pb-8 pt-2 sm:px-6">
        <div className="mx-auto max-w-xl space-y-4">
          <MedallionCard
            badge={`Role: ${engineState.speakerRole}`}
            title={engineState.unlocked ? 'Audio Unlocked ✓' : 'Unlock Speaker Output'}
            description={
              engineState.unlocked
                ? `Volume ${Math.round(engineState.volume * 100)}% · ${
                    engineState.highPass ? '220 Hz Bass Cut' : 'Full Range Bass'
                  }`
                : 'Browsers require a single tap to start synchronized audio playback.'
            }
            medallionColor={engineState.unlocked ? '#84C38B' : '#EE9B8C'}
          >
            <button
              type="button"
              onClick={() => void unlockAudio()}
              disabled={engineState.unlocked}
              className={`w-full rounded-xl px-5 py-3.5 text-sm font-bold transition ${
                engineState.unlocked
                  ? 'cursor-default bg-[#EAF4F2] text-[#216778]'
                  : 'bg-[#283C3E] text-white shadow-sm hover:bg-[#1D2E30]'
              }`}
            >
              {engineState.unlocked ? 'Speaker Ready & Synced' : 'Tap to Join & Unlock Audio'}
            </button>
          </MedallionCard>

          <div className="grid grid-cols-3 gap-3 text-center">
            <div className="rounded-2xl bg-[#A2CFDC] p-3.5 text-[#17363E]">
              <p className="text-[10px] font-bold uppercase tracking-wider opacity-80">
                Channel Role
              </p>
              <p className="mt-1 font-mono text-sm font-bold">
                {engineState.speakerRole}
              </p>
            </div>
            <div className="rounded-2xl bg-[#9BC99D] p-3.5 text-[#17381C]">
              <p className="text-[10px] font-bold uppercase tracking-wider opacity-80">
                Volume
              </p>
              <p className="mt-1 font-mono text-sm font-bold">
                {Math.round(engineState.volume * 100)}%
              </p>
            </div>
            <div className="rounded-2xl bg-white/95 p-3.5 text-[#1D2E30]">
              <p className="text-[10px] font-bold uppercase tracking-wider text-[#607476]">
                Bass EQ
              </p>
              <p className="mt-1 font-mono text-xs font-bold text-[#216778]">
                {engineState.highPass ? 'HPF 220Hz' : 'Full Range'}
              </p>
            </div>
          </div>
        </div>
      </section>

      {/* White Rounded Sheet */}
      <section className="rounded-t-[32px] bg-[#F6F8F7] px-4 py-8 sm:px-6">
        <div className="mx-auto max-w-xl space-y-5">
          {trackError && (
            <div className="rounded-2xl border border-[#E11D48]/30 bg-rose-50 p-4 text-xs text-[#E11D48]">
              {trackError}
            </div>
          )}

          {/* Live WebRTC Stream Status */}
          {(liveStreamState.active || guestIceState !== 'idle') && (
            <div className="space-y-3 rounded-[22px] border border-[#E2E8E7] bg-white p-5 shadow-xs text-xs">
              <div className="flex items-center justify-between">
                <span className="inline-flex items-center gap-2 font-bold text-[#376F3E]">
                  <span className="h-2 w-2 animate-pulse rounded-full bg-[#4F8E57]" />
                  LIVE WEBRTC OPUS STREAM
                </span>
                <span
                  className={`rounded-full px-2.5 py-0.5 font-mono text-[11px] font-semibold ${
                    iceBadge.label === 'connected'
                      ? 'bg-[#EAF4F2] text-[#376F3E]'
                      : iceBadge.label === 'failed'
                        ? 'bg-rose-50 text-[#E11D48]'
                        : 'bg-[#FFF4E5] text-[#B45309]'
                  }`}
                >
                  ICE: {iceBadge.label}
                  {iceBadge.raw !== iceBadge.label ? ` (${iceBadge.raw})` : ''}
                </span>
              </div>

              <div className="flex items-center justify-between gap-2 pt-1">
                <span className="text-[#607476]">
                  Audio Path:{' '}
                  <strong className="text-[#1D2E30]">
                    {engineState.directAudioMode
                      ? 'Direct <audio> Fallback'
                      : 'Spatial Graph (Phase 3)'}
                  </strong>
                </span>
                <button
                  type="button"
                  onClick={() => setDirectAudioMode(!engineState.directAudioMode)}
                  className={`rounded-xl px-3 py-1.5 text-[11px] font-bold transition ${
                    engineState.directAudioMode
                      ? 'bg-[#216778] text-white'
                      : 'border border-[#E2E8E7] bg-[#F6F8F7] text-[#1D2E30] hover:bg-[#E2E8E7]'
                  }`}
                >
                  {engineState.directAudioMode
                    ? 'Direct Audio: ON'
                    : 'Direct Audio Mode'}
                </button>
              </div>
            </div>
          )}

          {/* Active Track Progress */}
          {activeTrack && !liveStreamState.active && (
            <div className="space-y-2.5 rounded-[22px] border border-[#E2E8E7] bg-white p-5 shadow-xs">
              <div className="flex items-center justify-between text-xs">
                <span className="truncate font-semibold text-[#1D2E30]">
                  {activeTrack.name}
                </span>
                <span className="ml-2 shrink-0 rounded-full bg-[#EAF4F2] px-2.5 py-0.5 font-mono text-[11px] font-bold text-[#216778]">
                  {trackLoadStatus === 'loaded'
                    ? playbackState.status.toUpperCase()
                    : trackLoadStatus.toUpperCase()}
                </span>
              </div>
              <div className="h-2 w-full overflow-hidden rounded-full bg-[#E2E8E7]">
                <div
                  className="h-full bg-[#4F8E57] transition-all duration-200"
                  style={{
                    width:
                      durationSec > 0
                        ? `${Math.min(100, (positionSec / durationSec) * 100)}%`
                        : '0%',
                  }}
                />
              </div>
              <div className="flex justify-between font-mono text-[11px] text-[#607476]">
                <span>{formatTime(positionSec)}</span>
                <span>{formatTime(durationSec)}</span>
              </div>
            </div>
          )}

          {/* Manual Hardware Latency Fine-Tune Slider */}
          <div className="space-y-3 rounded-[22px] border border-[#E2E8E7] bg-white p-5 shadow-xs">
            <div className="flex items-center justify-between text-xs">
              <span className="font-serif text-base font-bold text-[#1D2E30]">
                Speaker Delay Fine-Tune
              </span>
              <span className="font-mono text-sm font-bold text-[#216778]">
                {engineState.manualOffsetMs > 0 ? '+' : ''}
                {engineState.manualOffsetMs} ms
              </span>
            </div>
            <input
              type="range"
              min={-150}
              max={150}
              step={2}
              value={engineState.manualOffsetMs}
              onChange={(e) => setManualOffsetMs(Number(e.target.value))}
              className="w-full accent-[#4F8E57]"
            />
            <div className="flex items-center justify-between text-[11px] text-[#607476]">
              <span>-150 ms (if late)</span>
              <button
                type="button"
                onClick={() => setManualOffsetMs(0)}
                className="rounded-lg border border-[#E2E8E7] bg-[#F6F8F7] px-2.5 py-1 font-semibold text-[#1D2E30] hover:bg-[#E2E8E7]"
              >
                Reset
              </button>
              <span>+150 ms (if early)</span>
            </div>
          </div>

          {/* Metrics Card */}
          <div className="space-y-2.5 rounded-[22px] border border-[#E2E8E7] bg-white p-5 text-sm shadow-xs">
            <MetricRow
              label="WebSocket"
              value={
                transportStatus === 'connected'
                  ? 'Connected'
                  : transportStatus === 'connecting'
                    ? 'Connecting...'
                    : 'Disconnected'
              }
              good={transportStatus === 'connected'}
            />
            <MetricRow
              label="Median / Min RTT"
              value={
                syncStats.medianRttMs !== null && syncStats.minRttMs !== null
                  ? `${syncStats.medianRttMs.toFixed(1)} / ${syncStats.minRttMs.toFixed(1)} ms`
                  : '—'
              }
              good={syncStats.medianRttMs !== null}
            />
            <MetricRow
              label="HW Latency Auto-Subtracted"
              value={
                engineState.unlocked
                  ? `${engineState.compensatedLatencyMs.toFixed(1)} ms`
                  : '—'
              }
              good={engineState.unlocked}
            />
            <MetricRow
              label="Live Drift / Rate"
              value={
                engineState.lastDriftMs !== null
                  ? `${engineState.lastDriftMs >= 0 ? '+' : ''}${engineState.lastDriftMs} ms (${engineState.playbackRate.toFixed(3)}x)`
                  : '—'
              }
              good={
                engineState.lastDriftMs !== null &&
                Math.abs(engineState.lastDriftMs) < 10
              }
            />
            <MetricRow
              label="Wake Lock"
              value={wakeLockLabel}
              good={engineState.wakeLockStatus === 'active'}
            />
            <MetricRow
              label="WebRTC ICE"
              value={
                iceBadge.raw !== iceBadge.label
                  ? `${iceBadge.label} (${iceBadge.raw})`
                  : iceBadge.label
              }
              good={iceBadge.label === 'connected'}
            />
          </div>

          <button
            type="button"
            onClick={() => void reSync()}
            disabled={syncStats.isSyncing || transportStatus !== 'connected'}
            className="w-full rounded-2xl border border-[#E2E8E7] bg-white px-4 py-3 text-xs font-bold text-[#1D2E30] shadow-xs transition hover:bg-[#EAF4F2] disabled:opacity-40"
          >
            {syncStats.isSyncing ? 'Running 15-Ping Burst...' : 'Re-sync Clock'}
          </button>
        </div>
      </section>
    </div>
  );
}

function MetricRow({
  label,
  value,
  good,
}: {
  label: string;
  value: string;
  good: boolean;
}) {
  return (
    <div className="flex items-center justify-between">
      <span className="text-[#607476]">{label}</span>
      <span
        className={`font-mono text-xs font-semibold ${
          good ? 'text-[#376F3E]' : 'text-[#1D2E30]'
        }`}
      >
        {value}
      </span>
    </div>
  );
}
