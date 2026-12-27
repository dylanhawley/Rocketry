import Image from "next/image"
import { isReleased } from "@/lib/release"

const allFeatures = [
  {
    since: "1.2.0",
    title: "Follow a launch live",
    description: "Play the webcast in the app, with the countdown and flight plan from fueling to landing beside it.",
  },
  {
    since: "1.2.0",
    title: "Build your own alerts",
    description:
      "Choose by rocket, booster return, place, or what is good to watch near you. Rocketry tells you 30 minutes before liftoff, and when the time changes.",
  },
  {
    since: "1.1.0",
    until: "1.2.0",
    title: "Get a reminder",
    description:
      "Pick a launch and get a notification 30 minutes before liftoff. If the launch time moves, so does the reminder.",
  },
  {
    since: "1.0.0",
    until: "1.2.0",
    title: "Open the webcast",
    description: "When a launch has a video stream, it is one tap away on the launch's page.",
  },
  {
    since: "1.0.0",
    title: "Read up on the mission",
    description: "Every launch has its rocket, orbit, status and a short summary of what it is carrying.",
  },
  {
    since: "1.2.0",
    title: "Find any launch",
    description: "Show launches by place, search for one, or scroll down for past ones.",
  },
  {
    since: "1.0.0",
    until: "1.2.0",
    title: "Search and look back",
    description: "Find launches by searching, and scroll down for past ones.",
  },
]

const features = allFeatures.filter(({ since, until }) => isReleased(since) && !(until && isReleased(until)))

export default function Features() {
  return (
    <section className="gutter relative pb-24 md:pb-32">
      <div className="mx-auto max-w-6xl">
        <div className="grid items-center gap-10 md:grid-cols-2 md:gap-16">
          <div>
            <h2 className="section-title">Find out how far you can see</h2>
            <p className="section-text">
              The map draws the forecast visibility as a circle around the launch pad. If your favorite beach is inside
              it, haze shouldn&apos;t get in the way.
            </p>
            <div className="mt-12 flex items-center gap-6">
              <Image
                src="/screens/widget.webp"
                alt="Rocketry's Home Screen widget, counting down one hour to Starlink Group 15-21."
                width={399}
                height={399}

                className="w-36 shrink-0 rounded-[22%] sm:w-44"
              />
              <div>
                <h3 className="text-xl font-semibold">Next launch at a glance</h3>
                <p className="mt-2 leading-relaxed text-haze">
                  {isReleased("1.1.0")
                    ? "Widgets for your Home Screen and Lock Screen count down to it."
                    : "The Home Screen widget counts down to it."}
                </p>
              </div>
            </div>
          </div>
          <Image
            src="/screens/visibility-map.webp"
            alt="A map of Cape Canaveral with a 20 mile circle around Space Launch Complex 40, reaching past Titusville and Cocoa Beach."
            width={918}
            height={1084}

            className="w-full rounded-3xl"
          />
        </div>

        <dl className="mt-20 grid gap-x-12 gap-y-10 sm:grid-cols-2 md:mt-28 md:auto-cols-fr md:grid-flow-col md:grid-cols-none">
          {features.map(({ title, description }) => (
            <div key={title}>
              <dt className="text-xl font-semibold">{title}</dt>
              <dd className="mt-2 leading-relaxed text-haze">{description}</dd>
            </div>
          ))}
        </dl>
      </div>
    </section>
  )
}
