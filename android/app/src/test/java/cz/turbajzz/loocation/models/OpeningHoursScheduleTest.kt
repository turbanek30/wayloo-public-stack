package cz.turbajzz.loocation.models

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.time.Instant
import java.util.TimeZone

/**
 * Mirrors ios/urinoMAPATests/OpeningHoursTests.swift. Every instant is fixed; the JVM
 * default zone is set to Prague so a test that quietly used the phone's zone would fail.
 *
 * Calendar used below: 2026-10-10 is a Saturday, 2026-10-11 a Sunday, 2026-10-12 a
 * Monday. New York is on EDT (UTC-4) until 2026-11-01.
 */
class OpeningHoursScheduleTest {

    private val newYork = "America/New_York"
    private lateinit var originalZone: TimeZone

    @Before
    fun setPhoneZone() {
        originalZone = TimeZone.getDefault()
        TimeZone.setDefault(TimeZone.getTimeZone("Europe/Prague"))
    }

    @After
    fun restorePhoneZone() {
        TimeZone.setDefault(originalZone)
    }

    private fun at(text: String): Instant = Instant.parse(text)

    private fun schedule(
        from: String? = "09:00",
        to: String? = "17:00",
        weekend: Pair<String, String>? = null,
        zone: String? = newYork,
        raw: String? = null,
        week: List<OpeningHoursDayDTO>? = null
    ) = OpeningHoursSchedule(
        timezone = zone, week = week, raw = raw, from = from, to = to,
        weekendFrom = weekend?.first, weekendTo = weekend?.second
    )

    private fun row(
        weekday: Int?,
        closed: Boolean = false,
        from: String? = "08:00",
        to: String? = "16:00",
        zone: String? = newYork,
        isClosed: Int? = if (closed) 1 else 0,
        seasonal: Boolean = false
    ) = OpeningHoursDayDTO(
        weekday = weekday,
        isClosed = isClosed,
        openFrom = if (closed) null else from,
        openTo = if (closed) null else to,
        timezone = zone,
        scope = "restroom",
        qualifier = if (seasonal) "Standard hours; closing may be later seasonally." else null
    )

    private fun week(
        from: String? = "08:00",
        to: String? = "16:00",
        seasonal: Boolean = false,
        closed: Set<Int> = emptySet()
    ) = (1..7).map { row(it, closed = it in closed, from = from, to = to, seasonal = seasonal) }

    private fun toilet(
        zone: String? = newYork,
        from: String? = "09:00",
        to: String? = "17:00",
        raw: String? = null,
        week: List<OpeningHoursDayDTO>? = null
    ) = ToiletDTO(
        id = "t1", name = "WC", type = ToiletType.PUBLIC, lat = 40.7, lng = -73.9,
        timezone = zone, openFrom = from, openTo = to, openingHours = raw, openingWeek = week
    )

    // MARK: Unknown data

    @Test
    fun `no hours at all is unknown, with or without a zone`() {
        val instant = at("2026-10-12T14:00:00Z")
        assertNull(toilet(zone = null, from = null, to = null).isOpenNow(instant))
        assertNull(toilet(zone = newYork, from = null, to = null).isOpenNow(instant))
        assertTrue(toilet(zone = null, from = null, to = null).passesOpenNowFilter(instant))
        assertTrue(toilet(zone = newYork, from = null, to = null).passesOpenNowFilter(instant))
    }

    @Test
    fun `hours without a zone are unknown and never use the phone zone`() {
        // These instants fall inside 09:00-17:00 in some zone and outside it in others, so
        // any fallback to the phone zone (Prague here) or UTC would give a boolean.
        val noZone = toilet(zone = null)
        for (instant in listOf("2026-10-12T14:00:00Z", "2026-10-12T03:00:00Z", "2026-10-12T21:30:00Z")) {
            assertNull(noZone.isOpenNow(at(instant)))
            assertTrue(noZone.passesOpenNowFilter(at(instant)))
        }
    }

    @Test
    fun `an invalid zone id is unknown`() {
        val instant = at("2026-10-12T14:00:00Z")
        assertNull(schedule(zone = "Not/AZone").isOpen(instant))
        assertNull(schedule(zone = "").isOpen(instant))
        assertTrue(toilet(zone = "Not/AZone").passesOpenNowFilter(instant))
    }

