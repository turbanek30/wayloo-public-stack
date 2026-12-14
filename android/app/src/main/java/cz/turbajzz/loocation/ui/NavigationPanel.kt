package cz.turbajzz.loocation.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.models.NavigationStep
import cz.turbajzz.loocation.viewmodel.NavigationViewModel

@Composable
fun NavigationPanel(
    currentStep: NavigationStep?,
    nextStep: NavigationStep?,
    distanceToNextStep: Double,
    distanceToDestination: Double,
    currentStepIndex: Int,
    totalSteps: Int,
    remainingDuration: Double,
    onStop: () -> Unit
) {
    Surface(
        shape = MaterialTheme.shapes.large,
        color = MaterialTheme.colorScheme.surface,
        shadowElevation = 8.dp,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(16.dp)
        ) {
            // Current step
            if (currentStep != null) {
                CurrentStepSection(
                    step = currentStep,
                    distanceToNextStep = distanceToNextStep
                )
            }

            // Next step preview
            if (nextStep != null) {
                Spacer(Modifier.height(10.dp))
                NextStepPreview(step = nextStep)
            }

            HorizontalDivider(
                modifier = Modifier.padding(vertical = 8.dp),
                color = MaterialTheme.colorScheme.outlineVariant
            )

            // Bottom bar
            BottomBar(
                currentStepIndex = currentStepIndex,
                totalSteps = totalSteps,
                distanceToDestination = distanceToDestination,
                remainingDuration = remainingDuration,
                onStop = onStop
            )
        }
    }
}

@Composable
private fun CurrentStepSection(step: NavigationStep, distanceToNextStep: Double) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        // Maneuver icon badge
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(56.dp)
                .clip(RoundedCornerShape(14.dp))
                .background(MaterialTheme.colorScheme.primary)
        ) {
            Icon(
                imageVector = maneuverIcon(step.maneuverType, step.maneuverModifier),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onPrimary,
                modifier = Modifier.size(26.dp)
            )
        }

        Column(modifier = Modifier.weight(1f)) {
            val displayDistance = if (distanceToNextStep > 0) distanceToNextStep else step.distance
            Text(
                text = NavigationViewModel.formatDistance(displayDistance),
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.Bold,
                color = MaterialTheme.colorScheme.onSurface
            )
            Text(
                text = step.instruction,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 2
            )
        }
    }
}

@Composable
private fun NextStepPreview(step: NavigationStep) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(28.dp)
                .clip(RoundedCornerShape(8.dp))
                .background(MaterialTheme.colorScheme.primaryContainer)
        ) {
            Icon(
                imageVector = maneuverIcon(step.maneuverType, step.maneuverModifier),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onPrimaryContainer,
                modifier = Modifier.size(14.dp)
            )
        }

        Text(
            text = stringResource(R.string.nav_then),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f)
        )

        Text(
            text = step.instruction,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
            modifier = Modifier.weight(1f)
        )

        Text(
            text = NavigationViewModel.formatDistance(step.distance),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f)
        )
    }
}

@Composable
private fun BottomBar(
    currentStepIndex: Int,
    totalSteps: Int,
    distanceToDestination: Double,
    remainingDuration: Double,
    onStop: () -> Unit
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        // Step progress capsules
        if (totalSteps > 0) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(2.dp),
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.animateContentSize()
            ) {
                val displayCount = minOf(totalSteps, 8)
                for (i in 0 until displayCount) {
                    Box(
                        modifier = Modifier
                            .width(if (i <= currentStepIndex) 12.dp else 6.dp)
                            .height(4.dp)
                            .clip(RoundedCornerShape(2.dp))
                            .background(
                                if (i <= currentStepIndex) MaterialTheme.colorScheme.primary
                                else MaterialTheme.colorScheme.primary.copy(alpha = 0.2f)
                            )
                    )
                }
                if (totalSteps > 8) {
                    Text(
                        text = "+${totalSteps - 8}",
                        style = MaterialTheme.typography.labelSmall.copy(fontSize = 8.sp),
                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f)
                    )
                }
            }
        }

        // Distance remaining
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            Icon(
                Icons.Default.DirectionsWalk,
                contentDescription = null,
                modifier = Modifier.size(14.dp),
                tint = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Text(
                text = NavigationViewModel.formatDistance(distanceToDestination),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }

        // ETA
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            Icon(
                Icons.Default.Schedule,
                contentDescription = null,
                modifier = Modifier.size(14.dp),
                tint = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Text(
                text = NavigationViewModel.formatDuration(remainingDuration),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }

        Spacer(Modifier.weight(1f))

        // Stop button
        IconButton(
            onClick = onStop,
            modifier = Modifier
                .size(36.dp)
                .clip(CircleShape)
                .background(MaterialTheme.colorScheme.error)
        ) {
            Icon(
                Icons.Default.Close,
                contentDescription = stringResource(R.string.nav_stop),
                tint = MaterialTheme.colorScheme.onError,
                modifier = Modifier.size(14.dp)
            )
        }
    }
}

private fun maneuverIcon(type: String, modifier: String?): ImageVector = when (type) {
    "depart" -> Icons.Default.MyLocation
    "arrive" -> Icons.Default.Place
    "turn" -> when (modifier) {
        "left" -> Icons.Default.TurnLeft
        "slight left" -> Icons.Default.TurnSlightLeft
        "sharp left" -> Icons.Default.TurnSharpLeft
        "right" -> Icons.Default.TurnRight
        "slight right" -> Icons.Default.TurnSlightRight
        "sharp right" -> Icons.Default.TurnSharpRight
        "uturn" -> Icons.Default.UTurnLeft
        else -> Icons.Default.Straight
    }
    "roundabout", "rotary" -> Icons.Default.RoundaboutRight
    "continue", "new name" -> Icons.Default.Straight
    "merge" -> Icons.Default.MergeType
    "fork" -> if (modifier?.contains("left") == true) Icons.Default.ForkLeft else Icons.Default.ForkRight
    else -> when (modifier) {
        "left", "slight left", "sharp left" -> Icons.Default.TurnLeft
        "right", "slight right", "sharp right" -> Icons.Default.TurnRight
        else -> Icons.Default.Straight
    }
}
