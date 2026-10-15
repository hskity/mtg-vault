package br.com.henrique.mtg_vault
import kotlin.math.*
internal data class ScanPixels(val pixels: IntArray,val width: Int,val height: Int)
internal object YuvCropper {
    fun crop(args: Map<*, *>): ScanPixels {
        fun number(key: String): Double { val value=(args[key] as Number).toDouble(); require(value.isFinite()); return value }
        val w = number("imageWidth").toInt(); val h = number("imageHeight").toInt()
        require(w in 32..4096 && h in 32..4096 && w.toLong()*h <= 12_000_000) { "Frame fora do limite" }
        val planes = args["planes"] as List<*>
        require(planes.size == 3) { "Formato YUV não suportado" }
        val p = planes.map { it as Map<*, *> }
        val bytes = p.map { it["bytes"] as ByteArray }
        val row = p.map { (it["rowStride"] as Number).toInt() }
        val step = p.map { (it["pixelStride"] as Number).toInt() }
        require(row.all { it > 0 } && step.all { it in 1..4 })
        for (i in 0..2) {
            val ph = if (i == 0) h else (h + 1)/2; val pw = if (i == 0) w else (w + 1)/2
            require((ph-1).toLong()*row[i] + (pw-1).toLong()*step[i] < bytes[i].size) { "Plano YUV truncado" }
        }
        val rotation = number("rotation").toInt()
        require(rotation in listOf(0,90,180,270))
        val pw = if (rotation == 90 || rotation == 270) h else w
        val ph = if (rotation == 90 || rotation == 270) w else h
        val vw=number("viewportWidth"); val vh=number("viewportHeight")
        require(vw.isFinite() && vh.isFinite() && vw>0 && vh>0)
        val scale=max(vw/pw,vh/ph); val dx=(pw*scale-vw)/2; val dy=(ph*scale-vh)/2
        val left=((number("left")+dx)/scale).coerceIn(0.0,pw-1.0)
        val top=((number("top")+dy)/scale).coerceIn(0.0,ph-1.0)
        val width=(number("width")/scale).coerceIn(1.0,pw-left)
        val height=(number("height")/scale).coerceIn(1.0,ph-top)
        val cap=(args["maxOcrWidth"] as? Number)?.toInt()?.coerceIn(252,1600) ?: 1400
        val ow=min(width.roundToInt(),cap); val oh=max(1,(height*ow/width).roundToInt())
        require(ow.toLong()*oh<=3_000_000)
        val pixels=IntArray(ow*oh)
        val yb=bytes[0]; val ub=bytes[1]; val vb=bytes[2]
        for (y in 0 until oh) {
            val py=(top+(y+.5)*height/oh).toInt().coerceIn(0,ph-1)
            for (x in 0 until ow) {
                val px=(left+(x+.5)*width/ow).toInt().coerceIn(0,pw-1)
                val sx: Int; val sy: Int
                when(rotation) {
                    90 -> { sx=py; sy=h-1-px }
                    180 -> { sx=w-1-px; sy=h-1-py }
                    270 -> { sx=w-1-py; sy=px }
                    else -> { sx=px; sy=py }
                }
                val yy=max(0,(yb[sy*row[0]+sx*step[0]].toInt() and 255)-16)
                val uu=(ub[(sy/2)*row[1]+(sx/2)*step[1]].toInt() and 255)-128
                val vv=(vb[(sy/2)*row[2]+(sx/2)*step[2]].toInt() and 255)-128
                val red=((298*yy+409*vv+128) shr 8).coerceIn(0,255)
                val green=((298*yy-100*uu-208*vv+128) shr 8).coerceIn(0,255)
                val blue=((298*yy+516*uu+128) shr 8).coerceIn(0,255)
                pixels[y*ow+x]=(255 shl 24) or (red shl 16) or (green shl 8) or blue
            }
        }
        return ScanPixels(pixels,ow,oh)
    }
}
