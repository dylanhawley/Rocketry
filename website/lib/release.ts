/**
 * The version people get from the App Store today. The site only shows features
 * that are in it, or marks them as coming soon, so raise this once Apple has released a new version.
 */
export const APP_STORE_VERSION: string = "1.2.0"

export const APP_STORE_URL = "https://apps.apple.com/us/app/rocketry-live-launch-tracker/id6738462173"

/**
 * The version that the privacy policy describes. It can be ahead of the App Store: the policy has to cover
 * a version as soon as it is sent to Apple for review.
 */
export const PRIVACY_VERSION: string = "1.3.0"

/** Whether a feature that arrived in `version` is on the App Store. */
export function isReleased(version: string): boolean {
  return isAtLeast(APP_STORE_VERSION, version)
}

/** Whether the privacy policy covers what arrived in `version`. */
export function isInPrivacyPolicy(version: string): boolean {
  return isAtLeast(PRIVACY_VERSION, version)
}

function isAtLeast(current: string, version: string): boolean {
  return current.localeCompare(version, "en", { numeric: true }) >= 0
}
