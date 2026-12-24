package com.example.nolockqs

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit

/**
 * The history of blocked attempts and the hooks' last status reports. It lives in device-protected
 * storage, so attempts made before the first unlock after a restart are kept as well.
 */
class AttemptLog(context: Context) {

    /**
     * One blocked attempt: when, which protection refused it ([Reports] KIND_ value), and the file
     * name of its intruder photo in [IntruderPhotos], if one was taken.
     */
    data class Attempt(val time: Long, val kind: String, val photo: String? = null)

    /** A process's last status report: when, and one line per protection layer. */
    data class Status(val time: Long, val layers: List<String>)

    private companion object {
        const val FILE = "attempt_log"
        const val KEY_ENTRIES = "entries"
        const val KEY_UNSEEN = "unseen"
        const val KEY_ALERTS = "alerts_enabled"
        const val KEY_STATUS_LAYERS = "status_layers_"
        const val KEY_STATUS_TIME = "status_time_"

        /** The oldest entries are dropped beyond this many. */
        const val MAX_ENTRIES = 500
    }

    val prefs: SharedPreferences =
        context.createDeviceProtectedStorageContext().getSharedPreferences(FILE, Context.MODE_PRIVATE)

    private val photos = IntruderPhotos(context)

    /** All attempts, newest first. */
    fun attempts(): List<Attempt> = entries().asReversed()

    /** All attempts, oldest first, as stored: one `time|kind[|photo]` line each. */
    private fun entries(): List<Attempt> =
        prefs.getString(KEY_ENTRIES, null).orEmpty().lineSequence().mapNotNull { line ->
            val parts = line.split('|')
            val time = parts[0].toLongOrNull() ?: return@mapNotNull null
            Attempt(time, parts.getOrNull(1).orEmpty(), parts.getOrNull(2)?.takeIf(String::isNotBlank))
        }.toList()

    private fun line(attempt: Attempt) =
        listOfNotNull(attempt.time.toString(), attempt.kind, attempt.photo).joinToString("|")

    /** Saves [entries], dropping the oldest beyond [MAX_ENTRIES] together with their photos. */
    private fun save(entries: List<Attempt>, edit: SharedPreferences.Editor.() -> Unit = {}) {
        val dropped = entries.dropLast(MAX_ENTRIES)
        prefs.edit(commit = true) {
            putString(KEY_ENTRIES, entries.takeLast(MAX_ENTRIES).joinToString("\n", transform = ::line))
            edit()
        }
        dropped.mapNotNull(Attempt::photo).forEach(photos::delete)
    }

    /** Records an attempt and returns how many came in since the history was last looked at. */
    @Synchronized
    fun add(attempt: Attempt): Int {
        val unseen = prefs.getInt(KEY_UNSEEN, 0) + 1
        save(entries() + attempt) { putInt(KEY_UNSEEN, unseen) }
        return unseen
    }

    /**
     * Gives the attempt of [time] and [kind] its intruder [photo]. Should that attempt be gone
     * (the history was cleared meanwhile), the photo is deleted rather than kept unlisted.
     */
    @Synchronized
    fun attachPhoto(time: Long, kind: String, photo: String) {
        val entries = entries()
        val index = entries.indexOfLast { it.time == time && it.kind == kind }
        if (index < 0) {
            photos.delete(photo)
            return
        }
        entries[index].photo?.let(photos::delete)
        save(entries.toMutableList().apply { this[index] = this[index].copy(photo = photo) })
    }

    /** Deletes an attempt's photo; the attempt itself stays in the history. */
    @Synchronized
    fun deletePhoto(attempt: Attempt) {
        val photo = attempt.photo ?: return
        save(entries().map { if (it.time == attempt.time && it.photo == photo) it.copy(photo = null) else it })
        photos.delete(photo)
    }

    /** Empties the history, photos included. */
    @Synchronized
    fun clear() {
        prefs.edit(commit = true) {
            remove(KEY_ENTRIES)
            remove(KEY_UNSEEN)
        }
        photos.clear()
    }

    /** The history was looked at: the next alert starts counting again. */
    fun markSeen() = prefs.edit { remove(KEY_UNSEEN) }

    /** Whether a blocked attempt also posts a notification. On unless turned off. */
    var alertsEnabled: Boolean
        get() = prefs.getBoolean(KEY_ALERTS, true)
        set(value) = prefs.edit { putBoolean(KEY_ALERTS, value) }

    fun saveStatus(process: String, status: Status) = prefs.edit {
        putString(KEY_STATUS_LAYERS + process, status.layers.joinToString("\n"))
        putLong(KEY_STATUS_TIME + process, status.time)
    }

    fun status(process: String): Status? {
        val layers = prefs.getString(KEY_STATUS_LAYERS + process, null) ?: return null
        return Status(prefs.getLong(KEY_STATUS_TIME + process, 0L), layers.lines().filter(String::isNotBlank))
    }
}
