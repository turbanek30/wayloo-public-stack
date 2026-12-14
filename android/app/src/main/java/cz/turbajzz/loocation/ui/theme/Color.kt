package cz.turbajzz.loocation.ui.theme

import androidx.compose.ui.graphics.Color

// Brand palette — derived from iOS AppTheme.swift (HSB → hex)
// Keep in sync with: ios/urinoMAPA/App/AppTheme.swift
val LooAccent = Color(0xFF3AD1B6)       // teal — HSB(0.47, 0.72, 0.82)
val LooAccentLight = Color(0xFFAAF2E5)  // HSB(0.47, 0.30, 0.95)
val LooSecondary = Color(0xFFF2943C)    // warm orange — HSB(0.08, 0.75, 0.95)
val LooSuccess = Color(0xFF43BF66)      // HSB(0.38, 0.65, 0.75)
val LooDanger = Color(0xFFE65050)       // HSB(0.00, 0.65, 0.90)
val LooWarning = Color(0xFFF2A84D)      // slightly lighter orange for warnings

// The brand teal is too light to carry white text or to be read as text on white
// (under 2:1). Light mode uses the same hue at a darker tone for buttons and links.
val LooAccentDeep = Color(0xFF00846F)
val LooOnAccentContainer = Color(0xFF00201A)
val LooSecondaryDeep = Color(0xFFB35F00)
val LooSuccessDeep = Color(0xFF1E8E3E)
val LooDangerDeep = Color(0xFFD32F2F)

// Neutrals — light (iOS systemGroupedBackground family)
val LooLightBackground = Color(0xFFF2F2F7)
val LooLightSurface = Color(0xFFFFFFFF)
val LooLightSurfaceContainerLow = Color(0xFFF7F7FA)
val LooLightSurfaceContainer = Color(0xFFF1F1F5)
val LooLightSurfaceContainerHigh = Color(0xFFEBEBF0)
val LooLightSurfaceVariant = Color(0xFFE5E5EA)
val LooLightOnBackground = Color(0xFF111114)
val LooLightOnSurface = Color(0xFF111114)
val LooLightOnSurfaceVariant = Color(0xFF6B6B70)
val LooLightOutline = Color(0xFFB0B0B8)
val LooLightOutlineVariant = Color(0xFFE0E0E6)

// Neutrals — dark. Each container step is visibly lighter than `surface`, so a
// grouped card still reads as a card inside a sheet.
val LooDarkBackground = Color(0xFF0F1012)
val LooDarkSurface = Color(0xFF1A1B1E)
val LooDarkSurfaceContainerLowest = Color(0xFF0B0C0E)
val LooDarkSurfaceContainerLow = Color(0xFF151619)
val LooDarkSurfaceContainer = Color(0xFF232428)
val LooDarkSurfaceContainerHigh = Color(0xFF2B2C30)
val LooDarkSurfaceVariant = Color(0xFF35363A)
val LooDarkOnBackground = Color(0xFFFFFFFF)
val LooDarkOnSurface = Color(0xFFF2F2F5)
val LooDarkOnSurfaceVariant = Color(0xFFAEAEB2)
val LooDarkOutline = Color(0xFF5A5B60)
val LooDarkOutlineVariant = Color(0xFF34353A)

// Fixed utility colors
val LooStarYellow = Color(0xFFFFC53A)
val LooLockGray = Color(0xFF8E8E93)
