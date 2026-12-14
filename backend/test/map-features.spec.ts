import { describe, expect, it } from 'vitest'
import {
	appendBoundsFilter,
	appendMapFilters,
	calculateMapGrid,
	isWithinRadius,
	parseMapFeatureRequest,
	parseMapFilters,
	radiusBounds,
	snapBoundsToGrid,
} from '../src/services/map-features'

describe('map feature request helpers', () => {
	it('caps caller-controlled feature limits and validates coordinates', () => {
		const parsed = parseMapFeatureRequest({
			minLat: '49',
			maxLat: '51',
			minLng: '13',
			maxLng: '15',
			zoom: '8',
			maxFeatures: '50000',
		})

		expect(parsed.error).toBeUndefined()
		expect(parsed.value?.maxFeatures).toBe(900)
	})

	it('chooses a grid that cannot exceed the requested 2D feature budget', () => {
		const parsed = parseMapFeatureRequest({
			minLat: '-90',
			maxLat: '90',
			minLng: '-180',
			maxLng: '180',
			zoom: '0',
			maxFeatures: '400',
		})
		if (!parsed.value) throw new Error(parsed.error)

		const grid = calculateMapGrid(parsed.value)
		const intersectedLngCells = Math.ceil(360 / grid.cellLng) + 1
		const intersectedLatCells = Math.ceil(180 / grid.cellLat) + 1
		expect(intersectedLngCells * intersectedLatCells).toBeLessThanOrEqual(400)
	})

	it('turns an explicitly empty type selection into an empty SQL result', () => {
		const parsed = parseMapFeatureRequest({
			minLat: '49',
			maxLat: '51',
			minLng: '13',
			maxLng: '15',
			zoom: '10',
			types: '',
		})
		if (!parsed.value) throw new Error(parsed.error)

		const filtered = appendMapFilters('SELECT 1 WHERE 1 = 1', [], parsed.value.filters)
		expect(filtered.sql).toContain('AND 1 = 0')
	})
})

describe('grid alignment', () => {
	function requestAt(minLat: number, minLng: number, zoom: string) {
		const parsed = parseMapFeatureRequest({
			minLat: String(minLat),
			maxLat: String(minLat + 0.05),
			minLng: String(minLng),
			maxLng: String(minLng + 0.05),
			zoom,
		})
		if (!parsed.value) throw new Error(parsed.error)
		return parsed.value
	}

	it('collapses nearby viewports at the same zoom onto one rectangle', () => {
		// The whole point of snapping: two slightly different pans must produce the
		// same query, otherwise every pan is a unique URL and nothing ever caches.
		const a = requestAt(50.0871, 14.4203, '14')
		const b = requestAt(50.0872, 14.4204, '14')

		expect(snapBoundsToGrid(a, calculateMapGrid(a)))
			.toEqual(snapBoundsToGrid(b, calculateMapGrid(b)))
	})

	it('always covers the requested viewport', () => {
		const request = requestAt(50.0871, 14.4203, '14')
		const snapped = snapBoundsToGrid(request, calculateMapGrid(request))

		expect(snapped.minLat).toBeLessThanOrEqual(request.minLat)
		expect(snapped.maxLat).toBeGreaterThanOrEqual(request.maxLat)
		expect(snapped.minLng).toBeLessThanOrEqual(request.minLng)
		expect(snapped.maxLng).toBeGreaterThanOrEqual(request.maxLng)
	})

	it('is idempotent — snapping an already snapped box changes nothing', () => {
		const request = requestAt(50.0871, 14.4203, '14')
		const grid = calculateMapGrid(request)
		const once = snapBoundsToGrid(request, grid)
		const twice = snapBoundsToGrid({ ...request, ...once }, grid)

		expect(twice).toEqual(once)
	})

	it('keeps the cell count within the feature budget when zoomed out', () => {
		const parsed = parseMapFeatureRequest({
			minLat: '-85', maxLat: '85', minLng: '-180', maxLng: '180',
			zoom: '18', maxFeatures: '900',
		})
		if (!parsed.value) throw new Error(parsed.error)
		const grid = calculateMapGrid(parsed.value)

		const cellsX = Math.floor(360 / grid.cellLng) + 2
		const cellsY = Math.floor(170 / grid.cellLat) + 2
		expect(cellsX * cellsY).toBeLessThanOrEqual(900)
	})
})

