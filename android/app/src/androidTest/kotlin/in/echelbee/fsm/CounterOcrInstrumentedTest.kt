package `in`.echelbee.fsm

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.TimeUnit

@RunWith(AndroidJUnit4::class)
class CounterOcrInstrumentedTest {
    @Test fun privatePhotosAreRecognizedWithBundledOnDeviceEngine() {
        val instrumentation=InstrumentationRegistry.getInstrumentation()
        val names=instrumentation.context.assets.list("qa-private").orEmpty().filter { it.endsWith(".jpg") }.sorted()
        assumeTrue("Private image fixtures must be supplied locally; they are never in source or release assets.",names.size==3)
        val results=JSONArray()
        val recognizer=TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        try {
            for(name in names){
                val bytes=instrumentation.context.assets.open("qa-private/$name").use { it.readBytes() }
                val bitmap=CounterImageDecoder.decode(bytes) ?: error("Counter image could not be decoded")
                assertNotNull(bitmap)
                val result=Tasks.await(recognizer.process(InputImage.fromBitmap(bitmap,0)),90,TimeUnit.SECONDS)
                assertTrue("An uploaded counter photograph must yield readable text",result.text.isNotBlank())
                val lines=JSONArray()
                for(block in result.textBlocks)for(line in block.lines){val box=line.boundingBox;lines.put(JSONObject().put("text",line.text).put("bounds",JSONObject().put("left",box?.left?:0).put("top",box?.top?:0).put("width",box?.width()?:0).put("height",box?.height()?:0).put("slope",line.cornerPoints?.let { pts -> if(pts.size>1&&pts[1].x!=pts[0].x)(pts[1].y-pts[0].y).toDouble()/(pts[1].x-pts[0].x) else 0.0 }?:0.0)))}
                results.put(JSONObject().put("fixture",name).put("text",result.text).put("lines",lines))
                bitmap.recycle()
            }
            File(instrumentation.targetContext.filesDir,"qa-counter-ocr-results.json").writeText(results.toString())
        }finally{recognizer.close()}
    }
    @Test fun deviceQueueIsEncryptedScopedAndRecoverable() {
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val uid="isolated_queue_qa_61"
        val other="isolated_queue_other_61"
        val id="a61"+System.nanoTime().toString(16)
        val data=JSONObject().put("idempotencyKey",id).put("privateMarker","synthetic-private-counter-marker").put("counters",JSONObject().put("total",0))
        val queue=CounterOutbox(context);queue.put(uid,id,data)
        val file=queue.list(uid).single { it.name.endsWith("_$id") }
        try {
            assertFalse(String(file.readBytes(),Charsets.ISO_8859_1).contains("synthetic-private-counter-marker"))
            assertEquals(0,queue.read(file,uid).getJSONObject("counters").getInt("total"))
            assertTrue(CounterOutbox(context).list(uid).any { it.name==file.name })
            assertFalse(queue.list(other).any { it.name==file.name })
            try {queue.read(file,other);fail("Other users cannot decrypt this envelope")}catch(_:IllegalArgumentException){}
        }finally{file.delete()}
    }
}
