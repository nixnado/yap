package com.yapdictate.android.core

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.util.Log
import androidx.core.content.FileProvider
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.subject.SubjectSegmentation
import com.google.mlkit.vision.segmentation.subject.SubjectSegmenterOptions
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.isActive
import java.util.UUID
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File

/** Your own stickers: whatever is in a picture, cut out of it on this phone. Newest first. */
class StickerBox(private val dir: File, private val scope: CoroutineScope, private val isLocked: () -> Boolean = { false }) {
    private val _all = MutableStateFlow<List<File>>(emptyList())
    val all: StateFlow<List<File>> = _all.asStateFlow()

    @Volatile private var generation = 0L

    init { lockChanged() }

    @Synchronized
    internal fun lockChanged() {
        val since = ++generation
        if (isLocked()) _all.value = emptyList()
        else scope.launch(Dispatchers.IO) {
            val files = found()
            synchronized(this@StickerBox) {
                if (since == generation && !isLocked()) _all.value = files
            }
        }
    }

    private fun found() = dir.listFiles { f -> f.extension == "png" }.orEmpty().sortedByDescending { it.lastModified() }

    /** Cuts what's in [picture] out and keeps it. Without anything to cut out, or the means to, it's the picture as it is. */
    suspend fun add(context: Context, picture: Uri): File? {
        val since = generation
        return withContext(Dispatchers.IO) { add(context, picture, since) }
    }

    private suspend fun add(context: Context, picture: Uri, since: Long): File? {
        val job = kotlinx.coroutines.currentCoroutineContext()
        fun allowed() = job.isActive && since == generation && !isLocked()
        if (!allowed()) return null
        val source = runCatching {
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, picture)) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                val most = maxOf(info.size.width, info.size.height)
                if (most > MOST) decoder.setTargetSize((info.size.width * MOST / most).coerceAtLeast(1), (info.size.height * MOST / most).coerceAtLeast(1))
            }
        }.getOrNull() ?: return null
        if (!allowed()) return null
        val cut = cutOut(context, source)?.let(::trimmed) ?: source
        if (!allowed()) return null
        val small = cut.fitted(STICKER)
        return store(::allowed) { tmp ->
            tmp.outputStream().use { small.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }
    }

    internal fun store(allowed: () -> Boolean, encode: (File) -> Boolean): File? {
        if (!allowed() || isLocked()) return null
        val file = File(dir.apply { mkdirs() }, "${UUID.randomUUID()}.png")
        val tmp = File(dir, file.name + ".tmp")
        try {
            if (!runCatching { encode(tmp) }.getOrDefault(false)) return null
            synchronized(this) {
                if (!allowed() || isLocked() || !tmp.renameTo(file)) return null
                if (!allowed() || isLocked()) { file.delete(); return null }
                _all.value = found()
                return file
            }
        } finally {
            tmp.delete()
        }
    }

    @Synchronized
    fun remove(file: File) {
        if (isLocked()) return
        file.delete()
        _all.value = _all.value - file
    }

    fun uri(context: Context, file: File): Uri = if (isLocked()) Uri.EMPTY else FileProvider.getUriForFile(context, "${context.packageName}.stickers", file)

    /** Google's cut-out model comes with Play services the first time it's wanted, and works on the phone. */
    private suspend fun cutOut(context: Context, picture: Bitmap): Bitmap? {
        val cutter = SubjectSegmentation.getClient(SubjectSegmenterOptions.Builder().enableForegroundBitmap().build())
        return try {
            val ready = withTimeoutOrNull(MODEL_MS) {
                val done = CompletableDeferred<Boolean>()
                ModuleInstall.getClient(context).installModules(ModuleInstallRequest.newBuilder().addApi(cutter).build())
                    .addOnSuccessListener { done.complete(true) }.addOnFailureListener { done.complete(false) }
                done.await()
            }
            if (ready != true || isLocked()) return null
            // Only asked for at first: until it's there, every try fails.
            withTimeoutOrNull(MODEL_MS) {
                var cut: Bitmap? = null
                while (cut == null) {
                    val done = CompletableDeferred<Result<Bitmap?>>()
                    cutter.process(InputImage.fromBitmap(picture, 0))
                        .addOnSuccessListener { done.complete(Result.success(it.foregroundBitmap)) }.addOnFailureListener { done.complete(Result.failure(it)) }
                    val got = done.await()
                    if (got.isSuccess) return@withTimeoutOrNull got.getOrNull()
                    Log.d("YapStickers", "not cut out yet: ${got.exceptionOrNull()?.message}")
                    kotlinx.coroutines.delay(1_500)
                }
                cut
            }
        } finally {
            cutter.close()
        }
    }

    internal companion object {
        /** The longest side of the picture that's cut, and of the sticker. */
        private const val MOST = 1_600
        private const val STICKER = 512
        private const val MODEL_MS = 25_000L

        private fun Bitmap.fitted(most: Int): Bitmap {
            val long = maxOf(width, height)
            return if (long <= most) this else Bitmap.createScaledBitmap(this, (width * most / long).coerceAtLeast(1), (height * most / long).coerceAtLeast(1), true)
        }

        /** Without the empty part round it, or null if there's nothing in it at all. */
        private fun trimmed(cut: Bitmap): Bitmap? {
            val pixels = IntArray(cut.width * cut.height)
            cut.getPixels(pixels, 0, cut.width, 0, 0, cut.width, cut.height)
            val box = seen(cut.width, cut.height) { x, y -> pixels[y * cut.width + x] ushr 24 > 24 } ?: return null
            return Bitmap.createBitmap(cut, box[0], box[1], box[2] - box[0], box[3] - box[1])
        }

        /** Left, top, right and bottom of what [isThere], or null if that's next to nothing. */
        internal fun seen(width: Int, height: Int, isThere: (Int, Int) -> Boolean): IntArray? {
            var left = width; var top = height; var right = 0; var bottom = 0
            var count = 0
            for (y in 0 until height) for (x in 0 until width) if (isThere(x, y)) {
                count++
                if (x < left) left = x
                if (x >= right) right = x + 1
                if (y < top) top = y
                if (y >= bottom) bottom = y + 1
            }
            return if (count < width * height / 400 + 1) null else intArrayOf(left, top, right, bottom)
        }
    }
}
