package br.com.henrique.mtg_vault
import kotlin.math.*
internal data class ScanOcrRegion(val width:Int,val height:Int,val y:Int,val top:Double,val fraction:Double)
internal object ScanOcrGeometry {
    fun region(width:Int,height:Int,rotation:Int,region:String):ScanOcrRegion {
        require(width>0 && height>0 && rotation in listOf(0,90,180,270))
        val w=if(rotation==90 || rotation==270) height else width
        val h=if(rotation==90 || rotation==270) width else height
        val top=when(region) { "title" -> 0.0; "footer" -> .73; "full" -> 0.0; else -> throw IllegalArgumentException("Região inválida") }
        val fraction=when(region) { "title" -> .42; "footer" -> .27; else -> 1.0 }
        val y=(h*top).toInt()
        return ScanOcrRegion(w,max(1,min(h-y,(h*fraction).roundToInt())),y,top,fraction)
    }
}
