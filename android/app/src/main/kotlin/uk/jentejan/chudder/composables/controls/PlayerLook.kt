package uk.jentejan.chudder.composables.controls

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.rabehx.iconsax.Iconsax
import io.github.rabehx.iconsax.filled.Pause
import java.util.Locale

// The look of the app's own player (chudder-lab/player-redesign/spec.md), so
// the native player on a television reads as the same player: plain icons
// with their value beside them, no chips, and a near-white round play button.

/** The play button's colours: near-white with a dark glyph. */
internal val PlayFill = Color(0xFFF3EDF7)
internal val PlayGlyph = Color(0xFF1D1B20)

/** The Chudder play glyph (icons/chudder_play.svg), tinted where it is used. */
internal val ChudderPlayIcon: ImageVector by lazy {
    ImageVector.Builder(
        name = "ChudderPlay",
        defaultWidth = 24.dp,
        defaultHeight = 24.dp,
        viewportWidth = 24f,
        viewportHeight = 24f,
    ).addPath(
        pathData = addPathNodes(
            "M9.75,3.95L12.17,5.32A1.84,1.84 0 0 0 15.37,7.13L19.9,9.7A2.65,2.65 0 0 1 19.9,14.3" +
                "L16.46,16.25A1.69,1.69 0 0 0 13.51,17.92L9.75,20.05A3.4,3.4 0 0 1 4.74,17.79" +
                "A28.07,28.07 0 0 1 4.74,6.21A3.4,3.4 0 0 1 9.75,3.95Z" +
                "M7.09,9.72A1.9,1.9 0 1 0 10.9,9.72A1.9,1.9 0 1 0 7.09,9.72Z" +
                "M16.6,12.1A0.97,0.97 0 1 0 18.53,12.1A0.97,0.97 0 1 0 16.6,12.1Z" +
                "M8.26,15.79A1.22,1.22 0 1 0 10.71,15.79A1.22,1.22 0 1 0 8.26,15.79Z" +
                "M12.26,12.92A0.76,0.76 0 1 0 13.77,12.92A0.76,0.76 0 1 0 12.26,12.92Z"
        ),
        pathFillType = PathFillType.EvenOdd,
        fill = SolidColor(Color.Black),
    ).build()
}

/** A plain control on the picture: no background until the remote is on it. */
@Composable
internal fun PlayerIconButton(
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
    enabled: Boolean = true,
    content: @Composable () -> Unit,
) {
    CustomButton(
        modifier = modifier,
        onClick = onClick,
        enabled = enabled,
        backgroundColor = Color.Transparent,
        shape = RoundedCornerShape(12.dp),
        padding = 10.dp,
        icon = content,
    )
}

/** A setting's button: its icon, then its current value on the same line. */
@Composable
internal fun PlayerValueButton(
    icon: ImageVector,
    value: String?,
    description: String,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    PlayerIconButton(onClick = onClick, enabled = enabled) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(icon, contentDescription = description, modifier = Modifier.size(28.dp))
            if (!value.isNullOrBlank()) {
                Text(
                    value,
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Medium),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** The round near-white play button, the focus ring around it on the remote. */
@Composable
internal fun PlayCircleButton(
    modifier: Modifier = Modifier,
    playing: Boolean,
    onClick: () -> Unit,
) {
    CustomButton(
        modifier = modifier,
        onClick = onClick,
        enableScaledFocus = true,
        backgroundColor = PlayFill,
        foreGroundColor = PlayGlyph,
        backgroundFocusedColor = Color.White,
        foreGroundFocusedColor = PlayGlyph,
        shape = CircleShape,
        padding = 14.dp,
    ) {
        Icon(
            if (playing) Iconsax.Filled.Pause else ChudderPlayIcon,
            contentDescription = if (playing) "Pause" else "Play",
            modifier = Modifier.size(36.dp),
        )
    }
}

/** A language code as its name in the device's language: "en" -> "English". */
internal fun languageName(code: String?, fallback: String?): String? {
    if (code.isNullOrBlank() || code == "und") return fallback
    val name = Locale.forLanguageTag(code).getDisplayLanguage(Locale.getDefault())
    if (name.isBlank() || name.equals(code, ignoreCase = true)) return fallback
    return name.replaceFirstChar { it.titlecase(Locale.getDefault()) }
}

/** "1×", "1.5×". */
internal fun speedLabel(speed: Float): String {
    val text = if (speed % 1f == 0f) speed.toInt().toString() else speed.toString().trimEnd('0')
    return "$text×"
}
