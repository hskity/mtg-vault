package br.com.henrique.mtg_vault

import android.app.Activity
import android.graphics.Bitmap
import android.os.SystemClock
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.*

/** One image and one serial recognizer. No file/JPEG round trip for OCR. */
class ScanImageProcessor(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val worker = Executors.newSingleThreadExecutor()
    private val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    private var bitmap: Bitmap? = null
    private var handle = 0L
    @Volatile private var closed = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (closed) { result.error("closed", "Processador encerrado", null); return }
        if (call.method !in setOf("prepare", "recognize", "release")) { result.notImplemented(); return }
        worker.execute {
            try {
                val value: Any? = when (call.method) {
                    "prepare" -> prepare(call.arguments as Map<*, *>)
                    "recognize" -> recognize(call.arguments as Map<*, *>)
                    else -> { if ((call.argument<Number>("handle")?.toLong()) == handle) clear(); null }
                }
                activity.runOnUiThread { result.success(value) }
            } catch (error: Exception) {
                activity.runOnUiThread { result.error("image_processing", error.message ?: "Imagem inválida", null) }
            }
        }
    }
    private fun clear() { bitmap?.recycle(); bitmap = null }
    private fun prepare(args: Map<*, *>): Map<String, Any> {
        val started = SystemClock.elapsedRealtimeNanos()
        val prepared=YuvCropper.crop(args)
        val pixels=prepared.pixels; val ow=prepared.width; val oh=prepared.height
        clear(); val image=Bitmap.createBitmap(pixels,ow,oh,Bitmap.Config.ARGB_8888); bitmap=image; handle++
        val small=Bitmap.createScaledBitmap(image,96,136,true)
        val rgb=IntArray(96*136); small.getPixels(rgb,0,96,0,0,96,136)
        val luma=ByteArray(rgb.size) { i -> val c=rgb[i]; ((77*((c shr 16) and 255)+150*((c shr 8) and 255)+29*(c and 255)) shr 8).toByte() }
        if(small!==image) small.recycle()
        val thumb=Bitmap.createScaledBitmap(image,252,max(1,252*oh/ow),true)
        val output=ByteArrayOutputStream(); thumb.compress(Bitmap.CompressFormat.JPEG,65,output)
        if(thumb!==image) thumb.recycle()
        return mapOf("handle" to handle,"width" to ow,"height" to oh,"luma" to luma,
            "thumbnail" to output.toByteArray(),"prepare_ms" to (SystemClock.elapsedRealtimeNanos()-started)/1_000_000.0)
    }
    private fun recognize(args: Map<*, *>): Map<String, Any> {
        require((args["handle"] as Number).toLong()==handle) { "Imagem substituída" }
        val source=bitmap ?: throw IllegalStateException("Imagem liberada")
        val region=args["region"] as String
        val top=when(region) { "title" -> 0.0; "footer" -> .73; "full" -> 0.0; else -> throw IllegalArgumentException("Região inválida") }
        val fraction=when(region) { "title" -> .42; "footer" -> .27; else -> 1.0 }
        val y=(source.height*top).toInt(); val h=max(1,min(source.height-y,(source.height*fraction).roundToInt()))
        val crop=if(region=="full") source else Bitmap.createBitmap(source,0,y,source.width,h)
        val enlarged=if(region=="footer" && crop.width<1400) Bitmap.createScaledBitmap(crop,min(1400,crop.width*2),max(1,h*min(1400,crop.width*2)/crop.width),true) else crop
        try {
            val started=SystemClock.elapsedRealtimeNanos()
            val text=Tasks.await(recognizer.process(InputImage.fromBitmap(enlarged,0)))
            val lines=text.textBlocks.flatMap { it.lines }.map { line ->
                val box=line.boundingBox
                mapOf("text" to line.text,"top" to (top+(box?.top ?: 0).toDouble()/enlarged.height*fraction),
                    "left" to ((box?.left ?: 0).toDouble()/enlarged.width))
            }
            return mapOf("text" to text.text,"lines" to lines,"native_ms" to (SystemClock.elapsedRealtimeNanos()-started)/1_000_000.0)
        } finally {
            if(enlarged!==crop && enlarged!==source) enlarged.recycle()
            if(crop!==source) crop.recycle()
        }
    }
    fun close() {
        if(closed) return
        closed=true
        worker.execute { clear(); recognizer.close() }
        worker.shutdown()
    }
}
