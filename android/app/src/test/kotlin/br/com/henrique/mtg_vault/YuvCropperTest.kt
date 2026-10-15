package br.com.henrique.mtg_vault
import org.junit.Assert.*
import org.junit.Test

class YuvCropperTest {
    private fun frame(rotation: Int=0, padded:Boolean=false): Map<String,Any> {
        val w=64;val h=96;val row=if(padded) 72 else 64;val chromaRow=if(padded) 72 else 32;val step=if(padded) 2 else 1
        val y=ByteArray(row*h)
        for(yy in 0 until h) for(x in 0 until w) y[yy*row+x]=(if(yy<h/2) { if(x<w/2) 16 else 80 } else { if(x<w/2) 150 else 235 }).toByte()
        val u=ByteArray(chromaRow*(h/2)){128.toByte()};val v=u.copyOf()
        val pw=if(rotation%180==0) w else h;val ph=if(rotation%180==0) h else w
        return mapOf("imageWidth" to w,"imageHeight" to h,"rotation" to rotation,
            "planes" to listOf(mapOf("bytes" to y,"rowStride" to row,"pixelStride" to 1),mapOf("bytes" to u,"rowStride" to chromaRow,"pixelStride" to step),mapOf("bytes" to v,"rowStride" to chromaRow,"pixelStride" to step)),
            "viewportWidth" to pw.toDouble(),"viewportHeight" to ph.toDouble(),"left" to 0.0,"top" to 0.0,"width" to pw.toDouble(),"height" to ph.toDouble())
    }
    private fun corners(p:ScanPixels)=listOf(p.pixels[0] and 255,p.pixels[p.width-1] and 255,p.pixels[(p.height-1)*p.width] and 255,p.pixels.last() and 255)
    @Test fun orientationAndLimitedRange() {
        val expected=listOf(0,75,156,255)
        assertEquals(expected,corners(YuvCropper.crop(frame())))
        assertEquals(listOf(156,0,255,75),corners(YuvCropper.crop(frame(90))))
        assertEquals(listOf(255,156,75,0),corners(YuvCropper.crop(frame(180))))
        assertEquals(listOf(75,255,0,156),corners(YuvCropper.crop(frame(270))))
    }
    @Test fun rowAndPixelStridesDoNotChangePixels() {
        assertArrayEquals(YuvCropper.crop(frame()).pixels,YuvCropper.crop(frame(padded=true)).pixels)
    }
    @Test fun roiAndCoverKeepCorrectSourceQuadrant() {
        val input=frame().toMutableMap();input["left"]=32.0;input["top"]=48.0;input["width"]=32.0;input["height"]=48.0
        val result=YuvCropper.crop(input)
        assertEquals(32,result.width);assertEquals(48,result.height)
        assertTrue(result.pixels.all { it and 255==255 })
    }
    @Test(expected=IllegalArgumentException::class) fun truncatedPlaneIsRejected() {
        val input=frame().toMutableMap();input["planes"]=listOf(mapOf("bytes" to ByteArray(1),"rowStride" to 64,"pixelStride" to 1),mapOf("bytes" to ByteArray(32*48),"rowStride" to 32,"pixelStride" to 1),mapOf("bytes" to ByteArray(32*48),"rowStride" to 32,"pixelStride" to 1))
        YuvCropper.crop(input)
    }
    @Test(expected=IllegalArgumentException::class) fun invalidOrientationIsRejected() { YuvCropper.crop(frame(45)) }
}
