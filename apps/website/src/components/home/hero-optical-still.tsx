import { computeHeroScene, paneLocalToWorld, paneSeamEdgeX } from "@/lib/optics/hero-scene";

const STILL_W = 1440;
const STILL_H = 1320;

const STILL_SCENE = computeHeroScene({
  width: STILL_W,
  height: STILL_H,
  foldDeg: 0,
  yawDeg: -18,
  pitchDeg: 7,
});

function buildWallPoints(isRight: boolean): { readonly side: string; readonly foot: string } {
  const pane = isRight ? STILL_SCENE.rightPane : STILL_SCENE.leftPane;
  const edgeX = isRight ? -pane.halfW : pane.halfW;
  const outerX = isRight ? pane.halfW : -pane.halfW;
  const topY = -pane.halfH + pane.cornerRadius * 0.35;
  const botY = pane.halfH - pane.cornerRadius * 0.35;
  const tf = paneLocalToWorld(edgeX, topY, pane);
  const bf = paneLocalToWorld(edgeX, botY, pane);
  const obf = paneLocalToWorld(outerX, botY, pane);
  const tb = { x: tf.x + pane.wallShiftX, y: tf.y + pane.wallShiftY };
  const bb = { x: bf.x + pane.wallShiftX, y: bf.y + pane.wallShiftY };
  const obb = { x: obf.x + pane.wallShiftX, y: obf.y + pane.wallShiftY };
  return {
    side: `${tf.x.toFixed(1)},${tf.y.toFixed(1)} ${tb.x.toFixed(1)},${tb.y.toFixed(1)} ${bb.x.toFixed(1)},${bb.y.toFixed(1)} ${bf.x.toFixed(1)},${bf.y.toFixed(1)}`,
    foot: `${bf.x.toFixed(1)},${bf.y.toFixed(1)} ${bb.x.toFixed(1)},${bb.y.toFixed(1)} ${obb.x.toFixed(1)},${obb.y.toFixed(1)} ${obf.x.toFixed(1)},${obf.y.toFixed(1)}`,
  };
}

// Deterministic settled micro-grain field along the desktop seam edges for SSR & Reduced Motion
const STILL_GRAINS: ReadonlyArray<{
  readonly x: number;
  readonly y: number;
  readonly r: number;
  readonly o: number;
  readonly signal: boolean;
}> = Array.from({ length: 120 }, (_, i) => {
  const h1 = ((Math.imul(i + 1, 2654435761) >>> 0) % 1000) / 1000;
  const h2 = ((Math.imul(i + 17, 2246822519) >>> 0) % 1000) / 1000;
  const h3 = ((Math.imul(i + 41, 3266489917) >>> 0) % 1000) / 1000;
  const y = 475 + h2 * 455;
  const isRight = i % 2 === 1;
  const edge = paneSeamEdgeX(isRight ? STILL_SCENE.rightPane : STILL_SCENE.leftPane, y, isRight);
  const offset = (isRight ? -1 : 1) * (10 + h1 * h1 * 115);
  return {
    x: Math.round((edge + offset) * 10) / 10,
    y: Math.round(y * 10) / 10,
    r: Math.round((0.8 + h3 * 0.75) * 100) / 100,
    o: Math.round((0.28 + h3 * 0.36) * 100) / 100,
    signal: i < 20,
  };
});

// Subtle settled micro-grains for 390px mobile architectural edges
const MOBILE_GRAINS: ReadonlyArray<{ readonly x: number; readonly y: number; readonly r: number; readonly o: number }> =
  Array.from({ length: 34 }, (_, i) => {
    const h1 = ((Math.imul(i + 3, 2654435761) >>> 0) % 1000) / 1000;
    const h2 = ((Math.imul(i + 29, 2246822519) >>> 0) % 1000) / 1000;
    const isRight = i % 2 === 1;
    const y = 520 + h2 * 280;
    const x = isRight ? 316 + h1 * 56 : 18 + h1 * 56;
    return {
      x: Math.round(x * 10) / 10,
      y: Math.round(y * 10) / 10,
      r: Math.round((0.8 + h1 * 0.6) * 100) / 100,
      o: Math.round((0.26 + h2 * 0.32) * 100) / 100,
    };
  });

