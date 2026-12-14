import { D1Database, RateLimit } from '@cloudflare/workers-types'

export type Bindings = {
	DB: D1Database
	JWT_SECRET: string
	ADMIN_SECRET: string
	SEED_SECRET: string
	// Moderation (checkModeration in routes/toilets.ts).
	ANTHROPIC_API_KEY: string
	// Only the disabled verify agent (agents/verify.ts) still reads this.
	GEMINI_API_KEY: string
	GOOGLE_CLIENT_ID: string
	GOOGLE_CLIENT_ID_ANDROID: string
	REVENUECAT_WEBHOOK_AUTH: string
	// Optional. Shared with the website Worker so its /map-data proxy can pass the
	// visitor's address to the read rate limiter (middleware/rate-limit.ts).
	WEB_PROXY_SECRET?: string
	AUTH_RATE_LIMITER: RateLimit
	WRITE_RATE_LIMITER: RateLimit
	ADMIN_RATE_LIMITER: RateLimit
	READ_RATE_LIMITER: RateLimit
	PLACES_RATE_LIMITER: RateLimit
}

export type Variables = {
	user: {
		id: string
		email: string
	}
}

export type AppEnv = { Bindings: Bindings; Variables: Variables }

/**
 * Stable, machine-readable reason in a JSON error response, sent next to the human sentence:
 * `{ "error": "User already exists", "code": "USER_EXISTS" }`. The sentence is English, may be
 * reworded and is for logs; clients choose their own words from the code. Additive: a client that
 * reads only `error` (every build in the stores before this field) is unaffected, and one that
 * meets a code it does not know, or none at all (an older Worker), falls back to its generic text.
 * Add a value rather than reusing one for a different meaning, and never rename one: shipped
 * clients switch on these strings. iOS reads them in `ServerErrorCode` (Services/ServerErrorCode.swift);
 * Android does not read them yet.
 *
 * Covers the public API. The staff-only `/admin` JSON API keeps its own plain messages.
 */
export type ErrorCode =
	| 'USER_EXISTS'          // sign-up with an e-mail that has an account
	| 'INVALID_CREDENTIALS'  // wrong e-mail or password
	| 'RATE_LIMITED'         // over a rate limit; `Retry-After` says when to try again
	| 'MODERATION_REJECTED'  // the text was refused by moderation (toilet, edit, review, name)
	| 'VALIDATION'           // the request is malformed or a field has an impossible value
	| 'NOT_FOUND'            // the toilet, review or user is not there (any more)
	| 'FORBIDDEN'            // signed in, but not allowed to do this (someone else's toilet)
	| 'UNAUTHORIZED'         // no valid session: missing, invalid or revoked token, or a user that is gone
	| 'OAUTH_FAILED'         // the Apple or Google token could not be verified or carries no e-mail
	| 'ACCOUNT_CONFLICT'     // an OAuth sign-in met an account that was made another way
	| 'EMAIL_NOT_VERIFIED'   // the OAuth provider did not vouch for the e-mail
	| 'UNAVAILABLE'          // temporarily not possible (database quota, sign-in not configured)
	| 'INTERNAL'             // anything else that went wrong on the server

/** The body of an error response. `error` is the sentence, `code` the reason to switch on. */
export interface ErrorBody {
	error: string
	code: ErrorCode
}

export interface OpeningHoursDay {
    weekday: number
    is_closed: number
    open_from: string | null
    open_to: string | null
    timezone: string
    scope: string
    qualifier: string | null
}

export interface OpeningMetadataRow {
    opening_hours?: string | null
    timezone?: string | null
    opening_week_json?: string | null
}

