import Link from "next/link"

const linkClass = "inline-flex min-h-11 items-center underline-offset-4 hover:text-white hover:underline"

export default function Footer() {
  return (
    <footer className="gutter relative bg-night py-10 text-[15px] text-haze">
      <div className="mx-auto flex max-w-6xl flex-col gap-6 md:flex-row md:items-end md:justify-between">
        <div>
          <nav className="flex flex-wrap gap-x-7" aria-label="Footer">
            <Link href="/privacy" className={linkClass}>
              Privacy Policy
            </Link>
            <Link href="/terms" className={linkClass}>
              Terms of Service
            </Link>
            <a href="mailto:dylanthomashawley@gmail.com" className={linkClass}>
              Email
            </a>
            <a href="https://twitter.com/rocketryapp" className={linkClass}>
              Twitter
            </a>
          </nav>
          <p className="mt-2">&copy; {new Date().getFullYear()} Rocketry</p>
        </div>
        <p className="md:text-right">
          Launch data from{" "}
          <a href="https://thespacedevs.com/" className="underline underline-offset-4 hover:text-white">
            The Space Devs
          </a>
          . Forecasts in the app from Apple Weather.
        </p>
      </div>
    </footer>
  )
}
