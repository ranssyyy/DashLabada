# DashLabada

Web-based order tracking and inventory management system with demand
forecasting for **GET Clean Laundry Lounge**, Tankulan, Manolo Fortich,
Bukidnon — based on MIS056 (Northern Bukidnon State College).

Customer profiling, job orders with a folding board, payments with POS
reconciliation, inventory with reorder alerts, suppliers and purchase
requests, complaints, reports, AI demand/capacity forecast, and settings —
in one static frontend backed by Supabase (Postgres + Auth + Row Level
Security).

## Run locally

Serve the folder over HTTP (don't open via `file://`):

```bash
npx --yes http-server -p 5500 -c-1
# or: npx --yes serve -l 5500 .
```

Then open http://localhost:5500 and sign in with a staff account
(email or username).

## Configuration

`config.js` holds only the Supabase project URL and the **publishable**
(anon) key — safe to expose because Row Level Security protects the data.
Never put a personal access token or secret/service-role key in this repo.

## Database

`supabase/` contains the schema and migrations, applied in order via the
Supabase Management API / SQL editor:

1. `schema.sql` — enums, tables, views, RLS policies, seed data
2. `migration_auth.sql` — auth provisioning, RPCs, status history, activity log
3. `migration_hardening.sql` — role-lock trigger, owner promotion, suppliers
4. `migration_align_paper.sql` (+ `migration_align_paper2.sql`) — paper alignment (items, expected release, waiting-to-fold, status RPC, forecast overrides)
5. `seed_sample_data.sql` — optional tagged sample dataset (42 days; cleanup block included)

## Deploy (Vercel)

Static site — no build step. Import this repo in Vercel with framework
**Other**, no build command, output directory `.`. After the first deploy,
add the production domain to Supabase → Authentication → URL Configuration
(redirect allow-list), keeping the localhost entries for development.
