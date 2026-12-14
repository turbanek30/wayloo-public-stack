import type { Bounds, Point } from '../services/map-features'

export type PageType = 'city' | 'category' | 'district' | 'landmark' | 'toilet'
export type Category = 'free' | 'accessible' | 'baby-changing' | 'open-24-hours'
export type SubmissionOrigin = 'community' | 'imported' | 'unknown'
export interface Location extends Point {
	slug: string
	name: string
	kind: 'administrative-area' | 'district' | 'neighborhood' | 'landmark'
	radiusMeters: number
	// MVP scopes are circles, never represented as administrative boundaries.
	sourceUrl: string
}
export interface City extends Point {
	slug: string
	name: string
	countrySlug: string
	countryName: string
	timeZone: string
	bounds: Bounds
	// US pages say "restrooms" because that is what people search for there.
	term?: 'toilets' | 'restrooms'
	// Default map zoom for city and category pages; a whole state needs far less.
	zoom?: number
	// Explicit public-restroom inventory at library venues uses legacy type other.
	includePublicLibraries?: boolean
	// Constant SQL (never user input) that removes rows inside the bounds that
	// belong to a neighbouring region, e.g. Nevada inside the California box.
	filterSql?: string
	areas: Location[]
	landmarks: Location[]
}
export interface QualityPolicy {
	minimumUseful: Record<Exclude<PageType, 'toilet'>, number>
	minimumSupported: Record<Exclude<PageType, 'toilet'>, number>
	maxEvidenceAgeDays: number
	minimumSupportedRatio: number
	allowUnverifiedOrigins: SubmissionOrigin[]
	minimumDetailFields: number
	minimumIndividualFields: number
	maxIndividualPages: number
	maxCityRecords: number
	duplicateSimilarity: number
	cacheSeconds: number
}
// Explicit projection; user identities and moderation notes never leave D1.
export interface SEORow extends Point {
	id: string
	name: string
	type: string
	venue_type?: string | null
	note: string | null
	price: string | null
	price_value: number | null
	currency_code: string | null
	wheelchair: number
	baby_changing: number
	eurokey: number
	changing_places: number
	ostomy_friendly: number
	open_from: string | null
	open_to: string | null
	open_from_weekend: string | null
	open_to_weekend: string | null
	opening_hours: string | null
	verification_sources: string | null
	community_verified_at: string | null
	community_verifications: number
	// Calculated in SQL; the contributor's identity is never projected.
	submission_origin?: SubmissionOrigin
}
// ATLAS can supply this adapter without changing rendering or eligibility.
export interface DataQuality {
	confidenceScore?: number
	lastVerifiedAt?: string
	lastSourceCheckedAt?: string
	sourceCount?: number
	verificationStatus?: 'community-confirmed' | 'source-checked' | 'unverified' | 'rejected'
}
export interface Toilet extends Point {
	key: string
	name: string
	note?: string
	named: boolean
	fee: 'free' | 'paid' | 'unknown'
	priceLabel: string
	accessible: boolean | null
	babyChanging: boolean
	open24: boolean
	facilities: string[]
	hours: string[]
	quality: DataQuality
	fresh: boolean
	submissionOrigin: SubmissionOrigin
	indexingSupported: boolean
	useful: boolean
	detailFields: number
	slug?: string
}
export interface Eligibility { indexable: boolean; reasons: string[] }
export interface SEOPage {
	path: string
	type: PageType
	cityKey: string
	name: string
	lat: number
	lng: number
	radiusMeters?: number
	category?: Category
	toiletKey?: string
	toiletKeys: string[]
	eligibility: Eligibility
	duplicateOf?: string
}
export interface Catalogue {
	city: City
	generatedAt: string
	evidenceMaxAgeDays: number
	toilets: Toilet[]
	pages: SEOPage[]
}
export interface WebsiteEnv {
	DB: D1Database
	ASSETS: Fetcher
	SEO_ORIGIN: string
	SEO_CACHE_NAMESPACE: string
	SEO_INDEXING_ENABLED?: string
	SEO_TELEMETRYDECK_APP_ID?: string
	SEO_SEARCH_CONSOLE_TOKEN?: string
	// Secret shared with the API Worker (same name there). With it /map-data passes
	// the visitor's address on, so the API rate-limits each visitor on their own.
	WEB_PROXY_SECRET?: string
}
