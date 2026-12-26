import Link from "next/link"

export default function Header() {
  return (
    <header className="gutter relative z-10 py-5">
      <div className="mx-auto flex max-w-6xl items-center justify-between">
        <Link href="/" className="flex items-center gap-3">
          <img src="/icon.png" alt="" width={36} height={36} />
          <span className="font-display text-lg font-semibold">Rocketry</span>
        </Link>
      </div>
    </header>
  )
}
