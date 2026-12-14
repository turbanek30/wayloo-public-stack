import { openNowPredicate } from './opening-hours'

const DEFAULT_MAX_FEATURES = 900
const CLUSTER_CELL_PIXELS = 60
const TILE_SIZE = 256

export const TOILET_TYPES: ReadonlySet<string> = new Set([
	'public',
	'cafe',
	'mall',
	'restaurant',
	'parking',
	'hotel',
	'fastfood',
	'other',
])

export const TOILET_STYLES: ReadonlySet<string> = new Set(['seated', 'squat', 'both'])

/**
 * Where a toilet is (`toilets.venue_type`, nullable). A separate column rather
 * than new `type` values: shipped Android builds fail to decode a toilet whose
 * `type` they do not know, and shipped iOS builds show it as "Other".
 */
export const VENUE_TYPES: ReadonlySet<string> = new Set(['library', 'park', 'rest_area'])

/**
 * What a row is (`toilets.category`, NOT NULL, default 'toilet'). Not `type` (never
 * extended) and not `venue_type` (where a toilet is). A future category is one more
 * value here plus an import batch, an icon and strings. No CHECK in the database: the
 * vocabulary lives in code, as for `venue_type`.
 */
export const PLACE_CATEGORIES = ['toilet', 'water', 'changing'] as const
export type PlaceCategory = (typeof PLACE_CATEGORIES)[number]

/**
 * `is_hidden` of a visible non-toilet row: 0/NULL = visible to toilet readers, 1 =
 * hidden, 2 = visible only to category-aware readers. Enforced by the
 * toilets_layer_visibility_* triggers (migration_place_category.sql).
 */
export const LAYER_VISIBILITY = 2

/**
 * The explicit toilet filter every pre-layers read path appends right after
 * `COALESCE(t.is_hidden, 0) = 0`. `is_hidden = 2` already keeps non-toilet rows out
 * of those queries, so this is the second line of defence; it must be a literal (not a
 * bound parameter) so the planner sees it and the SQL text stays identical for every
 * request. It deliberately stays out of `appendMapFilters` and `appendBoundsFilter`,
 * whose output the tests pin. The query's toilets table must be aliased `t`. Routes
 * take it through `toiletOnlySql(await categorySchemaReady(db))` (category-schema.ts),
 * which leaves it out while the column does not exist yet.
 */
export const TOILET_ONLY_SQL = "AND t.category = 'toilet'"

/**
 * Slim column set every map/search payload returns — the columns the client DTOs
 * consume, minus review aggregates and audit metadata. Matches `ToiletPin` in
 * `types.ts`; keep the two in step. This is the production key set shipped
 * builds decode; `pinColumns(true)` adds the hours source for the `hours=1`
 * opt-in, and the zone and weekly days are added around the finished query by
 * `withOpeningMetadata`, so only the returned rows pay for them.
 */
export const PIN_COLUMNS = `
	t.id, t.name, t.type, t.rating, t.note,
	t.price, t.price_value, t.currency_code, t.lat, t.lng,
	t.created_at, t.created_by, t.created_by_name,
	t.open_from, t.open_to, t.toilet_style,
	t.has_bidet, t.has_sink, t.wheelchair, t.eurokey,
	t.baby_changing, t.changing_places, t.ostomy_friendly, t.sympathetic,
	t.open_from_weekend, t.open_to_weekend, t.venue_type
`

export function pinColumns(withHours: boolean): string {
	return withHours ? `${PIN_COLUMNS}, t.opening_hours` : PIN_COLUMNS
}

export type MapFeatureFilters = {
	freeOnly: boolean
	openNowOnly: boolean
	minRating: number
	types: string[] | null
	// null = no venue filter (what shipped clients send); otherwise only these venues.
	venueTypes: string[] | null
	toiletStyle: string | null
	wheelchairOnly: boolean
	eurokeyOnly: boolean
	babyChangingOnly: boolean
	bidetOnly: boolean
	sinkOnly: boolean
	changingPlacesOnly: boolean
	ostomyFriendlyOnly: boolean
	sympatheticOnly: boolean
	localTime: string | null
	weekend: boolean
	now: Date
	openingClock?: string
}

export type MapFeatureRequest = {
	minLat: number
	maxLat: number
	minLng: number
	maxLng: number
	zoom: number
	maxFeatures: number
	filters: MapFeatureFilters
}

