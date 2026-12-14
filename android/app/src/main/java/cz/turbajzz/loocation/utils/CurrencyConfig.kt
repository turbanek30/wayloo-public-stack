package cz.turbajzz.loocation.utils

import java.util.Currency
import java.util.Locale

object CurrencyConfig {
    data class Spec(val code: String, val maxPrice: Float, val step: Float)

    val SUPPORTED: List<Spec> = listOf(
        Spec("CZK", 50f, 5f),
        Spec("EUR", 5f, 0.5f),
        Spec("USD", 5f, 0.5f),
        Spec("GBP", 5f, 0.5f),
        Spec("SEK", 50f, 5f),
        Spec("INR", 100f, 10f),
        Spec("JPY", 500f, 50f),
    )

    fun specOf(code: String): Spec =
        SUPPORTED.firstOrNull { it.code == code } ?: fallbackSpec(code)

    /**
     * Range for a currency we don't have a hand-tuned spec for. Since [defaultCode]
     * reads the device region, this is the normal path for most locales, so a flat
     * "max 20" would make a real fee impossible to enter in KRW, HUF, IDR, VND or CLP.
     * Scale from the currency's fraction digits instead: currencies with no minor unit
     * need a range two orders of magnitude larger.
     */
    private fun fallbackSpec(code: String): Spec {
        val fractionDigits = runCatching { Currency.getInstance(code).defaultFractionDigits }
            .getOrDefault(2)
        return when {
            fractionDigits <= 0 -> Spec(code, 2000f, 100f)  // KRW, HUF, VND, CLP, ISK…
            else -> Spec(code, 20f, 0.5f)                   // decimal currencies
        }
    }

    /** Uses the device region instead of assuming the app is used in Czechia. */
    fun defaultCode(locale: Locale = Locale.getDefault()): String =
        runCatching { Currency.getInstance(locale).currencyCode }.getOrDefault("USD")

    fun availableCurrencies(locale: Locale = Locale.getDefault()): List<Spec> {
        val localCode = defaultCode(locale)
        return if (SUPPORTED.any { it.code == localCode }) SUPPORTED
        else listOf(specOf(localCode)) + SUPPORTED
    }

    fun snap(value: Float, spec: Spec): Float {
        val clamped = value.coerceIn(0f, spec.maxPrice)
        val steps = Math.round(clamped / spec.step)
        return (steps * spec.step).coerceIn(0f, spec.maxPrice)
    }
}
