# O app inclui Latin e japonês; os demais modelos opcionais não estão no pacote.
# ML Kit descobre componentes por reflexão. AGP 9 não preserva construtores
# implicitamente; manter os construtores públicos dos registradores.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}
-keep,allowshrinking interface com.google.firebase.components.ComponentRegistrar
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions$Builder

# Retain the production OCR entry used by the opt-in on-device reference suite.
-keep class br.com.henrique.mtg_vault.ScanOcrEngine { *; }
-keep class br.com.henrique.mtg_vault.ScanOcrGeometry { *; }
-keep class br.com.henrique.mtg_vault.ScanOcrRegion { *; }
