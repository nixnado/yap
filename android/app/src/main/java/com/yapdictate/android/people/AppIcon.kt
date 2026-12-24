package com.yapdictate.android.people

import android.content.Context
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChatBubble
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import androidx.core.graphics.drawable.toBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.concurrent.ConcurrentHashMap

private val icons = ConcurrentHashMap<String, ImageBitmap>()
private val names = ConcurrentHashMap<String, String>()

/** What the app calls itself, or its package if it's gone. */
fun appName(context: Context, app: String): String = names.getOrPut(app) {
    runCatching { context.packageManager.run { getApplicationLabel(getApplicationInfo(app, 0)).toString() } }.getOrDefault(app.substringAfterLast('.'))
}

/** The app a message came through. */
@Composable
fun AppIcon(app: String, size: Dp, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val icon by produceState(icons[app], app) {
        if (value == null) value = withContext(Dispatchers.IO) {
            runCatching { context.packageManager.getApplicationIcon(app).toBitmap(96, 96).asImageBitmap() }.getOrNull()?.also { icons[app] = it }
        }
    }
    val name = appName(context, app)
    icon?.let { Image(it, name, modifier.size(size).clip(CircleShape)) }
        ?: Icon(Icons.Rounded.ChatBubble, name, modifier.size(size), tint = MaterialTheme.colorScheme.onSurfaceVariant)
}
