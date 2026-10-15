package br.com.henrique.mtg_vault
import org.junit.Test
import org.junit.Assert.*
class ScanOcrGeometryTest {
 @Test fun rotationPrecedesRegionSelection() {
  val r=ScanOcrGeometry.region(632,883,90,"title")
  assertEquals(883,r.width);assertEquals(265,r.height);assertEquals(0,r.y)
  val f=ScanOcrGeometry.region(632,883,270,"footer")
  assertEquals(883,f.width);assertEquals(171,f.height);assertEquals(461,f.y)
 }
 @Test fun fullImageAndPortraitKeepExpectedBounds() {
  assertEquals(ScanOcrRegion(632,883,0,0.0,1.0),ScanOcrGeometry.region(632,883,0,"full"))
  for(rotation in listOf(0,90,180,270)) {
   val f=ScanOcrGeometry.region(632,883,rotation,"footer")
   val h=if(rotation==90||rotation==270)632 else 883
   assertTrue(f.y+f.height<=h)
  }
 }
 @Test fun invalidRotationAndRegionAreRejected() {
  for(rotation in listOf(-90,1,360)) {
   try { ScanOcrGeometry.region(632,883,rotation,"full");fail("invalid rotation") } catch(_:IllegalArgumentException) {}
  }
  try { ScanOcrGeometry.region(632,883,0,"unknown");fail("invalid region") } catch(_:IllegalArgumentException) {}
 }
}