    @Test
    fun `malformed legacy times are unknown`() {
        val instant = at("2026-10-12T14:00:00Z")
        assertNull(schedule("25:00", "26:00").isOpen(instant))
        assertNull(schedule("09:00", "09:00").isOpen(instant))
        assertNull(schedule("9:60", "17:00").isOpen(instant))
        assertNull(schedule("09:00", "24:00x").isOpen(instant))
        assertNull(schedule("009:00", "17:00").isOpen(instant))
        assertNull(schedule("09:0", "17:00").isOpen(instant))
        assertNull(schedule("٠٩:٠٠", "17:00").isOpen(instant)) // non-ASCII digits
        assertNull(schedule("24:00", "17:00").isOpen(instant)) // 24:00 is an end only
        // An empty string is not treated as missing; it simply fails to parse.
        assertNull(schedule("", "").isOpen(instant))
        assertNull(schedule("09:00", null).isOpen(instant))
    }

    @Test
    fun `single digit hour is accepted and 24 00 closes at midnight`() {
        assertEquals(true, schedule("9:00", "24:00").isOpen(at("2026-10-13T03:59:59Z")))
        assertEquals(false, schedule("9:00", "24:00").isOpen(at("2026-10-13T04:00:00Z")))
        assertEquals(true, schedule("00:00", "24:00").isOpen(at("2026-10-12T23:59:59Z")))
    }

    // MARK: The toilet's own clock

    @Test
    fun `known closed in the toilet zone`() {
        val closed = toilet()
        val instant = at("2026-10-12T23:00:00Z") // 19:00 in New York
        assertEquals(false, closed.isOpenNow(instant))
        assertFalse(closed.passesOpenNowFilter(instant))
    }

    @Test
    fun `known open in the toilet zone, whatever the phone zone is`() {
        val instant = at("2026-10-12T14:00:00Z") // 10:00 in New York
        for (phone in listOf("Europe/Prague", "America/Los_Angeles", "Asia/Tokyo")) {
            TimeZone.setDefault(TimeZone.getTimeZone(phone))
            assertEquals(phone, true, schedule().isOpen(instant))
            assertEquals(phone, true, toilet().isOpenNow(instant))
            assertTrue(phone, toilet().passesOpenNowFilter(instant))
            // Prague is already Saturday, New York is still Friday 20:30.
            val friday = schedule("08:00", "21:00", weekend = "12:00" to "18:00")
            assertEquals(phone, true, friday.isOpen(at("2026-10-10T00:30:00Z")))
        }
    }

    @Test
    fun `opening is inclusive and closing is exclusive`() {
        assertEquals(false, schedule().isOpen(at("2026-10-12T12:59:59Z")))
        assertEquals(true, schedule().isOpen(at("2026-10-12T13:00:00Z")))
        assertEquals(true, schedule().isOpen(at("2026-10-12T20:59:59Z")))
        assertEquals(false, schedule().isOpen(at("2026-10-12T21:00:00Z")))
        assertEquals(false, schedule().isOpen(at("2026-10-12T21:00:30Z")))
    }

    @Test
    fun `overnight interval carries into the next day, also across the weekend boundary`() {
        val s = schedule("22:00", "06:00", weekend = "10:00" to "18:00")
        assertEquals(true, s.isOpen(at("2026-10-10T03:00:00Z"))) // Friday 23:00, starts tonight
        assertEquals(true, s.isOpen(at("2026-10-10T05:00:00Z"))) // Saturday 01:00, Friday carry
        assertEquals(false, s.isOpen(at("2026-10-10T10:00:00Z"))) // Saturday 06:00, carry ended
        assertEquals(true, s.isOpen(at("2026-10-10T18:00:00Z"))) // Saturday 14:00, weekend hours
        assertEquals(false, s.isOpen(at("2026-10-11T05:00:00Z"))) // Sunday 01:00, Saturday has no carry
        assertEquals(false, s.isOpen(at("2026-10-12T05:00:00Z"))) // Monday 01:00, Sunday has no carry
        assertEquals(true, s.isOpen(at("2026-10-13T05:00:00Z"))) // Tuesday 01:00, Monday carry
        val weekdayOnly = schedule("22:00", "06:00")
        assertEquals(true, weekdayOnly.isOpen(at("2026-10-13T05:00:00Z"))) // Tuesday 01:00
        assertEquals(false, weekdayOnly.isOpen(at("2026-10-13T10:00:00Z"))) // Tuesday 06:00
    }

