import { useEffect, useState } from 'react';
import { QRCodeSVG } from 'qrcode.react';
import type { HostInfo } from '@synctheater/shared';
import { CalmScenicHero, MedallionCard } from '../components/CalmChrome';

interface DownloadArtifact {
  available: boolean;
  filename: string;
  sizeBytes: number | null;
  version: string;
  url: string;
  platform: string;
}

interface DownloadsManifest {
  mac: DownloadArtifact;
  android: DownloadArtifact;
}

function formatBytes(bytes: number | null): string {
  if (!bytes || bytes <= 0) return 'Pending build';
  const mb = bytes / (1024 * 1024);
  return `${mb.toFixed(1)} MB`;
}

export function LandingPage() {
  const [downloads, setDownloads] = useState<DownloadsManifest | null>(null);
  const [hostInfo, setHostInfo] = useState<HostInfo | null>(null);
  const [selectedIp, setSelectedIp] = useState<string>('');
  const [qrMode, setQrMode] = useState<'android' | 'web'>('android');
  const [copiedUrl, setCopiedUrl] = useState<boolean>(false);

  useEffect(() => {
    let active = true;
    async function load() {
      try {
        const query = selectedIp ? `?ip=${encodeURIComponent(selectedIp)}` : '';
        const [dlRes, hostRes] = await Promise.all([
          fetch('/api/downloads'),
          fetch(`/api/host-info${query}`),
        ]);
        if (!active) return;
        if (dlRes.ok) {
          setDownloads((await dlRes.json()) as DownloadsManifest);
        }
        if (hostRes.ok) {
          const info = (await hostRes.json()) as HostInfo;
          setHostInfo(info);
          setSelectedIp((prev) => prev || info.lanIp);
        }
      } catch {
        // Offline / server disconnected state handled smoothly in UI
      }
    }
    void load();
    return () => {
      active = false;
    };
  }, [selectedIp]);

  const activeLanBase = hostInfo
    ? `http://${hostInfo.lanIp}${hostInfo.clientPort === 80 ? '' : `:${hostInfo.clientPort}`}`
    : window.location.origin;

  const androidQrUrl = `${activeLanBase}/api/downloads/android`;
  const webGuestQrUrl = hostInfo ? hostInfo.guestUrl : `${window.location.origin}/guest`;
  const displayedQrUrl = qrMode === 'android' ? androidQrUrl : webGuestQrUrl;

  async function handleCopyQrUrl() {
    await navigator.clipboard.writeText(displayedQrUrl);
    setCopiedUrl(true);
    setTimeout(() => setCopiedUrl(false), 1800);
  }

  return (
    <div className="min-h-screen bg-[#283C3E] text-[#1D2E30]">
      <CalmScenicHero
        eyebrow="LOCAL WI-FI PERSONAL HOME THEATER"
        title="SyncTheater"
        subtitle="Turn your MacBook and nearby Android phones or browsers into one synchronized speaker array—download the native apps or jump straight into Website Mode."
      />

      {/* Deep Pine Upper Stage */}
      <section className="bg-[#283C3E] px-4 pb-10 pt-2 sm:px-6">
        <div className="mx-auto max-w-5xl space-y-6">
          <div className="flex items-center justify-between">
            <span className="text-[11px] font-bold uppercase tracking-[0.14em] text-white/75">
              CHOOSE YOUR EXPERIENCE
            </span>
          </div>

          <MedallionCard
            badge="Zero-Install Browser Mode"
            title="Website Mode"
            description="No downloads needed. Host MP3/WAV playback or stream a browser tab over local Wi-Fi, or open Guest Mode on any phone or laptop browser."
            medallionColor="#EE9B8C"
          >
            <div className="flex flex-wrap gap-3">
              <a
                href="/host"
                className="inline-flex items-center gap-2 rounded-xl bg-[#283C3E] px-5 py-2.5 text-sm font-bold text-white shadow-sm transition hover:bg-[#1D2E30]"
              >
                Open Web Host Console
              </a>
              <a
                href="/guest"
                className="inline-flex items-center gap-2 rounded-xl border border-[#216778]/30 bg-[#EAF4F2] px-5 py-2.5 text-sm font-bold text-[#216778] transition hover:bg-[#D5EAE7]"
              >
                Join as Web Guest
              </a>
            </div>
          </MedallionCard>

          {/* Pastel Download Tiles (Mac App & Android APK) */}
          <div className="grid gap-4 sm:grid-cols-2">
            {/* Mac App Tile */}
            <div className="flex flex-col justify-between rounded-[24px] bg-[#A2CFDC] p-6 text-[#1D2E30] shadow-sm">
              <div className="flex items-start justify-between gap-4">
                <div className="flex h-14 w-14 items-center justify-center rounded-[18px] bg-white/95 text-[#216778] shadow-sm">
                  <svg viewBox="0 0 24 24" className="h-7 w-7" fill="currentColor">
                    <path d="M4 5h16a1 1 0 0 1 1 1v10a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1zm-2 13h20v2H2v-2z" />
                  </svg>
                </div>
                <span className="rounded-full bg-white/80 px-3 py-1 text-[11px] font-bold text-[#216778]">
                  {downloads?.mac.available
                    ? `${formatBytes(downloads.mac.sizeBytes)} · v${downloads.mac.version}`
                    : 'Not Packaged'}
                </span>
              </div>

              <div className="mt-5">
                <h3 className="font-serif text-2xl font-bold text-white drop-shadow-xs">
                  macOS Host App
                </h3>
                <p className="mt-1 text-sm text-[#17363E]">
                  Captures Spotify, Netflix, YouTube &amp; VLC system-wide via Core Audio Tap + 10 ms Opus, with built-in Wi-Fi APK QR sharing.
                </p>
                <p className="mt-2 text-xs font-medium text-[#214B56]">
                  {downloads?.mac.platform ?? 'macOS 14.2+ (Apple Silicon)'}
                </p>
              </div>

              <div className="mt-5">
                {downloads?.mac.available ? (
                  <a
                    href={downloads.mac.url}
                    download={downloads.mac.filename}
                    className="inline-flex w-full items-center justify-center gap-2 rounded-xl bg-white px-4 py-3 text-sm font-bold text-[#216778] shadow-sm transition hover:bg-[#F6F8F7]"
                  >
                    Download {downloads.mac.filename}
                  </a>
                ) : (
                  <span className="inline-flex w-full items-center justify-center rounded-xl bg-white/60 px-4 py-3 text-xs font-semibold text-[#214B56]">
                    Run build-mac-app.sh to generate archive
                  </span>
                )}
              </div>
            </div>

            {/* Android APK Tile */}
            <div className="flex flex-col justify-between rounded-[24px] bg-[#9BC99D] p-6 text-[#1D2E30] shadow-sm">
              <div className="flex items-start justify-between gap-4">
                <div className="flex h-14 w-14 items-center justify-center rounded-[18px] bg-white/95 text-[#376F3E] shadow-sm">
                  <svg viewBox="0 0 24 24" className="h-7 w-7" fill="currentColor">
                    <path d="M17.6 9.48l1.84-3.18c.16-.31.04-.69-.26-.85a.637.637 0 0 0-.83.22l-1.88 3.24a11.43 11.43 0 0 0-8.94 0L5.65 5.67a.643.643 0 0 0-.87-.2c-.28.18-.37.54-.22.83L6.4 9.48A10.81 10.81 0 0 0 1 18h22a10.81 10.81 0 0 0-5.4-8.52zM7 15.25a1.25 1.25 0 1 1 0-2.5 1.25 1.25 0 0 1 0 2.5zm10 0a1.25 1.25 0 1 1 0-2.5 1.25 1.25 0 0 1 0 2.5z" />
                  </svg>
                </div>
                <span className="rounded-full bg-white/80 px-3 py-1 text-[11px] font-bold text-[#376F3E]">
                  {downloads?.android.available
                    ? `${formatBytes(downloads.android.sizeBytes)} · v${downloads.android.version}`
                    : 'Not Built'}
                </span>
              </div>

              <div className="mt-5">
                <h3 className="font-serif text-2xl font-bold text-white drop-shadow-xs">
                  Android Speaker APK
                </h3>
                <p className="mt-1 text-sm text-[#17381C]">
                  Native C++ AAudio + Opus engine with sub-10 ms UDP Unicast sync, Nearby Host auto-discovery, QR scan, and background ForegroundService.
                </p>
                <p className="mt-2 text-xs font-medium text-[#214B26]">
                  {downloads?.android.platform ?? 'Android 9+ (arm64 / armv7)'}
                </p>
              </div>

              <div className="mt-5">
                {downloads?.android.available ? (
                  <a
                    href={downloads.android.url}
                    download={downloads.android.filename}
                    className="inline-flex w-full items-center justify-center gap-2 rounded-xl bg-white px-4 py-3 text-sm font-bold text-[#376F3E] shadow-sm transition hover:bg-[#F6F8F7]"
                  >
                    Download {downloads.android.filename}
                  </a>
                ) : (
                  <span className="inline-flex w-full items-center justify-center rounded-xl bg-white/60 px-4 py-3 text-xs font-semibold text-[#214B26]">
                    Run build-android-release.sh to generate APK
                  </span>
                )}
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* Crisp White Rounded Lower Sheet */}
      <section className="rounded-t-[32px] bg-[#F6F8F7] px-4 py-10 sm:px-6">
        <div className="mx-auto max-w-5xl space-y-8">
          {/* Quick Phone QR Card */}
          <div className="grid gap-6 rounded-[24px] border border-[#E2E8E7] bg-white p-6 shadow-xs md:grid-cols-[auto,1fr] md:items-center">
            <div className="flex flex-col items-center rounded-2xl border border-[#E2E8E7] bg-[#F6F8F7] p-4">
              <div className="rounded-xl bg-white p-3 shadow-xs">
                <QRCodeSVG
                  value={displayedQrUrl}
                  size={168}
                  level="M"
                  includeMargin={false}
                />
              </div>
              <div className="mt-3 flex rounded-full bg-[#E2E8E7] p-1 text-xs font-bold">
                <button
                  type="button"
                  onClick={() => setQrMode('android')}
                  className={`rounded-full px-3 py-1 transition ${
                    qrMode === 'android'
                      ? 'bg-[#283C3E] text-white'
                      : 'text-[#607476]'
                  }`}
                >
                  Android APK
                </button>
                <button
                  type="button"
                  onClick={() => setQrMode('web')}
                  className={`rounded-full px-3 py-1 transition ${
                    qrMode === 'web'
                      ? 'bg-[#283C3E] text-white'
                      : 'text-[#607476]'
                  }`}
                >
                  Web Guest
                </button>
              </div>
            </div>

            <div className="space-y-4">
              <div>
                <p className="text-[11px] font-bold uppercase tracking-widest text-[#216778]">
                  QUICK PHONE INSTALL OR JOIN
                </p>
                <h2 className="mt-1 font-serif text-2xl font-bold text-[#1D2E30]">
                  {qrMode === 'android'
                    ? 'Scan to Download Android APK Over Wi-Fi'
                    : 'Scan to Join Instant Website Guest Mode'}
                </h2>
                <p className="mt-1.5 text-sm text-[#607476]">
                  {qrMode === 'android'
                    ? 'Point any Android phone camera at this QR code to download SyncTheater directly over your local Wi-Fi—no USB cable required.'
                    : 'For iPhones, laptops, or guests who do not want to install the APK—opens the synchronized browser speaker directly.'}
                </p>
              </div>

              <div className="rounded-xl border border-[#E2E8E7] bg-[#F6F8F7] px-3.5 py-2.5 font-mono text-xs text-[#216778] break-all">
                {displayedQrUrl}
              </div>

              <div className="flex flex-wrap items-center gap-3">
                {hostInfo && hostInfo.candidates.length > 1 && (
                  <select
                    aria-label="Network interface for QR link"
                    value={selectedIp}
                    onChange={(e) => setSelectedIp(e.target.value)}
                    className="rounded-xl border border-[#E2E8E7] bg-white px-3 py-2 text-xs font-medium text-[#1D2E30] focus:border-[#216778] focus:outline-none"
                  >
                    {hostInfo.candidates.map((cand) => (
                      <option
                        key={`${cand.interfaceName}-${cand.address}`}
                        value={cand.address}
                      >
                        {cand.interfaceName} — {cand.address}
                      </option>
                    ))}
                  </select>
                )}

                <button
                  type="button"
                  onClick={() => void handleCopyQrUrl()}
                  className="rounded-xl bg-[#4F8E57] px-4 py-2 text-xs font-bold text-white transition hover:bg-[#3F7746]"
                >
                  {copiedUrl ? 'Copied Link ✓' : 'Copy QR URL'}
                </button>
              </div>
            </div>
          </div>

          {/* Native vs Website Comparison + Setup Notes */}
          <div className="grid gap-4 md:grid-cols-2">
            <div className="rounded-[22px] border border-[#E2E8E7] bg-white p-6">
              <span className="inline-block rounded-full bg-[#EAF4F2] px-3 py-1 text-[11px] font-bold uppercase tracking-wider text-[#216778]">
                Native Apps · Best Precision
              </span>
              <h3 className="mt-3 font-serif text-xl font-bold text-[#1D2E30]">
                Mac Host + Android APK
              </h3>
              <ul className="mt-3 space-y-2 text-sm text-[#607476]">
                <li>• Shares any Mac app (Spotify, Netflix, YouTube, VLC) via Core Audio Tap.</li>
                <li>• Direct UDP Unicast + 10 ms Opus with AAudio low-latency playback.</li>
                <li>• Keeps syncing in Android background even with the screen off.</li>
              </ul>
              <p className="mt-4 rounded-xl bg-[#F6F8F7] p-3 text-xs text-[#607476]">
                <strong>macOS tip:</strong> Unzip <code className="font-mono">SyncTheaterHost-macOS.zip</code>, open the app (right-click → Open if warned), and grant <em>Screen &amp; System Audio Recording</em> when prompted.
              </p>
            </div>

            <div className="rounded-[22px] border border-[#E2E8E7] bg-white p-6">
              <span className="inline-block rounded-full bg-[#FFF4E5] px-3 py-1 text-[11px] font-bold uppercase tracking-wider text-[#B45309]">
                Website Mode · Zero Install
              </span>
              <h3 className="mt-3 font-serif text-xl font-bold text-[#1D2E30]">
                Web Host &amp; Guest Tabs
              </h3>
              <ul className="mt-3 space-y-2 text-sm text-[#607476]">
                <li>• Works on any laptop, Android, or iOS browser right over local Wi-Fi.</li>
                <li>• Upload MP3/WAV tracks for sub-5 ms Web Audio sync, or stream a browser tab via WebRTC Opus.</li>
                <li>• Full Spatial Theater routing (FULL, LEFT, RIGHT, REAR-L/R) + 220 Hz HPF.</li>
              </ul>
              <div className="mt-4 flex flex-wrap gap-2">
                <a
                  href="/host"
                  className="rounded-xl bg-[#283C3E] px-4 py-2 text-xs font-bold text-white transition hover:bg-[#1D2E30]"
                >
                  Open /host
                </a>
                <a
                  href="/guest"
                  className="rounded-xl border border-[#E2E8E7] bg-[#F6F8F7] px-4 py-2 text-xs font-bold text-[#1D2E30] transition hover:bg-[#E2E8E7]"
                >
                  Open /guest
                </a>
              </div>
            </div>
          </div>
        </div>
      </section>
    </div>
  );
}
