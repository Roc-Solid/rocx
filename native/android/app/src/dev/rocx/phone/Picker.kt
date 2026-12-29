package dev.rocx.phone

import android.app.Activity
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

/**
 * A file input's picker (D-139): the system's photo picker when the input takes only images or
 * videos (Android 13's `ACTION_PICK_IMAGES`, no permission needed), else its documents
 * (`ACTION_OPEN_DOCUMENT`), filtered by the input's `accept` (types, a kind of type such as images, extensions) and
 * taking several when it has `multiple`. Each file picked is copied into the app's cache
 * (`rocx-picked/<n>/<its name>`), off the main thread, so the host can read it as a file (a form
 * with files, an action's `fileOf`, an `<img src>` of it, an element's phone half), and the input
 * is told: `files` with `[{"name","type","size","path"}]`, or `cancel` when nothing was picked.
 *
 * An input that says `capture` and takes images opens the camera instead, as Chrome's does on Android
 * ([camera]).
 *
 * An app's half opens the same picker with [pick], for a file input that isn't the page's own (a web
 * view's).
 */
object Picker {
    private const val REQUEST = 0x7f0c
    /** What is told how the one open ended: whether it was done, not left, and its answer. */
    private var waiting: ((Boolean, Intent?) -> Unit)? = null
    private var count = 0
    private val copier = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    /** The page's file input `view`: the files picked are copied, and it is told of them. */
    fun open(activity: Activity, view: Long, accept: String, multiple: Boolean): Boolean =
        (captures(view, accept) && camera(activity, view)) ||
            pick(activity, accept, multiple) { uris -> if (uris.isEmpty()) Rocx.event(view, "cancel", "") else copy(activity, view, uris) }

    /** Whether the input asks for a photo to be taken: it has `capture`, and takes images. */
    private fun captures(view: Long, accept: String): Boolean =
        accept.split(',').any { it.trim().lowercase().startsWith("image/") } && Rocx.ask("attr", "$view\ncapture").startsWith("=")

    /**
     * The phone's camera app, for one photo, and whether it opened (a phone with none has the picker).
     * It needs no permission: the camera app takes the photo, and writes it where it is told, a row of
     * the phone's pictures that the app owns. The row is there only until the photo is copied, or the
     * camera left without one, so nothing stays in the person's gallery.
     */
    private fun camera(activity: Activity, view: Long): Boolean {
        val resolver = activity.contentResolver
        val photo = try {
            resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, "photo-${System.currentTimeMillis()}.jpg")
                put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            })
        } catch (failure: Exception) {
            Rocx.say(Log.ERROR, "files: no place for a photo: ${failure.message}")
            null
        } ?: return false
        val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE)
            .putExtra(MediaStore.EXTRA_OUTPUT, photo)
            .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        val opened = start(activity, intent) { taken, _ ->
            if (taken) copy(activity, view, listOf(photo), once = true) else {
                forget(resolver, photo)
                Rocx.event(view, "cancel", "")
            }
        }
        if (!opened) forget(resolver, photo)
        return opened
    }

    /** A photo's row taken off the phone's pictures, its file with it. */
    private fun forget(resolver: ContentResolver, photo: Uri) {
        try {
            resolver.delete(photo, null, null)
        } catch (failure: Exception) {
            Rocx.say(Log.WARN, "files: the camera's photo is still in the gallery: ${failure.message}")
        }
    }

    /**
     * The picker for `accept` (a file input's, its types and extensions with commas between), and
     * whether it opened. `picked` is called once, on the main thread, with the address of each file
     * (`content://…`, which the app may read), or with none when nothing was picked; never when the
     * picker didn't open.
     */
    fun pick(activity: Activity, accept: String, multiple: Boolean, picked: (List<Uri>) -> Unit): Boolean {
        val wanted = accept.split(',').map { it.trim().lowercase() }.filter { it.isNotEmpty() }
        val types = wanted.mapNotNull { each ->
            if (each.startsWith(".")) MimeTypeMap.getSingleton().getMimeTypeFromExtension(each.drop(1)) else each
        }.distinct()
        val media = types.isNotEmpty() && types.all { it.startsWith("image/") || it.startsWith("video/") }
        val intent = if (media && Build.VERSION.SDK_INT >= 33) {
            Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                val images = types.all { it.startsWith("image/") }
                val videos = types.all { it.startsWith("video/") }
                if (images) type = "image/*" else if (videos) type = "video/*"
                if (multiple) putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, MediaStore.getPickImagesMaxLimit())
            }
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = if (types.size == 1) types[0] else "*/*"
                if (types.size > 1) putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
            }
        }
        return start(activity, intent) { done, data ->
            val uris = ArrayList<Uri>()
            data?.clipData?.let { clip -> for (at in 0 until clip.itemCount) uris.add(clip.getItemAt(at).uri) }
            if (uris.isEmpty()) data?.data?.let { uris.add(it) }
            picked(if (done) uris else emptyList())
        }
    }

    /** Opens `intent` for its answer, and whether it opened. */
    internal fun start(activity: Activity, intent: Intent, ended: (Boolean, Intent?) -> Unit): Boolean =
        try {
            activity.startActivityForResult(intent, REQUEST)
            // One opened over another: the first has its answer, that nothing was picked.
            waiting?.invoke(false, null)
            waiting = ended
            true
        } catch (failure: Exception) {
            Rocx.say(Log.ERROR, "files: no screen opened for an answer: ${failure.message}")
            false
        }

    /** The activity's result, given to what opened the picker. Whether it was the picker's. */
    fun result(request: Int, code: Int, data: Intent?): Boolean {
        if (request != REQUEST) return false
        val ended = waiting
        waiting = null
        ended?.invoke(code == Activity.RESULT_OK, data)
        return true
    }

    /** The files at `uris` copied into the app's cache, then the input `view` told; `once`: the originals are the app's own, and go. */
    private fun copy(activity: Activity, view: Long, uris: List<Uri>, once: Boolean = false) {
        val resolver = activity.contentResolver
        val dir = File(activity.cacheDir, "rocx-picked/${++count}")
        copier.execute {
            val files = JSONArray()
            for (uri in uris) {
                try {
                    var name = "file"
                    var size = -1L
                    resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            cursor.getString(0)?.let { name = it }
                            if (!cursor.isNull(1)) size = cursor.getLong(1)
                        }
                    }
                    val kind = resolver.getType(uri) ?: MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase()) ?: ""
                    dir.mkdirs()
                    val file = File(dir, name.replace('/', '_'))
                    resolver.openInputStream(uri)?.use { input -> file.outputStream().use { output -> input.copyTo(output) } }
                    files.put(JSONObject().put("name", name).put("type", kind).put("size", if (size >= 0) size else file.length()).put("path", file.path))
                } catch (failure: Exception) {
                    Rocx.say(Log.ERROR, "files: $uri couldn't be read: ${failure.message}")
                }
                if (once) forget(resolver, uri)
            }
            main.post { Rocx.event(view, "files", files.toString()) }
        }
    }
}
