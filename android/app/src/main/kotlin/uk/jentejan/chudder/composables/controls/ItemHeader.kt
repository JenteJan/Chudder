package uk.jentejan.chudder.composables.controls

import PlayableData
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import coil3.compose.AsyncImage

@Composable
fun ItemHeader(
    modifier: Modifier = Modifier,
    state: PlayableData?
) {
    val title = state?.currentItem?.title
    val logoUrl = state?.currentItem?.logoUrl

    // The show's logo (or its name), and under it which episode this is.
    Column(
        modifier = modifier
            .fillMaxWidth()
            .statusBarsPadding(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (!logoUrl.isNullOrBlank()) {
            AsyncImage(
                model = logoUrl,
                contentDescription = title ?: "logo",
                alignment = Alignment.CenterStart,
                modifier = Modifier
                    .height(72.dp)
                    .fillMaxWidth(0.4f)
            )
        } else {
            title?.let {
                Text(
                    text = it,
                    style = MaterialTheme.typography.headlineSmall.copy(
                        color = Color.White,
                        fontWeight = FontWeight.Bold
                    ),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        val subTitle = state?.currentItem?.subTitle
        if (!subTitle.isNullOrBlank()) {
            Text(
                text = subTitle,
                style = MaterialTheme.typography.titleMedium.copy(color = Color.White.copy(alpha = 0.85f)),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
