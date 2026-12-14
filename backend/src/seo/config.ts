import type { Category, City, Location, QualityPolicy } from './model'

export const APP_LINKS = {
	appStore: 'https://apps.apple.com/app/toilet-finder-wayloo/id6759528666',
	googlePlay: 'https://play.google.com/store/apps/details?id=cz.turbajzz.loocation',
	map: '/map',
	buyMeACoffee: 'https://buymeacoffee.com/turbanek306',
} as const

export const SEO_POLICY: QualityPolicy = {
	minimumUseful: { city: 10, category: 5, district: 3, landmark: 3 },
	minimumSupported: { city: 5, category: 3, district: 2, landmark: 2 },
	maxEvidenceAgeDays: 730,
	minimumSupportedRatio: 0.5,
	// Accepted editorial policy: documented community submissions and imports
	// can be indexed without presenting them as independently verified.
	allowUnverifiedOrigins: ['community', 'imported'],
	minimumDetailFields: 2,
	minimumIndividualFields: 3,
	maxIndividualPages: 12,
	maxCityRecords: 4000,
	duplicateSimilarity: 0.9,
	cacheSeconds: 600,
}

const location = (slug: string, name: string, lat: number, lng: number, radiusMeters: number,
	kind: Location['kind'] = 'landmark'): Location => ({
	slug, name, lat, lng, radiusMeters, kind,
	// Curated reference points: OSM coordinates, not scraped commercial map data.
	sourceUrl: `https://www.openstreetmap.org/?mlat=${lat}&mlon=${lng}#map=17/${lat}/${lng}`,
})

