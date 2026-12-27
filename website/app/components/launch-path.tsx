"use client"

import Image from "next/image"
import { useEffect, useState } from "react"
import { Pause, Play } from "lucide-react"
import { boosterReturn, climb, HORIZON, LANDING, pointAt, SEPARATION, type FlightPoint } from "@/lib/flight-path"
import { isReleased } from "@/lib/release"

/** How many seconds of the flight pass in one second of the preview. */
const PREVIEW_SPEED = 40

const line = (points: FlightPoint[]) => points.map(([, x, y], index) => `${index ? "L" : "M"}${x},${y}`).join(" ")
const clock = (time: number) => `T+${Math.floor(time / 60)}:${String(Math.floor(time % 60)).padStart(2, "0")}`

const [, padX, padY] = climb[0]
const [, labelX, labelY] = pointAt(boosterReturn, 385)

/** Marks what App Store visitors can't get yet. */
function ComingSoon() {
  if (isReleased("1.3.0")) return null
  return (
    <p className="mb-5 w-fit rounded-full bg-white px-3 py-1 text-sm font-semibold text-night">Coming soon</p>
  )
}

export default function LaunchPath() {
  const [time, setTime] = useState(75)
  const [isPlaying, setIsPlaying] = useState(false)

  useEffect(() => {
    if (!isPlaying) return
    let last = performance.now()
    let frame = requestAnimationFrame(function step(now) {
      const passed = ((now - last) / 1000) * PREVIEW_SPEED
      last = now
      setTime((time) => Math.min(time + passed, LANDING))
      frame = requestAnimationFrame(step)
    })
    return () => cancelAnimationFrame(frame)
  }, [isPlaying])

  useEffect(() => {
    if (time >= LANDING) setIsPlaying(false)
  }, [time])

  const [, rocketX, rocketY, miles] = pointAt(climb, time)
  const [, boosterX, boosterY] = pointAt(boosterReturn, time)
  const flown = line([...climb.filter((point) => point[0] < time), pointAt(climb, time)])
  const progress =
    time >= LANDING ? "Booster lands" : `${miles < 10 ? miles.toFixed(1) : Math.round(miles)} miles up`

  return (
    <section className="gutter relative pb-24 md:pb-32">
      <div className="mx-auto max-w-6xl">
        <div className="grid items-center gap-10 md:grid-cols-2 md:gap-16">
          <div>
            <ComingSoon />
            <h2 className="section-title">See where the rocket will fly</h2>
            <p className="section-text">
              Before liftoff, hold up your iPhone and Rocketry draws the rocket&apos;s path across the sky in front of
              you. If you face the wrong way, an arrow turns you toward the pad.
            </p>
            <p className="section-text">
              When the booster flies back to land, you see its way down too. Play this sample flight to watch both.
            </p>
          </div>

          <figure>
            <div className="overflow-hidden rounded-3xl">
              <svg
                viewBox="0 0 800 900"
                className="path-sky block w-full"
                role="img"
                aria-label="The sky over Cape Canaveral at dusk, seen across the water. A glowing line climbs from launch pad 40 up and to the left. A dotted green line shows the booster coming back down to land."
              >
                <defs>
                  <linearGradient id="path-water" x1="0" y1="0" x2="0" y2="1">
                    <stop offset="0" stopColor="#8d6286" />
                    <stop offset="1" stopColor="#2a2a63" />
                  </linearGradient>
                  <radialGradient id="path-flame">
                    <stop offset="0" stopColor="#fff6dc" />
                    <stop offset="0.25" stopColor="#ffc978" stopOpacity="0.8" />
                    <stop offset="1" stopColor="#ff9a4a" stopOpacity="0" />
                  </radialGradient>
                  <filter id="path-blur" x="-20%" y="-20%" width="140%" height="140%">
                    <feGaussianBlur stdDeviation="9" />
                  </filter>
                </defs>

                <rect y={HORIZON} width="800" height={900 - HORIZON} fill="url(#path-water)" />
                <path
                  d={`M0,${HORIZON + 3} V${HORIZON - 7} C90,${HORIZON - 12} 160,${HORIZON - 5} 260,${HORIZON - 9} C380,${HORIZON - 13} 480,${HORIZON - 5} 600,${HORIZON - 9} C680,${HORIZON - 12} 740,${HORIZON - 6} 800,${HORIZON - 9} V${HORIZON + 3} Z`}
                  fill="#1b1640"
                />

                <g fill="none" strokeLinecap="round" strokeLinejoin="round">
                  <path d={line(climb)} stroke="#ffd98a" strokeOpacity="0.45" strokeWidth="4" />
                  <path d={flown} stroke="#ff9a4a" strokeWidth="20" filter="url(#path-blur)" />
                  <path d={flown} stroke="#fff1cf" strokeWidth="6" />
                  <path d={line(boosterReturn)} stroke="#5ff0c0" strokeWidth="6" strokeDasharray="0 15" />
                  <ellipse cx={padX} cy={padY} rx="38" ry="9" stroke="#ffb45e" strokeWidth="2.5" />
                  <ellipse cx={padX} cy={padY} rx="19" ry="4.5" stroke="#ffd98a" strokeWidth="2.5" />
                </g>

                {[60, 120].map((mark) => {
                  const [, x, y] = pointAt(climb, mark)
                  return (
                    <g key={mark}>
                      <circle cx={x} cy={y} r="7" fill="#fff" />
                      <text x={x - 20} y={y + 24} textAnchor="end" className="path-label">
                        {mark / 60} min
                      </text>
                    </g>
                  )
                })}
                <text x={labelX - 26} y={labelY} textAnchor="end" className="path-label" fill="#5ff0c0">
                  Booster returns
                </text>
                <text x={782} y={padY + 46} textAnchor="end" className="path-label">
                  Launch pad 40
                </text>

                {time < LANDING && <circle cx={rocketX} cy={rocketY} r="42" fill="url(#path-flame)" />}
                {time >= SEPARATION && (
                  <circle cx={boosterX} cy={boosterY} r="12" fill="#5ff0c0" stroke="#fff" strokeWidth="4" />
                )}
              </svg>
            </div>
            <div className="mt-4 flex items-center gap-4">
              <button
                type="button"
                className="grid h-12 w-12 shrink-0 place-items-center rounded-full bg-white text-night transition-opacity hover:opacity-85"
                aria-label={isPlaying ? "Pause the flight" : "Play the flight"}
                onClick={() => {
                  if (time >= LANDING) setTime(0)
                  setIsPlaying(!isPlaying)
                }}
              >
                {isPlaying ? (
                  <Pause className="h-5 w-5 fill-current" aria-hidden="true" />
                ) : (
                  <Play className="ml-0.5 h-5 w-5 fill-current" aria-hidden="true" />
                )}
              </button>
              <div className="min-w-0 flex-1">
                <div className="flex items-baseline justify-between gap-4 tabular-nums">
                  <label htmlFor="flight-time">{progress}</label>
                  <span className="font-display text-xl font-semibold">{clock(time)}</span>
                </div>
                <input
                  id="flight-time"
                  type="range"
                  min={0}
                  max={LANDING}
                  value={Math.round(time)}
                  aria-label="Time since liftoff"
                  aria-valuetext={`${clock(time)}, ${progress}`}
                  style={{ "--fill": `${(time / LANDING) * 100}%` } as React.CSSProperties}
                  onChange={(event) => {
                    setIsPlaying(false)
                    setTime(Number(event.target.value))
                  }}
                />
              </div>
            </div>
            <figcaption className="text-[15px] text-haze">
              A drawing of a Space Station flight, seen from Titusville. Paths are estimates and can be a few degrees
              off.
            </figcaption>
          </figure>
        </div>

        <div className="mt-20 grid items-center gap-10 md:mt-28 md:grid-cols-2 md:gap-16">
          <div className="grid grid-cols-[1.25fr_1fr] items-center gap-4 sm:gap-6">
            <Image
              src="/screens/where-to-watch.webp"
              alt="Rocketry's list of places to watch a launch: The Gantry at LC-39, Banana Creek and the SR 528 Causeway, each with its distance from the pad, its price and a drawing of the launch from there."
              width={588}
              height={772}
              className="w-full rounded-2xl"
            />
            <Image
              src="/screens/spot-view.webp"
              alt="The page for the SR 528 Causeway, with a drawing of the launch at dusk as one long streak of light over the water. Look north, 12 miles from the pad."
              width={644}
              height={1342}
              className="w-full rounded-2xl sm:rounded-3xl"
            />
          </div>
          <div className="order-first md:order-none">
            <ComingSoon />
            <h2 className="section-title">Pick your spot in Florida</h2>
            <p className="section-text">
              For launches from Cape Canaveral and Kennedy Space Center, Rocketry suggests beaches, parks and piers to
              watch from, with what they cost and how far they are from the pad.
            </p>
            <p className="section-text">
              Each one has a drawing of how that launch could look from there, by day, at dusk or at night.
            </p>
          </div>
        </div>
      </div>
    </section>
  )
}
