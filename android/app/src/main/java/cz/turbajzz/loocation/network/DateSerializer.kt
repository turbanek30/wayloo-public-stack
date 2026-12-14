package cz.turbajzz.loocation.network

import kotlinx.serialization.KSerializer
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.util.*

object DateSerializer : KSerializer<Date> {
    private val formatters = listOf(
        DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss").withZone(ZoneOffset.UTC),
        DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'").withZone(ZoneOffset.UTC),
        DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss'Z'").withZone(ZoneOffset.UTC)
    )

    private val outputFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss").withZone(ZoneOffset.UTC)

    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("Date", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: Date) {
        encoder.encodeString(outputFormatter.format(value.toInstant()))
    }

    override fun deserialize(decoder: Decoder): Date {
        val dateStr = decoder.decodeString()
        for (formatter in formatters) {
            try {
                val temporal = formatter.parse(dateStr)
                val instant = try {
                    Instant.from(temporal)
                } catch (_: DateTimeParseException) {
                    LocalDateTime.from(temporal).toInstant(ZoneOffset.UTC)
                }
                return Date.from(instant)
            } catch (_: Exception) {
                continue
            }
        }
        throw IllegalArgumentException("Invalid date format: $dateStr")
    }
}
