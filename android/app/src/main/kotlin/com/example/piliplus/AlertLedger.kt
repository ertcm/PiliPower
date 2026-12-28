package com.example.piliplus

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import org.json.JSONArray
import org.json.JSONObject

class PowerAlertAction : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        AlertLedger(context).record(intent)
    }
}

internal class AlertLedger(private val context: Context) {
    private val prefs = context.getSharedPreferences("power.alerts.v1", Context.MODE_PRIVATE)
    private fun entries(): List<JSONObject> {
        val data = JSONArray(prefs.getString("entries", "[]"))
        return List(data.length()) { data.getJSONObject(it) }
    }
    private fun blocked() = JSONObject(prefs.getString("blocked", null) ?: "{}")
    fun muted() = blocked().keys().asSequence().toList()
    fun disliked() = JSONArray(prefs.getString("disliked", "[]")).let { list ->
        List(list.length()) { list.getString(it) }
    }
    fun state(): Map<String, Any> {
        val block = blocked()
        val events = entries()
        fun count(action: String) = events.filter { it.optString("action") == action }
            .distinctBy { it.optString("token") }.size
        return mapOf(
            "clickCount" to count("已点击"),
            "dismissCount" to count("已划掉"),
            "entries" to events.map { row ->
                listOf("title","text","key","author","action","time","type").associateWith { row.optString(it) }
            },
            "blocked" to block.keys().asSequence().associateWith { block.getString(it) },
            "ignored" to disliked().size,
            "detail" to prefs.getString("detail","").orEmpty(),
            "previewText" to prefs.getString("previewText","").orEmpty(),
            "previewKey" to prefs.getString("previewKey","").orEmpty()
        )
    }
    fun update(args: Map<*, *>) {
        val editor = prefs.edit()
        (args["unmute"] as? String)?.let {
            val block = blocked()
            block.remove(it)
            editor.putString("blocked", block.toString())
        }
        if (args["forget"] == true) editor.remove("disliked")
        editor.apply()
    }
    fun append(rows: List<Map<*, *>>, token: String) {
        val events = rows.mapIndexed { index, row ->
            JSONObject().apply {
                for (key in listOf("title","text","key","author","mid")) put(key,row[key])
                put("time",System.currentTimeMillis())
                put("action","已推送")
                put("type",if (row["follow"] == true) "关注" else "推荐")
                put("token",token)
                put("index",index)
            }
        }
        prefs.edit().putString("entries",JSONArray((events + entries()).take(50)).toString()).apply()
    }

    fun action(token: String, label: String): PendingIntent {
        val intent = Intent(context,PowerAlertAction::class.java).setAction(label)
            .putExtra("alertNonce",token)
        return PendingIntent.getBroadcast(context,token.hashCode(),intent,PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
    fun record(intent: Intent?) {
        val token = intent?.getStringExtra("alertNonce") ?: return
        intent.removeExtra("alertNonce")
        val rows = entries()
        val index = intent.getIntExtra("alertIndex",-1)
        val matches = rows.filter { it.optString("token") == token && (index < 0 || it.optInt("index") == index) }
        val row = matches.firstOrNull() ?: return
        val editor = prefs.edit()
        val label = if (intent.component?.className == PowerAlertAction::class.java.name) intent.action else if (intent.getBooleanExtra("watchLater",false)) "点选稍后再看" else "已点击"
        if (index == -2 && label == "已点击") {
            editor.remove("later").putString("batch",matches.joinToString(",") { it.optString("key") })
        }
        when (label) {
            "不感兴趣" -> editor.putString("disliked",JSONArray((listOf(row.getString("key"))+disliked()).distinct().take(256)).toString())
            "不再推荐此 UP" -> {
                val mid = row.optString("mid")
                if (mid.isEmpty() || mid == "0") return
                editor.putString("blocked",blocked().put(mid,row.optString("author")).toString())
            }
            "点选稍后再看" -> editor.remove("batch").putString("later",row.optString("key"))
            "已划掉","已点击" -> Unit
            else -> return
        }
        for (event in matches) event.put("action",label)
        editor.putString("entries",JSONArray(rows).toString()).apply()
        if (label == "不感兴趣" || label == "不再推荐此 UP" || label == "点选稍后再看") {
            if (prefs.getString("latestRec","") == token)
                context.getSystemService(NotificationManager::class.java).cancel("PiliPower.alert",4)
        }
    }
}
