package com.vaultbrain.core.common.ui

import android.provider.Settings
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * Shared spacing scale. Screens should use these steps instead of ad-hoc values so
 * rhythm stays consistent across features.
 */
@Immutable
object VaultSpacing {
    val xxs: Dp = 2.dp
    val xs: Dp = 4.dp
    val sm: Dp = 8.dp
    val md: Dp = 12.dp
    val lg: Dp = 16.dp
    val xl: Dp = 24.dp
    val xxl: Dp = 32.dp

    /** Minimum touch target for interactive elements (Material / WCAG 2.5.8 comfortable size). */
    val minTouchTarget: Dp = 48.dp

    /** Bottom padding for scrolling content so the last row clears the FAB. */
    val fabClearance: Dp = 88.dp

    /** Maximum comfortable reading width for forms, settings, and lists on tablets/desktop. */
    val maxReadableWidth: Dp = 840.dp

    /** Maximum width for focused single-column flows (onboarding, confirmation, PIN). */
    val maxFocusedWidth: Dp = 520.dp
}

/**
 * Centers content horizontally and constrains its width on wide screens (tablets/desktop)
 * while remaining full-width on compact phones.
 */
@Composable
fun ResponsiveContainer(
    modifier: Modifier = Modifier,
    maxWidth: Dp = VaultSpacing.maxReadableWidth,
    contentAlignment: Alignment = Alignment.TopCenter,
    content: @Composable BoxScope.() -> Unit
) {
    Box(
        modifier = modifier.fillMaxWidth(),
        contentAlignment = contentAlignment
    ) {
        Box(
            modifier = Modifier
                .widthIn(max = maxWidth)
                .fillMaxWidth(),
            content = content
        )
    }
}

/**
 * Motion preference: true when the user turned animations off (Developer options or the
 * accessibility "Remove animations" switch, which both set the animator duration scale to 0).
 * Provided by the app theme; defaults to false for previews and tests.
 */
val LocalReducedMotion = staticCompositionLocalOf { false }

/** Pure mapping from the system animator duration scale to a reduced-motion preference. */
fun isReducedMotion(animatorDurationScale: Float): Boolean = animatorDurationScale == 0f

/** Reads the system animator duration scale once per composition of the theme root. */
@Composable
fun rememberSystemReducedMotion(): Boolean {
    val context = LocalContext.current
    return remember(context) {
        val scale = runCatching {
            Settings.Global.getFloat(
                context.contentResolver,
                Settings.Global.ANIMATOR_DURATION_SCALE,
                1f
            )
        }.getOrDefault(1f)
        isReducedMotion(scale)
    }
}

/**
 * Non-interactive label pill. Use for status, tags and metadata that are informational —
 * never use clickable chips with empty handlers, which TalkBack announces as buttons and
 * which inflate layouts to a 48dp touch target.
 */
@Composable
fun InfoPill(
    text: String,
    modifier: Modifier = Modifier,
    containerColor: Color = MaterialTheme.colorScheme.surfaceVariant,
    contentColor: Color = MaterialTheme.colorScheme.onSurfaceVariant,
    leadingIcon: ImageVector? = null,
    leadingText: String? = null
) {
    Surface(
        modifier = modifier,
        shape = MaterialTheme.shapes.small,
        color = containerColor,
        contentColor = contentColor
    ) {
        Row(
            modifier = Modifier.padding(horizontal = VaultSpacing.sm, vertical = VaultSpacing.xs),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(VaultSpacing.xs)
        ) {
            if (leadingIcon != null) {
                Icon(leadingIcon, contentDescription = null, modifier = Modifier.size(14.dp))
            }
            if (leadingText != null) {
                Text(leadingText, style = MaterialTheme.typography.labelMedium)
            }
            Text(
                text = text,
                style = MaterialTheme.typography.labelMedium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

/** Material's default small top app bar height. */
val DefaultTopBarHeight: Dp = 64.dp

/**
 * Height for a top bar whose title is two lines (title + subtitle). Grows with the
 * user's font size so the subtitle is never clipped, and never goes below the default.
 */
fun twoLineTopBarHeight(titleLine: Dp, subtitleLine: Dp, scriptScale: Float = 1f): Dp =
    maxOf(DefaultTopBarHeight, (titleLine + subtitleLine) * scriptScale + VaultSpacing.lg)

/**
 * Arabic-script fallback fonts render taller than the theme's line heights, which clipped the
 * subtitle at large font scales. Give those locales proportionally more room.
 */
internal fun topBarScriptScale(language: String): Float =
    if (language in TALL_SCRIPT_LANGUAGES) 1.3f else 1f

private val TALL_SCRIPT_LANGUAGES = setOf("ar", "fa", "ur")

/**
 * [twoLineTopBarHeight] for a `titleLarge` title over a [subtitleStyle] subtitle, measured
 * at the current font scale. Pass it as `TopAppBar(expandedHeight = ...)`.
 */
@Composable
fun rememberTwoLineTopBarHeight(
    subtitleStyle: androidx.compose.ui.text.TextStyle = MaterialTheme.typography.bodySmall
): Dp {
    val density = androidx.compose.ui.platform.LocalDensity.current
    val titleLineHeight = MaterialTheme.typography.titleLarge.lineHeight
    val subtitleLineHeight = subtitleStyle.lineHeight
    val language = androidx.compose.ui.platform.LocalConfiguration.current.locales[0].language
    return remember(density, titleLineHeight, subtitleLineHeight, language) {
        with(density) {
            twoLineTopBarHeight(titleLineHeight.toDp(), subtitleLineHeight.toDp(), topBarScriptScale(language))
        }
    }
}

/** Section title announced as a heading so TalkBack users can jump between sections. */
@Composable
fun SectionHeading(
    text: String,
    modifier: Modifier = Modifier
) {
    Text(
        text = text,
        style = MaterialTheme.typography.titleMedium,
        modifier = modifier.semantics { heading() }
    )
}

/**
 * Resolves paragraph direction from the text's first strong directional character so mixed
 * Arabic/English content (chat messages, OCR excerpts, summaries, metadata) keeps natural
 * punctuation placement regardless of the active UI layout direction.
 */
fun androidx.compose.ui.text.TextStyle.withContentDirection(): androidx.compose.ui.text.TextStyle =
    copy(textDirection = androidx.compose.ui.text.style.TextDirection.Content)

/**
 * First-run card for a lens with nothing saved yet: says what the screen will show once
 * the user adds something, with one button to add it. Shown in place of zero-value tiles.
 */
@Composable
fun LensEmptyCard(
    icon: ImageVector,
    title: String,
    body: String,
    actionLabel: String,
    onAction: () -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        color = MaterialTheme.colorScheme.surfaceVariant
    ) {
        androidx.compose.foundation.layout.Column(
            modifier = Modifier.padding(20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(VaultSpacing.sm)
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(40.dp)
            )
            Text(
                text = title,
                style = MaterialTheme.typography.titleMedium,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                modifier = Modifier.semantics { heading() }
            )
            Text(
                text = body,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center
            )
            androidx.compose.material3.Button(
                onClick = onAction,
                modifier = Modifier.padding(top = VaultSpacing.xs).heightIn(min = VaultSpacing.minTouchTarget)
            ) {
                Text(actionLabel)
            }
        }
    }
}
