package app.fliphoto.export

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.io.File

/**
 * Saves what the app makes (the yearbook film and poster) into the shared albums. Each file is
 * inserted as pending, written, then published; if writing fails, the half-written entry this call
 * just inserted is removed again. Nothing else in the app deletes through the resolver.
 */
object MediaStoreSaver {

    /** Album the app saves into (Pictures/FliPhoto, Movies/FliPhoto). */
    const val FOLDER = "FliPhoto"

    internal fun safeTitle(title: String): String = title
        .filterNot { it == '/' || it == '\\' || it.isISOControl() }
        .trim()
        .take(64)
        .trimEnd()
        .removeSuffixIfHighSurrogate()
        .ifBlank { FOLDER }

    private fun String.removeSuffixIfHighSurrogate(): String =
        if (lastOrNull()?.isHighSurrogate() == true) dropLast(1) else this

    suspend fun saveVideo(context: Context, source: File, displayName: String): Uri? {
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, displayName)
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/$FOLDER")
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        return write(context, MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values) { out ->
            val jobContext = currentCoroutineContext()
            source.inputStream().use { input ->
                val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                while (true) {
                    jobContext.ensureActive()
                    val count = input.read(buffer)
                    if (count < 0) break
                    out.write(buffer, 0, count)
                }
            }
        }
    }

    suspend fun savePng(context: Context, bitmap: Bitmap, displayName: String): Uri? {
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, displayName)
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/$FOLDER")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        return write(context, MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) { out ->
            check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) { "PNG encoding failed" }
        }
    }

    private suspend inline fun write(
        context: Context,
        collection: Uri,
        values: ContentValues,
        body: (java.io.OutputStream) -> Unit,
    ): Uri? {
        val resolver = context.contentResolver
        val jobContext = currentCoroutineContext()
        var created: Uri? = null
        var published = false
        try {
            jobContext.ensureActive()
            val uri = resolver.insert(collection, values) ?: return null
            created = uri
            jobContext.ensureActive()
            resolver.openOutputStream(uri)?.use {
                jobContext.ensureActive()
                body(it)
            } ?: error("No output stream")
            jobContext.ensureActive()
            val updated = resolver.update(
                uri,
                ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
                null,
                null,
            )
            check(updated == 1) { "MediaStore did not publish the new item" }
            // A successful update commits the export even if the screen's job was cancelled during it.
            published = true
            return uri
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w("MediaStoreSaver", "Could not save exported media", e)
            return null
        } finally {
            if (!published) created?.let { uri ->
                runCatching { resolver.delete(uri, null, null) }
                    .onFailure { Log.w("MediaStoreSaver", "Could not remove the failed export", it) }
            }
        }
    }
}
