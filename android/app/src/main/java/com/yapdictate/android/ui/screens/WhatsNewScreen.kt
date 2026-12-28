package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.carved
import android.content.Intent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.News
import com.yapdictate.android.core.WhatsNew
import com.yapdictate.android.people.ShapeBadge
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.yap

/** Settings → What's new. Each one leads to where you can try it. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun WhatsNewSection(activity: MainActivity, onPage: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val hues = listOf(colors.primaryContainer to colors.onPrimaryContainer, colors.tertiaryContainer to colors.onTertiaryContainer, colors.secondaryContainer to colors.onSecondaryContainer, colors.primary to colors.onPrimary)
    var n = 0
    WhatsNew.editions.forEach { edition ->
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(edition.name, Modifier.padding(start = 14.dp, bottom = 2.dp), style = MaterialTheme.typography.titleSmallEmphasized, color = colors.primary)
            edition.news.forEach { news ->
                val i = n++
                val (back, ink) = hues[i % hues.size]
                val leads = news.trick != null || news.page != null || news.link != null
                val inside: @Composable () -> Unit = {
                    Row(Modifier.fillMaxWidth().padding(18.dp), verticalAlignment = Alignment.CenterVertically) {
                        ShapeBadge(i * 5 + 1, ink, 44.dp) { Text("${i + 1}", style = MaterialTheme.typography.titleMediumEmphasized, color = back) }
                        Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
                            Text(news.title, style = MaterialTheme.typography.titleLargeEmphasized)
                            Text(news.about, Modifier.padding(top = 2.dp), style = MaterialTheme.typography.bodyMedium)
                        }
                        if (leads) Surface(Modifier.size(36.dp), CircleShape, ink, back) { Icon(Icons.AutoMirrored.Rounded.ArrowForward, "Try it", Modifier.padding(8.dp)) }
                    }
                }
                if (!leads) Surface(Modifier.fillMaxWidth(), carved(28.dp), back, ink, content = inside)
                else Surface({ activity.yap.haptics.play(YapHaptic.THOCK); open(activity, news, onPage) }, Modifier.fillMaxWidth(), shape = carved(28.dp), color = back, contentColor = ink, content = inside)
            }
        }
    }
}

private fun open(activity: MainActivity, news: News, onPage: (String) -> Unit) {
    val page = news.page
    if (page != null) return onPage(page)
    val link = news.link ?: "playground/${news.trick!!.name.lowercase().replace('_', '-')}"
    activity.startActivity(Intent(Intent.ACTION_VIEW, "yap://$link".toUri(), activity, MainActivity::class.java))
}
