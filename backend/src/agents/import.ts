import type { Bindings } from '../types'

interface ImportSummary {
	checked: number
	imported: number
	skipped: number
}

export async function runImportAgent(env: Bindings): Promise<ImportSummary> {
	const db = env.DB
	const summary: ImportSummary = { checked: 0, imported: 0, skipped: 0 }

	// Paused after the 2026-10-07 data-quality audit. The old path inferred WC
	// venues via a model/nearby brands and inserted an invented rating of 3.
	// Reviewed source batches live in scripts/toilet-import; no blind writes.
	await db.prepare('INSERT INTO agent_runs (agent_type, ran_at, result) VALUES (?, datetime(\'now\'), ?)')
		.bind('import', JSON.stringify({ ...summary, status: 'paused_source_review', reason: 'Use reviewed source-backed import batches' })).run()
	return summary

}
