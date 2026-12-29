package br.com.henrique.mtg_vault

import android.view.WindowManager
import android.app.Activity
import android.content.Intent
import android.media.AudioManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import kotlin.math.sin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var scanProcessor: ScanImageProcessor? = null
    private var screenAwakeRequested = false
    private fun applyScreenAwake(enabled: Boolean) {
        if (enabled) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }
    override fun onPause() { applyScreenAwake(false); super.onPause() }
    override fun onResume() { super.onResume(); applyScreenAwake(screenAwakeRequested) }
    private var tone: AudioTrack? = null
    private fun playScanBeep() {
        val player = tone ?: run {
            val rate = 24000
            val samples = ShortArray(rate * 160 / 1000) { i ->
                val envelope = minOf(1.0, i / 240.0, (rate * 160 / 1000 - i) / 240.0)
                (sin(2.0 * Math.PI * 1200.0 * i / rate) * 12000 * envelope).toInt().toShort()
            }
            val track = AudioTrack.Builder()
                .setAudioAttributes(AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
                .setAudioFormat(AudioFormat.Builder().setSampleRate(rate)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                .setBufferSizeInBytes(samples.size * 2)
                .setTransferMode(AudioTrack.MODE_STATIC).build()
            if (track.write(samples, 0, samples.size) != samples.size) {
                track.release()
                throw IllegalStateException("Áudio incompleto")
            }
            tone = track
            track
        }
        player.stop()
        player.reloadStaticData()
        player.play()
    }
    private var catalogResult: MethodChannel.Result? = null
    private var imageResult: MethodChannel.Result? = null
    private var exportResult: MethodChannel.Result? = null
    private var exportBytes: ByteArray? = null
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        volumeControlStream = AudioManager.STREAM_MUSIC
        val processor = ScanImageProcessor(this)
        scanProcessor = processor
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "br.com.henrique.mtg_vault/scan_image").setMethodCallHandler(processor)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "br.com.henrique.mtg_vault/screen_awake").setMethodCallHandler { call, result ->
            if (call.method != "setEnabled") { result.notImplemented() }
            else {
                screenAwakeRequested = call.argument<Boolean>("enabled") == true
                applyScreenAwake(screenAwakeRequested)
                result.success(null)
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "br.com.henrique.mtg_vault/scan_feedback").setMethodCallHandler { call, result ->
            if (call.method != "beep") {
                result.notImplemented()
            } else {
                try {
                    playScanBeep()
                    result.success(null)
                } catch (error: RuntimeException) {
                    result.error("audio_unavailable", "Áudio indisponível", null)
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "br.com.henrique.mtg_vault/files").setMethodCallHandler { call, result ->
            if (call.method == "openUrl") {
                val rawUrl = call.argument<String>("url")?.trim()
                if (rawUrl == null ||
                    !(rawUrl.startsWith("http://", ignoreCase = true) ||
                        rawUrl.startsWith("https://", ignoreCase = true))
                ) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                try {
                    startActivity(
                        Intent(Intent.ACTION_VIEW, android.net.Uri.parse(rawUrl)),
                    )
                    result.success(true)
                } catch (error: Exception) {
                    result.success(false)
                }
                return@setMethodCallHandler
            }
            if (call.method == "openCatalog") {
                if(catalogResult!=null) { result.error("busy","Importação em andamento",null); return@setMethodCallHandler }
                catalogResult=result
                try {
                    startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE); type="application/json"
                    },716)
                } catch(error:Exception) { catalogResult=null; result.error("unavailable","Seletor indisponível",null) }
                return@setMethodCallHandler
            }
            if (call.method == "openImage") {
                if (imageResult != null) {
                    result.error("busy", "Seleção de imagem em andamento", null)
                    return@setMethodCallHandler
                }
                imageResult = result
                try {
                    startActivityForResult(
                        Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "image/*"
                        },
                        717,
                    )
                } catch (error: Exception) {
                    imageResult = null
                    result.error("unavailable", "Seletor de imagem indisponível", null)
                }
                return@setMethodCallHandler
            }
            if (call.method != "saveCsv" && call.method != "saveDiagnostic") { result.notImplemented(); return@setMethodCallHandler }
            if (exportResult != null) { result.error("busy", "Exportação em andamento", null); return@setMethodCallHandler }
            val bytes = call.argument<ByteArray>("bytes")
            val name = call.argument<String>("name")
            if (bytes == null || name == null) { result.error("invalid", "CSV inválido", null); return@setMethodCallHandler }
            exportResult = result
            exportBytes = bytes
            try {
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = if (call.method == "saveDiagnostic") "application/json" else "text/csv"
                    putExtra(Intent.EXTRA_TITLE, name)
                }
                startActivityForResult(intent, 715)
            } catch (error: Exception) {
                exportResult = null; exportBytes = null
                result.error("save_unavailable", "Não foi possível abrir o seletor de arquivos", null)
            }
        }
    }
    @Deprecated("Android result API used by Flutter embedding")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if(requestCode==716) {
            val callback=catalogResult ?: return
            catalogResult=null
            val uri=data?.data
            if(resultCode!=Activity.RESULT_OK || uri==null) { callback.success(null);return }
            Thread {
                try {
                    val stream=contentResolver.openInputStream(uri) ?: throw IllegalStateException("Arquivo indisponível")
                    val output=java.io.ByteArrayOutputStream()
                    stream.use {
                        val buffer=ByteArray(65536)
                        while(true) {
                            val count=it.read(buffer); if(count<0) break
                            if(output.size()+count>32*1024*1024) throw IllegalArgumentException("Pacote excede32MiB")
                            output.write(buffer,0,count)
                        }
                    }
                    runOnUiThread { callback.success(output.toByteArray()) }
                } catch(error:Exception) { runOnUiThread { callback.error("import_failed",error.message,null) } }
            }.start()
            return
        }
        if (requestCode == 717) {
            val callback = imageResult ?: return
            imageResult = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                callback.success(null)
                return
            }
            Thread {
                try {
                    val stream = contentResolver.openInputStream(uri)
                        ?: throw IllegalStateException("Imagem indisponível")
                    val output = java.io.ByteArrayOutputStream()
                    stream.use {
                        val buffer = ByteArray(65536)
                        while (true) {
                            val count = it.read(buffer)
                            if (count < 0) break
                            if (output.size() + count > 24 * 1024 * 1024) {
                                throw IllegalArgumentException("Imagem excede 24 MiB")
                            }
                            output.write(buffer, 0, count)
                        }
                    }
                    runOnUiThread { callback.success(output.toByteArray()) }
                } catch (error: Exception) {
                    runOnUiThread { callback.error("open_image_failed", error.message, null) }
                }
            }.start()
            return
        }
        if (requestCode != 715) return
        val result = exportResult ?: return
        val bytes = exportBytes
        exportResult = null; exportBytes = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || bytes == null) { result.success(false); return }
        // Writing large collections does not block the Android UI thread.
        Thread {
            try {
                val stream = contentResolver.openOutputStream(uri, "wt") ?: throw IllegalStateException("Arquivo indisponível")
                stream.use { it.write(bytes) }
                runOnUiThread { result.success(true) }
            } catch (error: Exception) {
                runOnUiThread { result.error("save_failed", "Não foi possível gravar o CSV", null) }
            }
        }.start()
    }
    override fun onDestroy() {
        screenAwakeRequested = false; applyScreenAwake(false)
        scanProcessor?.close(); scanProcessor = null
        tone?.release(); tone = null
        catalogResult?.error("cancelled","Importação interrompida",null);catalogResult=null
        imageResult?.error("cancelled", "Seleção de imagem interrompida", null)
        imageResult = null
        exportResult?.error("cancelled", "Exportação interrompida", null)
        exportResult = null; exportBytes = null
        super.onDestroy()
    }
}
