package cz.turbajzz.loocation.models

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.time.Instant
import java.time.LocalDateTime
import java.util.TimeZone

class MapFilterRequestTest {

    private val saturdayEvening = LocalDateTime.of(2026, 9, 26, 20, 5)

    private fun toilet(
        price: String? = null,
        priceValue: Double? = null,
        rating: Int? = 3,
        type: ToiletType = ToiletType.PUBLIC
    ) = ToiletDTO(
        id = "t1", name = "WC", type = type, rating = rating,
        price = price, priceValue = priceValue, lat = 50.0, lng = 14.0
    )

    @Test
    fun `no filters send no parameters, so the map URL stays cacheable`() {
        assertEquals(emptyMap<String, String>(), MapFilterRequest().toQueryMap(saturdayEvening))
    }

    @Test
    fun `clock is sent only with open now, in 24-hour ASCII form`() {
        val params = MapFilterRequest(openNowOnly = true).toQueryMap(saturdayEvening)
        assertEquals("1", params["openNowOnly"])
        assertEquals("20:05", params["localTime"])
        assertEquals("1", params["weekend"])
        assertFalse(MapFilterRequest(freeOnly = true).toQueryMap(saturdayEvening).containsKey("localTime"))
    }

    // Open now keeps toilets whose hours are unknown; only "closed right now" hides one.
    private val newYork = "America/New_York"
    private val tenInNewYork = Instant.parse("2026-10-12T14:00:00Z")
    private val sevenPmInNewYork = Instant.parse("2026-10-12T23:00:00Z")
    private val openNow = MapFilterRequest(openNowOnly = true)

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

    private fun hours(zone: String?, from: String? = "09:00", to: String? = "17:00") = ToiletDTO(
        id = "t1", name = "WC", type = ToiletType.PUBLIC, lat = 40.7, lng = -73.9,
        timezone = zone, openFrom = from, openTo = to
    )

    @Test
    fun `open now keeps toilets with unknown hours`() {
        val noHours = hours(zone = null, from = null, to = null)
        val noHoursWithZone = hours(zone = newYork, from = null, to = null)
        val noZone = hours(zone = null)
        val badZone = hours(zone = "Not/AZone")
        for (toilet in listOf(noHours, noHoursWithZone, noZone, badZone)) {
            assertEquals(null, toilet.isOpenNow(tenInNewYork))
            assertTrue(openNow.matches(toilet, tenInNewYork))
            assertTrue(openNow.matches(toilet, sevenPmInNewYork))
        }
    }

    @Test
    fun `open now hides only a toilet that is closed right now in its own zone`() {
        val toilet = hours(zone = newYork)
        assertFalse(openNow.matches(toilet, sevenPmInNewYork)) // 19:00 in New York
        assertTrue(openNow.matches(toilet, tenInNewYork)) // 10:00 in New York
        // Without the filter the closed toilet is still shown.
        assertTrue(MapFilterRequest().matches(toilet, sevenPmInNewYork))
    }

    @Test
    fun `open now ignores the phone zone`() {
        val toilet = hours(zone = newYork)
        // The phone zone is Prague here; both instants are chosen so Prague and New York
        // disagree.
        assertTrue(openNow.matches(toilet, Instant.parse("2026-10-12T15:30:00Z"))) // 11:30 NY, 17:30 Prague
        assertFalse(openNow.matches(toilet, Instant.parse("2026-10-12T10:00:00Z"))) // 06:00 NY, 12:00 Prague
    }

    @Test
    fun `types are sent sorted, and only when some are excluded`() {
        val params = MapFilterRequest(types = setOf(ToiletType.RESTAURANT, ToiletType.CAFE)).toQueryMap()
        assertEquals("cafe,restaurant", params["types"])
        assertFalse(MapFilterRequest().toQueryMap().containsKey("types"))
    }

    @Test
    fun `free matches the Worker rule`() {
        val free = MapFilterRequest(freeOnly = true)
        assertTrue(free.matches(toilet(price = null)))
        assertTrue(free.matches(toilet(price = "Zdarma")))
        assertTrue(free.matches(toilet(price = "10 CZK", priceValue = 0.0)))
        assertFalse(free.matches(toilet(price = "10 CZK")))
        assertFalse(free.matches(toilet(price = "Free", priceValue = 1.0)))
    }

    @Test
    fun `minimum rating compares the submitter rating`() {
        val filter = MapFilterRequest(minRating = 4)
        assertFalse(filter.matches(toilet(rating = 3)))
        assertFalse(filter.matches(toilet(rating = null)))
        assertTrue(filter.matches(toilet(rating = 4)))
        assertEquals("4", filter.toQueryMap()["minRating"])
    }

    @Test
    fun `server clusters decode with at least two points`() {
        val cluster = MapFeatureDTO(kind = "cluster", id = "c", lat = 1.0, lng = 2.0, count = 1).toDomain()
        assertEquals(MapFeature.Cluster(id = "c", lat = 1.0, lng = 2.0, count = 2), cluster)
        assertEquals(null, MapFeatureDTO(kind = "pin", id = "p", lat = 1.0, lng = 2.0).toDomain())
    }
}