    // MARK: Weekend rules

    @Test
    fun `half filled weekend pair is unknown on weekend days`() {
        val half = OpeningHoursSchedule(timezone = newYork, from = "09:00", to = "17:00", weekendFrom = "10:00")
        assertNull(half.isOpen(at("2026-10-10T16:00:00Z"))) // Saturday noon
        assertNull(half.isOpen(at("2026-10-11T16:00:00Z"))) // Sunday noon
        assertEquals(true, half.isOpen(at("2026-10-12T16:00:00Z"))) // Monday noon
        // Monday 01:00: today is fine, but yesterday (Sunday) is unknown.
        assertNull(half.isOpen(at("2026-10-12T05:00:00Z")))
    }

    @Test
    fun `weekend hours replace weekday hours on Saturday and Sunday`() {
        val s = schedule("09:00", "17:00", weekend = "12:00" to "18:00")
        assertEquals(false, s.isOpen(at("2026-10-10T15:00:00Z"))) // Saturday 11:00
        assertEquals(true, s.isOpen(at("2026-10-10T17:00:00Z"))) // Saturday 13:00
        assertEquals(true, s.isOpen(at("2026-10-12T14:00:00Z"))) // Monday 10:00
    }

    // MARK: Weekly rows

    @Test
    fun `explicitly closed day is closed and overrides legacy hours`() {
        val s = schedule("00:00", "23:59", week = week(closed = setOf(1, 7)))
        assertEquals(false, s.isOpen(at("2026-10-11T16:00:00Z"))) // Sunday
        assertEquals(false, s.isOpen(at("2026-10-12T16:00:00Z"))) // Monday
        assertEquals(true, s.isOpen(at("2026-10-13T16:00:00Z"))) // Tuesday noon
    }

    @Test
    fun `open row is open inside its interval`() {
        assertEquals(true, schedule(week = week()).isOpen(at("2026-10-12T16:00:00Z"))) // 12:00
        assertEquals(false, schedule(week = week()).isOpen(at("2026-10-12T21:00:00Z"))) // 17:00
    }

    @Test
    fun `closed day stays closed when the previous day times are unknown`() {
        val s = schedule(week = week(from = null, to = null, closed = setOf(1, 7)))
        assertEquals(false, s.isOpen(at("2026-10-11T16:00:00Z")))
        assertEquals(false, s.isOpen(at("2026-10-12T16:00:00Z")))
        assertNull(s.isOpen(at("2026-10-13T16:00:00Z")))
    }

    @Test
    fun `weekly overnight row still carries into a closed following day`() {
        val rows = week(closed = setOf(6, 7)).toMutableList()
        rows[4] = row(5, from = "22:00", to = "06:00")
        assertEquals(true, schedule(week = rows).isOpen(at("2026-10-10T05:00:00Z"))) // Saturday 01:00
        assertEquals(false, schedule(week = rows).isOpen(at("2026-10-10T10:00:00Z"))) // Saturday 06:00
    }

    @Test
    fun `missing row for today, or open row without times, is unknown`() {
        assertNull(schedule(week = week().take(1)).isOpen(at("2026-10-13T14:00:00Z"))) // Tuesday
        assertNull(schedule(week = week(from = null, to = null)).isOpen(at("2026-10-12T14:00:00Z")))
        assertTrue(toilet(week = week().take(1)).passesOpenNowFilter(at("2026-10-13T14:00:00Z")))
    }

    @Test
    fun `seasonal qualifier makes the time after standard closing uncertain`() {
        val s = schedule(week = week(seasonal = true))
        assertEquals(false, s.isOpen(at("2026-10-12T11:00:00Z"))) // 07:00, before opening
        assertEquals(true, s.isOpen(at("2026-10-12T15:00:00Z"))) // 11:00
        assertNull(s.isOpen(at("2026-10-12T20:00:00Z"))) // 16:00, standard end
        assertNull(s.isOpen(at("2026-10-12T21:00:00Z"))) // 17:00
        assertTrue(toilet(week = week(seasonal = true)).passesOpenNowFilter(at("2026-10-12T20:00:00Z")))
        assertFalse(toilet(week = week(seasonal = true)).passesOpenNowFilter(at("2026-10-12T11:00:00Z")))
    }

