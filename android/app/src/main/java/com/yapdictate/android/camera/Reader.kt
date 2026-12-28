package com.yapdictate.android.camera

import android.content.Context
import android.graphics.Bitmap
import android.os.SystemClock
import android.util.Log
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.android.gms.tasks.Task
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.yapdictate.android.core.Code
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withTimeoutOrNull

/** What the camera makes of what's in front of it: words and codes. All of it on the phone. */
class Reader(private val context: Context, private val onCode: (Code) -> Unit) : ImageAnalysis.Analyzer {
    private val codes = BarcodeScanning.getClient(BarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE, Barcode.FORMAT_DATA_MATRIX, Barcode.FORMAT_AZTEC).build())
    private val latin = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    private val hindi = TextRecognition.getClient(DevanagariTextRecognizerOptions.Builder().build())
    @Volatile private var last = 0L
    @Volatile private var isClosed = false

    /** Asks for what they need, if this is the first time. It comes with Play services, not from us. */
    fun prepare() {
        ModuleInstall.getClient(context).installModules(ModuleInstallRequest.newBuilder().addApi(codes).addApi(latin).addApi(hindi).build())
            .addOnFailureListener { Log.w(TAG, "nothing to read with: ${it.javaClass.simpleName}") }
    }

    @androidx.annotation.OptIn(ExperimentalGetImage::class)
    override fun analyze(frame: ImageProxy) {
        val image = frame.image
        val now = SystemClock.uptimeMillis()
        // Four times a second is plenty to notice a code, and leaves the phone cool.
        if (image == null || isClosed || now - last < 250) return frame.close()
        last = now
        codes.process(InputImage.fromMediaImage(image, frame.imageInfo.rotationDegrees))
            .addOnSuccessListener { found -> if (!isClosed) nearest(found)?.let(onCode) }
            .addOnCompleteListener { frame.close() }
    }

    /** With several in sight, the largest is the one you're pointing at. */
    private fun nearest(found: List<Barcode>): Code? = found.maxByOrNull { b -> b.boundingBox?.let { it.width() * it.height() } ?: 0 }?.let { Code.of(it.rawValue) }

    class Found(val words: String, val code: Code?)

    suspend fun read(picture: Bitmap): Found = coroutineScope {
        val image = InputImage.fromBitmap(picture, 0)
        val inOurs = async { latin.process(image).orNull() }
        val inHindi = async { hindi.process(image).orNull() }
        val code = async { codes.process(image).orNull() }
        val texts = listOfNotNull(inOurs.await(), inHindi.await())
        val best = texts.maxByOrNull { ReadWords.hindi(it.text) }?.takeIf { ReadWords.hindi(it.text) > 3 } ?: texts.firstOrNull()
        Found(best?.textBlocks.orEmpty().map { b -> b.lines.map { it.text } }.let(ReadWords::tidy), code.await()?.let(::nearest))
    }

    private suspend fun <T : Any> Task<T>.orNull(): T? {
        val done = CompletableDeferred<T?>()
        addOnSuccessListener { done.complete(it) }.addOnFailureListener { Log.d(TAG, "not read: ${it.javaClass.simpleName}"); done.complete(null) }.addOnCanceledListener { done.complete(null) }
        return withTimeoutOrNull(READ_MS) { done.await() }
    }

    fun close() {
        isClosed = true
        codes.close(); latin.close(); hindi.close()
    }

    private companion object {
        const val TAG = "YapReader"
        const val READ_MS = 6_000L
    }
}
