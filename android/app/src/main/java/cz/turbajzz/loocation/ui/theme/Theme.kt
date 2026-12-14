package cz.turbajzz.loocation.ui.theme

import android.app.Activity
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat

// Every role is set explicitly. Material 3 components read roles the old scheme left
// out (secondaryContainer for selected chips and tonal buttons, surfaceContainer* for
// sheets, switches and dialogs), and the baseline fallbacks for those are purple.
private val LooLightColors: ColorScheme = lightColorScheme(
    primary = LooAccentDeep,
    onPrimary = Color.White,
    primaryContainer = LooAccentLight,
    onPrimaryContainer = LooOnAccentContainer,
    inversePrimary = LooAccent,
    secondary = LooSecondaryDeep,
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFD5F2EC),
    onSecondaryContainer = Color(0xFF0B2E27),
    tertiary = LooSuccessDeep,
    onTertiary = Color.White,
    tertiaryContainer = Color(0xFFD7F5DE),
    onTertiaryContainer = Color(0xFF0B3A19),
    background = LooLightBackground,
    onBackground = LooLightOnBackground,
    surface = LooLightSurface,
    onSurface = LooLightOnSurface,
    surfaceVariant = LooLightSurfaceVariant,
    onSurfaceVariant = LooLightOnSurfaceVariant,
    surfaceTint = LooAccentDeep,
    inverseSurface = Color(0xFF2C2C2E),
    inverseOnSurface = Color(0xFFF2F2F7),
    error = LooDangerDeep,
    onError = Color.White,
    errorContainer = Color(0xFFFFE3E0),
    onErrorContainer = Color(0xFF5F1111),
    outline = LooLightOutline,
    outlineVariant = LooLightOutlineVariant,
    scrim = Color.Black,
    surfaceBright = LooLightSurface,
    surfaceDim = Color(0xFFE3E3E8),
    surfaceContainerLowest = LooLightSurface,
    surfaceContainerLow = LooLightSurfaceContainerLow,
    surfaceContainer = LooLightSurfaceContainer,
    surfaceContainerHigh = LooLightSurfaceContainerHigh,
    surfaceContainerHighest = LooLightSurfaceVariant
)

private val LooDarkColors: ColorScheme = darkColorScheme(
    primary = LooAccent,
    onPrimary = Color(0xFF00382F),
    primaryContainer = Color(0xFF0E4A40),
    onPrimaryContainer = LooAccentLight,
    inversePrimary = LooAccentDeep,
    secondary = LooSecondary,
    onSecondary = Color(0xFF3A1D00),
    secondaryContainer = Color(0xFF1E3833),
    onSecondaryContainer = Color(0xFFC9EDE5),
    tertiary = LooSuccess,
    onTertiary = Color(0xFF00290F),
    tertiaryContainer = Color(0xFF173A22),
    onTertiaryContainer = Color(0xFFBDEFC9),
    background = LooDarkBackground,
    onBackground = LooDarkOnBackground,
    surface = LooDarkSurface,
    onSurface = LooDarkOnSurface,
    surfaceVariant = LooDarkSurfaceVariant,
    onSurfaceVariant = LooDarkOnSurfaceVariant,
    surfaceTint = LooAccent,
    inverseSurface = Color(0xFFE5E5EA),
    inverseOnSurface = LooDarkSurface,
    error = LooDanger,
    onError = Color(0xFF3B0707),
    errorContainer = Color(0xFF4A1B1B),
    onErrorContainer = Color(0xFFFFDAD6),
    outline = LooDarkOutline,
    outlineVariant = LooDarkOutlineVariant,
    scrim = Color.Black,
    surfaceBright = Color(0xFF37383C),
    surfaceDim = LooDarkBackground,
    surfaceContainerLowest = LooDarkSurfaceContainerLowest,
    surfaceContainerLow = LooDarkSurfaceContainerLow,
    surfaceContainer = LooDarkSurfaceContainer,
    surfaceContainerHigh = LooDarkSurfaceContainerHigh,
    surfaceContainerHighest = LooDarkSurfaceVariant
)

@Composable
fun LooCationTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit
) {
    val colorScheme = if (darkTheme) LooDarkColors else LooLightColors
    val view = LocalView.current

    if (!view.isInEditMode) {
        // Runs once per theme rather than after every recomposition, so a screen can
        // override the status bar icons (the map does) without the theme undoing it.
        DisposableEffect(view, darkTheme) {
            val window = (view.context as Activity).window
            val controller = WindowCompat.getInsetsController(window, view)
            controller.isAppearanceLightStatusBars = !darkTheme
            controller.isAppearanceLightNavigationBars = !darkTheme
            onDispose {}
        }
    }

    MaterialTheme(
        colorScheme = colorScheme,
        typography = Typography,
        shapes = LooShapes,
        content = content
    )
}