    @Test
    fun `a row in another zone, a duplicate day or a bad row makes the schedule unknown`() {
        val instant = at("2026-10-12T14:00:00Z")
        val otherZone = week().toMutableList().also { it[0] = row(1, zone = "Europe/Prague") }
        assertNull(schedule(week = otherZone).isOpen(instant))

        val duplicate = week().toMutableList().also { it[1] = row(1) }
        assertNull(schedule(week = duplicate).isOpen(instant))

        for (bad in listOf(
            row(null),
            row(0),
            row(8),
            row(1, isClosed = null),
            row(1, isClosed = 2),
            row(1, zone = null)
        )) {
            val rows = week().toMutableList().also { it[0] = bad }
            assertNull(schedule(week = rows).isOpen(instant))
            assertTrue(toilet(week = rows).passesOpenNowFilter(instant))
        }
    }

    // MARK: Source text

    @Test
    fun `24 7 and always closed need no zone`() {
        assertEquals(true, schedule(zone = null, raw = "24/7").isOpen(at("2026-10-12T23:59:59Z")))
        assertEquals(true, schedule(zone = null, raw = " 24/7 ").isOpen(at("2026-10-12T03:00:00Z")))
        assertEquals(false, schedule(zone = null, raw = "Mo-Su off").isOpen(at("2026-10-12T14:00:00Z")))
        assertEquals(false, schedule(zone = null, raw = "off").isOpen(at("2026-10-12T14:00:00Z")))
        assertEquals(false, schedule(zone = null, raw = "closed").isOpen(at("2026-10-12T14:00:00Z")))
        assertFalse(toilet(zone = null, from = null, to = null, raw = "Mo-Su off").passesOpenNowFilter(at("2026-10-12T14:00:00Z")))
        assertTrue(toilet(zone = null, from = null, to = null, raw = "24/7").passesOpenNowFilter(at("2026-10-12T14:00:00Z")))
    }

    @Test
    fun `unparsed source text wins over the legacy columns`() {
        val instant = at("2026-10-12T14:00:00Z") // would be open by the columns
        assertNull(schedule(raw = "Mo-Fr 09:00-17:00; PH off").isOpen(instant))
        assertNull(schedule(raw = "Mo-Fr 09:00-17:00; PH off").isOpen(at("2026-10-12T23:00:00Z")))
        assertTrue(toilet(raw = "Mo-Fr 09:00-17:00; PH off").passesOpenNowFilter(at("2026-10-12T23:00:00Z")))
        // Blank text does not count as a source rule.
        assertEquals(true, schedule(raw = "   ").isOpen(instant))
        assertEquals(true, schedule(raw = "").isOpen(instant))
    }

    @Test
    fun `24 7 text does not override weekly rows`() {
        // With rows present the text shortcut is skipped and the rows are evaluated.
        val rows = week(closed = setOf(1))
        assertEquals(false, schedule(week = rows, raw = "24/7").isOpen(at("2026-10-12T16:00:00Z")))
        assertEquals(true, schedule(week = rows, raw = "24/7").isOpen(at("2026-10-13T16:00:00Z")))
    }

    // MARK: Daylight saving

    @Test
    fun `spring forward and fall back follow the New York wall clock`() {
        val s = schedule("00:00", "04:00")
        assertEquals(true, s.isOpen(at("2026-03-08T06:30:00Z"))) // 01:30 EST
        assertEquals(true, s.isOpen(at("2026-03-08T07:30:00Z"))) // 03:30 EDT
        assertEquals(false, s.isOpen(at("2026-03-08T08:00:00Z"))) // 04:00 EDT
        val repeated = schedule("01:00", "02:00")
        assertEquals(true, repeated.isOpen(at("2026-11-01T05:30:00Z"))) // 01:30 EDT
        assertEquals(true, repeated.isOpen(at("2026-11-01T06:30:00Z"))) // 01:30 EST
        assertEquals(false, repeated.isOpen(at("2026-11-01T07:00:00Z"))) // 02:00 EST
    }

    @Test
    fun `southern hemisphere summer time`() {
        assertEquals(true, schedule("08:00", "17:00", zone = "Australia/Sydney").isOpen(at("2026-10-04T21:30:00Z")))
        assertEquals(false, schedule("08:00", "17:00", zone = "Australia/Sydney").isOpen(at("2026-10-05T06:00:00Z")))
    }

