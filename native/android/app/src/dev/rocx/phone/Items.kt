package dev.rocx.phone

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/**
 * packages/device's lists (`Storage.list`, D-271): the answers to `storage.list.*`, kept in the
 * SQLite Android has, in the app's `rocx.storage.db`. One table holds every list, a row an item, its
 * value the JSON the app wrote, so there is no SQL to write for an app and nothing to migrate. iOS
 * keeps the same table (native/core/src/items.rs).
 */
class Items private constructor(context: Context) : SQLiteOpenHelper(context, "rocx.storage.db", null, 1) {
    override fun onCreate(db: SQLiteDatabase) {
        // `at` is an item's place in its list, 1 for the first put: kept when the item is put again.
        db.execSQL("CREATE TABLE items (list TEXT NOT NULL, id TEXT NOT NULL, at INTEGER NOT NULL, value TEXT NOT NULL, PRIMARY KEY (list, id)) WITHOUT ROWID")
        db.execSQL("CREATE INDEX items_at ON items (list, at)")
    }

    override fun onUpgrade(db: SQLiteDatabase, from: Int, to: Int) {}

    private fun put(list: String, id: String, value: String) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            // Not an upsert: Android 10's SQLite (3.22) has none.
            val changed = db.compileStatement("UPDATE items SET value = ? WHERE list = ? AND id = ?").use {
                it.bindString(1, value)
                it.bindString(2, list)
                it.bindString(3, id)
                it.executeUpdateDelete()
            }
            if (changed == 0) {
                db.execSQL(
                    "INSERT INTO items (list, id, at, value) VALUES (?1, ?2, (SELECT COALESCE(MAX(at), 0) + 1 FROM items WHERE list = ?1), ?3)",
                    arrayOf(list, id, value),
                )
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    private fun get(list: String, id: String): String =
        readableDatabase.rawQuery("SELECT value FROM items WHERE list = ? AND id = ?", arrayOf(list, id)).use {
            if (it.moveToFirst()) it.getString(0) else ""
        }

    private fun count(list: String): Long =
        readableDatabase.rawQuery("SELECT COUNT(*) FROM items WHERE list = ?", arrayOf(list)).use {
            it.moveToFirst()
            it.getLong(0)
        }

    /** `[{ id, at, value }]`, the last put first: `limit` at most, before the place `before` (0: from the newest). */
    private fun latest(list: String, limit: Long, before: Long): JSONArray {
        val found = JSONArray()
        val from = if (before == 0L) Long.MAX_VALUE else before
        // The numbers are written in: rawQuery binds text alone, which SQLite puts after every number.
        readableDatabase.rawQuery("SELECT id, at, value FROM items WHERE list = ? AND at < $from ORDER BY at DESC LIMIT $limit", arrayOf(list)).use {
            while (it.moveToNext()) {
                found.put(JSONObject().put("id", it.getString(0)).put("at", it.getLong(1)).put("value", it.getString(2)))
            }
        }
        return found
    }

    companion object {
        @Volatile private var open: Items? = null

        private fun of(context: Context): Items =
            open ?: synchronized(this) { open ?: Items(context.applicationContext).also { open = it } }

        /** The answer to `name`, as JSON; null for another name, and, logged, when SQLite failed (unanswered). */
        fun answer(context: Context, name: String, arg: JSONObject): String? {
            val list = arg.optString("list")
            val id = arg.optString("id")
            return try {
                when (name) {
                    "storage.list.put" -> {
                        of(context).put(list, id, arg.optString("value"))
                        "true"
                    }
                    "storage.list.remove" -> {
                        of(context).writableDatabase.delete("items", "list = ? AND id = ?", arrayOf(list, id))
                        "true"
                    }
                    "storage.list.get" -> JSONObject.quote(of(context).get(list, id))
                    "storage.list.count" -> of(context).count(list).toString()
                    "storage.list.latest" -> of(context).latest(list, arg.optLong("limit"), arg.optLong("before")).toString()
                    else -> null
                }
            } catch (failure: Exception) {
                Rocx.say(Log.ERROR, "$name $list: ${failure.message}")
                null
            }
        }
    }
}