export const SEO_CITIES: City[] = [{
	slug: 'london', name: 'London', countrySlug: 'uk', countryName: 'United Kingdom',
	lat: 51.5074, lng: -0.1278, timeZone: 'Europe/London',
	// Approximate London search coverage, deliberately not a borough polygon.
	bounds: { minLat: 51.28, maxLat: 51.70, minLng: -0.52, maxLng: 0.34 },
	areas: [
		location('westminster', 'Westminster', 51.4995, -0.1357, 1400, 'district'),
		location('soho', 'Soho', 51.5137, -0.1343, 900, 'neighborhood'),
		location('covent-garden', 'Covent Garden', 51.5117, -0.123, 1000, 'neighborhood'),
		location('south-bank', 'South Bank', 51.5057, -0.1163, 1200, 'neighborhood'),
		location('city-of-london', 'City of London', 51.5155, -0.0922, 1400, 'administrative-area'),
		location('camden-town', 'Camden Town', 51.539, -0.1426, 1300, 'neighborhood'),
		location('kensington', 'Kensington', 51.5009, -0.1925, 1500, 'district'),
		location('greenwich', 'Greenwich', 51.4826, -0.0077, 1600, 'district'),
	],
	landmarks: [
		location('kings-cross', 'King’s Cross Station', 51.5308, -0.1238, 1200),
		location('victoria-station', 'Victoria Station', 51.4965, -0.1447, 1200),
		location('london-bridge', 'London Bridge', 51.5079, -0.0877, 1000),
		location('tower-bridge', 'Tower Bridge', 51.5055, -0.0754, 1000),
		location('london-eye', 'London Eye', 51.5033, -0.1195, 1000),
		location('british-museum', 'British Museum', 51.5194, -0.127, 1000),
		location('trafalgar-square', 'Trafalgar Square', 51.508, -0.1281, 900),
		location('buckingham-palace', 'Buckingham Palace', 51.5014, -0.1419, 1100),
		location('hyde-park', 'Hyde Park', 51.5073, -0.1657, 1600),
		location('westminster-abbey', 'Westminster Abbey', 51.4994, -0.1276, 900),
		location('big-ben', 'Big Ben', 51.5007, -0.1246, 900),
		location('borough-market', 'Borough Market', 51.5054, -0.091, 900),
		location('camden-market', 'Camden Market', 51.5415, -0.1465, 1000),
		location('paddington-station', 'Paddington Station', 51.5154, -0.1755, 1200),
		location('waterloo-station', 'Waterloo Station', 51.5031, -0.1132, 1000),
	],
	// California as one region: the October 2026 import is statewide and only San
	// Francisco is dense, so city circles below become pages only when they pass
	// the same quality gate as everything else.
}, {
	slug: 'california', name: 'California', countrySlug: 'us', countryName: 'United States',
	lat: 36.7783, lng: -119.4179, timeZone: 'America/Los_Angeles', term: 'restrooms', zoom: 6,
	bounds: { minLat: 32.53, maxLat: 42.01, minLng: -124.48, maxLng: -114.13 },
	// The rectangle includes parts of Nevada (e.g. Primm). Drop everything east of
	// the straight California–Nevada border: (35.0, -114.63) to (39.0, -120.0),
	// then the 120th meridian to Oregon.
	filterSql: 'NOT (t.lat > 35.0 AND t.lat < 39.0 AND t.lng > -114.63 - (t.lat - 35.0) * 1.3425) AND NOT (t.lat >= 39.0 AND t.lng > -120.0)',
	areas: [
		location('san-francisco', 'San Francisco', 37.7749, -122.4194, 7000, 'administrative-area'),
		location('los-angeles', 'Los Angeles', 34.0522, -118.2437, 10000, 'administrative-area'),
		location('san-diego', 'San Diego', 32.7157, -117.1611, 9000, 'administrative-area'),
		location('san-jose', 'San Jose', 37.3382, -121.8863, 9000, 'administrative-area'),
		location('oakland', 'Oakland', 37.8044, -122.2712, 6000, 'administrative-area'),
		location('sacramento', 'Sacramento', 38.5816, -121.4944, 8000, 'administrative-area'),
		location('long-beach', 'Long Beach', 33.7701, -118.1937, 6000, 'administrative-area'),
		location('mission-district', 'Mission District', 37.7599, -122.4148, 1200, 'neighborhood'),
		location('soma', 'SoMa', 37.7785, -122.4056, 1200, 'neighborhood'),
		location('civic-center', 'Civic Center', 37.7793, -122.4193, 800, 'neighborhood'),
		location('haight-ashbury', 'Haight-Ashbury', 37.7692, -122.4481, 900, 'neighborhood'),
		location('marina-district', 'Marina District', 37.803, -122.4368, 1000, 'neighborhood'),
		location('north-beach', 'North Beach', 37.8061, -122.4103, 800, 'neighborhood'),
	],
	landmarks: [
		location('golden-gate-park', 'Golden Gate Park', 37.7694, -122.4862, 2000),
		location('golden-gate-bridge', 'Golden Gate Bridge', 37.8199, -122.4783, 1200),
		location('fishermans-wharf', 'Fisherman’s Wharf', 37.808, -122.4177, 1000),
		location('ferry-building', 'Ferry Building', 37.7955, -122.3937, 900),
		location('union-square-san-francisco', 'Union Square, San Francisco', 37.788, -122.4075, 800),
		location('dolores-park', 'Dolores Park', 37.7596, -122.4269, 800),
		location('lake-merritt', 'Lake Merritt', 37.8043, -122.2587, 1200),
		location('santa-monica-pier', 'Santa Monica Pier', 34.0094, -118.4973, 1200),
		location('venice-beach', 'Venice Beach', 33.985, -118.4695, 1200),
		location('hollywood-walk-of-fame', 'Hollywood Walk of Fame', 34.1016, -118.3267, 1000),
		location('griffith-observatory', 'Griffith Observatory', 34.1184, -118.3004, 1500),
		location('balboa-park', 'Balboa Park', 32.7341, -117.1446, 1500),
		location('gaslamp-quarter', 'Gaslamp Quarter', 32.7116, -117.1597, 800),
	],
}, {
	slug: 'new-york', name: 'New York City', countrySlug: 'us', countryName: 'United States',
	lat: 40.7306, lng: -73.9866, timeZone: 'America/New_York', term: 'restrooms', zoom: 11,
	// Approximate five-borough search coverage; area pages use reference-point
	// circles, not administrative boundaries. Public library toilets are included.
	bounds: { minLat: 40.49, maxLat: 40.92, minLng: -74.26, maxLng: -73.70 },
	includePublicLibraries: true,
	areas: [
		location('manhattan', 'Manhattan', 40.7831, -73.9712, 10000, 'administrative-area'),
		location('brooklyn', 'Brooklyn', 40.6501, -73.9496, 10000, 'administrative-area'),
		location('queens', 'Queens', 40.7282, -73.7949, 10000, 'administrative-area'),
		location('bronx', 'the Bronx', 40.8448, -73.8648, 7500, 'administrative-area'),
		location('staten-island', 'Staten Island', 40.5795, -74.1502, 10000, 'administrative-area'),
		location('greenwich-village', 'Greenwich Village', 40.7336, -74.0027, 1200, 'neighborhood'),
		location('lower-manhattan', 'Lower Manhattan', 40.7075, -74.0113, 1800, 'neighborhood'),
		location('williamsburg', 'Williamsburg', 40.7081, -73.9571, 1500, 'neighborhood'),
		location('flushing', 'Flushing', 40.759, -73.830, 1600, 'neighborhood'),
		location('harlem', 'Harlem', 40.8116, -73.9465, 1700, 'neighborhood'),
	],
	landmarks: [
		location('central-park', 'Central Park', 40.7829, -73.9654, 2500),
		location('times-square', 'Times Square', 40.758, -73.9855, 1200),
		location('bryant-park', 'Bryant Park', 40.7536, -73.9832, 1200),
		location('grand-central-terminal', 'Grand Central Terminal', 40.7527, -73.9772, 1200),
		location('penn-station', 'Penn Station', 40.7506, -73.9935, 1200),
		location('washington-square-park', 'Washington Square Park', 40.7308, -73.9973, 1200),
		location('union-square', 'Union Square', 40.7359, -73.9911, 1200),
		location('brooklyn-bridge', 'Brooklyn Bridge', 40.7061, -73.9969, 1500),
		location('prospect-park', 'Prospect Park', 40.6602, -73.969, 2200),
		location('flushing-meadows-corona-park', 'Flushing Meadows Corona Park', 40.746, -73.8448, 2500),
		location('coney-island', 'Coney Island', 40.5755, -73.9707, 1800),
		location('battery-park', 'The Battery', 40.7033, -74.017, 1200),
	],
}]

export const CATEGORIES: Category[] = ['free', 'accessible', 'baby-changing', 'open-24-hours']
export function categorySlug(category: Category): string { return `${category}-toilets` }
export function termFor(cityKeyOrCity: string | City): string {
	const key = typeof cityKeyOrCity === 'string' ? cityKeyOrCity : cityKey(cityKeyOrCity)
	return SEO_CITIES.find(c => cityKey(c) === key)?.term === 'restrooms' ? 'Restrooms' : 'Toilets'
}
export function cityKey(city: City): string { return `${city.countrySlug}/${city.slug}` }
export function cityPath(city: City): string { return `/${cityKey(city)}/public-toilets` }
export function slugify(value: string): string {
	return value.normalize('NFKD').replace(/[\u0300-\u036f]/g, '')
		.toLowerCase().replace(/['’]/g, '').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 80).replace(/-$/g, '')
}

export function mapUrl(point: { lat: number; lng: number }, path: string, zoom = 15): string {
	return `${APP_LINKS.map}?lat=${point.lat}&lng=${point.lng}&zoom=${zoom}&seo_landing=${encodeURIComponent(path)}`
}
