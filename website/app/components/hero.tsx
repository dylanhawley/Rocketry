import Image from "next/image"
import AppStoreBadge from "./app-store-badge"
import StarTrails from "./star-trails"

export default function Hero() {
  return (
    <section className="gutter relative">
      <div className="hero-sky absolute inset-x-0 -top-24 bottom-0 overflow-hidden" aria-hidden="true">
        <StarTrails className="hero-trails" />
      </div>
      <div className="relative mx-auto grid max-w-6xl items-center gap-12 pt-10 md:grid-cols-[1.15fr_1fr] md:gap-8 md:pt-6">
        <div className="md:pb-20">
          <h1 className="font-display text-[clamp(2.6rem,6.2vw,4.6rem)] font-semibold leading-[1.02] tracking-[-0.025em] text-balance">
            See which launches are worth watching
          </h1>
          <p className="mb-9 mt-6 max-w-[34rem] text-lg leading-relaxed text-haze sm:text-xl sm:leading-relaxed">
            Rocketry checks the forecast at the launch pad for upcoming launches and marks the ones with clear skies, so
            you know when to bring the camera.
          </p>
          <AppStoreBadge />
        </div>
        <div className="hero-phone mx-auto w-full max-w-[380px]">
          <Image
            src="/screens/launch-list.webp"
            alt="Rocketry's list of upcoming launches. Each launch shows the sky forecast for its time, and an eye marks the ones that are good to watch."
            width={760}
            height={1498}
            priority
          />
        </div>
      </div>
    </section>
  )
}
