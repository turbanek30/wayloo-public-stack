package cz.turbajzz.loocation.ui.theme

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Shapes
import androidx.compose.ui.unit.dp

// Radii derived from iOS AppTheme.swift
// button = 14pt, card = 16pt, chip/capsule = 20pt
val LooShapes = Shapes(
    extraSmall = RoundedCornerShape(10.dp),
    small = RoundedCornerShape(14.dp),       // buttons
    medium = RoundedCornerShape(16.dp),      // cards, sheets
    large = RoundedCornerShape(20.dp),       // chips/capsules
    extraLarge = RoundedCornerShape(28.dp)   // hero / paywall hero circles
)
