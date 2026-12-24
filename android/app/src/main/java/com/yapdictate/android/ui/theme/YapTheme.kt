package com.yapdictate.android.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.DeviceFontFamilyName
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.yapdictate.android.core.YapBrightness
import com.yapdictate.android.core.YapLook

internal val SignatureDark = darkColorScheme(
    primary = Color(0xFFFF7A42),
    onPrimary = Color(0xFF280B00),
    primaryContainer = Color(0xFF4F200B),
    onPrimaryContainer = Color(0xFFFFDBC9),
    secondary = Color(0xFFE7BDB0),
    onSecondary = Color(0xFF442A21),
    secondaryContainer = Color(0xFF48332B),
    onSecondaryContainer = Color(0xFFFFDBD0),
    tertiary = Color(0xFFD7C68D),
    onTertiary = Color(0xFF3A3005),
    tertiaryContainer = Color(0xFF4B4018),
    onTertiaryContainer = Color(0xFFF4E2A6),
    background = Color(0xFF110D0C),
    onBackground = Color(0xFFF1DFD9),
    surface = Color(0xFF110D0C),
    onSurface = Color(0xFFF1DFD9),
    surfaceVariant = Color(0xFF53433E),
    onSurfaceVariant = Color(0xFFD2BEB7),
    surfaceContainerLowest = Color(0xFF0C0807),
    surfaceContainerLow = Color(0xFF1A1412),
    surfaceContainer = Color(0xFF211A18),
    surfaceContainerHigh = Color(0xFF2B2320),
    surfaceContainerHighest = Color(0xFF362D2A),
    outline = Color(0xFFA08D87),
    outlineVariant = Color(0xFF4E3F3A),
    error = Color(0xFFFFB4AB),
    onError = Color(0xFF690005),
)

internal val SignatureLight = lightColorScheme(
    primary = Color(0xFFCF420B),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFFFDDD0),
    onPrimaryContainer = Color(0xFF3A1000),
    secondary = Color(0xFF77574C),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFF7E2DA),
    onSecondaryContainer = Color(0xFF2C160E),
    tertiary = Color(0xFF6A5E2F),
    onTertiary = Color.White,
    tertiaryContainer = Color(0xFFF4E2A6),
    onTertiaryContainer = Color(0xFF221B00),
    background = Color(0xFFFFF8F6),
    onBackground = Color(0xFF231917),
    surface = Color(0xFFFFF8F6),
    onSurface = Color(0xFF231917),
    surfaceVariant = Color(0xFFF5DED7),
    onSurfaceVariant = Color(0xFF53433E),
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Color(0xFFFFF1ED),
    surfaceContainer = Color(0xFFFBECE7),
    surfaceContainerHigh = Color(0xFFF5E5DF),
    surfaceContainerHighest = Color(0xFFEFDDD7),
    outline = Color(0xFF85736D),
    outlineVariant = Color(0xFFD8C2BB),
)

private fun flex(weight: Int, width: Float = 100f, roundness: Float = 100f) = Font(
    DeviceFontFamilyName("google-sans-flex"),
    weight = FontWeight(weight),
    variationSettings = FontVariation.Settings(
        FontVariation.weight(weight),
        FontVariation.width(width),
        FontVariation.Setting("ROND", roundness),
    ),
)

/** Google Sans Flex as shipped on Pixel; Roboto is used automatically elsewhere. */
val YapFontFamily = FontFamily(
    flex(400), flex(500), flex(600), flex(700), flex(800), flex(900)
)

/** Wide, chunky, fully-rounded cut used for hero numbers and headlines. */
val YapDisplayFamily = FontFamily(
    flex(500, width = 112f), flex(600, width = 115f), flex(700, width = 118f), flex(800, width = 122f), flex(900, width = 125f)
)

/**
 * Pre-allocated variable-font steps for smooth 120Hz voice-reactive typography (Google Sans Flex
 * expanding width & weight with voice level without allocating FontFamily per frame).
 */
val YapLiveFlexRamp: List<FontFamily> = List(9) { step ->
    val t = step / 8f
    val w = (740 + (160 * t)).toInt()
    val wdth = 104f + 30f * t
    FontFamily(flex(w, width = wdth, roundness = 100f))
}

private fun TextStyle.yap(family: FontFamily = YapFontFamily) = copy(fontFamily = family)

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
private val YapTypography = Typography().let { t ->
    Typography(
        displayLarge = t.displayLarge.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W800, letterSpacing = (-1).sp),
        displayMedium = t.displayMedium.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W800, letterSpacing = (-0.5).sp),
        displaySmall = t.displaySmall.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W700),
        headlineLarge = t.headlineLarge.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W700),
        headlineMedium = t.headlineMedium.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W700),
        headlineSmall = t.headlineSmall.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W700),
        titleLarge = t.titleLarge.yap().copy(fontWeight = FontWeight.W600),
        titleMedium = t.titleMedium.yap().copy(fontWeight = FontWeight.W600),
        titleSmall = t.titleSmall.yap().copy(fontWeight = FontWeight.W600),
        bodyLarge = t.bodyLarge.yap(),
        bodyMedium = t.bodyMedium.yap(),
        bodySmall = t.bodySmall.yap(),
        labelLarge = t.labelLarge.yap().copy(fontWeight = FontWeight.W600),
        labelMedium = t.labelMedium.yap().copy(fontWeight = FontWeight.W600),
        labelSmall = t.labelSmall.yap().copy(fontWeight = FontWeight.W600),
        // M3 Expressive emphasized scale — wide Google Sans Flex cuts so expressive components never fall back to Roboto.
        displayLargeEmphasized = t.displayLargeEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W900, letterSpacing = (-1.2).sp),
        displayMediumEmphasized = t.displayMediumEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W900, letterSpacing = (-0.6).sp),
        displaySmallEmphasized = t.displaySmallEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W800),
        headlineLargeEmphasized = t.headlineLargeEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W800),
        headlineMediumEmphasized = t.headlineMediumEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W800),
        headlineSmallEmphasized = t.headlineSmallEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W800),
        titleLargeEmphasized = t.titleLargeEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W700),
        titleMediumEmphasized = t.titleMediumEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W700),
        titleSmallEmphasized = t.titleSmallEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W700),
        bodyLargeEmphasized = t.bodyLargeEmphasized.yap().copy(fontWeight = FontWeight.W500),
        bodyMediumEmphasized = t.bodyMediumEmphasized.yap().copy(fontWeight = FontWeight.W500),
        bodySmallEmphasized = t.bodySmallEmphasized.yap().copy(fontWeight = FontWeight.W500),
        labelLargeEmphasized = t.labelLargeEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W700),
        labelMediumEmphasized = t.labelMediumEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W700),
        labelSmallEmphasized = t.labelSmallEmphasized.yap(YapDisplayFamily).copy(fontWeight = FontWeight.W700),
    )
}

@Composable
fun YapLook.isDark(): Boolean = when (brightness) {
    YapBrightness.SYSTEM -> isSystemInDarkTheme()
    YapBrightness.LIGHT -> false
    YapBrightness.DARK -> true
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun YapTheme(look: YapLook, content: @Composable () -> Unit) {
    val context = LocalContext.current
    MaterialExpressiveTheme(
        colorScheme = yapColorScheme(context, look, look.isDark()),
        motionScheme = MotionScheme.expressive(),
        typography = YapTypography,
        content = content
    )
}
