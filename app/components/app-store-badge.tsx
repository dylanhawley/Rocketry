import Image from "next/image"
import { APP_STORE_URL, MINIMUM_IOS } from "@/lib/release"

export default function AppStoreBadge() {
  return (
    <div className="flex flex-wrap items-center gap-x-5 gap-y-3">
      <a href={APP_STORE_URL} className="inline-block rounded-lg transition-opacity hover:opacity-85">
        <Image
          src="/Download_on_the_App_Store_Badge_US-UK_RGB_wht_092917.svg"
          alt="Download on the App Store"
          width={180}
          height={60}
        />
      </a>
      <p className="text-[15px] leading-snug text-white/85">
        Free for iPhone
        <br />
        iOS {MINIMUM_IOS} or later
      </p>
    </div>
  )
}
