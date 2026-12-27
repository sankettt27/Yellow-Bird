package com.yellowbird.yellowbird

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

/**
 * Local SQLite FIFO queue storing deduplicated GPS coordinates captured while
 * offline. Strictly orders replays by capture timestamp (`recorded_at_ms ASC`).
 */
class OfflineGpsQueueHelper(context: Context) :
    SQLiteOpenHelper(context.applicationContext, DB_NAME, null, DB_VERSION) {

    data class QueuedPoint(
        val id: Long,
        val busId: String,
        val recordedAtMs: Long,
        val payloadJson: String,
    )

    companion object {
        private const val DB_NAME = "yellowbird_gps_queue.db"
        private const val DB_VERSION = 2
        private const val TABLE = "gps_queue"
        private const val MAX_ROWS = 5000
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS $TABLE (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                bus_id TEXT NOT NULL,
                recorded_at_ms INTEGER NOT NULL,
                payload_json TEXT NOT NULL,
                UNIQUE(bus_id, recorded_at_ms) ON CONFLICT IGNORE
            )
            """.trimIndent(),
        )
        db.execSQL(
            "CREATE INDEX IF NOT EXISTS idx_gps_queue_bus_ts ON $TABLE(bus_id, recorded_at_ms ASC)",
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        db.execSQL("DROP TABLE IF EXISTS $TABLE")
        onCreate(db)
    }

    @Synchronized
    fun enqueue(busId: String, recordedAtMs: Long, payloadJson: String) {
        val db = writableDatabase
        val values = ContentValues().apply {
            put("bus_id", busId)
            put("recorded_at_ms", recordedAtMs)
            put("payload_json", payloadJson)
        }
        db.insertWithOnConflict(TABLE, null, values, SQLiteDatabase.CONFLICT_IGNORE)
        db.execSQL(
            """
            DELETE FROM $TABLE WHERE id NOT IN (
                SELECT id FROM $TABLE ORDER BY recorded_at_ms DESC, id DESC LIMIT $MAX_ROWS
            )
            """.trimIndent(),
        )
    }

    @Synchronized
    fun peekBatch(limit: Int): List<QueuedPoint> {
        val list = mutableListOf<QueuedPoint>()
        val db = readableDatabase
        db.rawQuery(
            "SELECT id, bus_id, recorded_at_ms, payload_json FROM $TABLE ORDER BY recorded_at_ms ASC, id ASC LIMIT ?",
            arrayOf(limit.toString()),
        ).use { cursor ->
            while (cursor.moveToNext()) {
                list.add(
                    QueuedPoint(
                        id = cursor.getLong(0),
                        busId = cursor.getString(1),
                        recordedAtMs = cursor.getLong(2),
                        payloadJson = cursor.getString(3),
                    ),
                )
            }
        }
        return list
    }

    @Synchronized
    fun deleteBatch(points: List<QueuedPoint>) {
        if (points.isEmpty()) return
        val placeholders = points.joinToString(",") { "?" }
        val args = points.map { it.id.toString() }.toTypedArray()
        writableDatabase.delete(TABLE, "id IN ($placeholders)", args)
    }

    @Synchronized
    fun count(): Int {
        readableDatabase.rawQuery("SELECT COUNT(*) FROM $TABLE", null).use { cursor ->
            if (cursor.moveToFirst()) return cursor.getInt(0)
        }
        return 0
    }

    @Synchronized
    fun clear() {
        writableDatabase.delete(TABLE, null, null)
    }
}
