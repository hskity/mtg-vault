package br.com.henrique.mtg_vault

import android.graphics.Bitmap
import android.graphics.Matrix
import android.os.SystemClock
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import kotlin.math.*

/** Called serially by ScanImageProcessor; only temporary views are recycled here. */
internal class ScanOcrEngine {
    private val latin = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    private var japanese: TextRecognizer? = null
    private var chinese: TextRecognizer? = null
    fun recognize(source: Bitmap, region: String, rotation: Int = 0, script: String = "latin"): Map<String, Any> {
        require(rotation in listOf(0,90,180,270))
        require(script in listOf("latin","japanese","chinese"))
        val spec=ScanOcrGeometry.region(source.width,source.height,rotation,region)
        val oriented=if(rotation==0) source else Bitmap.createBitmap(source,0,0,source.width,source.height,
            Matrix().apply { postRotate(rotation.toFloat()) },true)
        var crop: Bitmap? = null
        var enlarged: Bitmap? = null
        try {
            crop=if(region=="full") oriented else Bitmap.createBitmap(oriented,0,spec.y,spec.width,spec.height)
            enlarged=if(region in listOf("footer","title") && crop.width<1400) Bitmap.createScaledBitmap(crop,min(1400,crop.width*2),max(1,spec.height*min(1400,crop.width*2)/crop.width),true) else crop
            val recognizer=when(script) {
                "japanese" -> japanese ?: TextRecognition.getClient(JapaneseTextRecognizerOptions.Builder().build()).also { japanese=it }
                "chinese" -> chinese ?: TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build()).also { chinese=it }
                else -> latin
            }
            val started=SystemClock.elapsedRealtimeNanos()
            val text=Tasks.await(recognizer.process(InputImage.fromBitmap(enlarged,0)))
            val lines=text.textBlocks.flatMap { it.lines }.map { line ->
                val box=line.boundingBox
                mapOf("text" to line.text,"top" to (spec.top+(box?.top ?: 0).toDouble()/enlarged.height*spec.fraction),
                    "left" to ((box?.left ?: 0).toDouble()/enlarged.width))
            }
            return mapOf("text" to text.text,"lines" to lines,"rotation" to rotation,"script" to script,
                "native_ms" to (SystemClock.elapsedRealtimeNanos()-started)/1_000_000.0)
        } finally {
            if(enlarged!==crop && enlarged!==oriented) enlarged?.recycle()
            if(crop!==oriented) crop?.recycle()
            if(oriented!==source) oriented.recycle()
        }
    }
    fun close() { latin.close(); japanese?.close(); japanese=null; chinese?.close(); chinese=null }
}
