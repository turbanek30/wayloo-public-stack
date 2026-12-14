// Cache API keys built from parsed request values, never from the raw URL.
//
// With the raw URL as the key, any extra query parameter (`?x=<random>`) or a
// different parameter order is a cache miss, and every miss reads D1. Building
// the key only from the values the response actually depends on means junk
// parameters cannot bust the cache, and identical queries share one entry.

export function canonicalCacheKey(
	requestURL: string,
	name: string,
	values: Record<string, string | number | boolean | null | undefined>,
): Request {
	const url = new URL(requestURL)
	const params = new URLSearchParams()
	for (const key of Object.keys(values).sort()) {
		const value = values[key]
		if (value === null || value === undefined || value === false) continue
		params.set(key, String(value))
	}
	// A path no route serves, so a key can never collide with a real request URL.
	return new Request(`${url.origin}/__cache/v2/${name}?${params.toString()}`, { method: 'GET' })
}
