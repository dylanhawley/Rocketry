import { isReleased } from "@/lib/release"

export default function PrivacyPolicy() {
  return (
    <main className="legal">
      <h1>Privacy Policy</h1>
      <p>Last updated: December 26, 2026</p>

      <h2>The short version</h2>
      <p>
        There are no accounts, no ads, no analytics and no tracking, in the app or on this website.{" "}
        {isReleased("1.2.0")
          ? "If you turn on a reminder, our server keeps the little it needs to alert you when that launch changes. It does not know who you are."
          : "Rocketry does not collect any personal information."}
      </p>

      <h2>What stays on your device</h2>
      <p>
        Your settings, such as your Good to Watch limits, and a copy of the launch schedule are stored on your device.
        {isReleased("1.1.0") &&
          " So are the reminders you set, which your device schedules itself after you allow notifications."}{" "}
        Deleting the app deletes them.
      </p>
      <p>The app does not ask for your location. Forecasts and maps are for the launch sites.</p>

      {isReleased("1.2.0") && (
        <>
          <h2>What our server keeps for launch alerts</h2>
          <p>
            When you turn on a reminder, the app also asks our server to alert you if that launch changes. For this the
            server stores a notification token, which Apple issues so that alerts reach your device, the launches you
            have reminders for, what you were last told about them, and which alerts you chose. It is used only to send
            those alerts, through Apple&apos;s notification service.
          </p>
          <p>
            A launch is removed when you turn its reminder off, or about a week after it was due. The token is deleted
            with the last one. You can also turn all alerts off in the app under Settings, Launch Alerts, and nothing is
            kept. If you delete the app, the token is deleted when Apple reports that it no longer works, or with the
            last launch.
          </p>
        </>
      )}

      <h2>Services the app connects to</h2>
      <p>
        To show launches, the app requests data directly from the services below. Like any server on the internet, they
        can see your IP address and basic details of the request. Rocketry sends them nothing else about you, and their
        own privacy policies apply.
      </p>
      <ul>
        {isReleased("1.2.0") && (
          <li>
            Rocketry&apos;s own server provides launch schedules and mission details. Except for launch alerts, it keeps no record of who asked.{" "}
            <a href="https://www.cloudflare.com/privacypolicy/">Cloudflare</a> carries the connection to it.
          </li>
        )}
        <li>
          <a href="https://thespacedevs.com/">The Space Devs</a> provides launch schedules, mission details and images.
          {isReleased("1.2.0") && " The app asks it for schedules and details only when our server can't be reached."}
        </li>
        <li>
          <a href="https://www.apple.com/legal/privacy/">Apple</a> provides weather forecasts and maps for the launch
          sites.
        </li>
        <li>
          {isReleased("1.2.0")
            ? "YouTube and other video services stream a webcast when you choose to watch it."
            : "YouTube and other video services open when you choose to watch a webcast."}
        </li>
      </ul>

      <h2>This website</h2>
      <p>
        This website sets no cookies. It is hosted on GitHub Pages, and GitHub may log visitors&apos; IP addresses for
        security, as described in the{" "}
        <a href="https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement">
          GitHub Privacy Statement
        </a>
        .
      </p>

      <h2>If you email us</h2>
      <p>We use your address and message only to reply to you.</p>

      <h2>Changes and questions</h2>
      <p>
        If this policy changes, the new version is posted here with a new date. For questions, write to{" "}
        <a href="mailto:dylanthomashawley@gmail.com">dylanthomashawley@gmail.com</a>.
      </p>
    </main>
  )
}
