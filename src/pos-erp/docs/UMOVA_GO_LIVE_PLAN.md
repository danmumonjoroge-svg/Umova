# Umova Go-Live Plan (audit, harmonised guideline, runbook)

Date 2026-12-11. Author: Claude, for Dmumo. Status: **PLAN AND AUDIT. Nothing has been deployed.** I have no access to your Vercel, Supabase, domain registrar, GitHub or Google Play accounts, and my workspace can only reach package registries, so I cannot deploy, test against production, or build a signed Android release from here. Everything below marked "built" was tested on a scratch Postgres only.

## 1. How I harmonised the guideline (decisions for you to approve)

| Guideline says | What is true / what I propose | Why |
|---|---|---|
| Backend/API framework | **Keep Supabase as the backend** (Postgres + RPC functions + Edge Functions already used by pos-erp). No separate Node server. | The Market's rules (stock reservation, one order per seller, privacy) already live in locked, SECURITY DEFINER functions. A second server would duplicate them and add cost. |
| One shared backend, one seller registry, no duplicate product DB | Already so: `market_*` tables read My Business tenants/products; sellers publish from My Business, no second registration. | Matches guideline 2 and 5. |
| Separate dev / staging / production | **Two Supabase projects (staging, production)** + local scratch. Vercel preview deploys = staging site. | Free tier allows two projects; production gets Pro only when needed (ask first). |
| Customer sees and approves the transport quotation | **Not built as written.** Today the platform never sets a transport charge; the fee is agreed with the transporter and stays "to be agreed", excluded from the known total (your earlier decision). Proposed: transporter enters a quote on the order, shopper taps Approve, stored beside (never inside) the product total. | Keeps your rule "platform never guesses a charge" while meeting the guideline. Needs a small SQL + screen addition. |
| Combined collection from several sellers | Basket already makes one order per seller; a combined-collection plan is **not built**. Treat as phase 2. | "Where practical". |
| PostGIS + OSM + MapLibre + OSRM | Today: **plain haversine in SQL, straight-line distance, no map**. Proposed: enable the PostGIS extension (free on Supabase), add a `geography` column + GiST index on shop pins and transporter bases, keep the rounding and privacy rules; MapLibre map (list view stays default); routing later, via a hosted OSRM/ORS plan, never the public OSM servers. | Index-backed "near me" at scale; avoids per-search map API calls. |
| Public product pages without login, SEO | Discovery RPCs are already granted to `anon`, so browsing needs no login. But the site is a **client-rendered SPA with `#` URLs, which Google cannot index as separate pages.** Needs: BrowserRouter, clean URLs, and server-rendered HTML for product and shop pages (see 4). | Biggest gap vs guideline 8. |
| Image storage + optimisation | Today a listing stores only an https image URL; **no upload path exists.** Proposed: Supabase Storage public bucket `market-images` (tenant-prefixed path, size/type limits), upload from My Business, served through Supabase image transformation or Vercel image optimisation. | Free tier covers a pilot. |
| Notifications | Today: in-app order events only. **No SMS/email/push.** Proposed: order-event outbox table + Edge Function; email first (Resend free tier) and web/Android push later; SMS (Africa's Talking) only if you approve the cost. | No unnecessary recurring cost. |
| Payments "where implemented" | None implemented. Pay on collection/delivery for launch; M-Pesa Daraja later (pos-erp already has M-Pesa code to reuse). | |
| Completed sales recorded against the seller | **Not built.** Market orders do not yet post a sale or take stock out of My Business. Blocked on the real `lb_*` table definitions (see phase 64 message). | Do before public launch of ordering. |
| Android app | **No Android project exists.** Proposed: wrap the same site with **Capacitor** (one codebase, same backend, same account), or a TWA if you want the smallest build. | Avoids a second app. |

## 2. Technology inventory (verified by reading the project, not assumed)

| Component | Found | Destination (proposed) | State |
|---|---|---|---|
| Web frontend | React 18 + Vite 5 + react-router 6 (HashRouter), plain CSS, i18n EN/SW | Vercel project `umova-market` | Builds and passes tests locally; never deployed |
| Backend / API | Supabase Postgres RPC functions (`market_*`), pos-erp Edge Functions (`fn-save`, `fn-stk`, mpesa) | Supabase (staging + production) | SQL tested on scratch only |
| Database | PostgreSQL 16 features, RLS on, tables locked, allow-listed functions | Supabase Postgres | Not applied anywhere real |
| File storage | None for market (URL only) | Supabase Storage | Not built |
| Search | SQL ranking over listings, `pg_trgm` used by network catalogue; no external engine | Stay in Postgres (add trigram/full-text index review at volume) | Works on scratch; no load test |
| Authentication | Supabase Auth: shoppers by `auth.uid()`, sellers by business session (`get_current_tenant_id`) | Supabase Auth (email/phone OTP to choose) | Not tested on a live project; shopper sign-up UI is basic |
| Maps / location | Haversine SQL, typed coordinates, phone GPS in pos-erp | PostGIS + MapLibre (see above) | Straight-line only |
| Notifications | In-app events only | Edge Function + email provider | Not built |
| Android | None | Capacitor wrapper | Not built |
| Domain / DNS | Unknown | Your registrar -> Vercel | Need your domain |
| CI / deploy | None found for the market site | GitHub + Vercel git integration + a migration workflow | Not built |

## 3. Environments and deployment runbook (what YOU or I-with-credentials do)

1. **GitHub**: new repo `umova-market` (site) ; keep pos-erp in its current repo. Never commit `.env`. Supabase anon key is public by design; the service-role key never goes in any frontend or repo.
2. **Supabase staging project**: restore a copy of production first if one exists; run phases in order up to phase62, then `phase63_market_01..06`. Take a backup before every migration (Supabase dashboard backup or `pg_dump`). Run the existing test scripts as a rehearsal. Never run migrations first on production.
3. **Vercel**: import the repo, framework Vite, set `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` (Preview = staging project, Production = production project). Add domain, HTTPS is automatic.
4. **My Business**: redeploy the pos-erp app (already on Vercel) with the Market menu; sellers turn on "Show my shop on Umova Market" in Shop settings.
5. **Pilot**: 3 to 5 real shops publish real products; no demo data in production (the site falls back to demo only when env vars are empty, so production must always set them; I will add a build check that fails if they are missing).
6. **Backups**: Supabase daily backups (Pro plan adds point-in-time recovery; ask before upgrading). Do one real restore test before launch.

## 4. SEO work needed in the repo (can be built here, then deployed by you)

- Replace HashRouter with BrowserRouter and `vercel.json` rewrites; clean URLs `/p/{product-slug}` and `/s/{shop-slug}`.
- Server-rendered HTML for those pages: a Vercel serverless function that calls the public (anon) RPCs and returns HTML with title, meta description, canonical, Open Graph, JSON-LD `Product`/`Offer` and `LocalBusiness`, then hydrates the React app. This avoids moving to Next.js and keeps current screens.
- `sitemap.xml` generated from public listings (function with caching), `robots.txt`, correct 404/410 for unpublished items, image alt text.
- Public pages only ever use the already-safe public fields: no stock, cost, SKU, exact coordinates or address words.
- I can only make the site crawlable; Google indexing happens after you add the site to Search Console and submit the sitemap. No ranking promise.

## 5. Security checklist and status

| Item | Status |
|---|---|
| Tenant isolation, no stock/cost/margin in public functions | Tested on scratch DB (164 market + earlier suites). **Not re-tested on a live project through the real API.** |
| Rate limiting, abuse protection on anon RPCs | **Not built.** Supabase has basic limits; add Vercel/Cloudflare rules and per-IP limits on checkout and sign-up. |
| Input validation | In SQL (length/type checks) |
| Audit logs | Order events exist; staff actions on transporter vetting and review moderation are SQL-only, not yet logged in the audit table |
| Error monitoring | Not set up (Sentry free tier suggested) |
| Secrets | `.env.example` only; no secrets in repo as far as I checked |
| Penetration/security test on production | Not done; needs the deployed system |

## 6. Test plan (scenarios A to G in your guideline)

Done on scratch only: A (publish), B (search, order reaches seller), C (three sellers, three orders, each sees own), E (privacy and isolation). D partly (collection and transporter; **no quote approval, no combined collection**). F, G cannot be tested until deployed (real phones, Android build, Search Console). Final report in the format of guideline section 14 can only be written after deployment and live tests; I will not write it earlier.

## 7. Cost estimate (to confirm with real quotes)

Pilot: Vercel Hobby (free; Pro USD 20/month if commercial terms require), Supabase Free x2 (USD 0), domain about USD 10 to 15 per year, Google Play one-time USD 25. First paid step is likely Supabase Pro at about USD 25/month per project for backups and capacity, plus map tiles and SMS/email as volume grows. Ask before any of it.

## 7b. Progress log

- **2026-12-11 step 1 done (tested locally only):** search-engine pages, sitemap, robots, clean URLs, production-build guard, product photo upload. Details and what is not verified: NETWORK_EXPANSION_PHASE1_AUDIT.md, section C.2h-2. Tick in section 1 table: public pages/SEO = built, not deployed; image storage = built, not deployed.

## 8. Order of work I recommend

1. Phase 64 ERP posting (needs your precheck output) so completed orders become real sales and stock moves.
2. Repo work I can do now: BrowserRouter + SEO rendering + sitemap/robots; image upload (Storage); notification outbox; PostGIS + MapLibre; transport quote approval; env/CI files; staff screen for transporter vetting.
3. You: create GitHub repo, Supabase staging and production, Vercel project, domain; give me nothing secret, only run the commands I prepare.
4. Staging rehearsal -> pilot -> Android (Capacitor) -> Play Console (needs your developer account, privacy policy URL, app icons, screenshots).

## 9. What I need from you

Domain name; confirmation of one Supabase project vs the existing production project name; whether the shopper signs in with phone OTP, email, or Google; approval of the transport-quote change; the phase 64 precheck output.

### Progress log 2026-12-12 (maps)
Maps built and tested on scratch data (see audit md C.2h-4). Still to do for go-live: set `VITE_MAP_STYLE_URL` (MapTiler free tier) before real traffic; run SQL 10 on staging; real-phone tests of tracking; road routing decision; Android wrapper for background tracking.
