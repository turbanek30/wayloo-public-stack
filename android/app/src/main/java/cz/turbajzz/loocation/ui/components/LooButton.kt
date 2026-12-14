package cz.turbajzz.loocation.ui.components

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp

enum class LooButtonVariant { Primary, Secondary, Destructive, Text }

/**
 * Button matching iOS `PlayfulButtonStyle` — 14pt radius, semibold label, spring scale-down on press.
 */
@Composable
fun LooButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    variant: LooButtonVariant = LooButtonVariant.Primary,
    enabled: Boolean = true,
    compact: Boolean = false,
    leadingIcon: ImageVector? = null
) {
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) 0.95f else 1f,
        animationSpec = spring(dampingRatio = Spring.DampingRatioMediumBouncy, stiffness = Spring.StiffnessLow),
        label = "looButtonScale"
    )

    val padding = if (compact) PaddingValues(horizontal = 12.dp, vertical = 10.dp)
                  else PaddingValues(horizontal = 16.dp, vertical = 14.dp)

    val content: @Composable () -> Unit = {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
            if (leadingIcon != null) {
                Icon(leadingIcon, contentDescription = null, modifier = Modifier.size(if (compact) 16.dp else 18.dp))
                Spacer(Modifier.width(8.dp))
            }
            Text(
                text = text,
                style = if (compact) MaterialTheme.typography.labelLarge else MaterialTheme.typography.titleMedium
            )
        }
    }

    when (variant) {
        LooButtonVariant.Primary -> Button(
            onClick = onClick,
            modifier = modifier.scale(scale),
            enabled = enabled,
            shape = MaterialTheme.shapes.small,
            colors = ButtonDefaults.buttonColors(
                containerColor = MaterialTheme.colorScheme.primary,
                contentColor = MaterialTheme.colorScheme.onPrimary
            ),
            contentPadding = padding,
            interactionSource = interactionSource,
            content = { content() }
        )
        LooButtonVariant.Secondary -> OutlinedButton(
            onClick = onClick,
            modifier = modifier.scale(scale),
            enabled = enabled,
            shape = MaterialTheme.shapes.small,
            colors = ButtonDefaults.outlinedButtonColors(
                contentColor = MaterialTheme.colorScheme.primary
            ),
            contentPadding = padding,
            interactionSource = interactionSource,
            content = { content() }
        )
        LooButtonVariant.Destructive -> Button(
            onClick = onClick,
            modifier = modifier.scale(scale),
            enabled = enabled,
            shape = MaterialTheme.shapes.small,
            colors = ButtonDefaults.buttonColors(
                containerColor = MaterialTheme.colorScheme.error,
                contentColor = Color.White
            ),
            contentPadding = padding,
            interactionSource = interactionSource,
            content = { content() }
        )
        LooButtonVariant.Text -> TextButton(
            onClick = onClick,
            modifier = modifier.scale(scale),
            enabled = enabled,
            shape = MaterialTheme.shapes.small,
            colors = ButtonDefaults.textButtonColors(
                contentColor = MaterialTheme.colorScheme.primary
            ),
            contentPadding = padding,
            interactionSource = interactionSource,
            content = { content() }
        )
    }
}
