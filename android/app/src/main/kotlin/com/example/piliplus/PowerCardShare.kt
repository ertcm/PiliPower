package com.example.piliplus

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.service.chooser.ChooserResult
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.util.UUID
import java.util.concurrent.Executors

/** Only temporary, read-only card images are exposed by this provider. */
class CardImageProvider : FileProvider() {
    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r" || !CardImages.live(requireNotNull(context), uri)) {
            throw FileNotFoundException("Card unavailable")
        }
        return super.openFile(uri, mode) ?: throw FileNotFoundException("Card unavailable")
    }
}

private object CardImages {
    private const val LIFETIME_MS = 10 * 60_000L
    private val namePattern = Regex("""PiliPower_[a-f0-9]{32}\.png""")
    private fun dir(context: Context) = File(context.cacheDir, "pilipower_cards")
    private fun authority(context: Context) = context.packageName + ".cards"
    private fun valid(file: File) =
        file.isFile && System.currentTimeMillis() - file.lastModified() in 0L until LIFETIME_MS

    val main = Handler(Looper.getMainLooper())
    val io = Executors.newSingleThreadExecutor { Thread(it, "PiliPower-cards") }

    fun live(context: Context, uri: Uri): Boolean {
        val parts = uri.pathSegments
        if (uri.scheme != "content" || uri.authority != authority(context) ||
            parts.size != 2 || parts[0] != "cards" || !namePattern.matches(parts[1])) return false
        return valid(File(dir(context), parts[1]))
    }

    // The provider also enforces the deadline if the sending process dies
    // before its cleanup callback runs.
    fun prune(context: Context) {
        dir(context).listFiles()?.forEach { file ->
            if (namePattern.matches(file.name) && !valid(file)) {
                runCatching {
                    val uri = FileProvider.getUriForFile(context, authority(context), file)
                    context.revokeUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                file.delete()
            }
        }
    }

    fun prepare(context: Context, bytes: ByteArray): Uri {
        val folder = dir(context)
        check(folder.isDirectory || folder.mkdirs())
        val file = File(folder, "PiliPower_" + UUID.randomUUID().toString().replace("-", "") + ".png")
        try {
            file.writeBytes(bytes)
            check(bytes.isNotEmpty() && file.length() == bytes.size.toLong())
            val uri = FileProvider.getUriForFile(context, authority(context), file)
            main.postDelayed({ io.execute { prune(context) } }, LIFETIME_MS + 1000L)
            return uri
        } catch (e: Exception) {
            file.delete()
            throw e
        }
    }
}

/**
 * A receiving app may close its entry Activity before another screen or
 * worker reads the stream. Extend access for the selected package only.
 * The callback is explicit, non-exported and one-shot, with the URI fixed
 * before sending the PendingIntent to Android's chooser.
 */
class CardShareChosen : BroadcastReceiver() {
    @Suppress("DEPRECATION")
    override fun onReceive(context: Context, intent: Intent) {
        val uri = intent.data ?: return
        val target = runCatching {
            intent.getParcelableExtra<ComponentName>(Intent.EXTRA_CHOSEN_COMPONENT)
        }.getOrNull() ?: if (Build.VERSION.SDK_INT >= 35) {
            runCatching {
                intent.getParcelableExtra(Intent.EXTRA_CHOOSER_RESULT, ChooserResult::class.java)
                    ?.selectedComponent
            }.getOrNull()
        } else null
        if (target == null || !CardImages.live(context, uri)) return
        // The standard Intent grant remains usable if this optional extension fails.
        runCatching {
            context.applicationContext.grantUriPermission(
                target.packageName, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        }
    }
}

class PowerCardShare(private val activity: Activity, engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "pilipower/cards")
    private val app = activity.applicationContext
    private var busy = false
    private var closed = false

    init {
        CardImages.io.execute { CardImages.prune(app) }
        channel.setMethodCallHandler { call, result ->
            val temporary = call.method == "sharePng"
            if (!temporary && call.method != "shareAlbum") {
                result.notImplemented()
            } else if (busy) {
                result.error("busy", null, null)
            } else {
                busy = true
                CardImages.io.execute {
                    val uri = runCatching {
                        if (temporary) CardImages.prepare(app, call.arguments as ByteArray)
                        else albumUri(call.arguments as String)
                    }.getOrNull()
                    CardImages.main.post {
                        busy = false
                        when {
                            closed || activity.isFinishing || activity.isDestroyed ->
                                result.error("closed", null, null)
                            uri == null -> result.error("image", null, null)
                            else -> try {
                                launch(uri, temporary)
                                result.success(null)
                            } catch (_: Exception) {
                                result.error("chooser", null, null)
                            }
                        }
                    }
                }
            }
        }
    }

    // Only accept the URI returned by our gallery save, never a raw file path.
    private fun albumUri(value: String): Uri {
        val uri = Uri.parse(value)
        require(uri.scheme == "content" && uri.authority == "media" &&
            uri.path?.matches(Regex("""/external(?:_primary)?/images/media/\d+""")) == true)
        val resolver = app.contentResolver
        require(resolver.getType(uri) == "image/png")
        resolver.openFileDescriptor(uri, "r")?.use { check(it.statSize > 0L) }
            ?: throw FileNotFoundException()
        return uri
    }

    private fun launch(uri: Uri, temporary: Boolean) {
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "image/png"
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData("PiliPower", arrayOf("image/png"), ClipData.Item(uri))
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = if (temporary) {
            val flags = PendingIntent.FLAG_ONE_SHOT or
                (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
            val callback = PendingIntent.getBroadcast(
                app, 0, Intent(app, CardShareChosen::class.java).setData(uri), flags,
            )
            Intent.createChooser(send, null, callback.intentSender)
        } else {
            Intent.createChooser(send, null)
        }
        activity.startActivity(chooser)
    }

    fun close() {
        closed = true
        channel.setMethodCallHandler(null)
    }
}
