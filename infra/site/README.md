# Zafe site

The static site at `zafe.cash`, built with [Astro](https://astro.build). Design system:
`DESIGN.md`; audience and claims: `PRODUCT.md`; history and research: `docs/site.md`;
SEO: `docs/seo.md`.

## Pages

| Path | Source | Notes |
|---|---|---|
| `/` | `pages/index.astro` | One script: `public/assets/js/loops.js` (pause buttons, pauses loops off screen) |
| `/download`, `/support`, `/privacy`, `/code-signing` | `pages/<name>.astro` | No script; `/code-signing` is the policy SignPath requires (goes live with the desktop release) |
| `/desktop/<net>/` | copied by `build.sh` from the newest published desktop release (`ZAFE_DESKTOP_RELEASES`) | `latest.json` + `.sig` and the apt repository's metadata; its `.deb` files redirect to GitHub (`_redirects`) |
| `/docs`, `/docs/<slug>` | `pages/docs/`, `docs/pages.ts` | No script; `/docs` is also the docs menu on phones |
| `/showcase` | `pages/showcase.astro` | The 3D story: `scripts/story.js` → `world.js`, `ui.js`, bundled as same-origin modules |
| `/invite` | `pages/invite.astro` (`components/InvitePage.astro`) | Invite page, noindex; loads `public/assets/invite.js` as is |
| `/move-server` | `pages/move-server.astro` (`components/MoveLinkPage.astro`), `pages/move-server-testnet.astro` on `testnet.zafe.cash` | A server move's link, noindex; loads `public/assets/move-server.js` as is |
| `/join` | `pages/join.astro` | The old app's invites: says so, noindex |
| `/invite` on `testnet.zafe.cash` | `pages/invite-testnet.astro` | Same page for the testnet app; the host picks it (`worker/index.js`) |
| `/waitlist`, `/waitlist-error` | `pages/<name>.astro` | Where the iPhone waitlist form lands; noindex |
| `/relay` | `pages/relay.astro` | The app's old "Run your own relay" link (builds from `relay-client` before `8b103b9`, none released): hosts redirect it permanently to `/docs/run-a-server`; the page is the fallback for hosts that can't |
| 404 | `pages/404.astro` | noindex |

Every page shares `components/Nav.astro`: Docs and Security left of the mark, Support and
Get Zafe right of it; on phones only Docs and Get Zafe stay. `/showcase` uses its light
variant (a way home, the mark, Get Zafe).

Nothing is inlined except the JSON-LD block: `build.sh` fails if a page has an inline
script, inline style or event handler, because the CSP allows only files from the site's
own origin. The pages' claims must match what the app does today (`docs/tracker.md`), and
their phone screens are the app's own renders (`assets.py`).

## Invite links

`https://<host>/invite#<invite>`:

- **Zafe installed:** the link opens the app on its Join screen (Android App Links, iOS
  Universal Links). The browser never loads the page.
- **Not installed:** `/invite` names the app the invite is for, links to its download, and offers
  "Open in Zafe 2" (`cash.zafe.app://invite?invite=…`) and "Copy invite" for after the install.

The invite sits in the URL **fragment**, so the web server and any CDN never receive it.
The page reads it in the browser, moves it to tab-scoped `sessionStorage` and removes it
from the address bar (and so from browser history). The page loads nothing from other
origins, and the CSP forbids it. Whoever controls this host's pages can read invites:
deploy it only on a domain you control, and only then build the app with
`ZAFE_LINK_HOST`.

`https://<host>/move-server#<code>` works the same way for a server move: the app opens on "Move to …?", and
without the app claiming it the page offers the scheme (`cash.zafe.app://move-server#…`) and "Copy link", to
paste under Settings › Server › I have a move link. The code names the vault and the new server; it carries no key.

`/join` and `/move` belong to the **old app** (`xyz.zafe.zafe`), which claims them on phones for good. Without it,
`/join` says the invite is for the old app and what to do, and `/move` redirects to the docs. Never give the new
app a path the old one claims: Android then opens whichever was installed last.

## Layout

```
src/
  pages/                   one .astro per page (table above); docs/ holds the docs pages
  pages/sitemap.xml.ts     sitemap, robots.txt and security.txt, built from `site` in
  pages/robots.txt.ts        astro.config.mjs (docs pages come from docs/pages.ts)
  pages/.well-known/security.txt.ts
  docs/pages.ts            every docs page by section: sidebar, /docs index, breadcrumbs,
                             Related, sitemap (add a page here and in pages/docs/)
  docs/troubleshooting.ts  the troubleshooting page's problems (anchors)
  layouts/Base.astro       <head>: CSP meta, SEO and social tags, JSON-LD, icons, fonts,
                             stylesheet (docs/seo.md)
  layouts/Doc.astro        a docs page: sidebar, breadcrumb, H1, Related, "Checked with" line
  components/              Nav, Footer, Mark, Icon (Patina icons), BrandIcon, PlayButton,
                             IphoneButton, Waitlist, Loop, JoinPage, DocsSidebar, Shot
  scripts/                 /showcase only (world.js, story.js, ui.js, ...)
  styles/site.css          tokens and styles; light only
  config.ts                download, source and Play URLs, social image, CSP
worker/index.js            the Worker: the iPhone waitlist and the testnet host's /invite and /move-server
                             (the only server code)
wrangler.jsonc             Cloudflare config: assets, domains, the waitlist's KV namespace
www/                       the www.zafe.cash → zafe.cash redirect (its own Worker)
public/
  _headers                 CSP, HSTS, cache and content types (Cloudflare, Netlify)
  _redirects               /relay → /docs/run-a-server (Cloudflare, Netlify)
  .assetsignore            files in dist/ Cloudflare must not serve (.nojekyll)
  assets/invite.js         the invite page's script
  assets/move-server.js    the move link page's script
  assets/js/loops.js       the home page's script
  assets/boot.js           /showcase only: marks JS before the first paint
  assets/screens/, fonts/  generated by assets.py (committed)
  assets/motion/, ui/      the home page's loops and their masks (film/, scenes/)
  assets/stills/           the /showcase fallback stills (stills.sh)
  <key>.txt                the IndexNow key (public by design)
scenes/, film/             the loops: Blender scenes and the Remotion composite (film/README.md)
assets.py                  app renders → WebP screens; app fonts → WOFF2 subsets
build.sh                   astro build → dist/, the inline-code guard, .well-known files
stills.sh, icons.sh, indexnow.sh   showcase stills and og image, icons, IndexNow
```

## Develop and build

```sh
cd infra/site
npm ci
npm run dev                                  # http://localhost:4321
```

```sh
ZAFE_APP_CERT_SHA256=<release cert SHA-256>[,<Play's>] \       # the new app; the first one is shown on /download
ZAFE_ANDROID_CERT_SHA256=<release cert SHA-256>[,<Play's>] \   # the old app
ZAFE_IOS_APP_IDS=<TeamID>.cash.zafe.app \   # optional, once there is an iOS build
ZAFE_DOWNLOAD_URL=https://… \               # optional: the mainnet release page; unset: no APK on /download
ZAFE_TESTNET_URL=https://… \                # optional: the testnet release page
ZAFE_PLAY_LIVE=1 \                        # once the new app is public on Google Play; else no Play buttons
ZAFE_OLD_APP_URL=https://… \                 # optional: the old app's release page
ZAFE_SOURCE_URL=https://… \                 # optional, default: the GitHub repo
infra/site/build.sh                          # same as npm run build
```

Docs pages name the app's real buttons in `<strong>`. After changing one, run
`python3 scripts/check_docs_sync.py` (repo root): it checks every label against
`app/lib`, every `ZAFE_RELAY_*` setting against the relay, and every `<Shot>` screen.
Bump `checked` in `src/docs/pages.ts` when you go through the steps against the app. The
app's links into the site live in `app/lib/src/core/config/docs_links.dart`; after a
build, `python3 scripts/check_docs_links.py` checks that each one resolves. CI runs both.

New app screens for the pages: run the render tests named in `assets.py`, then
`python3 infra/site/assets.py` (needs `pillow fonttools brotli`).

### Signing fingerprints

`assetlinks.json` must list the SHA-256 of **every certificate that signs an APK you want
links verified for**. Android checks it when the app is installed; on a mismatch the link
opens the browser instead of the app. `build.sh` writes one entry per package
: `cash.zafe.app` and
`cash.zafe.app.testnet` with `ZAFE_APP_CERT_SHA256`, the old `xyz.zafe.zafe` and `xyz.zafe.zafe.testnet` with
`ZAFE_ANDROID_CERT_SHA256`.

- Release: the "signing certificate SHA-256" line in each GitHub release's notes, or
  `keytool -list -v -keystore upload.jks -alias <alias>`.
- Local debug builds (optional, for testing): `keytool -list -v -keystore
  ~/.android/debug.keystore -alias androiddebugkey -storepass android`.
- Play App Signing: the fingerprint from Play Console → App integrity. The repository
  variables list the upload key, then Play's key.

## Deploy

Any static host with HTTPS on the exact host in `ZAFE_LINK_HOST` works. It must:

- serve `/.well-known/assetlinks.json` and `/.well-known/apple-app-site-association`
  directly (no redirects) with `Content-Type: application/json`;
- serve every page at its clean path, with or without a trailing slash (`/invite` from
  `invite.html`, `/docs/run-a-server` from `docs/run-a-server.html`);
- redirect `/relay` permanently to `/docs/run-a-server`;
- send the `_headers` security headers, or their equivalent.

**Cloudflare Workers** (what we use). `.github/workflows/site.yml` runs on pushes to `main`
and pull requests that touch `infra/site/**`, `app/lib/src/core/config/docs_links.dart` or
the workflow itself, and on demand. It:

1. looks up the newest `app-mainnet-v*` and `app-v*` releases (`ZAFE_DOWNLOAD_URL`,
   `ZAFE_TESTNET_URL`) and the old app's newest `mainnet-v*` (`ZAFE_OLD_APP_URL`); the release workflows start it after publishing;
2. builds with `build.sh`;
3. runs `scripts/check_docs_sync.py` and `scripts/check_docs_links.py`;
4. from `main`: `wrangler deploy` (the site, `wrangler.jsonc`) and `wrangler deploy
   --config www/wrangler.jsonc` (the www redirect); from a pull request: `wrangler versions
   upload --preview-alias pr-<n>`, a preview URL on workers.dev that leaves production alone;
5. after a production deploy, submits the sitemap's URLs to IndexNow (`indexnow.sh`).

Cloudflare serves `dist/` as static assets: `_headers`, `_redirects`, clean paths
(`html_handling: auto-trailing-slash`: `/invite` serves `invite.html`, `/invite.html` and `/invite/`
redirect to `/invite`) and `404.html` for unknown paths. **Requests to static assets are free
and unlimited** (Cloudflare's "Billing and limitations" page), so a bot crawling the site
costs nothing (we moved from Vercel, which counts every request, after a monitor
fetching every page every 46 s set off its usage alert, 2026-10-29). The Worker
(`worker/index.js`) runs only for `run_worker_first`: `/api/waitlist`, `/invite` and `/move-server`, exact
paths, so scanners probing other `/api/...` paths get the free static 404. Only those
count against the free plan's 100,000 Worker requests a day (past it they get a 429; the
pages keep working).

A deploy attaches the domains in `routes` (`zafe.cash`, `testnet.zafe.cash`; `www.zafe.cash`
in `www/wrangler.jsonc`) as Workers Custom Domains: Cloudflare creates their DNS records and
certificates. A name that still has a CNAME (for example to a previous host) can't become
a Custom Domain: delete that record first, then rerun the workflow. A failed domain step
leaves the old records serving. `relay` and `testnet.relay` stay DNS-only records to the
VPS; never add them here.

One-time setup:

1. Cloudflare → My Profile → API Tokens → Create Token → "Edit Cloudflare Workers"
   template; add **Zone → DNS → Edit**; Zone Resources: `zafe.cash` only.
2. In GitHub (Settings → Secrets and variables → Actions): secret `CLOUDFLARE_API_TOKEN`;
   variable `CLOUDFLARE_ACCOUNT_ID`. Optional variables `ZAFE_APP_CERT_SHA256`, `ZAFE_ANDROID_CERT_SHA256` and
   `ZAFE_IOS_APP_IDS` (see "Develop and build").
3. In the `zafe.cash` zone: **Scrape Shield → Email Address Obfuscation off** (it rewrites
   the `mailto:` links into a script-decoded form) and **SSL/TLS → Edge Certificates →
   Always Use HTTPS on**. Leave Rocket Loader and Bot Fight Mode off: they inject scripts
   the CSP refuses.

Try it locally: `./build.sh && npx wrangler dev` (local KV). The testnet page needs
`npx wrangler dev --host testnet.zafe.cash`: with `routes` set, dev rewrites every
request's host to the first route, so a `Host:` header is ignored. Never `wrangler deploy`
by hand: it attaches the domains.

**The iPhone waitlist** (`worker/index.js`, `POST /api/waitlist`): stores each address in
the KV namespace `zafe-waitlist` (bound as `WAITLIST`, id in `wrangler.jsonc`, created
2026-10-29) under the SHA-256 of the address, value `{ email, joined }`, and redirects to
`/waitlist` or `/waitlist-error`. Pull-request previews write to the same namespace. To
read the list: `npx wrangler kv key list --binding WAITLIST --remote`, then `kv key get`
per key (or the dashboard). Delete the namespace after the launch email, as the privacy
policy promises.

**Caddy** (for example on the relay's VPS, `infra/relay/vps`). The policy is the one in
`public/_headers`:

```
zafe.example {
	root * /srv/zafe-site
	redir /relay /docs/run-a-server permanent
	redir /relay/ /docs/run-a-server permanent
	try_files {path} {path}.html
	file_server
	header /.well-known/* Content-Type application/json
	header {
		Strict-Transport-Security max-age=63072000
		Content-Security-Policy "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; media-src 'self'; font-src 'self'; connect-src 'self'; manifest-src 'self'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'"
		Referrer-Policy no-referrer
		X-Content-Type-Options nosniff
		X-Frame-Options DENY
	}
}
```

The waitlist runs only on Cloudflare; elsewhere the form lands on `/waitlist-error`.
GitHub Pages works for the pages (`build.sh` writes `.nojekyll` so `.well-known` is
served), but it can't set headers or redirects, so the AASA file gets the wrong content
type.

## Then

1. Build the app with `--dart-define=ZAFE_LINK_HOST=<host>` (release workflows: repository
   variable `ZAFE_LINK_HOST`). The setup screen's QR and "Share link" switch to the https
   form.
2. Check Android verification after installing that build:

   ```sh
   adb shell pm verify-app-links --re-verify cash.zafe.app
   adb shell pm get-app-links cash.zafe.app          # <host>: verified
   adb shell am start -a android.intent.action.VIEW \
     -d "'https://<host>/invite#zafe-invite-v5:…'"    # opens Join, not the browser
   ```

   Google's checker: `https://digitalassetlinks.googleapis.com/v1/statements:list?source.web.site=https://<host>&relation=delegate_permission/common.handle_all_urls`.
3. iOS (once it builds): add the Associated Domains capability with `applinks:<host>` to
   the Runner target, and put the team's app ID in `ZAFE_IOS_APP_IDS`. `app_links`
   already delivers Universal Links to Dart.
