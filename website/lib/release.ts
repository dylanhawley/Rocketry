/**
 * The version people get from the App Store today. The site only shows features
 * that are in it, so raise this once Apple has released a new version.
 */
export const APP_STORE_VERSION: string = "1.0.2"

export const APP_STORE_URL = "https://apps.apple.com/us/app/rocketry-live-launch-tracker/id6738462173"

/** Whether a feature that arrived in `version` is on the App Store. */
export function isReleased(version: string): boolean {
  return APP_STORE_VERSION.localeCompare(version, "en", { numeric: true }) >= 0
}

/** Version 1.1.0 raised the minimum from iOS 18 to iOS 26. */
export const MINIMUM_IOS = isReleased("1.1.0") ? 26 : 18
