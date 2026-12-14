package cz.turbajzz.loocation.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.StarOutline
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cz.turbajzz.loocation.ui.theme.LooStarYellow

/**
 * 5-star rating — read-only when `onRatingChange` is null, interactive otherwise.
 */
@Composable
fun StarRating(
    rating: Int,
    modifier: Modifier = Modifier,
    max: Int = 5,
    size: Dp = 20.dp,
    onRatingChange: ((Int) -> Unit)? = null,
    activeColor: Color = LooStarYellow,
    inactiveColor: Color = Color.Gray.copy(alpha = 0.4f)
) {
    Row(modifier = modifier) {
        for (i in 1..max) {
            val filled = i <= rating
            val starModifier = Modifier
                .size(size)
                .let { m ->
                    if (onRatingChange != null) m.clickable { onRatingChange(i) } else m
                }
            Icon(
                imageVector = if (filled) Icons.Filled.Star else Icons.Outlined.StarOutline,
                contentDescription = null,
                tint = if (filled) activeColor else inactiveColor,
                modifier = starModifier
            )
        }
    }
}
