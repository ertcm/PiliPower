package com.example.piliplus

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar

/** Private state, separate from the application's account and backup data. */
internal class PowerAlerts(private val context: Context) {
    companion object {
        @Volatile var foreground = false
        const val JOB = 226581
        private const val FOLLOW = "pilipower_follow_v1"
        private const val RECOMMEND = "pilipower_recommend_v1"
        private const val TAG = "PiliPower.alert"
        private val bv = Regex("BV[a-zA-Z0-9]{10}")
        private val dynamic = Regex("[1-9][0-9]{5,20}")
    }

    private val prefs = context.getSharedPreferences("power.alerts.v1", Context.MODE_PRIVATE)
    private val ledger = AlertLedger(context)
    private val options get() = mapOf("role" to 0,"source" to 0, "recScope" to 0, "followScope" to 0,"ageDays" to 3,"noon" to 11,"evening" to 18)
        .mapValues { prefs.getInt(it.key,it.value) }
    private val nm = context.getSystemService(NotificationManager::class.java)
    private val jobs = context.getSystemService(JobScheduler::class.java)
    private fun active(key: String) = prefs.getBoolean(key, false)
    private val minutes get() = prefs.getInt("minutes", 30)
    private val hours get() = prefs.getInt("hours", 12)
    // Keep the old interval available when switching back to fixed reminders.
    private val daily get() = prefs.getInt("daily", 1)
    val enabled get() = active("follow") || active("recommend")
    val allowed get() = nm.areNotificationsEnabled() &&
        (Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED)

