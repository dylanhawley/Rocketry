"use client"

import { useState } from "react"
import { Eye } from "lucide-react"
import { defaultLimits, misses, type Forecast, type Limits } from "@/lib/viewing"

type Sample = { rocket: string; site: string; time: string; sky: string; forecast: Forecast }

const samples: Sample[] = [
  {
    rocket: "Falcon 9",
    site: "Cape Canaveral SFS, FL",
    time: "9:28 PM",
    sky: "sky-night",
    forecast: { cloudCover: 8, visibility: 16, precipitation: 0 },
  },
  {
    rocket: "New Glenn",
    site: "Cape Canaveral SFS, FL",
    time: "5:21 PM",
    sky: "sky-sunset",
    forecast: { cloudCover: 38, visibility: 15, precipitation: 2 },
  },
  {
    rocket: "Electron",
    site: "Wallops Island, VA",
    time: "11:05 AM",
    sky: "sky-day",
    forecast: { cloudCover: 14, visibility: 10, precipitation: 0 },
  },
  {
    rocket: "Vulcan",
    site: "Vandenberg SFB, CA",
    time: "2:40 PM",
    sky: "sky-rain",
    forecast: { cloudCover: 92, visibility: 4, precipitation: 70 },
  },
]

const controls: { key: keyof Limits; label: string; max: number; unit: string }[] = [
  { key: "cloudCover", label: "Maximum cloud cover", max: 100, unit: "%" },
  { key: "visibility", label: "Minimum visibility", max: 25, unit: " mi" },
  { key: "precipitation", label: "Maximum chance of precipitation", max: 100, unit: "%" },
]

const listFormat = new Intl.ListFormat("en")

export default function GoodToWatch() {
  const [limits, setLimits] = useState(defaultLimits)
  const goodCount = samples.filter((sample) => misses(sample.forecast, limits).length === 0).length
  const isDefault = controls.every(({ key }) => limits[key] === defaultLimits[key])

  return (
    <section className="gutter relative py-24 md:py-32">
      <div className="mx-auto grid max-w-6xl gap-6 md:grid-cols-2 md:gap-16">
        <div>
          <h2 className="section-title">You decide what good looks like</h2>
          <p className="section-text">
            Set your limits for clouds, visibility and rain. When a launch&apos;s forecast meets all three, Rocketry
            puts an eye on it. Try it here, starting from the app&apos;s own defaults.
          </p>
          <div className="mt-10 space-y-7">
            {controls.map(({ key, label, max, unit }) => (
              <div key={key}>
                <div className="flex items-baseline justify-between gap-4">
                  <label htmlFor={key}>{label}</label>
                  <output htmlFor={key} className="font-display text-xl font-semibold tabular-nums">
                    {limits[key]}
                    {unit}
                  </output>
                </div>
                <input
                  id={key}
                  type="range"
                  min={0}
                  max={max}
                  value={limits[key]}
                  aria-valuetext={`${limits[key]}${unit}`}
                  style={{ "--fill": `${(limits[key] / max) * 100}%` } as React.CSSProperties}
                  onChange={(event) => setLimits({ ...limits, [key]: Number(event.target.value) })}
                />
              </div>
            ))}
          </div>
          <button
            type="button"
            className="mt-6 min-h-11 text-haze underline underline-offset-4 hover:text-white disabled:invisible"
            disabled={isDefault}
            onClick={() => setLimits(defaultLimits)}
          >
            Reset to defaults
          </button>
        </div>

        <div>
          <ul className="space-y-2.5">
            {samples.map(({ rocket, site, time, sky, forecast }) => {
              const reasons = misses(forecast, limits)
              const isGood = reasons.length === 0
              return (
                <li key={rocket} className={`launch-card ${sky}`}>
                  <div className="flex items-start justify-between gap-4">
                    <div>
                      <h3 className="text-lg font-semibold leading-snug">{rocket}</h3>
                      <p className="text-[15px] text-white/85">{site}</p>
                    </div>
                    {isGood ? (
                      <span className="flex shrink-0 items-center gap-1.5 rounded-full bg-white px-3 py-1 text-sm font-semibold text-night">
                        <Eye className="h-4 w-4" aria-hidden="true" />
                        Good to watch
                      </span>
                    ) : (
                      <span className="py-1 text-right text-sm font-medium">Too {listFormat.format(reasons)}</span>
                    )}
                  </div>
                  <div className="flex items-end justify-between gap-4 text-[15px] tabular-nums">
                    <span className="text-white/90">
                      {forecast.cloudCover}% cloud, {forecast.visibility} mi, {forecast.precipitation}% rain
                    </span>
                    <span className="whitespace-nowrap font-medium">{time}</span>
                  </div>
                </li>
              )
            })}
          </ul>
          <p className="mt-4 text-[15px] text-haze">
            <span aria-live="polite">
              {goodCount} of {samples.length} good to watch.
            </span>{" "}
            These are sample launches and forecasts.
          </p>
        </div>
      </div>
    </section>
  )
}
