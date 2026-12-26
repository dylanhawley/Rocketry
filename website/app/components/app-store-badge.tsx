import Image from "next/image"
import { APP_STORE_URL } from "@/lib/release"

export default function AppStoreBadge() {
  return (
    <a href={APP_STORE_URL} className="inline-block rounded-lg transition-opacity hover:opacity-85">
      <Image
        src="/Download_on_the_App_Store_Badge_US-UK_RGB_wht_092917.svg"
        alt="Download on the App Store"
        width={180}
        height={60}
      />
    </a>
  )
}
