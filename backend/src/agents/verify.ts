import type { Bindings } from '../types'

interface EnrichmentResult {
	suggested_name: string | null
	is_likely_open: boolean | null
	confidence_boost: number
	data_quality: 'good' | 'partial' | 'poor'
	notes: string
}

interface VerifySummary {
	verified: number
	hidden: number
	osm_synced: number
	names_updated: number
	confidence_improved: number
	errors: number
}

interface ToiletToVerify {
	id: string
	name: string
	lat: number
	lng: number
	confidence_score: number
	wheelchair: number
	baby_changing: number
	toilet_style: string
	opening_hours: string | null
}

function delay(ms: number): Promise<void> {
	return new Promise(resolve => setTimeout(resolve, ms))
}

// ==========================================
// Overpass API — query nearby toilet nodes
// ==========================================
async function queryOverpass(lat: number, lon: number): Promise<any> {
	const query = `[out:json];node["amenity"="toilets"](around:50,${lat},${lon});out;`
	const res = await fetch('https://overpass-api.de/api/interpreter', {
		method: 'POST',
		headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
		body: `data=${encodeURIComponent(query)}`
	})
	if (!res.ok) return null
	return res.json()
}

// ==========================================
// Nominatim — reverse geocode
// ==========================================
async function queryNominatim(lat: number, lon: number): Promise<any> {
	const res = await fetch(
		`https://nominatim.openstreetmap.org/reverse?lat=${lat}&lon=${lon}&format=json`,
		{ headers: { 'User-Agent': 'LooCation-App/2.0' } }
	)
	if (!res.ok) return null
	return res.json()
}

// ==========================================
// Phase 2 — OSM tag sync
// ==========================================
function syncOsmTags(toilet: ToiletToVerify, osmData: any): { updates: string[], values: any[], synced: boolean, nameUpdated: boolean } {
	const updates: string[] = []
	const values: any[] = []
	let synced = false
	let nameUpdated = false

	const elements = osmData?.elements || []
	if (elements.length === 0) return { updates, values, synced, nameUpdated }

	// Use the closest OSM node (first result from around:50)
	const node = elements[0]
	const tags = node.tags || {}

	// name → name (only if D1 name is empty or generic)
	const genericNames = ['', 'veřejný záchod', 'public toilet', 'point']
	const currentName = (toilet.name || '').toLowerCase().trim()
	if (genericNames.includes(currentName)) {
		const osmName = tags.name || tags.operator || null
		if (osmName) {
			updates.push('name = ?')
			values.push(osmName)
			nameUpdated = true
			synced = true
		}
	}

	// opening_hours → opening_hours (store raw OSM string)
	if (tags.opening_hours) {
		updates.push('opening_hours = ?')
		values.push(tags.opening_hours)
		synced = true
	}

	// fee / charge → fee column (stored in price: "Free" or amount)
	if (tags.fee === 'no') {
		updates.push('price = ?')
		values.push('Free')
		synced = true
	} else if (tags.fee === 'yes') {
		const charge = tags.charge || 'Paid'
		updates.push('price = ?')
		values.push(charge)
		synced = true
	}

	// wheelchair → wheelchair (0/1)
	if (tags.wheelchair === 'yes' || tags.wheelchair === 'limited') {
		updates.push('wheelchair = ?')
		values.push(1)
		synced = true
	} else if (tags.wheelchair === 'no') {
		updates.push('wheelchair = ?')
		values.push(0)
		synced = true
	}

	// changing_table → baby_changing
	if (tags.changing_table === 'yes') {
		updates.push('baby_changing = ?')
		values.push(1)
		synced = true
	} else if (tags.changing_table === 'no') {
		updates.push('baby_changing = ?')
		values.push(0)
		synced = true
	}

	// toilets:disposal → toilet_style
	if (tags['toilets:disposal'] === 'flush') {
		updates.push('toilet_style = ?')
		values.push('seated')
		synced = true
	} else if (tags['toilets:disposal'] === 'pitlatrine') {
		updates.push('toilet_style = ?')
		values.push('squat')
		synced = true
	}

	// access → if private/no, hide
	if (tags.access === 'private' || tags.access === 'no') {
		updates.push('is_hidden = ?')
		values.push(1)
		synced = true
	}

	return { updates, values, synced, nameUpdated }
}

