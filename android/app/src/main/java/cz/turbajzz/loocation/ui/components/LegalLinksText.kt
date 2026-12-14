package cz.turbajzz.loocation.ui.components

import androidx.annotation.StringRes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.utils.LegalLinks

/**
 * Shows [template] with `%1$s` replaced by a link to the Terms of Service and `%2$s` by a
 * link to the Privacy Policy. Translations may use either placeholder, both or in any order.
 */
@Composable
fun LegalLinksText(
    @StringRes template: Int,
    modifier: Modifier = Modifier,
    style: TextStyle = MaterialTheme.typography.bodySmall,
    color: Color = MaterialTheme.colorScheme.onSurfaceVariant,
    textAlign: TextAlign? = null
) {
    val raw = stringResource(template)
    val links = mapOf(
        "1" to (stringResource(R.string.settings_terms) to LegalLinks.terms),
        "2" to (stringResource(R.string.settings_privacy_policy) to LegalLinks.privacyPolicy)
    )
    val linkStyles = TextLinkStyles(
        SpanStyle(color = MaterialTheme.colorScheme.primary, textDecoration = TextDecoration.Underline)
    )
    val text = buildAnnotatedString {
        var last = 0
        Regex("%([12])\\\$s").findAll(raw).forEach { match ->
            append(raw.substring(last, match.range.first))
            val (label, url) = links.getValue(match.groupValues[1])
            withLink(LinkAnnotation.Url(url, linkStyles)) { append(label) }
            last = match.range.last + 1
        }
        append(raw.substring(last))
    }
    Text(text = text, modifier = modifier, style = style, color = color, textAlign = textAlign)
}
