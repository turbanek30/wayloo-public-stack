# Lessons from building a crowd-sourced map app

WayLoo is a public-toilet finder for iOS, Android and the web, run by one developer on
Cloudflare Workers + D1 (SQLite). This file collects what we learned the hard way while
it grew from a few hundred pins to tens of thousands. Most of it applies to any app that
shows user-contributed places on a map: water fountains, EV chargers, benches, cafés.

Code referenced here is in this repository unless noted otherwise:
[`backend/src/services/map-features.ts`](../backend/src/services/map-features.ts) (viewport
clustering and filters), [`opening-hours.ts`](../backend/src/services/opening-hours.ts),
[`cache-key.ts`](../backend/src/services/cache-key.ts) and
[`rating-summary.ts`](../backend/src/services/rating-summary.ts).

---

## 1. Map payloads

### Never ship the whole table to the map

The first version returned every toilet in one list and let the phone cluster them. At
~9,000 rows the response was megabytes, the map stuttered on older phones and every app
start read the whole table from the database.

What replaced it is a **viewport endpoint that clusters on the server**:

```
GET /map/features?minLat&maxLat&minLng&maxLng&zoom
```

- The server snaps the bounding box to a grid whose cell size depends on zoom (about 60
  screen pixels per cell, `calculateMapGrid` / `snapBoundsToGrid`). Snapping matters: two
  users looking at almost the same area produce the same query and share a cache entry.
- Each cell returns either individual pins or one cluster with a count. The response is
  capped (900 features) no matter how far the user zooms out.
- **All filters run in SQL before bucketing.** If you filter after clustering, a cluster
  that says "12" opens to 3 pins.
- Pins carry a slim column set. Details (review averages, notes, photos) are fetched when
  the user taps a pin.

For layers that change rarely (water points, baby-changing places) we later used
standard XYZ tiles (`/places/tile/{z}/{x}/{y}`): a cluster never straddles two tiles, every
tile URL is cacheable forever until the data changes, and panning reuses tiles already
loaded.

### Client viewport cache: don't remember failures

Both apps remember "this area is already loaded" to avoid refetching while panning. A bug
we hit twice: a failed or cancelled request was recorded as loaded, so that part of the
map stayed empty until the app restarted. Only mark a region as loaded after a successful
response, and invalidate the whole cache when a filter changes.

### Filters must mean the same on every client

When the server filters "rating ≥ 4" it compares one specific column. If the iOS app
filters by the review average and the Android app by the submitter's rating, the same
filter shows different pins. Write down which field each filter uses and test it on
both clients.

---

## 2. SQLite / D1 cost and performance

### You pay for rows *scanned*, not rows returned

D1 (like many serverless databases) bills rows read. We learned this through two outages:

- A leaderboard ran a correlated subquery per user
  (`(SELECT COUNT(*) FROM toilets WHERE created_by = u.id)`). One admin page load
  scanned about 2.9 million rows.
- A search index was missing in production, so text search fell back to `LIKE '%…%'`
  scans of the whole table, ~11,000 rows per keystroke-driven request. The daily free
  allowance ran out and the whole API, map included, started returning 500.

What we do now:

- Run `EXPLAIN QUERY PLAN` for every new query before deploying it. With D1 this costs
  zero rows. Look for `SCAN` on a large table.
- Use SQLite FTS5 (trigram tokenizer) for search, kept in sync by triggers. Check after
  each migration that the index really exists in *production*, not just locally.
- Watch the per-query read statistics for a day after every deploy.
- Cache aggressively at the edge for low zoom levels, where the result covers a lot of
  rows but changes slowly.

### Build cache keys from parsed values, not the raw URL

`?a=1&b=2` and `?b=2&a=1` are different cache keys, and every miss costs database reads.
An attacker (or a buggy client) can also bust your cache by adding junk parameters.
`canonicalCacheKey` builds the key from the validated, normalised request values only.

### Geographic bounding-box queries need an index that matches exactly

A plain `lat BETWEEN ? AND ? AND lng BETWEEN ? AND ?` can only range-scan one column of
an index: a street-level view of Prague read every toilet in the whole latitude strip
(Germany, Belgium, Ukraine) and threw away the wrong longitudes afterwards. We index
0.1° latitude bands followed by longitude:

```sql
CREATE INDEX IF NOT EXISTS idx_toilets_geo
    ON toilets(COALESCE(is_hidden, 0), CAST((lat + 90.0) * 10 AS INTEGER), lng);
```

and list the bands the box covers, so each band becomes one short `lng` range
(`appendBoundsFilter`).

SQLite only uses an **expression index** when the query contains the expression
byte-for-byte. The same goes for predicates: our visibility check is always written
`COALESCE(t.is_hidden, 0) = 0`. Rewriting it as `(is_hidden = 0 OR is_hidden IS NULL)`
means the same thing but silently drops the index. Keep such fragments in one constant
and reuse it everywhere.

### SQLite does not enforce column types

If a client sends `"price_value": "free"` into a numeric column, SQLite stores the text.
Every later response that contains that row then breaks clients that decode the field
as a number. Validate and coerce every field on every write path (create, edit,
edit proposals, admin approval), not just the main one.

### Foreign keys and deletions

D1 enforces foreign keys. Deleting a user or a place must delete or reassign every
dependent row (reviews, reports, edits, verifications) in one batch. Keep that in a
single deletion service, and add every new table that references users or places to it,
or account deletion (an App Store requirement) starts failing.

---

## 3. You cannot update shipped apps

This is the constraint that shaped the backend the most. Old app versions stay installed
for months and call your API exactly as they did on release day.

