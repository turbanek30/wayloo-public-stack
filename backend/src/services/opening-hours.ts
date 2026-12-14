import type { OpeningHoursDay } from '../types'
import type { D1Database } from '@cloudflare/workers-types'

// Hours metadata (`timezone`, `opening_week`) is opt-in: only WayLoo 3.0+ reads
// it and sends `hours=1`. Shipped builds get the production key set and pay no
// reads for it.
export function wantsHours(query: Record<string, string | undefined>): boolean {
 return query.hours === '1'
}

// One primary-key seek. Only the zone stored for the toilet's CURRENT
// coordinates applies, so a moved toilet cannot reuse its old coordinate's zone.
export function coordinateTimezoneSql(id = 't.id', lat = 't.lat', lng = 't.lng'): string {
 return `(SELECT z.timezone FROM toilet_timezones z WHERE z.toilet_id = ${id} AND z.lat = ${lat} AND z.lng = ${lng})`
}

export function openingWeekSql(id = 't.id'): string {
 return `(SELECT json_group_array(json_object('weekday', h.weekday, 'is_closed', h.is_closed,
   'open_from', h.open_from, 'open_to', h.open_to, 'timezone', h.timezone,
   'scope', h.scope, 'qualifier', h.qualifier))
  FROM toilet_opening_hours h WHERE h.toilet_id = ${id})`
}

/**
 * Raw zone and weekly rows for the hours opt-in; `openingMetadata` turns them
 * into `timezone` and `opening_week`. The weekly rows carry their own zone, so
 * they are not looked up a second time for it. Same keys (NULL) while the
 * runtime migration is missing, so payloads keep their shape.
 */
export function openingMetadataColumns(ready: boolean, id = 't.id', lat = 't.lat', lng = 't.lng'): string {
 return ready
  ? `${coordinateTimezoneSql(id, lat, lng)} AS timezone, ${openingWeekSql(id)} AS opening_week_json`
  : 'NULL AS timezone, NULL AS opening_week_json'
}

/**
 * Adds zone and weekly days to the rows of a query that is already filtered,
 * ordered and limited. Inside that query the lookups would also run for every
 * candidate a sort or a cluster grouping reads, not only for the rows returned.
 * `sql` must select `id`, `lat` and `lng`.
 */
export function withOpeningMetadata(sql: string, ready: boolean): string {
 return `SELECT p.*, ${openingMetadataColumns(ready, 'p.id', 'p.lat', 'p.lng')} FROM (${sql}) p`
}

export function openingMetadata<T extends { timezone?: string | null; opening_week_json?: string | null }>(row: T) {
 const { opening_week_json, ...rest } = row
 const opening_week: OpeningHoursDay[] = opening_week_json ? JSON.parse(opening_week_json) : []
 // Weekly rows are read in their own zone; otherwise the coordinate zone applies.
 return { ...rest, timezone: opening_week[0]?.timezone ?? rest.timezone ?? null, opening_week: opening_week.length ? opening_week : null }
}

export function validTimezone(value: unknown): string | null {
 if (typeof value !== 'string' || value.length > 100) return null
 try { return new Intl.DateTimeFormat('en', { timeZone: value }).resolvedOptions().timeZone }
 catch { return null }
}

// The runtime migration (migration_opening_hours_runtime.sql) must precede the
// Worker, but nothing enforces that. Until its tables exist the Worker serves the
// old open-now rules and empty zones instead of failing every map request.
const SCHEMA_RECHECK_MS = 60_000
let schemaState: { ready: boolean; checkedAt: number } | null = null

export async function openingSchemaReady(db: D1Database): Promise<boolean> {
 if (schemaState && (schemaState.ready || Date.now() - schemaState.checkedAt < SCHEMA_RECHECK_MS)) return schemaState.ready
 try {
  // Fails to prepare ("no such table") unless all three exist; reads at most three rows.
  await db.prepare(`SELECT (SELECT 1 FROM toilet_opening_hours LIMIT 1),
   (SELECT 1 FROM toilet_timezones LIMIT 1), (SELECT 1 FROM opening_timezone_catalog LIMIT 1)`).first()
  schemaState = { ready: true, checkedAt: Date.now() }
 } catch (error) {
  // A transient D1 failure says nothing about the schema; the request's own
  // query reports it. Only a missing table switches to the old rules.
  if (!/no such table/i.test(String(error))) return true
  console.warn('OPENING HOURS SCHEMA MISSING, serving the old open-now rules:', error)
  schemaState = { ready: false, checkedAt: Date.now() }
 }
 return schemaState.ready
}

/**
 * For a route's error handler. `ready` is cached for the isolate's lifetime, so
 * if the runtime tables disappear (a Time Travel restore, the down migration)
 * every hours query would fail until the isolate recycled. A missing table makes
 * the next request check the schema again and fall back to the old rules.
 */
