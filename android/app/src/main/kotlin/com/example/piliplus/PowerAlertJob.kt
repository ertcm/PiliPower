package com.example.piliplus

import android.app.job.JobParameters
import android.app.job.JobService
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.UserManager
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/** Runs when Android grants a network window. No wake lock, alarm or permanent service. */
class PowerAlertJob : JobService() {
    private var current: JobParameters? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (!getSystemService(UserManager::class.java).isUserUnlocked) return false
        if (!PowerAlerts(applicationContext).shouldCheck()) return false
        current = params
        PowerAlertTask.start(applicationContext) {
            if (current === params) {
                current = null
                jobFinished(params, false)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        if (current === params) {
            current = null
            PowerAlertTask.cancel()
        }
        return false
    }
}

/** Coalesces a manual check and a scheduled check. Each run owns its engine. */
internal class PowerAlertTask private constructor(private val app: Context, private val manual: Boolean) {
    companion object {
        private val handler = Handler(Looper.getMainLooper())
        private var active: PowerAlertTask? = null

        fun start(context: Context, manual: Boolean = false, done: () -> Unit) {
            val prior = active
            if (prior != null) {
                if (manual && !prior.manual) prior.callbacks.add { start(context,true,done) } else prior.callbacks.add(done)
                return
            }
            val task = PowerAlertTask(context.applicationContext,manual)
            active = task
            task.callbacks.add(done)
            handler.post { task.begin() }
        }

        fun cancel() { active?.finish(null) }
    }

    private val alerts = PowerAlerts(app)
    private val callbacks = mutableListOf<() -> Unit>()
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private val timeout = Runnable { finish(mapOf("summary" to "检查超时，将在下个周期重试")) }

    private fun begin() {
        if (active !== this) return
        try {
            val args = alerts.taskArgs(manual) ?: return finish(null)
            handler.postDelayed(timeout, 35_000)
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(app)
            loader.ensureInitializationCompleteAsync(app, null, handler) {
                if (active !== this) return@ensureInitializationCompleteAsync
                try {
                    // The entry point only uses dart:io and an in-memory Hive
                    // snapshot. Do not register media plugins or attach an Activity.
                    val runner = FlutterEngine(app, null, false)
                    engine = runner
                    channel = MethodChannel(runner.dartExecutor.binaryMessenger, "pilipower/alerts/task").also {
                        it.setMethodCallHandler { call, result ->
                            if (active !== this) {
                                result.success(null)
                            } else when (call.method) {
                                "start" -> result.success(args)
                                "finish" -> {
                                    result.success(null)
                                    handler.post { finish(call.arguments as? Map<*, *>) }
                                }
                                else -> result.notImplemented()
                            }
                        }
                    }
                    runner.dartExecutor.executeDartEntrypoint(
                        DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "powerPollMain")
                    )
                } catch (_: Exception) { finish(mapOf("summary" to "后台检查启动失败")) }
            }
        } catch (_: Exception) { finish(mapOf("summary" to "系统暂时无法启动检查")) }
    }

    private fun finish(value: Map<*, *>?) {
        if (active !== this) return
        active = null
        handler.removeCallbacks(timeout)
        try {
            if (value != null) alerts.accept(value,manual)
        } catch (_: Exception) { /* A later periodic check will retry. */ }
        finally {
            channel?.setMethodCallHandler(null)
            channel = null
            runCatching { engine?.destroy() }
            engine = null
            for (callback in callbacks) runCatching { callback() }
            callbacks.clear()
        }
    }
}
