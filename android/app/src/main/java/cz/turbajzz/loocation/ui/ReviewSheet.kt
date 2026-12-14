package cz.turbajzz.loocation.ui

import android.widget.Toast
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.ui.components.LooButton
import cz.turbajzz.loocation.ui.components.StarRating
import cz.turbajzz.loocation.viewmodel.ReviewViewModel

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReviewSheet(
    toiletId: String,
    userId: String,
    userName: String?,
    onDismiss: () -> Unit,
    viewModel: ReviewViewModel = viewModel()
) {
    val uiState by viewModel.uiState.collectAsState()
    val sheetState = rememberModalBottomSheetState()

    val context = LocalContext.current
    val submittedMessage = stringResource(R.string.review_submitted)

    LaunchedEffect(uiState.submitSuccess) {
        if (uiState.submitSuccess) {
            Toast.makeText(context, submittedMessage, Toast.LENGTH_SHORT).show()
            onDismiss()
            viewModel.resetState()
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = MaterialTheme.colorScheme.surface
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(24.dp)
                .padding(bottom = 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(20.dp)
        ) {
            Text(
                stringResource(R.string.review_rate_title),
                style = MaterialTheme.typography.headlineMedium,
                color = MaterialTheme.colorScheme.onSurface
            )

            StarRating(
                rating = uiState.rating,
                size = 44.dp,
                onRatingChange = { viewModel.onRatingChange(it) }
            )

            TextField(
                value = uiState.comment,
                onValueChange = { viewModel.onCommentChange(it) },
                placeholder = {
                    Text(
                        stringResource(R.string.review_comment_hint),
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .height(120.dp),
                colors = TextFieldDefaults.colors(
                    focusedContainerColor = MaterialTheme.colorScheme.surfaceVariant,
                    unfocusedContainerColor = MaterialTheme.colorScheme.surfaceVariant,
                    focusedIndicatorColor = Color.Transparent,
                    unfocusedIndicatorColor = Color.Transparent
                ),
                shape = MaterialTheme.shapes.medium
            )

            if (uiState.errorMessage != null) {
                Text(
                    uiState.errorMessage ?: "",
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodySmall
                )
            }

            LooButton(
                text = if (uiState.isSubmitting) stringResource(R.string.review_submitting)
                       else stringResource(R.string.review_submit),
                onClick = { viewModel.submitReview(toiletId, userId, userName) },
                enabled = uiState.rating > 0 && !uiState.isSubmitting,
                modifier = Modifier.fillMaxWidth()
            )

            cz.turbajzz.loocation.ui.components.LegalLinksText(
                template = R.string.ugc_eula_footer,
                style = MaterialTheme.typography.labelSmall,
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 4.dp)
            )
        }
    }
}
