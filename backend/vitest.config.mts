import { defineConfig } from 'vitest/config'

// The published modules are pure query builders, so their tests run in plain Node.
// The full Worker (routes, auth, admin) is not part of this repository.
export default defineConfig({
	test: {
		include: ['test/**/*.spec.ts'],
	},
})
