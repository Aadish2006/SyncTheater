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
    <main className="flex min-h-screen items-center justify-center bg-slate-950 px-4 py-8 text-slate-100">
      <div className="w-full max-w-md space-y-5 rounded-2xl border border-slate-800 bg-slate-900/80 p-6 shadow-xl">
        <div>
          <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">
            SyncTheater · Guest Speaker
          </p>
          <h1 className="mt-1 text-2xl font-bold">
            {engineState.unlocked
              ? liveStreamState.active
                ? 'Live Stream Playing'
                : playbackState.status === 'playing'
                  ? 'Playing in Sync'
                  : 'Synced & Ready'
              : 'Tap to Join Room'}
          </h1>
          <p className="mt-2 text-sm text-slate-300">
            {engineState.unlocked
              ? liveStreamState.active
                ? 'Receiving live synchronized audio frames from the Host.'
                : activeTrack
                  ? `Loaded: ${activeTrack.name}`
                  : 'Waiting for the Host to share live audio or upload a track.'
              : 'Tap below to unlock Web Audio and join the synchronized speaker array.'}
          </p>
        </div>

        <button
          type="button"
          onClick={() => void unlockAudio()}
          disabled={engineState.unlocked}
          className={`w-full rounded-xl px-5 py-4 text-base font-bold transition ${
            engineState.unlocked
              ? 'cursor-default border border-emerald-500/40 bg-emerald-500/15 text-emerald-300'
              : 'bg-cyan-500 text-slate-950 shadow-lg hover:bg-cyan-400 active:scale-[0.99]'
          }`}
        >
          {engineState.unlocked ? 'Audio Unlocked ✓' : 'Tap to Join & Unlock Audio'}
        </button>

        {/* Assigned Spatial Theater Role & EQ Status */}
        <div className="grid grid-cols-3 gap-2 rounded-xl border border-slate-800 bg-slate-950/70 p-3 text-center">
          <div>
            <p className="text-[10px] uppercase tracking-wider text-slate-400">
              Channel Role
            </p>
            <p className="mt-0.5 font-mono text-xs font-bold text-cyan-300">
              {engineState.speakerRole}
            </p>
          </div>
          <div>
            <p className="text-[10px] uppercase tracking-wider text-slate-400">
              Volume
            </p>
            <p className="mt-0.5 font-mono text-xs font-bold text-slate-100">
              {Math.round(engineState.volume * 100)}%
            </p>
          </div>
          <div>
            <p className="text-[10px] uppercase tracking-wider text-slate-400">
              Bass EQ
            </p>
            <p className="mt-0.5 font-mono text-xs font-bold text-emerald-300">
              {engineState.highPass ? 'HPF 220Hz' : 'Full Range'}
            </p>
          </div>
        </div>

        {trackError && (
          <div className="rounded-xl border border-rose-500/40 bg-rose-950/40 p-3 text-xs text-rose-200">
            {trackError}
          </div>
        )}

        {/* Live WebRTC Stream Banner */}
        {(liveStreamState.active || guestIceState !== 'idle') && (
          <div className="space-y-2.5 rounded-xl border border-emerald-500/40 bg-emerald-950/30 p-4 text-xs">
            <div className="flex items-center justify-between">
              <span className="inline-flex items-center gap-1.5 font-semibold text-emerald-300">
                <span className="h-2 w-2 animate-pulse rounded-full bg-emerald-400" />
                LIVE WEBRTC OPUS STREAM
              </span>
              <span
                className={`rounded-md px-2 py-0.5 font-mono text-[11px] font-medium ${
                  iceBadge.label === 'connected'
                    ? 'bg-emerald-500/20 text-emerald-300'
                    : iceBadge.label === 'failed'
                      ? 'bg-rose-500/20 text-rose-300'
                      : 'bg-amber-500/20 text-amber-300'
                }`}
              >
                ICE: {iceBadge.label}
                {iceBadge.raw !== iceBadge.label ? ` (${iceBadge.raw})` : ''}
              </span>
            </div>

            <div className="flex items-center justify-between gap-2 pt-1">
              <span className="text-slate-300">
                Audio Path:{' '}
                <strong className="text-slate-100">
                  {engineState.directAudioMode
                    ? 'Direct <audio> Fallback'
                    : 'Spatial Graph (Phase 3)'}
                </strong>
              </span>
              <button
                type="button"
                onClick={() => setDirectAudioMode(!engineState.directAudioMode)}
                className={`rounded-lg px-2.5 py-1 text-[11px] font-semibold transition ${
                  engineState.directAudioMode
                    ? 'bg-cyan-500/20 text-cyan-200 ring-1 ring-cyan-500/40'
                    : 'border border-slate-700 text-slate-300 hover:bg-slate-800'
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
          <div className="space-y-2 rounded-xl border border-slate-800 bg-slate-950/70 p-4">
            <div className="flex items-center justify-between text-xs">
              <span className="truncate font-medium text-slate-200">
                {activeTrack.name}
              </span>
              <span className="ml-2 shrink-0 rounded bg-cyan-500/15 px-2 py-0.5 font-mono text-[11px] text-cyan-300">
                {trackLoadStatus === 'loaded'
                  ? playbackState.status.toUpperCase()
                  : trackLoadStatus.toUpperCase()}
              </span>
            </div>
            <div className="h-1.5 w-full overflow-hidden rounded-full bg-slate-800">
              <div
                className="h-full bg-cyan-400 transition-all duration-200"
                style={{
                  width:
                    durationSec > 0
                      ? `${Math.min(100, (positionSec / durationSec) * 100)}%`
                      : '0%',
                }}
              />
            </div>
            <div className="flex justify-between font-mono text-[11px] text-slate-400">
              <span>{formatTime(positionSec)}</span>
              <span>{formatTime(durationSec)}</span>
            </div>
          </div>
        )}

        {/* Manual Hardware Latency Fine-Tune Slider */}
        <div className="space-y-2.5 rounded-xl border border-slate-800 bg-slate-950/70 p-4">
          <div className="flex items-center justify-between text-xs">
            <span className="font-semibold uppercase tracking-wider text-slate-300">
              Speaker Delay Fine-Tune
            </span>
            <span className="font-mono font-semibold text-cyan-300">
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
            className="w-full accent-cyan-400"
          />
          <div className="flex items-center justify-between text-[11px] text-slate-400">
            <span>-150 ms (if late)</span>
            <button
              type="button"
              onClick={() => setManualOffsetMs(0)}
              className="rounded border border-slate-700 px-2 py-0.5 text-slate-300 hover:bg-slate-800"
            >
              Reset
            </button>
            <span>+150 ms (if early)</span>
          </div>
        </div>

        <div className="space-y-2 rounded-xl border border-slate-800 bg-slate-950/70 p-4 text-sm">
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
          className="w-full rounded-xl border border-slate-700 px-4 py-2.5 text-xs font-medium text-slate-200 transition hover:border-slate-500 hover:bg-slate-800 disabled:opacity-40"
        >
          {syncStats.isSyncing ? 'Running 15-Ping Burst...' : 'Re-sync Clock'}
        </button>
      </div>
    </main>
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
      <span className="text-slate-400">{label}</span>
      <span
        className={`font-mono text-xs font-medium ${
          good ? 'text-emerald-300' : 'text-slate-200'
        }`}
      >
        {value}
      </span>
    </div>
  );
}
