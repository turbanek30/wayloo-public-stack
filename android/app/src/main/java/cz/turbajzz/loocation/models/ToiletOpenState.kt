package cz.turbajzz.loocation.models

import java.time.DateTimeException
import java.time.Instant
import java.time.ZoneId

/**
 * Three-valued opening state of one toilet, evaluated in the toilet's OWN time zone.
 * Port of `OpeningHoursSchedule` in ios/urinoMAPA/Models/OpeningHours.swift and of the
 * Worker's backend/src/services/opening-hours.ts; keep the three in step, branch for
 * branch.
 *
 * `isOpen` returns `null` when the source cannot determine availability. A missing or
 * invalid zone never falls back to the phone's zone or to UTC. Intervals include their
 * start and exclude their end.
 *
 * @param timezone IANA zone id of the toilet (server field `timezone`).
 * @param week weekly rows (server field `opening_week`).
 * @param raw the `opening_hours` text.
 * @param from legacy `open_from` / `open_to` / `open_from_weekend` / `open_to_weekend`.
 */
class OpeningHoursSchedule(
    val timezone: String? = null,
    val week: List<OpeningHoursDayDTO>? = null,
    val raw: String? = null,
    val from: String? = null,
    val to: String? = null,
    val weekendFrom: String? = null,
    val weekendTo: String? = null
) {
    fun isOpen(at: Instant): Boolean? {
        val rows = week.orEmpty()
        if (rows.isEmpty()) {
            val rule = raw?.trim()
            if (rule == "24/7") return true
            if (rule == "Mo-Su off" || rule == "off" || rule == "closed") return false
        }
        val zoneName = timezone ?: return null
        val zone = try {
            ZoneId.of(zoneName)
        } catch (_: DateTimeException) {
            return null
        }
        val local = at.atZone(zone)
        val day = local.dayOfWeek.value // ISO: Monday = 1 ... Sunday = 7
        val previous = (day + 5) % 7 + 1
        val now = (local.hour * 60 + local.minute).toDouble() + local.second.toDouble() / 60

        val today: Day
        val yesterday: Day
        if (rows.isNotEmpty()) {
            val valid = rows.map { it.weekday }.toSet().size == rows.size &&
                rows.all {
                    it.weekday in 1..7 && it.isClosed in 0..1 && it.timezone == zoneName
                }
            if (!valid) return null
            today = dayRule(rows.firstOrNull { it.weekday == day })
            yesterday = dayRule(rows.firstOrNull { it.weekday == previous })
        } else {
            // Unparsed source rules may contain closed days, seasons or holidays.
            // Do not let a lossy weekday/weekend projection override them.
            if (raw?.trim()?.isEmpty() == false) return null
            today = legacyRule(day)
            yesterday = legacyRule(previous)
        }

        val current = today.state(now, previous = false)
        val carry = yesterday.state(now, previous = true)
        if (current == true || carry == true) return true
        if (today is Day.Closed) return false
        if (current == null || carry == null) return null
        return false
    }

    private sealed interface Day {
        object Closed : Day
        object Unknown : Day
        class Interval(val start: Double, val end: Double, val extended: Boolean) : Day
    }

    private fun Day.state(minute: Double, previous: Boolean): Boolean? = when (this) {
        Day.Closed -> false
        Day.Unknown -> null
        is Day.Interval -> when {
            previous -> start > end && minute < end
            minute >= start && (start > end || minute < end) -> true
            extended && start < end && minute >= end -> null
            else -> false
        }
    }

    private fun dayRule(row: OpeningHoursDayDTO?): Day {
        if (row == null) return Day.Unknown
        if (row.isClosed == 1) return Day.Closed
        return interval(
            row.openFrom,
            row.openTo,
            extended = row.qualifier?.contains("seasonally", ignoreCase = true) == true
        )
    }

    private fun legacyRule(day: Int): Day {
        if (day >= 6) {
            if ((weekendFrom == null) != (weekendTo == null)) return Day.Unknown
            if (weekendFrom != null) return interval(weekendFrom, weekendTo)
        }
        return interval(from, to)
    }

    private fun interval(from: String?, to: String?, extended: Boolean = false): Day {
        val start = minutes(from, end = false)
        val end = minutes(to, end = true)
        if (start == null || end == null || start == end) return Day.Unknown
        return Day.Interval(start, end, extended)
    }

    private companion object {
        /** "H:mm" or "HH:mm" in ASCII digits; "24:00" is allowed as an end only. */
        fun minutes(text: String?, end: Boolean): Double? {
            if (text == null) return null
            if (end && text == "24:00") return 1440.0
            val parts = text.split(":")
            if (parts.size != 2 || parts[0].length !in 1..2 || parts[1].length != 2) return null
            if (!parts.all { part -> part.all { it in '0'..'9' } }) return null
            val hour = parts[0].toInt()
            val minute = parts[1].toInt()
            if (hour !in 0..23 || minute !in 0..59) return null
            return (hour * 60 + minute).toDouble()
        }
    }
}

/** Builds the schedule from the fields the server sends for one toilet. */
fun ToiletDTO.openingSchedule(): OpeningHoursSchedule = OpeningHoursSchedule(
    timezone = timezone,
    week = openingWeek,
    raw = openingHours,
    from = openFrom,
    to = openTo,
    weekendFrom = openFromWeekend,
    weekendTo = openToWeekend
)

/** `true` open, `false` closed, `null` the hours are unknown. */
fun ToiletDTO.isOpenNow(now: Instant = Instant.now()): Boolean? = openingSchedule().isOpen(now)

/**
 * The client-side "Open now" filter. Unknown hours or an unknown zone pass; only a
 * schedule that says the toilet is closed right now is excluded. Same rule as the
 * Worker's open-now SQL and iOS.
 */
fun ToiletDTO.passesOpenNowFilter(now: Instant = Instant.now()): Boolean = isOpenNow(now) != false
