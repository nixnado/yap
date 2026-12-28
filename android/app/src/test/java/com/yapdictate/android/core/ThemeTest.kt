package com.yapdictate.android.core

import androidx.compose.material3.ColorScheme
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import com.yapdictate.android.ui.theme.finish
import com.yapdictate.android.ui.theme.fixedScheme
import com.yapdictate.android.ui.theme.originalScheme
import com.yapdictate.android.ui.theme.ribbonOf
import com.yapdictate.android.ui.theme.onTrueBlack
import com.yapdictate.android.ui.theme.ownPaper
import com.yapdictate.android.ui.theme.ownPapers
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ThemeTest {
    private fun contrast(a: Color, b: Color): Float {
        val x = a.luminance() + 0.05f; val y = b.luminance() + 0.05f
        return maxOf(x, y) / minOf(x, y)
    }

    private val all: List<Pair<String, ColorScheme>> = YapThemeMode.entries.filter { it != YapThemeMode.DYNAMIC }.flatMap { m ->
        listOf("$m light" to fixedScheme(m, false), "$m dark" to fixedScheme(m, true), "$m black" to fixedScheme(m, true).onTrueBlack())
    }

    /** Text people read on the app, keys and widgets, in every theme. */
    @Test fun everyThemeIsReadable() {
        val bad = all.flatMap { (name, c) ->
            listOf(
                Triple("onSurface/surface", c.onSurface, c.surface),
                Triple("key label", c.onSurface, c.surfaceContainerHighest),
                Triple("onSurfaceVariant/card", c.onSurfaceVariant, c.surfaceContainerHigh),
                Triple("onSurfaceVariant/surface", c.onSurfaceVariant, c.surface),
                Triple("primary button", c.onPrimary, c.primary),
                Triple("pill widget", c.onPrimaryContainer, c.primaryContainer),
                Triple("widget card", c.onSecondaryContainer, c.secondaryContainer),
                Triple("widget catch-up", c.onTertiaryContainer, c.tertiaryContainer),
                Triple("on second", c.onSecondary, c.secondary),
                Triple("on third", c.onTertiary, c.tertiary),
            ).filter { contrast(it.second, it.third) < 4.5f }.map { "$name ${it.first} ${"%.1f".format(contrast(it.second, it.third))}" } +
                listOf("accent" to c.primary).filter { contrast(it.second, c.surface) < 3f }.map { "$name accent ${contrast(it.second, c.surface)}" }
        }
        assertTrue("hard to read: $bad", bad.isEmpty())
    }

    /** alo Originals in its own ribbons, and in every colour somebody in People may have been given. */
    @Test fun originalsAreReadableToo() {
        fun bad(name: String, a: Color, b: Color, least: Float) = "$name ${"%.1f".format(contrast(a, b))}".takeIf { contrast(a, b) < least }
        val found = YapThemeMode.entries.filter { it != YapThemeMode.DYNAMIC }.flatMap { m ->
            listOf(Triple("light", false, false), Triple("dark", true, false), Triple("black", true, true)).flatMap { (how, dark, black) ->
                val page = originalScheme(m, dark).let { if (black) it.onTrueBlack() else it }
                val f = finish(ribbonOf(m), dark, black)
                val keys = f.keyboard(page)
                val n = "$m $how"
                listOfNotNull(
                    bad("$n words", page.onSurface, page.surface, 7f), bad("$n quiet words", page.onSurfaceVariant, page.surface, 4.5f), bad("$n quiet words on a card", page.onSurfaceVariant, page.surfaceContainerHigh, 4.5f),
                    bad("$n quiet words pressed in", page.onSurfaceVariant, page.surfaceContainerHighest, 4.5f),
                    bad("$n button", page.onPrimary, page.primary, 4.5f), bad("$n accent", page.primary, page.surface, 4f), bad("$n sign on its tile", page.primary, page.primaryContainer, 3f),
                    bad("$n first", page.onPrimaryContainer, page.primaryContainer, 4.5f), bad("$n second", page.onSecondaryContainer, page.secondaryContainer, 4.5f), bad("$n third", page.onTertiaryContainer, page.tertiaryContainer, 4.5f), bad("$n on third", page.onTertiary, page.tertiary, 4.5f),
                    bad("$n letter", keys.onSurface, keys.surfaceContainerHighest, 7f), bad("$n other keys", keys.onSecondaryContainer, keys.secondaryContainer, 4.5f), bad("$n word on the bar", keys.onSurface, keys.surfaceContainer, 7f),
                    bad("$n key on the board", keys.surfaceContainerHighest, keys.surfaceContainer, 1.13f),
                    bad("$n count", f.onFlick, f.flick, 4.5f),
                ) + f.ribbon.mapNotNull { bad("$n sign on the ribbon", f.onRibbon, it, 3f) } + f.ribbon.mapNotNull { bad("$n words on the ribbon", f.onRibbon, androidx.compose.ui.graphics.lerp(it, Color.Black, 0.16f), 4.2f) } +
                    f.pen.mapNotNull { bad("$n lettering", it, page.surface, if (dark) 4.5f else 3f) }
            }
        }
        assertTrue("hard to read: $found", found.isEmpty())
    }

    @Test fun eachStyleKeepsItsOwnColours() {
        val json = Json { ignoreUnknownKeys = true; coerceInputValues = true; encodeDefaults = true }
        val old = json.decodeFromString<YapSettings>("""{"themeMode":"COBALT"}""")
        assertEquals("nobody is moved over", YapLook(YapThemeMode.COBALT), old.look)
        val now = old.copy(style = YapStyle.ORIGINALS, ribbon = YapThemeMode.MOSS)
        assertEquals(YapThemeMode.MOSS to YapStyle.ORIGINALS, now.look.let { it.mode to it.style })
        assertEquals(now, json.decodeFromString<YapSettings>(json.encodeToString(YapSettings.serializer(), now)))
        assertEquals("and back", old.look, now.copy(style = YapStyle.TRIBUTE).look)
        assertEquals(emptySet<YapThemeMode>(), YapThemeMode.of(YapStyle.TRIBUTE).toSet() intersect YapThemeMode.of(YapStyle.ORIGINALS).toSet() - YapThemeMode.DYNAMIC)
        assertEquals(YapThemeMode.entries.toSet(), (YapThemeMode.of(YapStyle.TRIBUTE) + YapThemeMode.of(YapStyle.ORIGINALS)).toSet())
    }

    /** Notes have papers of their own as well as the theme's, and you can read on all of them. */
    @Test fun papersAreReadableAndAllDifferent() {
        assertEquals(YapNote.PAPERS, YapNote.THEME_PAPERS + ownPapers)
        for (dark in listOf(true, false)) {
            val papers = List(ownPapers) { ownPaper(it, dark) }
            papers.forEachIndexed { i, p ->
                assertTrue("$i dark=$dark text", contrast(p.text, p.sheet) >= 4.5f)
                assertTrue("$i dark=$dark accent ${contrast(p.accent, p.sheet)}", contrast(p.accent, p.sheet) >= 2.2f)
            }
            for (i in papers.indices) for (j in 0 until i) {
                val (a, b) = papers[i].swatch to papers[j].swatch
                val apart = maxOf(kotlin.math.abs(a.red - b.red), kotlin.math.abs(a.green - b.green), kotlin.math.abs(a.blue - b.blue))
                assertTrue("$i and $j look alike, dark=$dark", apart > 0.1f)
            }
        }
    }

    /** The microphone, Shift and the keyboard's other coloured keys don't melt into what they're on. */
    @Test fun colouredKeysStandOut() {
        fun apart(a: Color, b: Color) = kotlin.math.sqrt(
            (a.red - b.red).let { it * it } + (a.green - b.green).let { it * it } + (a.blue - b.blue).let { it * it }
        )
        val lost = YapThemeMode.of(YapStyle.TRIBUTE).filter { it.group != YapThemeGroup.ORIGINAL }.flatMap { m ->
            listOf("light" to fixedScheme(m, false), "dark" to fixedScheme(m, true), "black" to fixedScheme(m, true).onTrueBlack()).flatMap { (name, c) ->
                listOf("primary" to c.primaryContainer, "second" to c.secondaryContainer).flatMap { (which, key) ->
                    listOf(c.surfaceContainer, c.surfaceContainerHighest).map { "$m $name $which" to apart(key, it) }
                }
            }
        }.filter { it.second < 0.14f }
        assertTrue("$lost", lost.isEmpty())
    }

    /** Three colours a glance can tell apart, on a ground that isn't grey. */
    @Test fun newThemesAreColourful() {
        fun hue(c: Color): Float {
            val max = maxOf(c.red, c.green, c.blue); val range = max - minOf(c.red, c.green, c.blue)
            val h = when (max) {
                c.red -> (c.green - c.blue) / range
                c.green -> 2 + (c.blue - c.red) / range
                else -> 4 + (c.red - c.green) / range
            }
            return (h * 60 + 360) % 360
        }
        fun apart(a: Color, b: Color) = kotlin.math.abs(hue(a) - hue(b)).let { minOf(it, 360 - it) }
        fun colourful(c: Color) = maxOf(c.red, c.green, c.blue).let { (it - minOf(c.red, c.green, c.blue)) / it }
        val dull = YapThemeMode.of(YapStyle.TRIBUTE).filter { it.group != YapThemeGroup.ORIGINAL }.flatMap { m ->
            val c = fixedScheme(m, true)
            listOfNotNull(
                "$m second is like its first".takeIf { apart(c.primary, c.secondary) < 18 },
                "$m third is like its first".takeIf { apart(c.primary, c.tertiary) < 18 },
                "$m third is like its second".takeIf { apart(c.secondary, c.tertiary) < 18 },
                "$m has grey keys".takeIf { colourful(c.surfaceContainerHighest) < 0.2f },
                "$m has grey keys on black".takeIf { colourful(c.onTrueBlack().surfaceContainerHighest) < 0.2f },
            )
        }
        assertTrue("$dull", dull.isEmpty())
    }

    @Test fun trueBlackIsExactlyBlackWithKeysStillVisible() {
        all.filter { it.first.endsWith("black") }.forEach { (name, c) ->
            listOf(c.background, c.surface, c.surfaceContainer, c.surfaceContainerLowest).forEach { assertEquals(name, Color.Black, it) }
            assertTrue("$name keys vanish", contrast(c.surfaceContainerHighest, Color.Black) >= 1.25f)
            assertTrue("$name cards vanish", contrast(c.surfaceContainerLow, Color.Black) >= 1.08f)
        }
    }

    @Test fun trueBlackKeepsYourColours() {
        val normal = fixedScheme(YapThemeMode.YAP_ORANGE, true)
        val black = normal.onTrueBlack()
        assertEquals(normal.primary, black.primary)
        assertEquals(normal.primaryContainer, black.primaryContainer)
        assertEquals(Color(0xFFFF7A42), black.primary)
    }

    @Test fun existingSettingsKeepTheirThemeAndUnknownOnesDontWipeEverything() {
        val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }
        val old = json.decodeFromString<YapSettings>("""{"themeMode":"YAP_ORANGE","ownerName":"Sam"}""")
        assertEquals(YapLook(YapThemeMode.YAP_ORANGE), old.look)
        val future = json.decodeFromString<YapSettings>("""{"themeMode":"PLAID","ownerName":"Sam"}""")
        assertEquals("Sam", future.ownerName)
    }

    @Test fun somebodyNewLooksLikeNobodyElseAndNotLikeYou() {
        for (mine in YapThemeMode.of(YapStyle.ORIGINALS) + YapThemeMode.COBALT) {
            var people = emptyList<YapPerson>()
            repeat(10) { i -> people = people + YapPerson(id = "$i", name = "$i", theme = com.yapdictate.android.ui.screens.themeForSomeoneNew(people, mine)) }
            assertEquals("$mine", 10, people.map { it.theme }.distinct().size)
            assertTrue("$mine", people.none { it.theme == mine })
            if (mine == YapThemeMode.PEARL) assertTrue("all but the same blue", people.none { it.theme == YapThemeMode.COBALT })
        }
    }

    @Test fun settingsSayWhatIsOn() {
        assertEquals("Cobalt", YapSettings(themeMode = YapThemeMode.COBALT).look.label)
        assertEquals("alo Originals · Pearl", YapSettings(themeMode = YapThemeMode.COBALT, style = YapStyle.ORIGINALS).look.label)
    }

    /** What's let go of from a finger can't ask a theme, so the style is told to it. */
    @Test fun theBounceGoesWithTheStyle() {
        val was = com.yapdictate.android.ui.theme.Swing.isCalm
        try {
            com.yapdictate.android.ui.theme.Swing.isCalm = false
            assertEquals(0.4f, com.yapdictate.android.ui.theme.Swing.of(0.4f), 0f)
            com.yapdictate.android.ui.theme.Swing.isCalm = true
            assertTrue(com.yapdictate.android.ui.theme.Swing.of(0.4f) in 0.7f..0.8f)
            assertEquals("no bounce is no bounce", 1f, com.yapdictate.android.ui.theme.Swing.of(1f), 0f)
        } finally { com.yapdictate.android.ui.theme.Swing.isCalm = was }
    }

    /** Every corner in the app is cut in one place, or it would keep its arcs in alo Originals. */
    @Test fun noScreenCutsItsOwnCorners() {
        val allowed = setOf("Carve.kt", "KeyboardEdge.kt", "YapKeyboard.kt")
        val own = java.io.File("src/main/java").walk().filter { it.extension == "kt" && it.name !in allowed }
            .flatMap { f -> Regex("(?<!\\w)RoundedCornerShape\\((?!50\\))").findAll(f.readText()).map { f.name } }.toList()
        assertEquals(emptyList<String>(), own)
        val springs = java.io.File("src/main/java").walk().filter { it.extension == "kt" }.flatMap { f -> Regex("(?<![\\w.])spring\\(dampingRatio").findAll(f.readText()).map { f.name } }.toList()
        assertEquals("springy() knows which style is on", emptyList<String>(), springs)
    }
}