    // MARK: Decoding

    // Same settings as RetrofitClient.
    private val json = Json {
        ignoreUnknownKeys = true
        coerceInputValues = true
    }

    private val base = """"id":"t1","name":"WC","type":"public","lat":40.7,"lng":-73.9"""

    @Test
    fun `a toilet without the new keys decodes with nulls`() {
        val dto = json.decodeFromString<ToiletDTO>("""{$base,"open_from":"09:00","open_to":"17:00"}""")
        assertNull(dto.timezone)
        assertNull(dto.openingWeek)
        assertNull(dto.isOpenNow(at("2026-10-12T14:00:00Z")))
    }

    @Test
    fun `a malformed schedule row does not fail the response`() {
        val body = """{"features":[{"kind":"pin","id":"t1","lat":40.7,"lng":-73.9,"count":1,"toilet":{$base,
            "timezone":"America/New_York","opening_week":[
              {"weekday":1,"is_closed":0,"open_from":"08:00","open_to":"16:00","timezone":"America/New_York","scope":"restroom","qualifier":null,"future_key":true},
              {"weekday":null}]}}]}"""
        val dto = json.decodeFromString<MapFeaturesResponseDTO>(body).features.single().toilet!!
        assertEquals("America/New_York", dto.timezone)
        val rows = dto.openingWeek!!
        assertEquals(2, rows.size)
        assertEquals(OpeningHoursDayDTO(1, 0, "08:00", "16:00", "America/New_York", "restroom", null), rows[0])
        assertEquals(OpeningHoursDayDTO(), rows[1])
        // One invalid row makes the whole schedule unknown, so the toilet stays visible.
        assertNull(dto.isOpenNow(at("2026-10-12T16:00:00Z")))
        assertTrue(dto.passesOpenNowFilter(at("2026-10-12T16:00:00Z")))
    }

    @Test
    fun `wrongly typed rows or a non array week still decode`() {
        val wrongTypes = json.decodeFromString<ToiletDTO>(
            """{$base,"timezone":"America/New_York","opening_week":[{"weekday":"mon","is_closed":"no"},"x",null,7]}"""
        )
        assertEquals(4, wrongTypes.openingWeek!!.size)
        assertTrue(wrongTypes.openingWeek!!.all { it == OpeningHoursDayDTO() })
        assertNull(wrongTypes.isOpenNow(at("2026-10-12T16:00:00Z")))

        assertNull(json.decodeFromString<ToiletDTO>("""{$base,"opening_week":"oops"}""").openingWeek)
        assertNull(json.decodeFromString<ToiletDTO>("""{$base,"opening_week":{"a":1}}""").openingWeek)
        assertNull(json.decodeFromString<ToiletDTO>("""{$base,"opening_week":null,"timezone":null}""").openingWeek)
        assertEquals(emptyList<OpeningHoursDayDTO>(), json.decodeFromString<ToiletDTO>("""{$base,"opening_week":[]}""").openingWeek)
    }

    @Test
    fun `a toilet decoded from the server evaluates in its own zone`() {
        val week = (1..7).joinToString(",") {
            """{"weekday":$it,"is_closed":0,"open_from":"08:00","open_to":"16:00","timezone":"America/New_York","scope":"restroom","qualifier":null}"""
        }
        val dto = json.decodeFromString<ToiletDTO>("""{$base,"timezone":"America/New_York","opening_week":[$week]}""")
        assertEquals(true, dto.isOpenNow(at("2026-10-12T16:00:00Z")))
        assertEquals(false, dto.isOpenNow(at("2026-10-12T21:00:00Z")))
    }

    @Test
    fun `the new fields stay out of request bodies when unset and round trip when set`() {
        val plain = json.encodeToString(ToiletDTO(id = "t1", name = "WC", type = ToiletType.PUBLIC, lat = 1.0, lng = 2.0))
        assertFalse(plain.contains("timezone"))
        assertFalse(plain.contains("opening_week"))

        val withWeek = ToiletDTO(
            id = "t1", name = "WC", type = ToiletType.PUBLIC, lat = 1.0, lng = 2.0,
            timezone = newYork, openingWeek = week()
        )
        assertEquals(withWeek, json.decodeFromString<ToiletDTO>(json.encodeToString(withWeek)))
    }
}
