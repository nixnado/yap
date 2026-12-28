package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import android.content.ClipDescription
import android.graphics.BitmapFactory
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputContentInfo
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.dp
import com.yapdictate.android.core.Trick
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.yap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/** Your own stickers, over the emoji. */
@Composable
internal fun StickerShelf(ime: YapInputMethodService, stickers: List<File>) {
    LazyRow(Modifier.fillMaxWidth().height(84.dp), contentPadding = PaddingValues(horizontal = 8.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        items(stickers, key = { it.name }) { file ->
            val touch = remember { MutableInteractionSource() }
            val down by touch.collectIsPressedAsState()
            val size by animateFloatAsState(if (down) 0.84f else 1f, springy(dampingRatio = 0.4f, stiffness = 900f), label = "sticker")
            Box(
                Modifier.size(76.dp).graphicsLayer { scaleX = size; scaleY = size }.clickable(touch, null, onClickLabel = "Send this sticker") { ime.sendSticker(file) },
                contentAlignment = Alignment.Center
            ) { Sticker(file, Modifier.fillMaxSize()) }
        }
    }
}

@Composable
internal fun Sticker(file: File, modifier: Modifier = Modifier, side: Int = 256) {
    val picture by produceState<ImageBitmap?>(null, file) {
        value = withContext(Dispatchers.IO) {
            val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }.also { BitmapFactory.decodeFile(file.path, it) }
            var step = 1
            while (maxOf(size.outWidth, size.outHeight) / (step * 2) >= side) step *= 2
            BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = step })?.asImageBitmap()
        }
    }
    picture?.let { Image(it, "Sticker", modifier) }
}

/** Into the chat, if the app takes pictures from a keyboard. Not all of them do, and some only in some places. */
internal fun YapInputMethodService.sendSticker(file: File) {
    val info = currentInputEditorInfo
    val takes = info?.contentMimeTypes.orEmpty().any { ClipDescription.compareMimeTypes("image/png", it) }
    val sent = takes && runCatching {
        currentInputConnection?.commitContent(
            InputContentInfo(yap.stickers.uri(this, file), ClipDescription("Sticker", arrayOf("image/png")), null), InputConnection.INPUT_CONTENT_GRANT_READ_URI_PERMISSION, null
        )
    }.getOrNull() == true
    if (sent) {
        yap.haptics.dictationLanded()
        yap.did(Trick.STICKERS)
    } else {
        yap.haptics.play(YapHaptic.WOBBLE)
        say("This app doesn't take stickers from a keyboard here")
    }
}