describe('bbox filter', () => {
	it('lists every 0.1 degree latitude band the box touches', () => {
		const { sql, params } = appendBoundsFilter('', [], {
			minLat: 50.05, maxLat: 50.25, minLng: 14.4, maxLng: 14.5,
		})
		expect(sql).toContain('IN (1400, 1401, 1402)')
		expect(sql).toContain('+t.lat >= ?')
		expect(params).toEqual([50.05, 50.25, 14.4, 14.5])
	})

	it('falls back to a plain range for continent-sized boxes', () => {
		const { sql } = appendBoundsFilter('', [], { minLat: -60, maxLat: 70, minLng: -180, maxLng: 180 })
		expect(sql).not.toContain(' IN (')
		expect(sql).toContain('t.lat >= ?')
	})

	it('only trusts a hit inside the circle, not in the corner of its box', () => {
		const origin = { lat: 50, lng: 14 }
		const box = radiusBounds(origin, 1)
		expect(isWithinRadius(origin, { lat: box.maxLat, lng: 14 }, 1)).toBe(true)
		expect(isWithinRadius(origin, { lat: box.maxLat, lng: box.maxLng }, 1)).toBe(false)
		expect(isWithinRadius(origin, { lat: -50, lng: -170 }, 180)).toBe(true)
	})
})

describe('toilet style filter SQL', () => {
	const base = appendMapFilters('SELECT 1 WHERE 1 = 1', [], parseMapFilters({}))

	it('adds nothing when no style is requested or the value is unknown', () => {
		expect(base.sql).toBe('SELECT 1 WHERE 1 = 1')
		expect(base.params).toEqual([])
		const unknown = appendMapFilters('SELECT 1 WHERE 1 = 1', [], parseMapFilters({ toiletStyle: 'throne' }))
		expect(unknown).toEqual(base)
	})

	// A 'both' toilet has a seated and a squat toilet, so it matches either filter.
	it.each(['seated', 'squat'])('lets a "both" toilet through the %s filter', (style) => {
		const filtered = appendMapFilters('SELECT 1 WHERE 1 = 1', [], parseMapFilters({ toiletStyle: style }))
		// Only this one fragment is added, with exactly one bound parameter.
		expect(filtered.sql).toBe(`${base.sql} AND t.toilet_style IN (?, 'both')`)
		expect(filtered.params).toEqual([style])
	})

	it('keeps strict equality for the "both" filter', () => {
		const filtered = appendMapFilters('SELECT 1 WHERE 1 = 1', [], parseMapFilters({ toiletStyle: 'both' }))
		expect(filtered.sql).toBe(`${base.sql} AND t.toilet_style = ?`)
		expect(filtered.params).toEqual(['both'])
	})

	it('keeps the style parameter between the rating and the flag parameters', () => {
		const filtered = appendMapFilters(
			'SELECT 1 WHERE 1 = 1',
			['first'],
			parseMapFilters({ minRating: '4', toiletStyle: 'squat', wheelchairOnly: '1' }),
		)
		expect(filtered.params).toEqual(['first', 4, 'squat'])
		expect(filtered.sql.indexOf('t.rating >= ?')).toBeLessThan(filtered.sql.indexOf("t.toilet_style IN (?, 'both')"))
		expect(filtered.sql.indexOf("t.toilet_style IN (?, 'both')")).toBeLessThan(filtered.sql.indexOf('t.wheelchair != 0'))
	})
})
