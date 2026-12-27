package dev.rocx.phone

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.util.Log
import java.io.File
import java.io.IOException

/**
 * The app's updates over the air (D-268), as this phone has them: the native host (native/core's
 * updates.rs) looks for them, checks them and says which to start; here it is started, from the APK
 * or from the app's files, and the process is, again. An app built without `--updates` has none.
 */
object Updates {
    /** Whether the app was built to take updates (the manifest's `rocx.updates`). */
    private var on = false
    /** The order the app's pages apply their stylesheets in (D-281), beside the tables. */
    private const val ORDER = "sheets.txt"

    /** The app started, the newest there is: "" once it runs, else why not. */
    fun start(activity: Activity, meta: Bundle?, origin: String, path: String): String {
        // What the app was installed as, for `Updates.version!` (D-272).
        Rocx.ask("version", activity.packageManager.getPackageInfo(activity.packageName, 0).versionName.orEmpty())
        val given = meta?.getString("rocx.updates").orEmpty()
        on = given.isNotEmpty()
        // The address, the key, the host and the installed app's number, a line each in the host's
        // order; a path is the app's own server's.
        var folder = if (!on) "" else {
            val (address, key, host, number) = given.split(' ')
            val at = if (address.startsWith("/")) origin.trimEnd('/') + address else address
            Rocx.ask("updates", listOf(at, key, activity.packageName, host, number).joinToString("\n"))
        }
        while (folder.isNotEmpty()) {
            val said = try {
                val files = File(folder).listFiles().orEmpty()
                File(folder, ORDER).let { if (it.exists()) Rocx.ask("sheets", it.readText()) }
                for (file in files) if (file.name.endsWith(".rcss")) Rocx.sheet(file.name.removeSuffix(".rcss"), file.readBytes())
                Rocx.start(File(folder, "app.wasm").readBytes(), origin, path)
            } catch (failure: IOException) {
                failure.toString()
            }
            if (said.isEmpty()) {
                Rocx.ask("updates-started", "")
                return ""
            }
            // The one before it, else the app as installed.
            folder = Rocx.ask("updates-failed", said)
        }
        val assets = activity.assets
        // The app's stylesheets compiled at build time (D-156): read, not fetched and parsed.
        for (name in assets.list("rocx").orEmpty()) {
            if (name == ORDER) Rocx.ask("sheets", assets.open("rocx/$name").use { it.readBytes().decodeToString() })
            if (name.endsWith(".rcss")) Rocx.sheet(name.removeSuffix(".rcss"), assets.open("rocx/$name").use { it.readBytes() })
        }
        val module = try {
            assets.open("rocx/app.wasm").use { it.readBytes() }
        } catch (_: IOException) {
            null
        }
        val said = Rocx.start(module, origin, path)
        if (said.isEmpty() && on) Rocx.ask("updates-started", "")
        return said
    }

    fun shown() {
        if (on) Rocx.ask("updates-shown", "")
    }

    fun left() {
        if (on) Rocx.ask("updates-left", "")
    }

    /** The app was closed: its process ends when an update waits, so that opening it starts that. */
    fun closed() {
        if (on && Rocx.ask("updates-ready", "") == "1") Runtime.getRuntime().exit(0)
    }

    /** The app ended and opened again (`Updates.restart!`), at its first page: the update that waits starts. */
    fun restart(activity: Activity): Boolean {
        val intent = activity.packageManager.getLaunchIntentForPackage(activity.packageName)?.component ?: return false
        Log.i("rocx", "restarting")
        activity.startActivity(Intent.makeRestartActivityTask(intent))
        Runtime.getRuntime().exit(0)
        return true
    }
}