- **Responses may only grow.** Adding a key is safe if every shipped decoder ignores
  unknown keys (verify this per platform). Removing or renaming a key, or changing its
  type, breaks people who never update.
- **Never add a value to an enum that old clients decode strictly.** One Android release
  decoded the place `type` into an enum with no fallback, so a single row with a new
  type would fail the *whole* map response. New concepts went into new nullable columns
  instead (`venue_type` for where a toilet is, `category` for what a row is), decoded as
  plain strings.
- Before changing a shared endpoint, read what the released versions actually call
  (check out the release tag), not what the current code calls.
- Deploy the server change before submitting the app that needs it. Review can be fast.
- A simple compatibility check before deploying: request the legacy endpoint on staging
  and production and diff the sets of keys.

---

## 4. Data quality

### Automatic imports created more problems than they solved

We had a weekly job that imported OpenStreetMap toilets and an AI-assisted "verify"
job that scored and hid low-confidence pins. Both were turned off:

- The importer guessed venue categories, added pins for fast-food brands without
  evidence that the branch has a toilet, and wrote a literal three-star rating for
  places nobody had rated.
- The verifier's confidence score hid perfectly good toilets, including ones users had
  just added themselves. Users notice when their contribution disappears.

What works instead is a **staged, reviewed import**: one region at a time, each batch
tagged so it can be inspected or rolled back alone. The pipeline downloads the source,
deduplicates against the live database (by distance and name), writes a preview and
statistics, and a person reviews a sample before anything is written. Keep the source
and its license with every row. OpenStreetMap data is under the ODbL and needs
attribution; official city datasets often have their own terms.

### Measure how wrong your data is before building features on it

Before building "smart" data features we ran a read-only audit of one region: export the
region, flag duplicates, impossible values and places OpenStreetMap says no longer exist,
then check a random sample by hand. Rule-based checks found most problems. Do this
before trusting any confidence score.

### "Unknown" is not zero

Imported rows had `rating = 0` meaning "unrated". Averaging that with real reviews
dragged good places down. Treat 0/NULL as missing (`RATING_SUMMARY_SQL`) and decide
explicitly how unknown values behave in filters. For "open now" we keep places with
unknown hours visible: hiding them emptied the map at night, and users preferred to see
a pin marked "hours not verified".

### Opening hours are harder than they look

- Evaluate hours in the **place's** time zone, not the phone's. Someone in Prague
  looking at New York must see New York's "open now". Store an IANA zone per place
  (derived from coordinates) and let the platform handle daylight saving.
- A per-day schedule overrides weekday/weekend summaries; explicitly closed days stay
  closed; an interval can run past midnight into the next day.
- Start is inclusive, end exclusive: at 18:00 a place that closes at 18:00 is closed.
- The schedule is what the source says, not a live confirmation. Say so in the UI.

---

## 5. User content and moderation

- Moderate names, notes and reviews with an LLM call that returns structured output and
  has a short timeout. Return `{ approved, deferred }`, not a boolean: "the model said no"
  and "we got no answer" need different handling.
- **Fail open for availability, closed for visibility.** If moderation times out, accept
  the write but store it hidden and queue it for a human. An outage then never blocks
  users and never publishes unreviewed text.
- Cut text to its length limit *before* moderation, so what is stored is exactly what
  was reviewed.
- Three independent reports hide a place automatically; every read path needs that
  filter next to the visibility filter.
- Let users block other users' content locally (App Store guideline for UGC apps).

---

## 6. Privacy

- Map and search URLs contain the user's position. Cloudflare's invocation logs keep full
  request URLs for days, so we turned them off and log only explicit messages.
- Self-host web fonts. Loading them from a font CDN sends every visitor's IP to a third
  party, which needs consent in the EU.
- Data exports for analysis should replace user ids with salted hashes and never select
  emails or display names.
- Mobile SDK keys (analytics, purchases) ship inside the app and are effectively public.
  Restrict them in the provider's dashboard and keep them out of the repository anyway.

---

## 7. Rate limiting behind proxies

- Mobile carriers put many phones behind one IP (carrier-grade NAT). Read limits must be
  generous, and should only count requests that actually reach the database (cache
  misses).
- Tile loading bursts on every pan. Give tile routes their own bucket so they cannot
  drain the general read budget.
- If your website proxies the API server-to-server, every visitor shares the website's
  IP and one limit. Forward the visitor's address with a shared secret the API can
  verify, and trust that header only when the secret matches.

---

## 8. Platform notes

- **iOS:** MapKit is free and good enough. A second renderer (MapLibre with offline
  maps) existed for a paid tier and was removed with it; two map stacks doubled the
  testing work for every map change.
  The Live Activity extension must have the same deployment target as the app, or users
  on the lower OS silently get no Live Activity.
- **Android:** MapLibre works well with free vector tile providers. Google Sign-In through
  Credential Manager needs the **web** OAuth client ID on the server, not the Android
  one.
- **Sign in with Apple / Google:** link an existing account by email only when the
  provider says the email is verified, or anyone can take over an account by creating a
  provider account with someone else's address.
- **Monetisation:** a paid "Pro" tier for a utility map app sold nothing. A tip jar
  (non-consumable in-app purchases that unlock nothing) is simpler to maintain.

---

## 9. Process

- Keep a staging environment with its own database. Double-check which database a
  command targets: with Wrangler, `wrangler d1 execute <prod-db-name> --env staging`
  still runs against **production**; use the staging database's own name.
- Migrations are plain SQL files applied by hand. Without a tracking table, re-running
  one is your responsibility; make them idempotent (`IF NOT EXISTS`) where you can.
- Write a short incident note after every outage: cause, fix, how it was verified, what
  prevents it next time. Most sections of this file started as one.
