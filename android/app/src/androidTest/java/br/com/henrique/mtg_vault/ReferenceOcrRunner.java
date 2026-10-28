package br.com.henrique.mtg_vault;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.res.AssetManager;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Bundle;
import java.io.InputStream;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONObject;

/** Opt-in production-engine replay. No UI, network, collection access or data reset. */
public final class ReferenceOcrRunner extends Instrumentation {
    @Override public void onCreate(Bundle arguments) { super.onCreate(arguments); start(); }
    @Override public void onStart() {
        Bundle summary = new Bundle();
        ScanOcrEngine engine = new ScanOcrEngine();
        int count = 0;
        try {
            AssetManager assets = getContext().getAssets();
            String manifest;
            try (InputStream in = assets.open("reference_022/manifest.json")) {
                manifest = new String(in.readAllBytes(), java.nio.charset.StandardCharsets.UTF_8);
            }
            JSONArray rows = new JSONArray(manifest);
            for (int i = 0; i < rows.length(); i++) {
                JSONObject row = rows.getJSONObject(i);
                Bitmap source;
                try (InputStream in = assets.open("reference_022/" + row.getString("file"))) {
                    source = BitmapFactory.decodeStream(in);
                }
                if (source == null) throw new AssertionError("Invalid image");
                Bitmap image = Bitmap.createScaledBitmap(source,632,(int)(source.getHeight()*632.0/source.getWidth()),true);
                try {
                    int[] rotations = row.getString("set").equals("dsk") ? new int[]{0,90,270,90} : !row.getString("script").equals("latin") ? new int[]{0,0,0} : new int[]{0,0};
                    for (int j = 0; j < rotations.length; j++) {
                        String script = !row.getString("script").equals("latin") && j > 0 ? row.getString("script") : "latin";
                        String region = j == rotations.length-1 ? "title" : "full";
                        Map<String,Object> result = engine.recognize(image,region,rotations[j],script);
                        JSONObject report = new JSONObject(result).put("region",region).put("file",row.getString("file")).put("expected",row.getString("name"));
                        Bundle status = new Bundle();
                        status.putString("stream","OCR_REFERENCE " + report.toString() + "\n");
                        sendStatus(0,status);
                        if (((Number)result.get("native_ms")).doubleValue() < 0) throw new AssertionError("Invalid duration");
                        count++;
                    }
                } finally { if(image != source) image.recycle(); source.recycle(); }
            }
            if (count < 15) throw new AssertionError("Missing OCR reference passes");
            summary.putString("stream","OK: " + count + " production OCR reference passes\n");
            finish(Activity.RESULT_OK,summary);
        } catch (Throwable error) {
            summary.putString("stream","FAILED: " + android.util.Log.getStackTraceString(error));
            finish(Activity.RESULT_CANCELED,summary);
        } finally { engine.close(); }
    }
}
