const CENTER = 1000

/** A small seeded generator, so the server and the browser draw the same sky. */
function random(seed: number) {
  return () => {
    seed = (seed * 16807) % 2147483647
    return seed / 2147483647
  }
}

function trails() {
  const next = random(62)
  const colors = ["#ffffff", "#ffffff", "#ffffff", "#a9bcff", "#ffdcb8"]
  return Array.from({ length: 150 }, (_, index) => {
    const radius = 60 + index * 6.2 + next() * 5
    const start = next() * Math.PI * 2
    const sweep = 0.55 + next() * 0.3
    const point = (angle: number) =>
      `${(CENTER + radius * Math.cos(angle)).toFixed(1)},${(CENTER + radius * Math.sin(angle)).toFixed(1)}`
    return {
      d: `M${point(start)} A${radius.toFixed(1)},${radius.toFixed(1)} 0 0 1 ${point(start + sweep)}`,
      color: colors[Math.floor(next() * colors.length)],
      width: (0.8 + next() * 2.2).toFixed(1),
      opacity: (0.25 + next() * 0.6).toFixed(2),
    }
  })
}

/** Stars turning around the pole in a long exposure, like the app icon. */
export default function StarTrails({ className }: { className?: string }) {
  return (
    <svg viewBox="0 0 2000 2000" className={className} fill="none" strokeLinecap="round" aria-hidden="true">
      {trails().map((trail) => (
        <path
          key={trail.d}
          className="star-trail"
          d={trail.d}
          pathLength={1}
          stroke={trail.color}
          strokeWidth={trail.width}
          opacity={trail.opacity}
        />
      ))}
    </svg>
  )
}
