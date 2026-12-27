# Rocketry website

The website for the Rocketry iOS app, at [rocketry.app](https://rocketry.app).

It is a [Next.js](https://nextjs.org) site exported as static files. Every push to `main` that changes this folder publishes it to GitHub Pages, through `.github/workflows/website.yml`.

## Working on it

```bash
npm ci
npm run dev    # http://localhost:3000
npm run lint
npm run build  # writes the site to out/
```

## When a new version of the app is released

1. Raise `APP_STORE_VERSION` in `lib/release.ts`. The site only shows features that are on the App Store or marks them "Coming soon", so this reveals the new ones and removes the mark. The privacy policy has its own `PRIVACY_VERSION`: raise that earlier, before the version goes to Apple for review.
2. Replace the pictures in `public/screens/` with screenshots of the new version.

`app/icon.png`, `app/apple-icon.png` and `app/favicon.ico` are rendered from `Design/AppIcon.svg`. `public/Rocketry-Screenshot-Group-All.webp` is shown in the repository's main README.
