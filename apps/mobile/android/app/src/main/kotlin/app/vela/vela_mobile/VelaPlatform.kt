package app.vela.vela_mobile

import android.Manifest
import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.lang.ref.WeakReference
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Process-wide glue between the Flutter engine and Android.
 *
 * The engine is cached (not owned by the activity), so when the background
 * connection service keeps the process alive, Dart keeps its realtime socket
 * open after the activity is closed and notifications still arrive.
 */
object VelaPlatform {
    const val ENGINE_ID = "vela_main"
    const val CHANNEL_MESSAGES = "vela_messages"
    const val CHANNEL_CALLS = "vela_calls"
    const val CHANNEL_BACKGROUND = "vela_background"
    const val EXTRA_ROUTE = "vela_route"
    private const val PREFS = "vela_platform"
    private const val KEY_BACKGROUND = "background_enabled"
    private const val ALERT_TAG = "vela_alert"
    private const val MAX_PICK_BYTES = 64L * 1024 * 1024
    private const val NOTIFICATION_PERMISSION_REQUEST = 87

    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var activityRef: WeakReference<MainActivity>? = null
    private var alertsChannel: MethodChannel? = null
    private var pendingRoute: String? = null

    /** True while a Vela screen is visible (alerts are then shown in-app). */
    @Volatile
    var visible = false

    private val activity: MainActivity? get() = activityRef?.get()

    fun attach(activity: MainActivity) {
        activityRef = WeakReference(activity)
    }

    fun detach(activity: MainActivity) {
        if (activityRef?.get() === activity) activityRef = null
    }

    /** Returns the cached engine, creating and starting it on first use. */
    fun engine(context: Context): FlutterEngine {
        FlutterEngineCache.getInstance().get(ENGINE_ID)?.let { return it }
        val app = context.applicationContext
        createNotificationChannels(app)
        val engine = FlutterEngine(app)
        wireChannels(app, engine)
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
        return engine
    }

    /** A notification (or another app) asked to open a screen. */
    fun takeRoute(intent: Intent?) {
        val route = intent?.getStringExtra(EXTRA_ROUTE) ?: return
        intent.removeExtra(EXTRA_ROUTE)
        if (!route.startsWith("/") || route.length > 64) return
        pendingRoute = route
        alertsChannel?.invokeMethod("routePending", null)
    }

    fun backgroundEnabled(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_BACKGROUND, true)

    // ---------------------------------------------------------------- channels

    private fun wireChannels(app: Context, engine: FlutterEngine) {
        val messenger = engine.dartExecutor.binaryMessenger
        alertsChannel = MethodChannel(messenger, "app.vela/alerts").also { channel ->
            channel.setMethodCallHandler { call, result -> handleAlerts(app, call, result) }
        }
        MethodChannel(messenger, "app.vela/background").setMethodCallHandler { call, result ->
            handleBackground(app, call, result)
        }
        MethodChannel(messenger, "app.vela/files").setMethodCallHandler { call, result ->
            handleFiles(app, call, result)
        }
    }