export type MapGrid = {
	cellLat: number
	cellLng: number
	maxFeatures: number
}

export type ParseMapFeatureRequestResult =
	| { value: MapFeatureRequest; error?: never }
	| { value?: never; error: string }

function parseFiniteNumber(value: string | undefined): number | null {
	if (value === undefined || value.trim() === '') return null
	const parsed = Number(value)
	return Number.isFinite(parsed) ? parsed : null
}

function parseBoolean(value: string | undefined): boolean {
	return value === '1' || value?.toLowerCase() === 'true'
}

function parseTypes(value: string | undefined, known: ReadonlySet<string>): string[] | null {
	if (value === undefined) return null
	return [...new Set(
		value
			.split(',')
			.map((item) => item.trim().toLowerCase())
			.filter((item) => known.has(item))
	)]
}

/**
 * Filter half of a map request, without bbox/zoom. Shared by `/map/features` and
 * `/search` so "free", "open now" and the accessibility flags mean exactly the same
 * thing on the map as in search results — two copies would drift.
 */
export function parseMapFilters(query: Record<string, string>, now: Date = new Date()): MapFeatureFilters {
	const requestedRating = parseFiniteNumber(query.minRating)
	const minRating = requestedRating === null
		? 1
		: Math.max(1, Math.min(5, Math.floor(requestedRating)))

	const toiletStyle = query.toiletStyle && TOILET_STYLES.has(query.toiletStyle)
		? query.toiletStyle
		: null
	const localTime = query.localTime && /^\d{2}:\d{2}$/.test(query.localTime)
		? query.localTime
		: null

	return {
		freeOnly: parseBoolean(query.freeOnly),
		openNowOnly: parseBoolean(query.openNowOnly),
		minRating,
		types: parseTypes(query.types, TOILET_TYPES),
		venueTypes: parseTypes(query.venueTypes, VENUE_TYPES),
		toiletStyle,
		wheelchairOnly: parseBoolean(query.wheelchairOnly),
		eurokeyOnly: parseBoolean(query.eurokeyOnly),
		babyChangingOnly: parseBoolean(query.babyChangingOnly),
		bidetOnly: parseBoolean(query.bidetOnly),
		sinkOnly: parseBoolean(query.sinkOnly),
		changingPlacesOnly: parseBoolean(query.changingPlacesOnly),
		ostomyFriendlyOnly: parseBoolean(query.ostomyFriendlyOnly),
		sympatheticOnly: parseBoolean(query.sympatheticOnly),
		localTime,
		weekend: parseBoolean(query.weekend),
		now,
	}
}

export function parseMapFeatureRequest(
	query: Record<string, string>,
): ParseMapFeatureRequestResult {
	const minLat = parseFiniteNumber(query.minLat)
	const maxLat = parseFiniteNumber(query.maxLat)
	const minLng = parseFiniteNumber(query.minLng)
	const maxLng = parseFiniteNumber(query.maxLng)
	const zoom = parseFiniteNumber(query.zoom)

	if (minLat === null || maxLat === null || minLng === null || maxLng === null || zoom === null) {
		return { error: 'minLat, maxLat, minLng, maxLng and zoom are required numbers' }
	}
	if (minLat < -90 || maxLat > 90 || minLat >= maxLat) {
		return { error: 'Latitude bounds are invalid' }
	}
	if (minLng < -180 || maxLng > 180 || minLng >= maxLng) {
		return { error: 'Longitude bounds are invalid' }
	}
	if (zoom < 0 || zoom > 22) {
		return { error: 'zoom must be between 0 and 22' }
	}

	const requestedMaxFeatures = parseFiniteNumber(query.maxFeatures)
	const maxFeatures = requestedMaxFeatures === null
		? DEFAULT_MAX_FEATURES
		: Math.max(100, Math.min(DEFAULT_MAX_FEATURES, Math.floor(requestedMaxFeatures)))

	return {
		value: {
			minLat,
			maxLat,
			minLng,
			maxLng,
			zoom,
			maxFeatures,
			filters: parseMapFilters(query),
		},
	}
}