// ==========================================
// Phase 3 — Gemini enrichment
// ==========================================
async function askGeminiEnrich(env: Bindings, toilet: ToiletToVerify, osmData: any, addressData: any): Promise<EnrichmentResult | null> {
	const systemPrompt = `You are a data enrichment agent for a toilet finder app.
Given toilet data from OSM, return ONLY valid JSON (no markdown):
{
  "suggested_name": string | null,
  "is_likely_open": boolean | null,
  "confidence_boost": number (-20 to +20),
  "data_quality": "good" | "partial" | "poor",
  "notes": string (max 100 chars)
}
Rules:
- suggested_name: only if name is empty or generic
- is_likely_open: based on opening_hours if present, else null
- confidence_boost: +20 if 5+ useful tags, -20 if 0-1 tags or data older than 2 years
- data_quality: good = 5+ tags, partial = 2-4, poor = 0-1`

	const elements = osmData?.elements?.slice(0, 5) || []
	const userPrompt = `Toilet: "${toilet.name}" (lat: ${toilet.lat}, lng: ${toilet.lng})
OSM nearby toilets: ${JSON.stringify(elements)}
Address: ${JSON.stringify(addressData?.display_name || 'unknown')}`

	try {
		const res = await fetch(
			`https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-lite:generateContent?key=${env.GEMINI_API_KEY}`,
			{
				method: 'POST',
				headers: { 'Content-Type': 'application/json' },
				body: JSON.stringify({
					systemInstruction: { parts: [{ text: systemPrompt }] },
					contents: [{ parts: [{ text: userPrompt }] }]
				})
			}
		)
		if (!res.ok) return null

		const data = await res.json() as any
		const text = data?.candidates?.[0]?.content?.parts?.[0]?.text || ''
		const jsonMatch = text.match(/\{[\s\S]*?\}/)
		if (!jsonMatch) return null

		return JSON.parse(jsonMatch[0]) as EnrichmentResult
	} catch {
		return null
	}
}

// ==========================================
// Main agent — continuous verify
// ==========================================
export async function runVerifyAgent(env: Bindings, limit: number = 50): Promise<VerifySummary> {
	const db = env.DB
	const summary: VerifySummary = {
		verified: 0,
		hidden: 0,
		osm_synced: 0,
		names_updated: 0,
		confidence_improved: 0,
		errors: 0,
	}

	// Phase 4 — Smart selection with priority ordering
	const { results: toilets } = await db.prepare(`
		SELECT id, name, lat, lng, confidence_score, wheelchair, baby_changing, toilet_style, opening_hours
		FROM toilets
		WHERE (is_hidden = 0 OR is_hidden IS NULL)
		AND NOT (confidence_score > 80 AND last_verified_at > datetime('now', '-30 days'))
		ORDER BY
			CASE WHEN last_verified_at IS NULL THEN 0 ELSE 1 END ASC,
			CASE WHEN confidence_score < 40 THEN 0 ELSE 1 END ASC,
			last_verified_at ASC
		LIMIT ?
	`).bind(limit).all() as { results: ToiletToVerify[] }

	for (const toilet of toilets) {
		try {
			// Phase 5 — Rate-limited API calls
			// Overpass (1s delay)
			const osmData = await queryOverpass(toilet.lat, toilet.lng)
			await delay(1000)

			// Nominatim (1s delay)
			const addressData = await queryNominatim(toilet.lat, toilet.lng)
			await delay(1000)

			// Phase 2 — OSM tag sync
			const osmSync = syncOsmTags(toilet, osmData)
			if (osmSync.synced) {
				summary.osm_synced++
				if (osmSync.nameUpdated) summary.names_updated++
			}

			// Phase 3 — Gemini enrichment (4s delay for 15 RPM limit)
			const enrichment = await askGeminiEnrich(env, toilet, osmData, addressData)
			await delay(4000)

			// Build the final UPDATE
			const finalUpdates = [...osmSync.updates]
			const finalValues = [...osmSync.values]

			// Apply enrichment results
			let newConfidence = toilet.confidence_score ?? 50
			if (enrichment) {
				// suggested_name: use if current name is still empty/generic after OSM sync
				if (enrichment.suggested_name && !osmSync.nameUpdated) {
					const genericNames = ['', 'veřejný záchod', 'public toilet', 'point']
					if (genericNames.includes((toilet.name || '').toLowerCase().trim())) {
						finalUpdates.push('name = ?')
						finalValues.push(enrichment.suggested_name)
						summary.names_updated++
					}
				}

				// confidence_boost: clamp 0-100
				newConfidence = Math.max(0, Math.min(100, newConfidence + enrichment.confidence_boost))
				if (enrichment.confidence_boost > 0) summary.confidence_improved++

				// agent_notes: data_quality + notes
				finalUpdates.push('agent_notes = ?')
				finalValues.push(`[${enrichment.data_quality}] ${enrichment.notes}`)
			}

			// Always update verification metadata
			finalUpdates.push('confidence_score = ?')
			finalValues.push(newConfidence)

			finalUpdates.push('last_verified_at = datetime(\'now\')')

			const sources = JSON.stringify({
				osm_count: osmData?.elements?.length || 0,
				has_address: !!addressData?.display_name,
				data_quality: enrichment?.data_quality || 'unknown',
			})
			finalUpdates.push('verification_sources = ?')
			finalValues.push(sources)

			// Check if should hide (very low confidence after enrichment)
			if (newConfidence < 20) {
				finalUpdates.push('is_hidden = ?')
				finalValues.push(1)
				summary.hidden++
			}

			// Execute UPDATE
			finalValues.push(toilet.id)
			await db.prepare(
				`UPDATE toilets SET ${finalUpdates.join(', ')} WHERE id = ?`
			).bind(...finalValues).run()

			summary.verified++
		} catch (err) {
			console.error(`[VerifyAgent] Error for ${toilet.id}:`, err)
			summary.errors++
		}
	}

	// Phase 7 — Enhanced tracking
	await db.prepare(
		'INSERT INTO agent_runs (agent_type, ran_at, result) VALUES (?, datetime(\'now\'), ?)'
	).bind('verify_continuous', JSON.stringify(summary)).run()

	return summary
}
