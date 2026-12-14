// rating=0 (or NULL) is the import sentinel for an unrated toilet, not a vote.
// A positive base rating represents the original submission/imported rating.
const baseCount = 'CASE WHEN t.rating BETWEEN 1 AND 5 THEN 1 ELSE 0 END'
const baseRating = 'CASE WHEN t.rating BETWEEN 1 AND 5 THEN t.rating ELSE 0 END'

export const RATING_SUMMARY_SQL = `
  COALESCE((COALESCE(SUM(r.rating), 0) + ${baseRating}) * 1.0
    / NULLIF(COUNT(r.id) + ${baseCount}, 0), 0) AS avg_rating,
  COUNT(r.id) + ${baseCount} AS review_count
`