export function calculateMapGrid(request: MapFeatureRequest): MapGrid {
	// Cell size depends on ZOOM ONLY, never on the viewport span. That is what makes
	// the grid a stable pyramid and lets `snapBoundsToGrid` produce a repeatable
	// bbox: if the cell size were derived from the span, snapping would change the
	// span, which would change the cell size, which would change the snapping.
	const worldPixels = TILE_SIZE * Math.pow(2, request.zoom)
	let cellLng = Math.max((360 / worldPixels) * CLUSTER_CELL_PIXELS, 0.000001)
	let cellLat = Math.max((180 / worldPixels) * CLUSTER_CELL_PIXELS, 0.000001)

	// The viewport still must not produce more cells than the feature cap. Instead of
	// stretching cells to fit the span (which breaks alignment), step up whole
	// pyramid levels — doubling keeps every coarser grid aligned with the finer one.
	// An interval spanning N complete cells can touch N + 1 when both ends are
	// partial, hence the +1 in the estimate.
	const cellBudget = Math.max(1, request.maxFeatures)
	for (let level = 0; level < 32; level++) {
		const cellsX = Math.floor((request.maxLng - request.minLng) / cellLng) + 2
		const cellsY = Math.floor((request.maxLat - request.minLat) / cellLat) + 2
		if (cellsX * cellsY <= cellBudget) break
		cellLng *= 2
		cellLat *= 2
	}

	return { cellLng, cellLat, maxFeatures: request.maxFeatures }
}

/**
 * Expands a viewport outward to whole grid cells. Nearby viewports at the same zoom
 * collapse onto the same rectangle, so the request URL repeats and the response can
 * actually be cached — with arbitrary bboxes every pan produced a unique URL and the
 * `Cache-Control` header was dead weight.
 */
export function snapBoundsToGrid(
	request: MapFeatureRequest,
	grid: MapGrid,
): Bounds {
	return {
		minLat: Math.max(-90, Math.floor(request.minLat / grid.cellLat) * grid.cellLat),
		maxLat: Math.min(90, Math.ceil(request.maxLat / grid.cellLat) * grid.cellLat),
		minLng: Math.max(-180, Math.floor(request.minLng / grid.cellLng) * grid.cellLng),
		maxLng: Math.min(180, Math.ceil(request.maxLng / grid.cellLng) * grid.cellLng),
	}
}

export type Bounds = { minLat: number; maxLat: number; minLng: number; maxLng: number }

// Latitude bands for `idx_toilets_geo` (migration_geo_index.sql). The expression
// below must stay byte-for-byte identical to the one in that index, or SQLite
// silently stops using it. The same expression leads idx_toilets_geo_cat and
// idx_toilets_baby_geo (migration_place_category.sql); place tiles use it too.
export const LAT_BAND_EXPR = 'CAST((t.lat + 90.0) * 10 AS INTEGER)'
export const LAT_BANDS_PER_DEGREE = 10
// 40° of latitude. Above that the box covers most of the data anyway.
const MAX_LAT_BANDS = 400

/**
 * Appends a bbox condition that D1 can answer by reading only the rows inside the box.
 *
 * A plain `lat BETWEEN AND lng BETWEEN` can only range-scan one column, so
 * `idx_toilets_map` read every toilet on Earth in the latitude strip and dropped
 * the wrong longitudes afterwards (a Prague street view read the whole of
 * Germany, Belgium and Ukraine). Listing the 0.1° latitude bands turns it into
 * one short `lng` range per band. The unary `+` on `t.lat` keeps the planner from
 * falling back to the lat-only indexes.
 */
export function appendBoundsFilter(
	sql: string,
	params: unknown[],
	bounds: Bounds,
): { sql: string; params: unknown[] } {
	const firstBand = Math.floor((bounds.minLat + 90) * LAT_BANDS_PER_DEGREE)
	const lastBand = Math.floor((bounds.maxLat + 90) * LAT_BANDS_PER_DEGREE)
	let boundedSql = sql
	if (lastBand - firstBand < MAX_LAT_BANDS) {
		const bands: number[] = []
		for (let band = firstBand; band <= lastBand; band++) bands.push(band)
		boundedSql += ` AND ${LAT_BAND_EXPR} IN (${bands.join(', ')})
			AND +t.lat >= ? AND +t.lat <= ?`
	} else {
		boundedSql += ` AND t.lat >= ? AND t.lat <= ?`
	}
	boundedSql += ` AND t.lng >= ? AND t.lng <= ?`
	return {
		sql: boundedSql,
		params: [...params, bounds.minLat, bounds.maxLat, bounds.minLng, bounds.maxLng],
	}
}

