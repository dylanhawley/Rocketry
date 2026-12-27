import { isInPrivacyPolicy } from "@/lib/release"

export default function PrivacyPolicy() {
  return (
    <main className="legal">
      <h1>Privacy Policy</h1>
      <p>Last updated: December 27, 2026</p>

      <h2>The short version</h2>
      <p>
        There are no accounts, no ads, no analytics and no tracking, in the app or on this website.{" "}
        {isInPrivacyPolicy("1.2.0")
          ? "If you turn on a reminder, our server keeps the little it needs to alert you when that launch changes. It does not know who you are, unless you send feedback with your email address."
          : "Rocketry does not collect any personal information."}
      </p>

      <h2>What stays on your device</h2>
      <p>
        Your settings, such as your Good to Watch limits, and a copy of the launch schedule are stored on your device.
        {isInPrivacyPolicy("1.1.0") &&
          " So are the reminders you set, which your device schedules itself after you allow notifications."}{" "}
        Deleting the app deletes them.
      </p>
      {isInPrivacyPolicy("1.2.0") ? (
        <p>
          The app asks for your approximate location only if you choose launches &quot;Near You&quot;. If you also want
          alerts about launches near you when you travel, you can allow location Always. Your device then notices when
          you move to another area, even while the app is closed. Your device uses your location to work out which
          launches you could see, and keeps it until you choose something else. It is not sent to our server. Apple
          receives it to provide the forecast where you are.
        </p>
      ) : (
        <p>The app does not ask for your location. Forecasts and maps are for the launch sites.</p>
      )}
      {isInPrivacyPolicy("1.3.0") && (
        <p>
          If you look for a launch&apos;s path in the sky, the app asks to use the camera, your location and, while that
          screen is open, your exact location. They let it draw the path over what the camera sees and point at the
          launch pad. The camera picture is not recorded, and neither the picture nor your exact location is stored or
          sent anywhere.
        </p>
      )}

      {isInPrivacyPolicy("1.2.0") && (
        <>
          <h2>What our server keeps for launch alerts</h2>
          <p>
            When a launch has a reminder, because you turned it on or chose reminders for every launch in an area, the
            app also asks our server to alert you if that launch changes. For this the
            server stores a notification token, which Apple issues so that alerts reach your device, the launches you
            have reminders for, what you were last told about them, and which alerts you chose. It is used only to send
            those alerts, through Apple&apos;s notification service. If you chose reminders for launches near you, the
            list of launches can suggest what part of the world you are in, but the server is not told that you chose
            this or where you are.
          </p>
          <p>
            A launch is removed when you turn its reminder off, or about a week after it was due. The token is deleted
            with the last one. You can also turn all alerts off in the app under Settings, Launch Alerts, and nothing is
            kept. If you delete the app, the token is deleted when Apple reports that it no longer works, or with the
            last launch.
          </p>
        </>
      )}

      {isInPrivacyPolicy("1.2.0") && (
        <>
          <h2>If you send feedback</h2>
          <p>
            When you send feedback from the app, our server receives your message, your email address if you give one,
            and your app version, iOS version and device model unless you leave them out. It emails them to
            Rocketry&apos;s developer, through Google&apos;s Gmail, and then deletes them. They are used only to improve
            Rocketry and to reply to you. To prevent abuse, the server also remembers your IP address for about a day,
            in memory only.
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
        {isInPrivacyPolicy("1.2.0") && (
          <li>
            Rocketry&apos;s own server provides launch schedules and mission details. Except for launch alerts and feedback, it keeps no record of who asked.{" "}
            <a href="https://www.cloudflare.com/privacypolicy/">Cloudflare</a> carries the connection to it.
          </li>
        )}
        <li>
          <a href="https://thespacedevs.com/">The Space Devs</a> provides launch schedules, mission details and images.
          {isInPrivacyPolicy("1.2.0") && " The app asks it for schedules and details only when our server can't be reached."}
        </li>
        <li>
          <a href="https://www.apple.com/legal/privacy/">Apple</a> provides weather forecasts and maps for the launch
          sites{isInPrivacyPolicy("1.2.0") && ", and the forecast where you are if you choose launches near you"}.
        </li>
        <li>
          {isInPrivacyPolicy("1.2.0")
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