    private fun handleAlerts(app: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "request" -> {
                val current = activity
                if (Build.VERSION.SDK_INT >= 33 && current != null && !notificationsAllowed(app)) {
                    ActivityCompat.requestPermissions(
                        current,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        NOTIFICATION_PERMISSION_REQUEST,
                    )
                }
                result.success(null)
            }
            "show" -> result.success(showAlert(app, call.arguments as? Map<*, *> ?: emptyMap<String, Any>()))
            "dismiss" -> {
                val key = call.argument<String>("key")
                if (key != null) NotificationManagerCompat.from(app).cancel(ALERT_TAG, key.hashCode())
                result.success(null)
            }
            "clear" -> {
                clearAlerts(app)
                result.success(null)
            }
            "consumeRoute" -> {
                val route = pendingRoute
                pendingRoute = null
                result.success(route)
            }
            else -> result.notImplemented()
        }
    }

    private fun handleBackground(app: Context, call: MethodCall, result: MethodChannel.Result) {
        val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        when (call.method) {
            "isEnabled" -> result.success(backgroundEnabled(app))
            "setEnabled" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                prefs.edit().putBoolean(KEY_BACKGROUND, enabled).apply()
                if (enabled) startService(app) else stopService(app)
                result.success(null)
            }
            "apply" -> {
                if (backgroundEnabled(app)) startService(app)
                result.success(null)
            }
            "stop" -> {
                stopService(app)
                result.success(null)
            }
            "isIgnoringBatteryOptimizations" -> {
                if (Build.VERSION.SDK_INT < 23) return result.success(true)
                val power = app.getSystemService(Context.POWER_SERVICE) as PowerManager
                result.success(power.isIgnoringBatteryOptimizations(app.packageName))
            }
            "batterySettings" -> {
                openBatterySettings(app)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun handleFiles(app: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> {
                val current = activity ?: return result.error("no_activity", "Open Vela to pick a file", null)
                val started = current.pickDocument { uri ->
                    if (uri == null) result.success(null) else copyPicked(app, uri, result)
                }
                if (!started) result.error("busy", "A file dialog is already open", null)
            }
            "save" -> {
                val path = call.argument<String>("path")
                val name = call.argument<String>("name") ?: "file"
                val mime = call.argument<String>("mimeType") ?: "application/octet-stream"
                val source = path?.let { File(it) }
                if (source == null || !source.isFile || !isInside(source, app.cacheDir)) {
                    return result.error("failed", "The file is no longer available", null)
                }
                val current = activity ?: return result.error("no_activity", "Open Vela to save a file", null)
                val started = current.createDocument(name, mime) { uri ->
                    if (uri == null) result.success(false) else writeTo(app, source, uri, result)
                }
                if (!started) result.error("busy", "A file dialog is already open", null)
            }
            "open" -> {
                val path = call.argument<String>("path")
                val mime = call.argument<String>("mimeType") ?: "application/octet-stream"
                val file = path?.let { File(it) }
                val shared = File(app.cacheDir, "vela_shared")
                if (file == null || !file.isFile || !isInside(file, shared)) {
                    return result.error("failed", "The file is no longer available", null)
                }
                try {
                    val uri = FileProvider.getUriForFile(app, app.packageName + ".vela.files", file)
                    val view = Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, mime)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    val chooser = Intent.createChooser(view, "Open with").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    val current = activity
                    if (current != null) current.startActivity(chooser) else app.startActivity(chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                } catch (e: ActivityNotFoundException) {
                    result.error("no_app", "No app can open this file", null)
                } catch (e: IllegalArgumentException) {
                    result.error("failed", "The file cannot be shared", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    // ------------------------------------------------------------ notifications

    private fun notificationsAllowed(app: Context): Boolean =
        Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(app, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    private fun createNotificationChannels(app: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val manager = app.getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_MESSAGES, "Messages", NotificationManager.IMPORTANCE_HIGH).apply {
                lockscreenVisibility = android.app.Notification.VISIBILITY_PRIVATE
            },
        )
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_CALLS, "Calls", NotificationManager.IMPORTANCE_HIGH).apply {
                lockscreenVisibility = android.app.Notification.VISIBILITY_PRIVATE
            },
        )
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_BACKGROUND, "Background connection", NotificationManager.IMPORTANCE_MIN).apply {
                setShowBadge(false)
                description = "Shown while Vela stays connected to receive messages and calls"
            },
        )
        // Replaced by the channels above (earlier versions used a single one).
        manager.deleteNotificationChannel("vela_alerts")
    }

    @SuppressLint("MissingPermission")
    private fun showAlert(app: Context, args: Map<*, *>): Boolean {
        if (visible || !notificationsAllowed(app)) return false
        val type = args["type"] as? String ?: "NEW_MESSAGE"
        val title = (args["title"] as? String)?.take(80) ?: "Vela"
        val body = (args["bodyPreview"] as? String)?.take(200) ?: ""
        val conversationId = args["conversationId"] as? String
        val callId = args["callId"] as? String
        val isCall = type == "INCOMING_CALL" || type == "MISSED_CALL"
        val key = (if (isCall) callId else conversationId) ?: type
        val route = when (type) {
            "INCOMING_CALL" -> "/call"
            "MISSED_CALL" -> "/calls"
            else -> if (conversationId != null) "/chat/$conversationId" else "/"
        }
        val open = Intent(app, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(EXTRA_ROUTE, route)
        val tap = PendingIntent.getActivity(
            app,
            key.hashCode(),
            open,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val icon = if (isCall) android.R.drawable.sym_call_incoming else android.R.drawable.stat_notify_chat
        // The lock screen shows only this neutral version.
        val public = NotificationCompat.Builder(app, if (isCall) CHANNEL_CALLS else CHANNEL_MESSAGES)
            .setSmallIcon(icon)
            .setContentTitle("Vela")
            .setContentText(if (isCall) "Call activity" else "New message")
            .build()
        val builder = NotificationCompat.Builder(app, if (isCall) CHANNEL_CALLS else CHANNEL_MESSAGES)
            .setSmallIcon(icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setContentIntent(tap)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(
                when (type) {
                    "INCOMING_CALL" -> NotificationCompat.CATEGORY_CALL
                    "MISSED_CALL" -> NotificationCompat.CATEGORY_EVENT
                    else -> NotificationCompat.CATEGORY_MESSAGE
                },
            )
        if (type == "INCOMING_CALL") {
            builder.setOngoing(true).setTimeoutAfter(45_000L).setFullScreenIntent(tap, true)
        }
        NotificationManagerCompat.from(app).notify(ALERT_TAG, key.hashCode(), builder.build())
        return true
    }

    private fun clearAlerts(app: Context) {
        val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT < 23) return manager.cancelAll()
        for (n in manager.activeNotifications) {
            if (n.tag == ALERT_TAG) manager.cancel(n.tag, n.id)
        }
    }

    // --------------------------------------------------------------- background

    private fun startService(app: Context) {
        try {
            ContextCompat.startForegroundService(app, Intent(app, VelaConnectionService::class.java))
        } catch (e: Exception) {
            // Android refuses to start foreground services from the background
            // (API 31+). The service is started again when Vela is opened.
        }
    }

    private fun stopService(app: Context) {
        app.stopService(Intent(app, VelaConnectionService::class.java))
    }

    @SuppressLint("BatteryLife")
    private fun openBatterySettings(app: Context) {
        val current = activity
        val direct = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:" + app.packageName))
        val fallback = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
        for (intent in listOf(direct, fallback)) {
            try {
                if (current != null) current.startActivity(intent) else app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return
            } catch (e: Exception) {
                // Try the next option.
            }
        }
    }

    // -------------------------------------------------------------------- files

    private fun isInside(file: File, dir: File): Boolean =
        file.canonicalPath.startsWith(dir.canonicalPath + File.separator)

    private fun safeName(raw: String?): String {
        val cleaned = (raw ?: "file").replace(Regex("[^A-Za-z0-9._()\\- ]"), "_").trim().take(100)
        return if (cleaned.isEmpty() || cleaned == "." || cleaned == "..") "file" else cleaned
    }

    private fun copyPicked(app: Context, uri: Uri, result: MethodChannel.Result) {
        io.execute {
            try {
                val resolver = app.contentResolver
                var name: String? = null
                var size = -1L
                resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val ni = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (ni >= 0 && !c.isNull(ni)) name = c.getString(ni)
                        val si = c.getColumnIndex(OpenableColumns.SIZE)
                        if (si >= 0 && !c.isNull(si)) size = c.getLong(si)
                    }
                }
                if (size > MAX_PICK_BYTES) {
                    main.post { result.error("too_large", "File is larger than 64 MB", null) }
                    return@execute
                }
                val mime = resolver.getType(uri) ?: "application/octet-stream"
                val dir = File(app.cacheDir, "vela_picked/" + UUID.randomUUID()).apply { mkdirs() }
                val out = File(dir, safeName(name))
                var copied = 0L
                var tooLarge = false
                val input = resolver.openInputStream(uri) ?: throw IllegalStateException("unreadable")
                input.use { stream ->
                    out.outputStream().use { sink ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val read = stream.read(buffer)
                            if (read < 0) break
                            copied += read
                            if (copied > MAX_PICK_BYTES) {
                                tooLarge = true
                                break
                            }
                            sink.write(buffer, 0, read)
                        }
                    }
                }
                if (tooLarge) {
                    dir.deleteRecursively()
                    main.post { result.error("too_large", "File is larger than 64 MB", null) }
                    return@execute
                }
                val info = mapOf("path" to out.absolutePath, "name" to out.name, "size" to copied, "mimeType" to mime)
                main.post { result.success(info) }
            } catch (e: Exception) {
                main.post { result.error("failed", "The file could not be read", null) }
            }
        }
    }

    private fun writeTo(app: Context, source: File, target: Uri, result: MethodChannel.Result) {
        io.execute {
            try {
                val output = app.contentResolver.openOutputStream(target) ?: throw IllegalStateException("unwritable")
                output.use { sink -> source.inputStream().use { it.copyTo(sink, 64 * 1024) } }
                main.post { result.success(true) }
            } catch (e: Exception) {
                main.post { result.error("failed", "The file could not be saved", null) }
            }
        }
    }
}