    private fun channels() {
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannels(listOf(
                NotificationChannel(FOLLOW, "关注 UP 更新", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = "关注的 UP 主发布视频或动态时提醒"
                    setShowBadge(true)
                },
                NotificationChannel(RECOMMEND, "推荐视频", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "按设置的频率推荐新视频"
                    setShowBadge(false)
                }
            ))
        }
    }

    private fun open(channel: String): Boolean = Build.VERSION.SDK_INT < 26 ||
        nm.getNotificationChannel(channel)?.importance != NotificationManager.IMPORTANCE_NONE

    fun state(): Map<String, Any> = mapOf(
        "follow" to active("follow"), "recommend" to active("recommend"),
        "minutes" to minutes, "hours" to hours, "daily" to daily, "posts" to active("posts"),
        "allowed" to allowed, "followOpen" to open(FOLLOW), "recommendOpen" to open(RECOMMEND),
        "scheduled" to (jobs.getPendingJob(JOB) != null),
        "summary" to (prefs.getString("summary", "") ?: ""),
        "checkedAt" to prefs.getLong("checkedAt", 0L)
    ) + options + ("cover" to active("cover")) + ledger.state()

    fun work(): Map<String, Any>? {
        if (!enabled) return null
        channels()
        if (!allowed) return null
        val follow = active("follow") && open(FOLLOW)
        val recommend = active("recommend") && open(RECOMMEND)
        if (!follow && !recommend) return null
        return mapOf(
            "follow" to follow, "recommend" to recommend, "hours" to hours, "daily" to daily,
            "posts" to active("posts"), "history" to (prefs.getString("history", "") ?: ""),
            "accountPath" to context.filesDir.resolve("hive/account.hive").absolutePath
        )
    }

    // Skip the headless Flutter engine outside selection windows for users
    // who only want recommendations. Manual checks still report the reason.
    fun shouldCheck(): Boolean {
        if (!enabled || !allowed) return false
        if (active("follow") && open(FOLLOW)) return !foreground
        if (!active("recommend") || !open(RECOMMEND)) return false
        return recDue()
    }

    private fun recDue(): Boolean {
        if (foreground) return false
        val now = System.currentTimeMillis()
        val history = runCatching { org.json.JSONObject(prefs.getString("history",null) ?: "{}") }.getOrNull()
        val last = (history?.optLong("last") ?: 0L) * 1000L
        if (daily == 0) return now - last !in 0L until hours * 3600000L
        val hour = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
        val evening = options.getValue("evening")
        val noon = options.getValue("noon")
        val start = when {
            hour in evening until evening+4 -> evening
            daily == 2 && hour in noon until noon+3 -> noon
            else -> return false
        }
        val slot = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY,start)
            set(Calendar.MINUTE,0)
            set(Calendar.SECOND,0)
            set(Calendar.MILLISECOND,0)
        }
        val sample = (history?.optLong("sampleAt") ?: 0L)*1000L
        if (sample in slot.timeInMillis..now) return false
        if (daily == 1) slot.set(Calendar.HOUR_OF_DAY,0)
        return last !in slot.timeInMillis..now && now - last !in 0L until 14400000L
    }

    /** Some OEMs suppress a cold start even when a persisted job is pending. */
    fun catchUp() {
        if (!enabled || !allowed) return
        // A failed schedule must not prevent a foreground check.
        runCatching { schedule() }
        val age = System.currentTimeMillis() - prefs.getLong("checkedAt", 0L)
        if ((age < 0L || age >= minutes * 60_000L) && active("follow") && active("resetFollow") && open(FOLLOW)) {
            PowerAlertTask.start(context) {}
        }
    }

    fun schedule() {
        val previous = jobs.getPendingJob(JOB)
        if (!enabled) {
            if (previous != null) jobs.cancel(JOB)
            return
        }
        val interval = minutes * 60_000L
        if (previous != null && previous.intervalMillis == interval) return
        val spec = JobInfo.Builder(JOB, ComponentName(context, PowerAlertJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPeriodic(interval)
            .setPersisted(true)
            .build()
        check(jobs.schedule(spec) == JobScheduler.RESULT_SUCCESS)
    }

    private fun removeFollow() {
        for (n in 1..3) nm.cancel(TAG, n)
    }

    fun invalidate() {
        PowerAlertTask.cancel()
        val edit = prefs.edit()
        for (name in listOf("history","summary","checkedAt","entries","later","batch","detail","previewText","previewKey","blocked","disliked","wbi","pending","latestRec")) edit.remove(name)
        edit.apply()
        removeFollow()
        nm.cancel(TAG, 4)
    }

    private fun save(args: Map<*, *>) {
        val follow = args["follow"] == true
        val recommend = args["recommend"] == true
        val posts = args["posts"] == true
        val every = (args["minutes"] as? Int)?.takeIf { it in listOf(15, 30, 60, 120, 360) } ?: 30
        val frequency = (args["hours"] as? Int)?.takeIf { it in listOf(3, 6, 12, 24) } ?: 12
        val limit = (args["daily"] as? Int)?.takeIf { it in 0..2 } ?: daily
        PowerAlertTask.cancel()
        val editor = prefs.edit()
        // Newly enabled subscriptions must not replay a backlog. Keep the
        // independent recommendation cooldown across display changes.
        val followScopeChanged = args["followScope"] != options["followScope"]
        val recScopeChanged = args["recScope"] != options["recScope"]
        if (follow != active("follow") || posts != active("posts") || followScopeChanged)
            editor.putBoolean("resetFollow", true)
        if (!follow || followScopeChanged) removeFollow()
        if (!recommend || recScopeChanged) nm.cancel(TAG, 4)
        if (recScopeChanged || followScopeChanged) editor.remove("summary").remove("checkedAt")
        if (!follow && !recommend) {

            nm.cancel(TAG, 9)
        }
        ledger.update(args)
        for ((name,value) in options) editor.putInt(name,args[name] as? Int ?: value)
        editor.putBoolean("cover",args["cover"] == true)
        if (recScopeChanged || followScopeChanged || args["role"] != options["role"] || args["source"] != options["source"] ||
            args["ageDays"] != options["ageDays"] || !recommend)
            editor.remove("previewText").remove("previewKey").remove("detail")
        editor.putBoolean("follow", follow).putBoolean("recommend", recommend)
            .putBoolean("posts", posts).putInt("minutes", every).putInt("hours", frequency)
            .putInt("daily", limit).apply()
        schedule()
    }

    fun accept(result: Map<*, *>, manual: Boolean) {
        if (!enabled || !allowed) return
        val edit = prefs.edit()
        val rows = (result["notices"] as? List<*>)?.filterIsInstance<Map<*, *>>().orEmpty()
        val updates = rows.filter { it["follow"] == true }.take(3)
        val rec = rows.filter { it["follow"] == false }.take(1)
        val preview = manual || foreground
        val summary = (result["summary"] as? String).orEmpty()
        val detail = listOf(result["sourceInfo"],result["diagnostic"]).filterIsInstance<String>()
            .filter { it.isNotBlank() }.joinToString(" · ")
        if (detail.isNotEmpty() || manual) edit.putString("detail",detail.take(240))
        if (manual || detail.isNotEmpty()) {
            val item = if (manual) rec.firstOrNull() else null
            edit.putString("previewKey",item?.get("key") as? String)
                .putString("previewText",item?.let { it["title"].toString()+" · "+it["text"] })
        }
        (result["wbi"] as? String)?.takeIf { it.isNotEmpty() }?.let { edit.putString("wbi",it) }
        fun checkpoint(field: String, batch: List<Map<*, *>>, id: Int): Boolean {
            val cursor = (result[field] as? String)?.takeIf { it.length <= 65536 } ?: return false
            if (batch.isNotEmpty()) {
                val token = java.util.UUID.randomUUID().toString()
                val first = batch.first()
                val multiple = batch.size > 1
                val title = if (multiple) "关注有 "+batch.size+" 条更新" else first["title"].toString()
                val body = if (multiple) "展开查看各条更新" else first["text"].toString()
                if (batch.any { url(it) == null }) return false
                // Preserve the checkpoint across a process death between notify and commit.
                if (!prefs.edit().putString("pending",cursor).commit()) return false
                val ok = runCatching { send(if (id == 1) FOLLOW else RECOMMEND,id,title,body,url(first),batch,token) }.getOrDefault(false)
                if (!ok) {
                    prefs.edit().remove("pending").commit()
                    return false
                }
                ledger.append(batch,token)
                if (id == 4) edit.putString("latestRec",token)
            }
            prefs.edit().remove("pending").putString("history",cursor).apply()
            return true
        }
        var ok = true
        if (result["followHistory"] != null) {
            // Foreground samples never consume unseen updates. A first baseline is safe.
            if (!preview || updates.isEmpty()) {
                ok = checkpoint("followHistory",updates,1)
                if (ok && result["primed"] == true) edit.remove("resetFollow")
            }
            if (ok && !preview) ok = checkpoint("history",rec,4)
        }
        edit.putString("summary",if (!ok) "通知未送达，下次重试" else (if (preview) "预览 · " else "") + summary.take(160))
            .putLong("checkedAt",System.currentTimeMillis()).apply()
    }

    fun taskArgs(manual: Boolean): Map<String, Any>? {
        prefs.getString("pending",null)?.let {
            prefs.edit().putString("history",it).remove("pending").apply()
        }
        val work = work() ?: return null
        val rec = work["recommend"] == true && (manual || recDue())
        if (!rec && work["follow"] != true) return null
        return work + options + mapOf("recommend" to rec, "preview" to manual,
            "resetFollow" to active("resetFollow"), "cover" to active("cover"),
            "muted" to ledger.muted(),"disliked" to ledger.disliked(),"wbi" to prefs.getString("wbi","").orEmpty())
    }

    private fun url(row: Map<*, *>): String? {
        val key = row["key"] as? String ?: return null
        return when {
            bv.matches(key) -> "https://www.bilibili.com/video/$key"
            row["follow"] == true && dynamic.matches(key) -> "https://t.bilibili.com/$key"
            else -> null
        }
    }

    @Suppress("DEPRECATION")
    private fun send(channel: String, id: Int, title: String, text: String, url: String?,
                     batch: List<Map<*, *>> = emptyList(), token: String = ""): Boolean {
        if (!allowed || !open(channel)) return false
        fun launch(link: String?,index: Int, later: Boolean = false): PendingIntent {
            val target = Intent(context,MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                if (link != null) {
                    action = Intent.ACTION_VIEW
                    data = Uri.parse(link)
                }
                putExtra("alertNonce",token)
                putExtra("alertIndex",index)
                putExtra("watchLater",later)
            }
            return PendingIntent.getActivity(context,token.hashCode()+index,target,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        val tap = if(batch.size > 1) launch(null,-2) else launch(url,0)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, channel)
            else Notification.Builder(context).setPriority(
                if (channel == FOLLOW) Notification.PRIORITY_DEFAULT else Notification.PRIORITY_LOW
            )
        builder.setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(tap)
            .setCategory(if (channel == FOLLOW) Notification.CATEGORY_SOCIAL else Notification.CATEGORY_RECOMMENDATION)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setAutoCancel(true)
            .setOnlyAlertOnce(id == 2 || id == 3)
            .setShowWhen(true)
        if (batch.isNotEmpty()) {
            builder.setDeleteIntent(ledger.action(token,"已划掉"))
            if (batch.size > 1) {
                val style = Notification.InboxStyle()
                batch.forEachIndexed { index,row ->
                    style.addLine(row["author"].toString()+" · "+row["text"])
                    builder.addAction(0,"查看第"+(index+1)+"条",launch(this.url(row),index))
                }
                builder.setStyle(style)
            } else if (channel == RECOMMEND) {
                if (Build.VERSION.SDK_INT >= 26) builder.setTimeoutAfter(43200000L)
                builder.addAction(0,"稍后再看",launch(null,-1,true))
                builder.addAction(0,"不感兴趣",ledger.action(token,"不感兴趣"))
                if ((batch.first()["mid"] as? Number)?.toLong() ?: 0L > 0L)
                    builder.addAction(0,"不再推荐此 UP",ledger.action(token,"不再推荐此 UP"))
                (batch.first()["image"] as? ByteArray)?.let { bytes ->
                    val opts = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    android.graphics.BitmapFactory.decodeByteArray(bytes,0,bytes.size,opts)
                    if (opts.outWidth in 1..1024 && opts.outHeight in 1..1024)
                        builder.setLargeIcon(android.graphics.BitmapFactory.decodeByteArray(bytes,0,bytes.size))
                }
            }
        }
        return try {
            nm.notify(TAG, id, builder.build())
            true
        } catch (_: SecurityException) { false }
    }

    private fun settings(activity: Activity, name: String?) {
        val intent = if (Build.VERSION.SDK_INT >= 26) {
            val channel = when (name) { "follow" -> FOLLOW; "recommend" -> RECOMMEND; else -> null }
            Intent(if (channel != null) Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS
                else Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                if (channel != null) putExtra(Settings.EXTRA_CHANNEL_ID, channel)
            }
        } else null
        try {
            if (intent != null) {
                activity.startActivity(intent)
                return
            }
        } catch (_: Exception) { /* OEM fallback below */ }
        activity.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", context.packageName, null)))
    }

    fun bind(activity: Activity, engine: FlutterEngine): MethodChannel {
        if (enabled) runCatching { schedule() }
        return MethodChannel(engine.dartExecutor.binaryMessenger, "pilipower/alerts").also { bridge ->
            bridge.setMethodCallHandler { call, reply ->
                try {
                    if (call.method != "invalidate") channels()
                    when (call.method) {
                        "state" -> reply.success(state())
                        "save" -> {
                            save(call.arguments as Map<*, *>)
                            reply.success(state())
                        }
                        "invalidate" -> {
                            invalidate()
                            reply.success(null)
                        }
                        "test" -> reply.success(send(
                            if (call.arguments == "recommend") RECOMMEND else FOLLOW, 9,
                            "PiliPower 测试通知", "系统通知已开启，点此返回应用。", null
                        ))
                        "settings" -> {
                            settings(activity, call.arguments as? String)
                            reply.success(null)
                        }
                        "later" -> {
                            val key = prefs.getString("later",null) ?: prefs.getString("batch",null)
                            prefs.edit().remove("batch").apply()
                            prefs.edit().remove("later").apply()
                            reply.success(key)
                        }
                        "check" -> PowerAlertTask.start(context,true) { reply.success(state()) }
                        else -> reply.notImplemented()
                    }
                } catch (_: Exception) {
                    reply.error("alerts", "系统通知操作未完成", null)
                }
            }
        }
    }
}
