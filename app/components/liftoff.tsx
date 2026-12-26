import AppStoreBadge from "./app-store-badge"

/** The end of the page: a launch at dusk, seen from across the water. */
export default function Liftoff() {
  return (
    <section className="gutter relative overflow-hidden pb-[24rem] pt-20 md:pb-72 md:pt-40">
      <svg
        viewBox="0 0 1600 700"
        preserveAspectRatio="xMidYMax slice"
        className="absolute bottom-0 left-[calc(50%-570px)] h-96 w-[878px] max-w-none overflow-visible md:left-0 md:h-full md:w-full"
        aria-hidden="true"
      >
        <defs>
          <linearGradient id="streak" x1="0" y1="1" x2="0" y2="0">
            <stop offset="0" stopColor="#ff9a4a" />
            <stop offset="0.35" stopColor="#ffd98a" />
            <stop offset="1" stopColor="#fffbe8" />
          </linearGradient>
          <radialGradient id="glow">
            <stop offset="0" stopColor="#ffe2a8" stopOpacity="0.9" />
            <stop offset="0.3" stopColor="#ffb074" stopOpacity="0.4" />
            <stop offset="1" stopColor="#ffb074" stopOpacity="0" />
          </radialGradient>
          <linearGradient id="water" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0" stopColor="#b9705f" />
            <stop offset="1" stopColor="#2a2355" />
          </linearGradient>
        </defs>
        <circle cx="1010" cy="588" r="240" fill="url(#glow)" />
        <path d="M1008,590 C1008,400 1040,220 1190,70 C1050,226 1016,400 1012,590 Z" fill="url(#streak)" />
        <rect x="-1000" y="592" width="3600" height="108" fill="url(#water)" />
        <path d="M1002,598 L1018,598 L1026,700 L994,700 Z" fill="#ffd98a" opacity="0.5" />
        <path
          d="M-1000,598 L-1000,578 L0,578 C120,570 200,582 330,576 C470,570 560,584 700,580 C800,577 880,586 960,584 L960,556 L966,556 L966,584 L1060,584 C1180,578 1300,586 1420,574 C1500,568 1560,576 1600,570 L2600,570 L2600,598 Z"
          fill="#1b1640"
        />
      </svg>
      <div className="relative mx-auto max-w-6xl">
        <h2 className="section-title max-w-xl">Catch the next clear one</h2>
        <div className="mt-8">
          <AppStoreBadge />
        </div>
      </div>
    </section>
  )
}
