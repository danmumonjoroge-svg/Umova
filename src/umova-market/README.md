# Umova Market (buyer site)

React 18 + Vite. Layout follows the supplied dashboard photo. Mobile-first (bottom navigation on phones).

    npm install
    npm run dev        # runs in DEMO mode (no database), seeded with the photo's shops and products
    npm test           # basket-comparison and language tests
    npm run build

To connect to Supabase: copy `.env.example` to `.env`, fill both values, after applying `integration/sql/` on staging (see its README).
The site then calls the `market_*` functions only; it never reads tables directly.

End-to-end browser test: `npm run build`, `npx vite preview --port 4173`, then `node tests/e2e.mjs` (needs Playwright).

See `docs/ACCEPTANCE.md` for exactly what is and is not built or verified.

Language: English by default; switch to Kiswahili with EN | SW in the header. Texts live in `src/market/lib/sw.js` (key = the English text). Missing texts show in English.
