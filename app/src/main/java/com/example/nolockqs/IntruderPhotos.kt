package com.example.nolockqs

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * The intruder photos ([FeatureSettings.INTRUDER_PHOTO]), one JPEG per failed unlock, named after
 * the moment it happened, such as `intruder_2026-12-23_09-51-07.jpg`. They live in the app's
 * device-protected storage next to [AttemptLog], so photos taken before the first unlock after a
 * restart are kept too. They never leave the app unless the user saves one to the gallery.
 */
class IntruderPhotos(context: Context) {

    private companion object {
        const val DIRECTORY = "intruder_photos"
        const val PREFIX = "intruder_"
        const val SUFFIX = ".jpg"
        const val GALLERY_FOLDER = "NoLockQS"
    }

    private val appContext = context.applicationContext ?: context
    private val directory = File(context.createDeviceProtectedStorageContext().filesDir, DIRECTORY)

    /** Saves [jpeg], taken at [time], and returns its file name. */
    fun save(time: Long, jpeg: ByteArray): String {
        directory.mkdirs()
        val stamp = SimpleDateFormat("yyyy-MM-dd_HH-mm-ss", Locale.US).format(Date(time))
        var name = "$PREFIX$stamp$SUFFIX"
        var n = 2
        while (File(directory, name).exists()) name = "$PREFIX${stamp}_${n++}$SUFFIX"
        val file = File(directory, name)
        val partial = File(directory, "$name.part")
        partial.writeBytes(jpeg)
        if (!partial.renameTo(file)) {
            partial.delete()
            error("could not save $name")
        }
        return name
    }

    /** The photo's file, if it is still there. Names come from [save] only, never a path. */
    fun file(name: String): File? = File(directory, File(name).name).takeIf(File::isFile)

    fun delete(name: String) {
        file(name)?.delete()
    }

    fun clear() {
        directory.listFiles()?.forEach(File::delete)
    }

    /** The photo upright, scaled down to about [maxSide] pixels on its longer side. */
    fun load(name: String, maxSide: Int): Bitmap? {
        val file = file(name) ?: return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxSide) sample *= 2
        val bitmap = BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        return PhotoOrientation.rotate(bitmap, PhotoOrientation.degrees(file))
    }

    /** Copies the photo to the phone's gallery, under Pictures/NoLockQS. Returns whether it worked. */
    fun saveToGallery(name: String): Boolean = runCatching {
        val file = file(name) ?: return false
        val resolver = appContext.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, file.name)
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/$GALLERY_FOLDER")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
            ?: return false
        try {
            resolver.openOutputStream(uri)!!.use { out -> file.inputStream().use { it.copyTo(out) } }
            resolver.update(uri, ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
        } catch (t: Throwable) {
            resolver.delete(uri, null, null)
            throw t
        }
        true
    }.getOrDefault(false)
}
