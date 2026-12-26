import type { Metadata, Viewport } from "next";
import localFont from "next/font/local";
import "./globals.css";

const geistSans = localFont({
  src: "./fonts/GeistVF.woff",
  variable: "--font-geist-sans",
  weight: "100 900",
});
const archivo = localFont({
  src: "./fonts/Archivo.woff2",
  variable: "--font-archivo",
  weight: "100 900",
  declarations: [{ prop: "font-stretch", value: "62% 125%" }],
});

const description =
  "Rocketry checks the forecast for upcoming rocket launches and marks the ones worth watching. Free for iPhone.";

export const metadata: Metadata = {
  metadataBase: new URL("https://rocketry.app"),
  title: "Rocketry - Live Launch Tracker",
  description,
  openGraph: {
    title: "See which launches are worth watching",
    description,
    siteName: "Rocketry",
    type: "website",
  },
  twitter: { card: "summary_large_image" },
  other: {
    "apple-itunes-app": "app-id=6738462173",
  },
};

export const viewport: Viewport = { themeColor: "#080c2e", colorScheme: "dark" };

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en">
      <body
        className={`${geistSans.variable} ${archivo.variable} antialiased`}
      >
        {children}
      </body>
    </html>
  );
}
