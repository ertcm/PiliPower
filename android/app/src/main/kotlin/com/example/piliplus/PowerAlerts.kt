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

/** Private state, separate from the application's account and backup data. */
internal class PowerAlerts(private val context: Context) {
    companion object {
        const val JOB = 226581
        private const val FOLLOW = "pilipower_follow_v1"
        private const val RECOMMEND = "pilipower_recommend_v1"
        private const val TAG = "PiliPower.alert"
        private val bv = Regex("BV[a-zA-Z0-9]{10}")
        private val dynamic = Regex("[1-9][0-9]{5,20}")
    }

    private val prefs = context.getSharedPreferences("power.alerts.v1", Context.MODE_PRIVATE)
    private val nm = context.getSystemService(NotificationManager::class.java)
    private val jobs = context.getSystemService(JobScheduler::class.java)
    private fun active(key: String) = prefs.getBoolean(key, false)
    private val minutes get() = prefs.getInt("minutes", 30)
    private val hours get() = prefs.getInt("hours", 12)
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
        "minutes" to minutes, "hours" to hours, "posts" to active("posts"),
        "allowed" to allowed, "followOpen" to open(FOLLOW), "recommendOpen" to open(RECOMMEND),
        "scheduled" to (jobs.getPendingJob(JOB) != null),
        "summary" to (prefs.getString("summary", "") ?: ""),
        "checkedAt" to prefs.getLong("checkedAt", 0L)
    )

    fun work(): Map<String, Any>? {
        if (!enabled) return null
        channels()
        if (!allowed) return null
        val follow = active("follow") && open(FOLLOW)
        val recommend = active("recommend") && open(RECOMMEND)
        if (!follow && !recommend) return null
        return mapOf(
            "follow" to follow, "recommend" to recommend, "hours" to hours,
            "posts" to active("posts"), "history" to (prefs.getString("history", "") ?: ""),
            "accountPath" to context.filesDir.resolve("hive/account.hive").absolutePath
        )
    }

    /** Some OEMs suppress a cold start even when a persisted job is pending. */
    fun catchUp() {
        if (!enabled || !allowed) return
        // A failed schedule must not prevent a foreground check.
        runCatching { schedule() }
        val age = System.currentTimeMillis() - prefs.getLong("checkedAt", 0L)
        if (age < 0L || age >= minutes * 60_000L) {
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
        prefs.edit().remove("history").remove("summary").remove("checkedAt").apply()
        removeFollow()
        nm.cancel(TAG, 4)
    }

    private fun save(args: Map<*, *>) {
        val follow = args["follow"] == true
        val recommend = args["recommend"] == true
        val posts = args["posts"] == true
        val every = (args["minutes"] as? Int)?.takeIf { it in listOf(15, 30, 60, 120, 360) } ?: 30
        val frequency = (args["hours"] as? Int)?.takeIf { it in listOf(3, 6, 12, 24) } ?: 12
        PowerAlertTask.cancel()
        val editor = prefs.edit()
        // Newly enabled subscriptions must not replay a backlog. Keep the
        // independent recommendation cooldown across display changes.
        if (follow != active("follow") || posts != active("posts")) editor.putBoolean("resetFollow", true)
        if (!follow) removeFollow()
        if (!recommend) nm.cancel(TAG, 4)
        if (!follow && !recommend) {
            editor.clear()
            nm.cancel(TAG, 9)
        }
        editor.putBoolean("follow", follow).putBoolean("recommend", recommend)
            .putBoolean("posts", posts).putInt("minutes", every).putInt("hours", frequency).apply()
        schedule()
    }

    fun accept(result: Map<*, *>) {
        if (!enabled || !allowed) return
        val editor = prefs.edit()
        val notices = result["notices"] as? List<*> ?: emptyList<Any>()
        var updateIndex = 0
        var posted = true
        for (item in notices.take(4)) {
            val row = item as? Map<*, *> ?: continue
            val update = row["follow"] == true
            val valid = if (update) active("follow") && ++updateIndex <= 3 else active("recommend")
            if (!valid) continue
            val key = row["key"] as? String ?: continue
            val url = when {
                bv.matches(key) -> "https://www.bilibili.com/video/$key"
                update && dynamic.matches(key) -> "https://t.bilibili.com/$key"
                else -> continue
            }
            val title = row["title"] as? String ?: continue
            val text = row["text"] as? String ?: continue
            if (!send(if (update) FOLLOW else RECOMMEND, if (update) updateIndex else 4, title, text, url)) {
                posted = false
            }
        }
        val history = result["history"] as? String
        if (posted && history != null && history.length <= 16000) {
            editor.putString("history", history)
            if (result["primed"] == true) editor.remove("resetFollow")
        }
        val summary = if (posted) result["summary"] as? String else "系统已关闭此类通知"
        editor.putString("summary", summary?.take(140) ?: "检查未完成")
            .putLong("checkedAt", System.currentTimeMillis()).apply()
    }

    fun taskArgs(): Map<String, Any>? =
        work()?.plus("resetFollow" to active("resetFollow"))

    @Suppress("DEPRECATION")
    private fun send(channel: String, id: Int, title: String, text: String, url: String?): Boolean {
        if (!allowed || !open(channel)) return false
        val target = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (url != null) {
                action = Intent.ACTION_VIEW
                data = Uri.parse(url)
            }
        }
        val tap = PendingIntent.getActivity(context, JOB + id, target,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, channel)
            else Notification.Builder(context).setPriority(
                if (channel == FOLLOW) Notification.PRIORITY_DEFAULT else Notification.PRIORITY_LOW
            )
        val alert = builder.setSmallIcon(R.drawable.ic_notification_icon)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(tap)
            .setCategory(if (channel == FOLLOW) Notification.CATEGORY_SOCIAL else Notification.CATEGORY_RECOMMENDATION)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setAutoCancel(true)
            .setOnlyAlertOnce(id == 2 || id == 3)
            .setShowWhen(true)
            .build()
        return try {
            nm.notify(TAG, id, alert)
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
                            if (enabled) invalidate()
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
                        "check" -> PowerAlertTask.start(context) { reply.success(state()) }
                        else -> reply.notImplemented()
                    }
                } catch (_: Exception) {
                    reply.error("alerts", "系统通知操作未完成", null)
                }
            }
        }
    }
}