/**
 * Search radii in degrees of latitude for "nearest first" queries. Each step only
 * reads the rows inside its box; the last one covers the globe and is only reached
 * when nothing nearer matched.
 */
export const SEARCH_RADII = [0.25, 1, 5, 180]
// "Open now" stops at ~110 km. Toilets with unknown hours pass it, but late at
// night a region whose toilets all have known hours can be entirely closed, and
// widening on to the whole table ran the hours check on every toilet.
export const OPEN_NOW_SEARCH_RADII = [0.25, 1]
const GLOBAL_RADIUS = 180

export function searchRadii(filters: MapFeatureFilters): number[] {
	return filters.openNowOnly ? OPEN_NOW_SEARCH_RADII : SEARCH_RADII
}

/**
 * Cache lifetime of an "open now" map response. Its cache key pins the server's
 * minute (`clockMinute`), so the entry answers exactly that minute: it can be kept
 * until the minute ends and never longer. A fixed cap of 15 s made every minute
 * cost up to four D1 reads of the same viewport.
 */
export function openNowCacheSeconds(now: Date): number {
	return Math.max(1, 60 - now.getUTCSeconds())
}

export type Point = { lat: number; lng: number }

/** cos(lat)^2 — corrects the planar distance for meridian convergence. */
function longitudeWeight(lat: number): number {
	return Math.pow(Math.max(0.1, Math.cos(lat * Math.PI / 180)), 2)
}

/** Box that contains every point within `radius` (weighted degrees) of `origin`. */
export function radiusBounds(origin: Point, radius: number): Bounds {
	const longitudeRadius = Math.min(180, radius / Math.sqrt(longitudeWeight(origin.lat)))
	return {
		minLat: Math.max(-90, origin.lat - radius),
		maxLat: Math.min(90, origin.lat + radius),
		minLng: Math.max(-180, origin.lng - longitudeRadius),
		maxLng: Math.min(180, origin.lng + longitudeRadius),
	}
}

/**
 * True when `point` is inside the circle `radiusBounds` was built around. A result
 * in a box corner is not necessarily nearer than points just outside the box.
 */
export function isWithinRadius(origin: Point, point: Point, radius: number): boolean {
	if (radius >= GLOBAL_RADIUS) return true
	const dLat = point.lat - origin.lat
	const dLng = point.lng - origin.lng
	return dLat * dLat + dLng * dLng * longitudeWeight(origin.lat) <= radius * radius
}

export function appendDistanceOrder(
	sql: string,
	params: unknown[],
	origin: Point,
	limit: number,
): { sql: string; params: unknown[] } {
	// OFFSET 0 keeps SQLite from flattening this query into a wrapper such as
	// `withOpeningMetadata`, which would move the wrapper's lookups into the sort.
	return {
		sql: `${sql}
			ORDER BY
				((t.lat - ?) * (t.lat - ?))
				+ (((t.lng - ?) * (t.lng - ?)) * ?)
			LIMIT ? OFFSET 0
		`,
		params: [
			...params,
			origin.lat,
			origin.lat,
			origin.lng,
			origin.lng,
			longitudeWeight(origin.lat),
			limit,
		],
	}
}

/**
 * Every map filter. `opening` says whether the opening-hours runtime migration
 * is in place (`openingSchemaReady`); without it "open now" keeps the old rules.
 */
export function appendMapFilters(
	sql: string,
	params: unknown[],
	filters: MapFeatureFilters,
	opening = true,
): { sql: string; params: unknown[] } {
	const attributes = appendAttributeFilters(sql, params, filters)
	return appendOpenNowFilter(attributes.sql, attributes.params, filters, opening)
}

