import type { ReactNode } from 'react';

export function CalmScenicHero({
  eyebrow,
  title,
  subtitle,
  rightSlot,
}: {
  eyebrow: string;
  title: string;
  subtitle?: string;
  rightSlot?: ReactNode;
}) {
  const navPath = window.location.pathname;
  const isPortal = !navPath.startsWith('/host') && !navPath.startsWith('/guest');
  const isHost = navPath.startsWith('/host');
  const isGuest = navPath.startsWith('/guest');

  return (
    <div className="relative overflow-hidden bg-gradient-to-b from-[#CDE6F0] via-[#EAF4F2] to-[#D5E1D9]">
      {/* Atmospheric Mountain & Pine Landscape SVG */}
      <svg
        viewBox="0 0 1440 340"
        preserveAspectRatio="none"
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 bottom-0 h-56 w-full sm:h-64"
      >
        {/* Warm sun */}
        <circle cx="840" cy="115" r="46" fill="#FDFBF4" fillOpacity="0.86" />
        {/* Distant ochre mountain ridge */}
        <path
          d="M0,210 L250,140 L510,185 L750,118 L1040,86 L1300,152 L1440,136 L1440,340 L0,340 Z"
          fill="#B5A98C"
        />
        {/* Mid sage forested ridge */}
        <path
          d="M0,192 L220,165 L520,218 L920,188 L1240,162 L1440,182 L1440,340 L0,340 Z"
          fill="#7D9384"
        />
        {/* Lake reflection */}
        <rect x="0" y="232" width="1440" height="48" fill="#AFC4BC" />
        <ellipse cx="780" cy="250" rx="220" ry="12" fill="#DAE6E0" />
        {/* Foreground deep pine bank feeding seamlessly into #283C3E */}
        <path
          d="M0,256 Q390,282 810,264 T1440,274 L1440,340 L0,340 Z"
          fill="#283C3E"
        />
        {/* Pine tree silhouettes */}
        {[
          [68, 290, 86, 36],
          [148, 292, 110, 44],
          [224, 290, 74, 30],
          [312, 292, 62, 26],
          [1205, 292, 68, 28],
          [1292, 292, 92, 38],
          [1378, 292, 76, 32],
        ].map(([cx, baseY, h, hw], idx) => (
          <polygon
            key={idx}
            points={`${cx},${baseY - h} ${cx + hw},${baseY} ${cx - hw},${baseY}`}
            fill="#213335"
          />
        ))}
      </svg>

      <div className="relative mx-auto max-w-5xl px-4 pb-28 pt-5 sm:px-6 sm:pb-32 sm:pt-7">
        {/* Top Mode Navigation Bar */}
        <nav className="mb-6 flex flex-wrap items-center justify-between gap-3">
          <a
            href="/"
            className="inline-flex items-center gap-2.5 rounded-full bg-white/75 px-3.5 py-1.5 text-sm font-semibold text-[#1D2E30] shadow-sm backdrop-blur transition hover:bg-white"
          >
            <span className="inline-flex h-6 w-6 items-center justify-center rounded-full bg-[#84C38B] text-white">
              <svg viewBox="0 0 24 24" className="h-3.5 w-3.5" fill="currentColor">
                <path d="M3 9v6h4l5 5V4L7 9H3zm13.5 3c0-1.77-1.02-3.29-2.5-4.03v8.05c1.48-.73 2.5-2.25 2.5-4.02z" />
              </svg>
            </span>
            <span className="font-serif tracking-tight">SyncTheater</span>
          </a>

          <div className="flex flex-wrap items-center gap-1.5 rounded-full bg-[#283C3E]/75 p-1 text-xs font-semibold text-white/90 shadow-sm backdrop-blur">
            <a
              href="/"
              className={`rounded-full px-3.5 py-1.5 transition ${
                isPortal
                  ? 'bg-[#84C38B] text-[#102016]'
                  : 'hover:bg-white/10'
              }`}
            >
              Downloads
            </a>
            <a
              href="/host"
              className={`rounded-full px-3.5 py-1.5 transition ${
                isHost
                  ? 'bg-[#84C38B] text-[#102016]'
                  : 'hover:bg-white/10'
              }`}
            >
              Web Host
            </a>
            <a
              href="/guest"
              className={`rounded-full px-3.5 py-1.5 transition ${
                isGuest
                  ? 'bg-[#84C38B] text-[#102016]'
                  : 'hover:bg-white/10'
              }`}
            >
              Web Guest
            </a>
          </div>
        </nav>

        <div className="flex flex-col justify-between gap-4 sm:flex-row sm:items-end">
          <div>
            <p className="text-[11px] font-bold uppercase tracking-[0.14em] text-[#607476]">
              {eyebrow}
            </p>
            <h1 className="mt-1 font-serif text-3xl font-bold tracking-tight text-[#1D2E30] sm:text-4xl">
              {title}
            </h1>
            {subtitle && (
              <p className="mt-2 max-w-2xl text-sm leading-relaxed text-[#3B5154]">
                {subtitle}
              </p>
            )}
          </div>
          {rightSlot && <div className="shrink-0">{rightSlot}</div>}
        </div>
      </div>
    </div>
  );
}

export function MedallionCard({
  badge,
  title,
  description,
  medallionColor = '#EE9B8C',
  children,
}: {
  badge: string;
  title: string;
  description: string;
  medallionColor?: string;
  children?: ReactNode;
}) {
  return (
    <div className="relative overflow-hidden rounded-[24px] bg-white p-6 text-[#1D2E30] shadow-md">
      {/* Right-edge curved acoustic medallion */}
      <svg
        viewBox="0 0 120 180"
        aria-hidden="true"
        className="pointer-events-none absolute right-0 top-0 h-full w-24 sm:w-28"
      >
        <circle cx="115" cy="90" r="82" fill={medallionColor} />
        <circle cx="115" cy="90" r="54" fill="#FFFFFF" fillOpacity="0.35" />
        <circle cx="115" cy="90" r="40" fill={medallionColor} />
      </svg>

      <div className="relative pr-16 sm:pr-24">
        <span className="inline-flex items-center gap-1.5 rounded-full bg-[#F6F8F7] px-3 py-1 text-[11px] font-bold uppercase tracking-wider text-[#216778]">
          <span
            className="h-2 w-2 rounded-full"
            style={{ backgroundColor: medallionColor }}
          />
          {badge}
        </span>
        <h2 className="mt-3 font-serif text-2xl font-bold text-[#1D2E30]">
          {title}
        </h2>
        <p className="mt-1.5 text-sm leading-relaxed text-[#607476]">
          {description}
        </p>
        {children && <div className="mt-4">{children}</div>}
      </div>
    </div>
  );
}
