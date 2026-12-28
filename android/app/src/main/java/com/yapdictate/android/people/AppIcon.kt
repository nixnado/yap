package com.yapdictate.android.people

import android.content.Context
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChatBubble
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.Smartphone
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import androidx.core.graphics.drawable.toBitmap
import com.yapdictate.android.core.Aloud
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.VOICE_ON_MAC
import com.yapdictate.android.core.VOICE_ON_PHONE
import com.yapdictate.android.core.YAPPER_ID
import com.yapdictate.android.core.isId
import com.yapdictate.android.core.isVoice
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.concurrent.ConcurrentHashMap

private val icons = ConcurrentHashMap<String, ImageBitmap>()
private val names = ConcurrentHashMap<String, String>()

/** What isn't an app: where a voice is known, and what was said and not written. */
private fun placeName(app: String): String? = when (app) { VOICE_ON_MAC -> "your Mac"; VOICE_ON_PHONE -> "this phone"; Aloud.SAID -> "Out loud"; YAPPER_ID -> "alo"; else -> null }
private fun placeIcon(app: String): ImageVector? = when (app) { VOICE_ON_MAC -> Icons.Rounded.Laptop; VOICE_ON_PHONE -> Icons.Rounded.Smartphone; Aloud.SAID -> Icons.Rounded.Hearing; else -> null }

/** "Ana in WhatsApp", or "Ana on your Mac" for a voice. */
internal fun ChatLink.where(context: Context): String = if (isVoice) "On ${appName(context, app)}" else if (isId) "Their alo ID" else appName(context, app)

/** What the app calls itself, or its package if it's gone. */
fun appName(context: Context, app: String): String = placeName(app) ?: names.getOrPut(app) {
    runCatching { context.packageManager.run { getApplicationLabel(getApplicationInfo(app, 0)).toString() } }.getOrDefault(app.substringAfterLast('.'))
}

/** The app a message came through. */
@Composable
fun AppIcon(app: String, size: Dp, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    placeIcon(app)?.let { place ->
        val colors = MaterialTheme.colorScheme
        return Box(modifier.size(size).background(colors.tertiary, CircleShape), contentAlignment = Alignment.Center) { Icon(place, appName(context, app), Modifier.size(size * 0.62f), tint = colors.onTertiary) }
    }
    val icon by produceState(icons[app], app) {
        if (value == null) value = withContext(Dispatchers.IO) {
            runCatching { context.packageManager.getApplicationIcon(if (app == YAPPER_ID) context.packageName else app).toBitmap(96, 96).asImageBitmap() }.getOrNull()?.also { icons[app] = it }
        }
    }
    val name = appName(context, app)
    icon?.let { Image(it, name, modifier.size(size).clip(CircleShape)) }
        ?: Icon(Icons.Rounded.ChatBubble, name, modifier.size(size), tint = MaterialTheme.colorScheme.onSurfaceVariant)
}