/** Every map filter except "open now". */
export function appendAttributeFilters(
	sql: string,
	params: unknown[],
	filters: MapFeatureFilters,
): { sql: string; params: unknown[] } {
	let filteredSql = sql
	const filteredParams = [...params]

	if (filters.freeOnly) {
		filteredSql += `
			AND (
				t.price_value <= 0
				OR (
					t.price_value IS NULL
					AND (
						t.price IS NULL
						OR TRIM(t.price) = ''
						OR LOWER(TRIM(t.price)) IN ('free', '0', '0.0', '0 czk', 'zdarma')
						OR LOWER(t.price) LIKE '%zdarma%'
					)
				)
			)
		`
	}

	if (filters.minRating > 1) {
		// Deliberately filters the submitter's own rating, not the review average:
		// the pins payload carries no avg_rating, so this is the only value the
		// clients can display. Both clients filter on the same field — keep them
		// in sync if this ever moves to a correlated average.
		filteredSql += ` AND t.rating >= ?`
		filteredParams.push(filters.minRating)
	}

	if (filters.types !== null && filters.types.length === 0) {
		filteredSql += ` AND 1 = 0`
	} else if (filters.types !== null && filters.types.length < TOILET_TYPES.size) {
		filteredSql += ` AND t.type IN (${filters.types.map(() => '?').join(', ')})`
		filteredParams.push(...filters.types)
	}

	// Same convention as `types`: a parameter whose values are all unknown matches nothing.
	if (filters.venueTypes !== null && filters.venueTypes.length === 0) {
		filteredSql += ` AND 1 = 0`
	} else if (filters.venueTypes !== null) {
		filteredSql += ` AND t.venue_type IN (${filters.venueTypes.map(() => '?').join(', ')})`
		filteredParams.push(...filters.venueTypes)
	}

	if (filters.toiletStyle) {
		// A 'both' toilet has a seated AND a squat toilet, so it satisfies either of
		// those filters (owner decision 2026-10-11). Asking for 'both' keeps strict
		// equality: only places that really have both. The client-side filters
		// (iOS DataStore, Android MapFilterRequest) apply the same rule.
		filteredSql += filters.toiletStyle === 'both'
			? ` AND t.toilet_style = ?`
			: ` AND t.toilet_style IN (?, 'both')`
		filteredParams.push(filters.toiletStyle)
	}

	const flagFilters: Array<[boolean, string]> = [
		[filters.wheelchairOnly, 'wheelchair'],
		[filters.eurokeyOnly, 'eurokey'],
		[filters.babyChangingOnly, 'baby_changing'],
		[filters.bidetOnly, 'has_bidet'],
		[filters.sinkOnly, 'has_sink'],
		[filters.changingPlacesOnly, 'changing_places'],
		[filters.ostomyFriendlyOnly, 'ostomy_friendly'],
		[filters.sympatheticOnly, 'sympathetic'],
	]
	for (const [enabled, column] of flagFilters) {
		if (enabled) filteredSql += ` AND t.${column} != 0`
	}

	return { sql: filteredSql, params: filteredParams }
}

/**
 * Appends "open now" to a query over `toilets t`. Prefixes the statement with the
 * `opening_clock` CTE, so call it last and wrap the result only in subqueries.
 */
export function appendOpenNowFilter(
	sql: string,
	params: unknown[],
	filters: MapFeatureFilters,
	opening: boolean,
): { sql: string; params: unknown[] } {
	if (!filters.openNowOnly) return { sql, params }

	if (opening) {
		// Drops only toilets known to be closed; unknown hours or zones stay
		// (openNowPredicate). One bound clock object, referenced by constant
		// subqueries. Keep the geographic predicate in the same SELECT so the geo
		// index still drives it.
		return {
			sql: `WITH opening_clock AS (SELECT ? AS data) ${sql} AND ${openNowPredicate()}`,
			params: [filters.openingClock ?? '{}', ...params],
		}
	}

	// The rules production used before the runtime migration: the phone's local
	// time against the simple hours, and unknown hours count as open.
	if (!filters.localTime) return { sql, params }
	const from = filters.weekend ? 'COALESCE(t.open_from_weekend, t.open_from)' : 't.open_from'
	const to = filters.weekend ? 'COALESCE(t.open_to_weekend, t.open_to)' : 't.open_to'
	return {
		sql: `${sql}
			AND (
				${from} IS NULL
				OR ${to} IS NULL
				OR (${from} <= ${to} AND ? >= ${from} AND ? <= ${to})
				OR (${from} > ${to} AND (? >= ${from} OR ? <= ${to}))
			)
		`,
		params: [...params, filters.localTime, filters.localTime, filters.localTime, filters.localTime],
	}
}
