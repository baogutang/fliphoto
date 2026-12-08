package app.fliphoto.export

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import java.io.File

/**
 * Saves what the app makes (the yearbook film and poster) into the shared albums. Each file is
 * inserted as pending, written, then published; if writing fails, the half-written entry this call
 * just inserted is removed again. Nothing else in the app deletes through the resolver.
 */
object MediaStoreSaver {

    /** Album the app saves into (Pictures/FliPhoto, Movies/FliPhoto). */
    const val FOLDER = "FliPhoto"

    fun saveVideo(context: Context, source: File, displayName: String): Uri? {
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, displayName)
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/$FOLDER")
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        return write(context, MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values) { out ->
            source.inputStream().use { input -> input.copyTo(out) }
        }
    }

    fun savePng(context: Context, bitmap: Bitmap, displayName: String): Uri? {
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, displayName)
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/$FOLDER")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        return write(context, MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) { out ->
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
        }
    }

    private inline fun write(
        context: Context,
        collection: Uri,
        values: ContentValues,
        body: (java.io.OutputStream) -> Unit,
    ): Uri? {
        val resolver = context.contentResolver
        val uri = resolver.insert(collection, values) ?: return null
        val ok = runCatching {
            resolver.openOutputStream(uri)?.use(body) ?: error("no output stream")
            resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
        }.isSuccess
        if (!ok) {
            // Only the entry inserted above, never a user's photo.
            runCatching { resolver.delete(uri, null, null) }
            return null
        }
        return uri
    }
}
