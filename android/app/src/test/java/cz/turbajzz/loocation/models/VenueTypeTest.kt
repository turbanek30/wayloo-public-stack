package cz.turbajzz.loocation.models

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VenueTypeTest {
    @Test
    fun `weekly detail keeps closed days and amenities without flattening weekdays`() {
        val raw = """{"id":"weekly","name":"Library","type":"other","lat":40.7,"lng":-73.8,"opening_hours":"Su off; Mo off; Tu 13:00-18:00; We 10:00-18:00; Th 12:00-20:00; Fr 10:00-18:00; Sa 10:00-17:00","baby_changing":1}"""
        val dto = json.decodeFromString<ToiletDTO>(raw)
        assertTrue(dto.openingHours!!.contains("Mo off"))
        assertEquals(dto.openingHours, dto.toDomain().openingHours)
        assertNull(dto.openFrom)
        assertTrue(dto.toDomain().babyChanging)
        val note = "Ask staff for a key.\nListed opening hours: Sun closed; Mon closed."
        assertEquals("Ask staff for a key.", dto.copy(note = note).displayNote)
        assertEquals(note, dto.copy(note = note, openingHours = null).displayNote)
        assertEquals(note, dto.copy(note = note, openFrom = "09:00", openTo = "17:00").displayNote)
    }

    // Same settings as RetrofitClient.
    private val json = Json {
        ignoreUnknownKeys = true
        coerceInputValues = true
    }

    private fun pin(id: String, venue: String?): String {
        val venueField = venue?.let { ""","venue_type":"$it"""" } ?: ""
        return """{"kind":"pin","id":"$id","lat":50.0,"lng":14.0,"count":1,
            "toilet":{"id":"$id","name":"WC","type":"public","lat":50.0,"lng":14.0$venueField}}"""
    }

    @Test
    fun `known, unknown and missing venues all decode without failing the response`() {
        val body = """{"features":[${pin("a", "library")},${pin("b", "beach")},${pin("c", null)}]}"""
        val toilets = json.decodeFromString<MapFeaturesResponseDTO>(body).features.map { it.toilet!! }
        assertEquals(VenueType.LIBRARY, toilets[0].venueType)
        assertNull(toilets[1].venueType)
        assertNull(toilets[2].venueType)
        assertEquals(VenueType.LIBRARY, toilets[0].toDomain().venueType)
    }

    @Test
    fun `a new toilet sends venue_type only when one was picked`() {
        val base = ToiletDTO(id = "t1", name = "WC", type = ToiletType.PUBLIC, lat = 50.0, lng = 14.0)
        val without = json.parseToJsonElement(json.encodeToString(listOf(base))).jsonArray[0].jsonObject
        assertFalse(without.containsKey("venue_type"))
        val with = json.parseToJsonElement(json.encodeToString(listOf(base.copy(venueTypeId = "rest_area"))))
            .jsonArray[0].jsonObject
        assertEquals("rest_area", with["venue_type"]?.jsonPrimitive?.content)
    }

    @Test
    fun `venue filter is sent sorted and only when set, and matches like the Worker`() {
        assertFalse(MapFilterRequest().toQueryMap().containsKey("venueTypes"))
        val filter = MapFilterRequest(venueTypes = setOf(VenueType.REST_AREA, VenueType.LIBRARY))
        assertEquals("library,rest_area", filter.toQueryMap()["venueTypes"])

        val base = ToiletDTO(id = "t1", name = "WC", type = ToiletType.PUBLIC, lat = 50.0, lng = 14.0)
        assertTrue(filter.matches(base.copy(venueTypeId = "library")))
        assertFalse(filter.matches(base.copy(venueTypeId = "park")))
        assertFalse(filter.matches(base))
        assertTrue(MapFilterRequest().matches(base))
    }
}
