package com.example.nolockqs

import android.graphics.Bitmap
import android.graphics.Matrix
import android.media.ExifInterface
import java.io.ByteArrayInputStream
import java.io.File

/** Reads a JPEG's EXIF orientation and turns a decoded bitmap upright by it. */
object PhotoOrientation {

    fun degrees(jpeg: ByteArray): Int = runCatching { degrees(ExifInterface(ByteArrayInputStream(jpeg))) }.getOrDefault(0)

    fun degrees(file: File): Int = runCatching { degrees(ExifInterface(file)) }.getOrDefault(0)

    private fun degrees(exif: ExifInterface): Int = when (exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
        ExifInterface.ORIENTATION_ROTATE_90, ExifInterface.ORIENTATION_TRANSPOSE -> 90
        ExifInterface.ORIENTATION_ROTATE_180, ExifInterface.ORIENTATION_FLIP_VERTICAL -> 180
        ExifInterface.ORIENTATION_ROTATE_270, ExifInterface.ORIENTATION_TRANSVERSE -> 270
        else -> 0
    }

    /** [bitmap] turned by [degrees]; the same bitmap when there is nothing to turn. */
    fun rotate(bitmap: Bitmap, degrees: Int): Bitmap {
        if (degrees % 360 == 0) return bitmap
        val turned = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, Matrix().apply { postRotate(degrees.toFloat()) }, true)
        if (turned !== bitmap) bitmap.recycle()
        return turned
    }
}
