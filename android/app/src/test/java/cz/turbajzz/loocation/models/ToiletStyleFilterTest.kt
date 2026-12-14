package cz.turbajzz.loocation.models

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A `both` toilet has a seated AND a squat toilet (owner decision 2026-10-11), so it passes
 * the seated and the squat filter. Mirrors the Worker's `toilet_style IN (?, 'both')`.
 */
class ToiletStyleFilterTest {

    private fun toilet(style: ToiletStyle?) = ToiletDTO(
        id = "t1", name = "WC", type = ToiletType.PUBLIC, rating = 3,
        lat = 50.0, lng = 14.0, toiletStyle = style
    )

    // filter -> style -> expected to be shown
    private val expected: Map<ToiletStyle, Map<ToiletStyle, Boolean>> = mapOf(
        ToiletStyle.SEATED to mapOf(
            ToiletStyle.SEATED to true, ToiletStyle.SQUAT to false, ToiletStyle.BOTH to true
        ),
        ToiletStyle.SQUAT to mapOf(
            ToiletStyle.SEATED to false, ToiletStyle.SQUAT to true, ToiletStyle.BOTH to true
        ),
        ToiletStyle.BOTH to mapOf(
            ToiletStyle.SEATED to false, ToiletStyle.SQUAT to false, ToiletStyle.BOTH to true
        )
    )

    @Test
    fun `a both toilet matches the seated and the squat filter`() {
        assertTrue(MapFilterRequest(toiletStyle = ToiletStyle.SEATED).matches(toilet(ToiletStyle.BOTH)))
        assertTrue(MapFilterRequest(toiletStyle = ToiletStyle.SQUAT).matches(toilet(ToiletStyle.BOTH)))
    }

    @Test
    fun `a seated toilet never matches the squat filter and vice versa`() {
        assertFalse(MapFilterRequest(toiletStyle = ToiletStyle.SQUAT).matches(toilet(ToiletStyle.SEATED)))
        assertFalse(MapFilterRequest(toiletStyle = ToiletStyle.SEATED).matches(toilet(ToiletStyle.SQUAT)))
    }

    @Test
    fun `the both filter keeps only both toilets`() {
        val filter = MapFilterRequest(toiletStyle = ToiletStyle.BOTH)
        assertTrue(filter.matches(toilet(ToiletStyle.BOTH)))
        assertFalse(filter.matches(toilet(ToiletStyle.SEATED)))
        assertFalse(filter.matches(toilet(ToiletStyle.SQUAT)))
    }

    @Test
    fun `no style filter accepts every style`() {
        val filter = MapFilterRequest()
        ToiletStyle.entries.forEach { assertTrue(filter.matches(toilet(it))) }
    }

    @Test
    fun `full matrix agrees with the Worker rule`() {
        expected.forEach { (filter, byStyle) ->
            byStyle.forEach { (style, shown) ->
                assertEquals("$style toilet with $filter filter", shown, style.matchesFilter(filter))
                assertEquals(
                    "$style toilet with $filter filter",
                    shown,
                    MapFilterRequest(toiletStyle = filter).matches(toilet(style))
                )
            }
        }
    }

    @Test
    fun `the query parameter is unchanged, so the server applies the same rule`() {
        assertEquals("seated", MapFilterRequest(toiletStyle = ToiletStyle.SEATED).toQueryMap()["toiletStyle"])
        assertEquals("both", MapFilterRequest(toiletStyle = ToiletStyle.BOTH).toQueryMap()["toiletStyle"])
    }
}