const LEFT_WALL = buildWallPoints(false);
const RIGHT_WALL = buildWallPoints(true);

/**
 * Aspect-preserving architectural SVG stills (true 25.9 deg lean):
 * - Desktop (`md:block`, 1440x1320): full monumental V aperture terminating cleanly above the dock.
 * - Mobile (`md:hidden`, 390x860): cropped architectural margins framing headline & approval phone.
 */
export function HeroOpticalStill({
  hiddenByCanvas,
  reducedMotion,
}: {
  readonly hiddenByCanvas: boolean;
  readonly reducedMotion: boolean;
}) {
  const { leftPane, rightPane } = STILL_SCENE;

  return (
    <div
      className={`size-full ${reducedMotion ? "" : "transition-opacity duration-300"} ${
        hiddenByCanvas ? "opacity-0" : "opacity-100"
      }`}
    >
      {/* Desktop / Tablet architectural V still */}
      <svg
        className="hidden size-full md:block"
        preserveAspectRatio="xMidYMin slice"
        viewBox={`0 0 ${STILL_W} ${STILL_H}`}
      >
        <defs>
          <filter height="140%" id="vetro-seam-blur" width="140%" x="-20%" y="-20%">
            <feGaussianBlur stdDeviation="20" />
          </filter>
          <linearGradient id="vetro-seam-prism" x1="0%" x2="0%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#2F6FE4" />
            <stop offset="54%" stopColor="#BFE4FF" />
            <stop offset="100%" stopColor="#FFA95E" />
          </linearGradient>
          <linearGradient id="vetro-mac-satin-light" x1="0%" x2="100%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#FAF8F4" />
            <stop offset="48%" stopColor="#ECEAE2" />
            <stop offset="100%" stopColor="#DFDBD0" />
          </linearGradient>
          <linearGradient id="vetro-mac-satin-dark" x1="0%" x2="100%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#262C3A" />
            <stop offset="45%" stopColor="#191D27" />
            <stop offset="100%" stopColor="#0D0F15" />
          </linearGradient>
          <linearGradient id="vetro-sapphire-wall-light" x1="0%" x2="100%" y1="0%" y2="0%">
            <stop offset="0%" stopColor="#1C4EBA" stopOpacity="0.42" />
            <stop offset="55%" stopColor="#B0DAFF" stopOpacity="0.30" />
            <stop offset="100%" stopColor="#FFFFFF" stopOpacity="0.54" />
          </linearGradient>
          <linearGradient id="vetro-sapphire-wall-dark" x1="0%" x2="100%" y1="0%" y2="0%">
            <stop offset="0%" stopColor="#387AFF" stopOpacity="0.64" />
            <stop offset="55%" stopColor="#1A42A2" stopOpacity="0.72" />
            <stop offset="100%" stopColor="#94CEFF" stopOpacity="0.34" />
          </linearGradient>
          <linearGradient id="vetro-glass-face-light" x1="0%" x2="100%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#FFFFFF" stopOpacity="0.46" />
            <stop offset="50%" stopColor="#E6F0FD" stopOpacity="0.18" />
            <stop offset="100%" stopColor="#D6E8FC" stopOpacity="0.24" />
          </linearGradient>
          <linearGradient id="vetro-glass-face-dark" x1="0%" x2="100%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#BFE4FF" stopOpacity="0.14" />
            <stop offset="50%" stopColor="#162038" stopOpacity="0.38" />
            <stop offset="100%" stopColor="#0D121E" stopOpacity="0.52" />
          </linearGradient>
          <linearGradient id="vetro-glass-caustic" x1="0%" x2="100%" y1="0%" y2="0%">
            <stop offset="0%" stopColor="#2F6FE4" stopOpacity="0.14" />
            <stop offset="25%" stopColor="#BFE4FF" stopOpacity="0.36" />
            <stop offset="70%" stopColor="#FFFFFF" stopOpacity="0.18" />
            <stop offset="100%" stopColor="#FFFFFF" stopOpacity="0" />
          </linearGradient>
        </defs>

        {/* Directional cast shadow under left Mac pane */}
        <g
          filter="url(#vetro-seam-blur)"
          transform={`translate(${Math.round(leftPane.cx + leftPane.shadowShiftX)} ${Math.round(leftPane.cy + leftPane.shadowShiftY)}) rotate(-25.9)`}
        >
          <rect
            className="fill-[#181612]/12 dark:fill-black/55"
            height={leftPane.halfH * 2}
            rx={leftPane.cornerRadius}
            width={leftPane.halfW * 2}
            x={-leftPane.halfW}
            y={-leftPane.halfH}
          />
        </g>

        {/* Physical glass shadow rim + bright caustic core under right Client pane */}
        <g
          transform={`translate(${Math.round(rightPane.cx + rightPane.shadowShiftX)} ${Math.round(rightPane.cy + rightPane.shadowShiftY)}) rotate(25.9)`}
        >
          <rect
            className="fill-none stroke-[#1E222B]/12 dark:stroke-black/45"
            filter="url(#vetro-seam-blur)"
            height={rightPane.halfH * 2}
            rx={rightPane.cornerRadius}
            strokeWidth={18}
            width={rightPane.halfW * 2}
            x={-rightPane.halfW}
            y={-rightPane.halfH}
          />
          <rect
            fill="url(#vetro-glass-caustic)"
            height={rightPane.halfH * 2}
            rx={rightPane.cornerRadius}
            width={rightPane.halfW * 2}
            x={-rightPane.halfW}
            y={-rightPane.halfH}
          />
        </g>

        {/* Settled architectural seam micro-grains */}
        <g>
          {STILL_GRAINS.map((g, idx) => (
            <circle
              className={g.signal ? "fill-[#2660D6] dark:fill-[#BFE4FF]" : "fill-[#22262E] dark:fill-[#D4E6FF]"}
              cx={g.x}
              cy={g.y}
              fillOpacity={g.o}
              key={idx}
              r={g.r}
            />
          ))}
        </g>

        {/* Left Mac Pane: 3D extruded volume + solid honed satin face */}
        <g transform={`translate(${Math.round(leftPane.cx + leftPane.wallShiftX)} ${Math.round(leftPane.cy + leftPane.wallShiftY)}) rotate(-25.9)`}>
          <rect
            className="fill-[#CCC7BA] dark:fill-[#121620]"
            height={leftPane.halfH * 2}
            rx={leftPane.cornerRadius}
            width={leftPane.halfW * 2}
            x={-leftPane.halfW}
            y={-leftPane.halfH}
          />
        </g>
        <polygon className="fill-[#CCC7BA] dark:fill-[#121620]" points={LEFT_WALL.side} />
        <polygon className="fill-[#BDB7A9] dark:fill-[#0C0F16]" points={LEFT_WALL.foot} />
        <g transform={`translate(${Math.round(leftPane.cx)} ${Math.round(leftPane.cy)}) rotate(-25.9)`}>
          <rect
            className="block dark:hidden"
            fill="url(#vetro-mac-satin-light)"
            height={leftPane.halfH * 2}
            rx={leftPane.cornerRadius}
            stroke="#18181C"
            strokeOpacity="0.10"
            strokeWidth="1"
            width={leftPane.halfW * 2}
            x={-leftPane.halfW}
            y={-leftPane.halfH}
          />
          <rect
            className="hidden dark:block"
            fill="url(#vetro-mac-satin-dark)"
            height={leftPane.halfH * 2}
            rx={leftPane.cornerRadius}
            stroke="#FFFFFF"
            strokeOpacity="0.11"
            strokeWidth="1"
            width={leftPane.halfW * 2}
            x={-leftPane.halfW}
            y={-leftPane.halfH}
          />
        </g>

        {/* Right Client Optical Glass Pane: translucent sapphire volume + clear glass + single 2px prism edge */}
        <g transform={`translate(${Math.round(rightPane.cx + rightPane.wallShiftX)} ${Math.round(rightPane.cy + rightPane.wallShiftY)}) rotate(25.9)`}>
          <rect
            className="block dark:hidden"
            fill="url(#vetro-sapphire-wall-light)"
            height={rightPane.halfH * 2}
            rx={rightPane.cornerRadius}
            width={rightPane.halfW * 2}
            x={-rightPane.halfW}
            y={-rightPane.halfH}
          />
          <rect
            className="hidden dark:block"
            fill="url(#vetro-sapphire-wall-dark)"
            height={rightPane.halfH * 2}
            rx={rightPane.cornerRadius}
            width={rightPane.halfW * 2}
            x={-rightPane.halfW}
            y={-rightPane.halfH}
          />
        </g>
        <polygon className="block dark:hidden" fill="url(#vetro-sapphire-wall-light)" points={RIGHT_WALL.side} />
        <polygon className="hidden dark:block" fill="url(#vetro-sapphire-wall-dark)" points={RIGHT_WALL.side} />
        <polygon className="block dark:hidden" fill="url(#vetro-sapphire-wall-light)" points={RIGHT_WALL.foot} />
        <polygon className="hidden dark:block" fill="url(#vetro-sapphire-wall-dark)" points={RIGHT_WALL.foot} />

        <g transform={`translate(${Math.round(rightPane.cx)} ${Math.round(rightPane.cy)}) rotate(25.9)`}>
          <rect
            className="block dark:hidden"
            fill="url(#vetro-glass-face-light)"
            height={rightPane.halfH * 2}
            rx={rightPane.cornerRadius}
            stroke="#2658C0"
            strokeOpacity="0.20"
            strokeWidth="1"
            width={rightPane.halfW * 2}
            x={-rightPane.halfW}
            y={-rightPane.halfH}
          />
          <rect
            className="hidden dark:block"
            fill="url(#vetro-glass-face-dark)"
            height={rightPane.halfH * 2}
            rx={rightPane.cornerRadius}
            stroke="#BFE4FF"
            strokeOpacity="0.28"
            strokeWidth="1"
            width={rightPane.halfW * 2}
            x={-rightPane.halfW}
            y={-rightPane.halfH}
          />
          <line
            stroke="#4F8FFF"
            strokeOpacity="0.22"
            strokeWidth="2"
            x1={-rightPane.halfW + 28}
            x2={-rightPane.halfW + 28}
            y1={-rightPane.halfH + rightPane.cornerRadius}
            y2={rightPane.halfH - rightPane.cornerRadius}
          />
          <line
            stroke="url(#vetro-seam-prism)"
            strokeWidth="2.1"
            x1={-rightPane.halfW + 1}
            x2={-rightPane.halfW + 1}
            y1={-rightPane.halfH + rightPane.cornerRadius}
            y2={rightPane.halfH - rightPane.cornerRadius}
          />
        </g>
      </svg>

      {/* Mobile (< 768px) architectural V aperture framing the copy and closed approval phone */}
      <svg
        className="block size-full md:hidden"
        preserveAspectRatio="xMidYMin meet"
        viewBox="0 0 390 1240"
      >
        <defs>
          <linearGradient id="vetro-mobile-prism" x1="0%" x2="0%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#2F6FE4" />
            <stop offset="54%" stopColor="#BFE4FF" />
            <stop offset="100%" stopColor="#FFA95E" />
          </linearGradient>
          <linearGradient id="vetro-mobile-mac-light" x1="0%" x2="100%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#FAF8F4" />
            <stop offset="100%" stopColor="#E1DDD2" />
          </linearGradient>
          <linearGradient id="vetro-mobile-mac-dark" x1="0%" x2="100%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#252B39" />
            <stop offset="100%" stopColor="#0E1117" />
          </linearGradient>
          <linearGradient id="vetro-mobile-glass-light" x1="0%" x2="100%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#FFFFFF" stopOpacity="0.46" />
            <stop offset="100%" stopColor="#D6E8FC" stopOpacity="0.20" />
          </linearGradient>
          <linearGradient id="vetro-mobile-glass-dark" x1="0%" x2="100%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#BFE4FF" stopOpacity="0.16" />
            <stop offset="100%" stopColor="#0F1728" stopOpacity="0.52" />
          </linearGradient>
        </defs>

        {/* Subtle lower seam micro-grains around the phone on mobile */}
        <g className="fill-[#22262E] dark:fill-[#BFE4FF]">
          {MOBILE_GRAINS.map((g, idx) => (
            <circle cx={g.x} cy={g.y + 110} fillOpacity={g.o} key={idx} r={g.r} />
          ))}
        </g>

        {/* Upper subtle architectural corner tips framing the hero eyebrow without touching text */}
        <g transform="translate(-44 26) rotate(-25.9)">
          <rect
            className="block dark:hidden"
            fill="url(#vetro-mobile-mac-light)"
            height="140"
            rx="12"
            stroke="#18181C"
            strokeOpacity="0.09"
            strokeWidth="1"
            width="92"
            x="-46"
            y="-70"
          />
          <rect
            className="hidden dark:block"
            fill="url(#vetro-mobile-mac-dark)"
            height="140"
            rx="12"
            stroke="#FFFFFF"
            strokeOpacity="0.10"
            strokeWidth="1"
            width="92"
            x="-46"
            y="-70"
          />
        </g>
        <g transform="translate(434 26) rotate(25.9)">
          <rect
            className="fill-[#2F6FE4]/24 dark:fill-[#2F6FE4]/48"
            height="144"
            rx="14"
            width="94"
            x="-58"
            y="-66"
          />
          <rect
            className="block dark:hidden"
            fill="url(#vetro-mobile-glass-light)"
            height="144"
            rx="14"
            stroke="#2658C0"
            strokeOpacity="0.22"
            strokeWidth="1"
            width="94"
            x="-47"
            y="-72"
          />
          <rect
            className="hidden dark:block"
            fill="url(#vetro-mobile-glass-dark)"
            height="144"
            rx="14"
            stroke="#BFE4FF"
            strokeOpacity="0.28"
            strokeWidth="1"
            width="94"
            x="-47"
            y="-72"
          />
          <line stroke="url(#vetro-mobile-prism)" strokeWidth="2" x1="-46" x2="-46" y1="-58" y2="58" />
        </g>

        {/* Lower architectural monoliths cradling the closed approval phone on mobile */}
        <g transform="translate(-34 830) rotate(-25.9)">
          <rect
            className="block dark:hidden"
            fill="#CBC6B8"
            height="320"
            rx="16"
            width="110"
            x="-45"
            y="-152"
          />
          <rect
            className="hidden dark:block"
            fill="#121620"
            height="320"
            rx="16"
            width="110"
            x="-45"
            y="-152"
          />
          <rect
            className="block dark:hidden"
            fill="url(#vetro-mobile-mac-light)"
            height="320"
            rx="16"
            stroke="#18181C"
            strokeOpacity="0.10"
            strokeWidth="1"
            width="110"
            x="-55"
            y="-160"
          />
          <rect
            className="hidden dark:block"
            fill="url(#vetro-mobile-mac-dark)"
            height="320"
            rx="16"
            stroke="#FFFFFF"
            strokeOpacity="0.11"
            strokeWidth="1"
            width="110"
            x="-55"
            y="-160"
          />
        </g>

        <g transform="translate(424 836) rotate(25.9)">
          <rect
            className="fill-[#2F6FE4]/26 dark:fill-[#2F6FE4]/50"
            height="330"
            rx="18"
            width="114"
            x="-70"
            y="-156"
          />
          <rect
            className="block dark:hidden"
            fill="url(#vetro-mobile-glass-light)"
            height="330"
            rx="18"
            stroke="#2658C0"
            strokeOpacity="0.22"
            strokeWidth="1"
            width="114"
            x="-57"
            y="-165"
          />
          <rect
            className="hidden dark:block"
            fill="url(#vetro-mobile-glass-dark)"
            height="330"
            rx="18"
            stroke="#BFE4FF"
            strokeOpacity="0.28"
            strokeWidth="1"
            width="114"
            x="-57"
            y="-165"
          />
          <line stroke="url(#vetro-mobile-prism)" strokeWidth="2" x1="-56" x2="-56" y1="-148" y2="148" />
        </g>
      </svg>
    </div>
  );
}