export function noteOpeningQueryError(error: unknown): void {
 if (/no such table/i.test(String(error))) schemaState = null
}

// The zone list changes only when a toilet lands in a new zone; re-reading it on
// every open-now request cost one row per zone.
const CATALOG_TTL_MS = 10 * 60_000
let catalog: { zones: string[]; loadedAt: number } | null = null

/** Tests change the schema and zones between requests; production never needs this. */
export function resetOpeningCaches(): void {
 schemaState = null
 catalog = null
}

// An absolute server instant, converted separately for every IANA zone. No
// device clock, fixed UTC offset, or device weekday enters the SQL predicate.
const formatters = new Map<string, Intl.DateTimeFormat>()

export async function loadOpeningClocks(db: D1Database, now: Date): Promise<string> {
 if (!catalog || Date.now() - catalog.loadedAt > CATALOG_TTL_MS) {
  const { results } = await db.prepare('SELECT timezone FROM opening_timezone_catalog').all<{timezone: string}>()
  catalog = { zones: results.map(row => row.timezone), loadedAt: Date.now() }
 }
 return openingClocks(now, catalog.zones)
}

export function openingClocks(now: Date, zones: string[] = []): string {
 const clocks: Record<string, { day: number; minute: number }> = {}
 const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
 for (const zone of zones) {
  try {
   let formatter = formatters.get(zone)
   if (!formatter) {
    formatter = new Intl.DateTimeFormat('en-US', { timeZone: zone, weekday: 'short', hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23' })
    formatters.set(zone, formatter)
   }
   const p = Object.fromEntries(formatter.formatToParts(now).map(p => [p.type, p.value]))
   const clock = { day: days.indexOf(p.weekday) + 1, minute: Number(p.hour) * 60 + Number(p.minute) + Number(p.second) / 60 }
   clocks[zone] = clock
   clocks[formatter.resolvedOptions().timeZone] = clock
  } catch { /* Invalid Etc offsets are omitted, never substituted with UTC. */ }
 }
 return JSON.stringify(clocks)
}

const CLOCK = '(SELECT data FROM opening_clock)'
const dayIn = (zone: string) => `json_extract(${CLOCK}, '$."' || ${zone} || '".day')`
const minuteIn = (zone: string) => `json_extract(${CLOCK}, '$."' || ${zone} || '".minute')`
// Edit forms send an empty field as ''. It means "not set", exactly like NULL.
const clean = (column: string) => `NULLIF(TRIM(${column}), '')`

const minutes = (column: string) => `(CAST(substr(${column},1,instr(${column},':')-1) AS INTEGER) * 60 + CAST(substr(${column},instr(${column},':')+1,2) AS INTEGER))`
// 1 or 0, never NULL, so NOT() of it is a usable "the clock is not valid".
const validClock = (column: string, end = false) => `COALESCE(${column} GLOB '[0-2][0-9]:[0-5][0-9]' AND substr(${column},1,2) <= '23' OR ${column} GLOB '[0-9]:[0-5][0-9]'${end ? ` OR ${column} = '24:00'` : ''}, 0)`
// The opening_hours text, trimmed the way the apps trim it.
const rawRule = `NULLIF(TRIM(t.opening_hours, char(32, 9, 10, 13)), '')`

/*
 * Three-valued: 1 open, 0 closed, NULL unknown ("Hours unconfirmed" in the apps).
 * Mirrors OpeningHoursSchedule.isOpen in ios/urinoMAPA/Models/OpeningHours.swift
 * and isOpenNow in android/.../models/ToiletOpenState.kt branch for branch;
 * change all three together.
 */

/** One day's interval at `minute`: NULL when the interval is unusable (missing, invalid or zero-length). */
const intervalState = (from: string, to: string, minute: string, previous: boolean) => `(CASE
 WHEN NOT (${validClock(from)} AND ${validClock(to, true)}) OR ${minutes(from)} = ${minutes(to)} THEN NULL
 ELSE ${previous
  ? `${minutes(from)} > ${minutes(to)} AND ${minute} < ${minutes(to)}`
  : `${minute} >= ${minutes(from)} AND (${minutes(from)} > ${minutes(to)} OR ${minute} < ${minutes(to)})`}
END)`

// Weekly rows cannot cross midnight (the table requires open_from < open_to), so
// only today's row can be open. A missing row, or an open row without times, is
// unknown. After the standard end of a "seasonally" qualified row the venue may
// still be open, so that is unknown too. Like the apps, a missing or time-less
// row for yesterday keeps a closed-at-this-minute today unknown. Assumes all
// rows of a toilet share one zone, which the imports guarantee.
const weeklyState = (zone: string) => `(SELECT CASE
  WHEN c.day IS NULL THEN NULL
  WHEN d.is_closed IS NULL THEN NULL
  WHEN d.is_closed = 1 THEN 0
  WHEN d.open_from IS NULL OR d.open_to IS NULL THEN NULL
  WHEN c.minute >= ${minutes('d.open_from')} AND c.minute < ${minutes('d.open_to')} THEN 1
  WHEN d.qualifier LIKE '%seasonally%' AND c.minute >= ${minutes('d.open_to')} THEN NULL
  WHEN EXISTS (SELECT 1 FROM toilet_opening_hours y WHERE y.toilet_id = t.id
   AND y.weekday = (c.day + 5) % 7 + 1 AND (y.is_closed = 1 OR y.open_from IS NOT NULL)) THEN 0
  ELSE NULL
 END FROM (SELECT ${dayIn(zone)} AS day, ${minuteIn(zone)} AS minute) c
 LEFT JOIN toilet_opening_hours d ON d.toilet_id = t.id AND d.weekday = c.day)`

// Weekday and weekend columns. A half-filled weekend pair is unknown on weekends;
// an empty one falls back to the weekday hours. Yesterday's overnight interval
// can still be running: open if either interval says so, unknown if either is
// unusable, closed otherwise.
function legacyState(day: string, minute: string): string {
 const from = clean('t.open_from'), to = clean('t.open_to')
 const weekendFrom = clean('t.open_from_weekend'), weekendTo = clean('t.open_to_weekend')
 const on = (d: string, previous: boolean) => `(CASE
  WHEN ${d} IN (6,7) AND (${weekendFrom} IS NULL) != (${weekendTo} IS NULL) THEN NULL
  WHEN ${d} IN (6,7) AND ${weekendFrom} IS NOT NULL THEN ${intervalState(weekendFrom, weekendTo, minute, previous)}
  ELSE ${intervalState(from, to, minute, previous)}
 END)`
 // Each interval is evaluated once in a FROM subquery without a FROM clause
 // (never flattened, see openStateSql). Inlining them twice into the CASE doubled
 // the statement towards D1's 100 KB statement limit for no measurable saving.
 return `(SELECT CASE
  WHEN s.day IS NULL THEN NULL
  WHEN s.today = 1 OR s.carry = 1 THEN 1
  WHEN s.today IS NULL OR s.carry IS NULL THEN NULL
  ELSE 0
 END FROM (SELECT ${day} AS day, ${on(day, false)} AS today, ${on(`((${day} + 5) % 7 + 1)`, true)} AS carry) s)`
}

/**
 * The toilet's state at the server instant in its own zone: 1 open, 0 closed,
 * NULL unknown. Unknown means no usable schedule (no weekly rows, no usable
 * open_from/open_to, opening_hours text other than 24/7 or "off"), or a zone
 * that cannot be resolved. Explicit `24/7` needs no zone.
 *
 * Every zone lookup sits in a FROM subquery without a FROM clause of its own,
 * which SQLite never flattens: the zone is read once per toilet and referenced
 * many times. Inlining the lookups repeated them dozens of times per row.
 */
export function openStateSql(): string {
 const coordinateZone = `(SELECT ${legacyState('c.day', 'c.minute')} FROM (
   SELECT ${dayIn('z.zone')} AS day, ${minuteIn('z.zone')} AS minute
   FROM (SELECT (SELECT tz.timezone FROM toilet_timezones tz
    WHERE tz.toilet_id = t.id AND tz.lat = t.lat AND tz.lng = t.lng) AS zone LIMIT 1) z) c)`
 return `(SELECT CASE
  WHEN w.zone IS NOT NULL THEN ${weeklyState('w.zone')}
  WHEN ${rawRule} IS NOT NULL THEN CASE
   WHEN ${rawRule} = '24/7' THEN 1
   WHEN ${rawRule} IN ('Mo-Su off', 'off', 'closed') THEN 0
  END
  WHEN ${clean('t.open_from')} IS NULL AND ${clean('t.open_to')} IS NULL
   AND ${clean('t.open_from_weekend')} IS NULL AND ${clean('t.open_to_weekend')} IS NULL THEN NULL
  ELSE ${coordinateZone}
 END FROM (SELECT (SELECT h.timezone FROM toilet_opening_hours h WHERE h.toilet_id = t.id LIMIT 1) AS zone LIMIT 1) w)`
}

/**
 * "Open now" keeps every toilet that is not known to be closed: open ones and
 * those whose hours or zone are unknown (owner decision 2026-10-11, the rule
 * WayLoo 2.4.2 shipped with). Only a schedule that says "closed at this
 * instant" removes a toilet.
 */
export function openNowPredicate(): string {
 return `${openStateSql()} IS NOT 0`
}