// Database row shape for the toilets table
export interface ToiletRow extends OpeningMetadataRow {
	id: string
	name: string
	type: string
	rating: number
	note: string
	price: string | null
	price_value: number | null
	currency_code: string | null
	lat: number
	lng: number
	open_from: string | null
	open_to: string | null
	opening_hours?: string | null
	toilet_style: string      // 'seated' | 'squat' | 'both'
	has_bidet: number          // 0 | 1
	has_sink: number           // 0 | 1
	wheelchair: number         // 0 | 1
	eurokey: number            // 0 | 1
	baby_changing: number      // 0 | 1
	changing_places: number    // 0 | 1
	ostomy_friendly: number    // 0 | 1
	sympathetic: number        // 0 | 1
	open_from_weekend: string | null
	open_to_weekend: string | null
	created_at: string
	confidence_score: number
	last_verified_at: string | null
	verification_sources: string | null
	is_hidden: number
	agent_notes: string | null
	created_by: string
	created_by_name: string | null
	venue_type: string | null  // 'library' | 'park' | 'rest_area' | null
	category: string           // 'toilet' | 'water' | 'changing' (PlaceCategory), NOT NULL default 'toilet'
	// Virtual columns from JOINs
	avg_rating?: number
	review_count?: number
}

// Map markers payload (GET /rest/v1/toilets?fields=pins): the columns the client
// toilet DTO consumes MINUS the review aggregates (avg_rating/review_count, loaded
// on the detail screen) and audit metadata. Decodes 1:1 into the existing DTO.
export interface ToiletPin extends OpeningMetadataRow {
	id: string
	name: string
	type: string
	rating: number
	note: string | null
	price: string | null
	price_value: number | null
	currency_code: string | null
	lat: number
	lng: number
	created_at: string
	created_by: string
	created_by_name: string | null
	open_from: string | null
	open_to: string | null
	toilet_style: string
	has_bidet: number
	has_sink: number
	wheelchair: number
	eurokey: number
	baby_changing: number
	changing_places: number
	ostomy_friendly: number
	sympathetic: number
	open_from_weekend: string | null
	open_to_weekend: string | null
	venue_type: string | null
}

export interface MapFeatureQueryRow extends OpeningMetadataRow {
	cell_x: number
	cell_y: number
	point_count: number
	center_lat: number
	center_lng: number
	pin_id: string
	name: string
	type: string
	rating: number
	note: string | null
	price: string | null
	price_value: number | null
	currency_code: string | null
	created_at: string
	created_by: string
	created_by_name: string | null
	open_from: string | null
	open_to: string | null
	toilet_style: string
	has_bidet: number
	has_sink: number
	wheelchair: number
	eurokey: number
	baby_changing: number
	changing_places: number
	ostomy_friendly: number
	sympathetic: number
	open_from_weekend: string | null
	open_to_weekend: string | null
	venue_type: string | null
}

// /rest/v1/places (docs/places-api.md). One shape for every category: `name`/`note`
// of a non-toilet row come from `verification_sources.display`, null when unknown.
export interface Place {
	id: string
	category: string           // the ROW's category (PlaceCategory), not the requested layer
	lat: number
	lng: number
	name: string | null
	note: string | null
	price: string | null
	price_value: number | null
	currency_code: string | null
	wheelchair: number
	opening_hours: string | null
	baby_changing: number
	changing_places: number
	type: string
	toilet_style: string
	venue_type: string | null
	// From verification_sources (non-toilet rows; null/false for toilets): the raw OSM
	// `seasonal` value (null when absent or "no"), whether `bottle` is "yes", `access`
	// unless absent or "yes", and the date the source was last checked (YYYY-MM-DD).
	seasonal: string | null
	bottle_refill: boolean
	access: string | null
	checked_on: string | null
}

export type PlaceFeature =
	| { kind: 'pin'; id: string; category: string; lat: number; lng: number; place: Place }
	| { kind: 'cluster'; id: string; category: string; lat: number; lng: number; count: number }

// GET /rest/v1/places/tile/{z}/{x}/{y}?cat=
export interface PlaceTileResponse {
	z: number
	x: number
	y: number
	category: string           // the requested layer
	features: PlaceFeature[]
	feature_count: number
}

// GET /rest/v1/places/nearest → { place: NearestPlace }
export interface NearestPlace extends Place {
	distance_m: number
}

// GET /rest/v1/places/{id}
export interface PlaceDetail extends Place {
	avg_rating: number
	review_count: number
}
