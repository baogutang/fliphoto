package app.fliphoto.media

import android.content.Context
import android.graphics.Bitmap
import android.util.Log
import org.tensorflow.lite.DataType
import org.tensorflow.lite.Interpreter
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** The bundled MediaPipe model expects RGB channels normalized to [0, 1]. */
internal class ImageEmbedder private constructor(private val interpreter: Interpreter) {
    private val shape = interpreter.getInputTensor(0).shape()
    private val height = shape[1]
    private val width = shape[2]
    private val pixels = IntArray(width * height)
    private val input = tensorBuffer(pixels.size * 3)
    private val vector = FloatArray(interpreter.getOutputTensor(0).numElements())
    private val output = tensorBuffer(vector.size)
    private val outputFloats = output.asFloatBuffer()

    /** Call one at a time. The tensors and scratch buffers are reused between photos. */
    fun quantizedEmbedding(bitmap: Bitmap): ByteArray? = runCatching {
        val resized = Bitmap.createScaledBitmap(bitmap, width, height, true)
        try {
            resized.getPixels(pixels, 0, width, 0, 0, width, height)
        } finally {
            if (resized !== bitmap) resized.recycle()
        }
        input.rewind()
        for (pixel in pixels) {
            input.putFloat(((pixel shr 16) and 0xFF) / 255f)
            input.putFloat(((pixel shr 8) and 0xFF) / 255f)
            input.putFloat((pixel and 0xFF) / 255f)
        }
        input.rewind()
        output.rewind()
        interpreter.run(input, output)
        outputFloats.rewind()
        outputFloats.get(vector)
        val norm = sqrt(vector.sumOf { (it * it).toDouble() }).toFloat()
        if (norm.isFinite() && norm > 1e-6f) {
            ByteArray(vector.size) { (vector[it] / norm * 127f).roundToInt().coerceIn(-127, 127).toByte() }
        } else {
            null
        }
    }.onFailure { Log.w("SimilarIndex", "Embedding inference failed", it) }.getOrNull()

    fun close() = interpreter.close()

    private fun tensorBuffer(floats: Int): ByteBuffer =
        ByteBuffer.allocateDirect(floats * Float.SIZE_BYTES).order(ByteOrder.nativeOrder())

    companion object {
        fun open(context: Context): ImageEmbedder? = runCatching {
            val model = context.assets.openFd("models/mobilenet_v3_embedder.tflite").use { asset ->
                asset.createInputStream().use {
                    it.channel.map(FileChannel.MapMode.READ_ONLY, asset.startOffset, asset.declaredLength)
                }
            }
            val interpreter = Interpreter(model, Interpreter.Options().apply { setNumThreads(4) })
            try {
                val input = interpreter.getInputTensor(0)
                val shape = input.shape()
                require(input.dataType() == DataType.FLOAT32 && shape.contentEquals(intArrayOf(1, 224, 224, 3)))
                require(interpreter.getOutputTensor(0).dataType() == DataType.FLOAT32)
                ImageEmbedder(interpreter)
            } catch (failure: Exception) {
                interpreter.close()
                throw failure
            }
        }.onFailure { Log.w("SimilarIndex", "Could not open the image embedder", it) }.getOrNull()
    }
}
