# Quill Website

Static public website for Quill and Google OAuth production verification.

## Files

- `index.html`, `ko/index.html` - the home page in English and Korean. Change both together.
- `privacy/`, `terms/`, `support/` and the same three under `ko/` - the documents. The English ones are the addresses registered with Google and the app stores: never move them. Change the Korean one with the English one.
- `assets/app.js` - the sample Quill. It copies the app's own steps (record, transcribe, clean up, then a summary when asked) over invented notes, which are in the `quill-data` block of each home page. It uses no microphone, and saves or sends nothing. Its sizes and colors are the app's design tokens: when the app's note window changes, compare them again with the `Quill Shots` scenes in `AGENTS.md`.
- `assets/devices.js` - the computer, tablet, phone, and watch switch, each in its real proportions.
- `assets/wave.js` - the waveform behind the first screen, made from invented speech levels.
- `assets/more.js` - the scenes further down, worked by hand.
- `assets/scroll.js` - stops each scene in the window and plays it with scrolling. A scene too tall for the window doesn't stop, and nothing moves with Reduce Motion.
- `assets/theme.js` - light and dark. The choice stays in the browser.
- `assets/site.css` - all styles.
- `assets/quill-app-icon.png`, `assets/icon-180.png` - the app icon, large and small.
- `assets/app-store-*.svg` - Apple's official App Store badges. Don't redraw them, and don't use the Apple logo on other buttons.
- `assets/og-*.png` - the pictures shown when a link is shared.
- `assets/demo.gif` - an older product demo, kept because its address is public.
- `llms.txt` - concise project summary for AI agents and answer engines.
- `robots.txt` - crawler policy and sitemap pointer.
- `sitemap.xml` - sitemap for `https://quill.vicals.com/`.

## Keep addresses

Every address and `id` already public must keep working, `/#features`, `/#calendar`, and `/privacy/#iphone` included.

## Releasing Windows or Android

Both home pages show them as coming later. When one is out, replace its "coming later" in the download list and its message at the top with the link (the official Google Play badge for Android), and update `llms.txt`, the JSON-LD, and the support page.

## Deploy

Serve this directory as the web root for `https://quill.vicals.com/`.

Recommended Cloudflare Pages settings:

- Build command: none
- Build output directory: `website`
- Custom domain: `quill.vicals.com`

## Google OAuth consent URLs

Use these URLs after deployment:

- App homepage: `https://quill.vicals.com/`
- Privacy policy: `https://quill.vicals.com/privacy/`
- Terms of service: `https://quill.vicals.com/terms/`
- Support page: `https://quill.vicals.com/support/`
- Authorized domain: `vicals.com`

Keep OAuth client secrets, deployment credentials, and environment-specific secret values out of source control.
