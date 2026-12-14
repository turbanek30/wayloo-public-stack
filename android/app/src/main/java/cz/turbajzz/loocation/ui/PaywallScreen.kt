package cz.turbajzz.loocation.ui

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.EmojiEvents
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.revenuecat.purchases.Offerings
import com.revenuecat.purchases.Package
import com.revenuecat.purchases.PackageType
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.map.ProManager
import cz.turbajzz.loocation.ui.components.LooButton
import cz.turbajzz.loocation.ui.theme.LooAccent
import cz.turbajzz.loocation.ui.theme.LooSecondary
import kotlinx.coroutines.launch

@Composable
fun PaywallScreen(onDismiss: () -> Unit) {
    val context = LocalContext.current
    val activity = remember(context) { context.findActivity() }
    val coroutineScope = rememberCoroutineScope()

    var offerings by remember { mutableStateOf<Offerings?>(null) }
    var selectedPackage by remember { mutableStateOf<Package?>(null) }
    var isPurchasing by remember { mutableStateOf(false) }
    var isRestoring by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        offerings = ProManager.getOfferings()
        selectedPackage = offerings?.current?.availablePackages
            ?.firstOrNull { it.packageType == PackageType.MONTHLY }
            ?: offerings?.current?.availablePackages?.firstOrNull()
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            dismissOnBackPress = true,
            dismissOnClickOutside = false
        )
    ) {
        Surface(
            modifier = Modifier.fillMaxSize(),
            color = MaterialTheme.colorScheme.background
        ) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .statusBarsPadding()
                    .navigationBarsPadding()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 24.dp)
                    .padding(bottom = 24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.End
                ) {
                    IconButton(onClick = onDismiss) {
                        Icon(
                            Icons.Default.Close,
                            contentDescription = stringResource(R.string.action_close)
                        )
                    }
                }

                // Hero: 100dp teal-gradient circle with crown — matches iOS PaywallView
                Box(
                    modifier = Modifier
                        .size(100.dp)
                        .clip(CircleShape)
                        .background(
                            Brush.linearGradient(
                                colors = listOf(LooAccent, LooSecondary)
                            )
                        ),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        imageVector = Icons.Default.EmojiEvents,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onPrimary,
                        modifier = Modifier.size(48.dp)
                    )
                }

                Text(
                    stringResource(R.string.pro_paywall_title),
                    style = MaterialTheme.typography.headlineLarge,
                    color = MaterialTheme.colorScheme.onSurface,
                    textAlign = TextAlign.Center
                )
                Text(
                    stringResource(R.string.pro_paywall_subtitle),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center
                )

                Spacer(Modifier.height(8.dp))

                val packages = offerings?.current?.availablePackages
                if (packages == null) {
                    CircularProgressIndicator(modifier = Modifier.padding(16.dp))
                } else {
                    packages.sortedBy { it.packageType.ordinal }.forEach { pkg ->
                        val isSelected = selectedPackage == pkg
                        val isLifetime = pkg.packageType == PackageType.LIFETIME
                        Surface(
                            onClick = { selectedPackage = pkg },
                            modifier = Modifier.fillMaxWidth(),
                            shape = MaterialTheme.shapes.medium,
                            color = if (isSelected) MaterialTheme.colorScheme.primary.copy(alpha = 0.14f)
                                    else MaterialTheme.colorScheme.surface,
                            border = BorderStroke(
                                width = if (isSelected) 2.dp else 1.dp,
                                color = if (isSelected) MaterialTheme.colorScheme.primary
                                        else MaterialTheme.colorScheme.outline
                            )
                        ) {
                            Row(
                                modifier = Modifier.padding(16.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    if (isLifetime) {
                                        Surface(
                                            shape = RoundedCornerShape(8.dp),
                                            color = LooSecondary,
                                            modifier = Modifier.padding(bottom = 6.dp)
                                        ) {
                                            Text(
                                                stringResource(R.string.pro_best_value),
                                                modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
                                                style = MaterialTheme.typography.labelSmall,
                                                color = MaterialTheme.colorScheme.onPrimary
                                            )
                                        }
                                    }
                                    Text(
                                        // Play appends " (<app name>)"; strip it whatever the store listing is called.
                                        pkg.product.title.replace(Regex("""\s*\([^)]*\)$"""), ""),
                                        style = MaterialTheme.typography.titleMedium,
                                        color = MaterialTheme.colorScheme.onSurface
                                    )
                                    Text(
                                        when (pkg.packageType) {
                                            PackageType.WEEKLY -> "${pkg.product.price.formatted} / ${stringResource(R.string.pro_per_week)}"
                                            PackageType.MONTHLY -> "${pkg.product.price.formatted} / ${stringResource(R.string.pro_per_month)}"
                                            PackageType.LIFETIME -> stringResource(R.string.pro_one_time)
                                            else -> ""
                                        },
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                }
                                Text(
                                    pkg.product.price.formatted,
                                    style = MaterialTheme.typography.titleLarge,
                                    color = if (isSelected) MaterialTheme.colorScheme.primary
                                            else MaterialTheme.colorScheme.onSurface
                                )
                            }
                        }
                    }

                    Spacer(Modifier.height(8.dp))

                    LooButton(
                        text = if (isPurchasing) stringResource(R.string.pro_purchasing)
                               else stringResource(R.string.pro_paywall_cta),
                        onClick = {
                            val pkg = selectedPackage ?: return@LooButton
                            val act = activity ?: return@LooButton
                            isPurchasing = true
                            coroutineScope.launch {
                                val success = ProManager.purchase(act, pkg)
                                isPurchasing = false
                                if (success) onDismiss()
                            }
                        },
                        enabled = selectedPackage != null && !isPurchasing && activity != null,
                        modifier = Modifier.fillMaxWidth()
                    )

                    TextButton(
                        onClick = {
                            isRestoring = true
                            coroutineScope.launch {
                                val success = ProManager.restorePurchases()
                                isRestoring = false
                                if (success) onDismiss()
                            }
                        },
                        enabled = !isRestoring
                    ) {
                        if (isRestoring) {
                            CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                        } else {
                            Text(
                                stringResource(R.string.pro_restore),
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                style = MaterialTheme.typography.labelLarge
                            )
                        }
                    }
                }
            }
        }
    }
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}
