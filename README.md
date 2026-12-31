# Omega QR (qr-4-all)

Dynamic QR codes by Omega UI. Print one code once, then change what it does any time.
Each person who scans walks the steps at their own pace, and every scan is logged.

Live at https://qr.omegaui.com

## What it does

- **One code, many steps.** A step is a message, a web link, a file, a text to a number, a call, or an email to any address the code owner sets.
- **Per-person progress.** The first scan asks for a name and the last 4 digits of a phone number. Each later scan serves that person's next step, even on a new phone.
- **Take-turns mode.** Every scan gets the next step, whoever scans.
- **Scan log.** Time, person, step, device, browser and city/region/country for every scan.
- **Owner controls.** Start a person over, send them to any step, or make a one-time link that drops them on a chosen step.

## Layout

| Path | What it is |
| --- | --- |
| `api/scan.js` | Handles a scan at `/s/<code>`: recognizes the device, asks the database for the step, then redirects or shows the page |
| `api/file.js` | Serves an uploaded file at `/f/<id>` |
| `api/_lib.js` | Database call helper and the page template |
| `public/admin.html` | Owner control page at `/admin` |
| `public/index.html` | Landing page |
| `vercel.json` | Routes `/s/*` and `/f/*` to the functions |
| `supabase/migrations/` | Tables and database functions, in the order they were applied |

## How it runs

- **Hosting:** Vercel project `omega-qr`. There is no build step and no dependencies.
- **Database:** Supabase project `omega-qr`. Every table has row-level security with no policies, so nothing is readable directly. All access goes through the database functions in `supabase/migrations/`.
- **Owner key:** created inside the database by the first migration and never stored in this repo. Owner functions refuse any call without it. Open `/admin#k=<owner key>` once per browser.

The Supabase URL and publishable key in `api/_lib.js` and `public/admin.html` are public by design; they only allow calling the functions above.

## Limits

- Files are capped at 4 MB each. Use a web link step for anything bigger.
- A device is recognized by a cookie. Clearing browser data makes it a new device; entering the same name and digits picks the person's progress back up.
- Location comes from the network, so it is city-level, not GPS.

## Deploying a change

Deploy the repo root to the `omega-qr` Vercel project as a production deployment. Apply new files in `supabase/migrations/` to the Supabase project in order.
