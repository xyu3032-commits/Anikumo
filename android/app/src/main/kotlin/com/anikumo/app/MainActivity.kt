package com.anikumo.app

import android.app.PendingIntent
import android.app.UiModeManager
import android.content.Intent
import android.content.IntentFilter
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.pm.PackageManager
import android.provider.Settings
import android.content.res.Configuration
import android.app.RemoteAction
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.Drawable
import android.os.Build
import android.os.BatteryManager
import android.os.Bundle
import android.os.StatFs
import android.net.Uri
import android.app.PictureInPictureParams
import android.graphics.drawable.Icon
import android.util.Rational
import android.view.View
import androidx.annotation.NonNull
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioService
import com.ryanheise.audioservice.AudioServiceFragmentActivity

// Release 1.1.0: the FragmentActivity variant of the
// audio-service activity — local_auth's BiometricPrompt
// requires a FragmentActivity; behavior is otherwise
// identical to AudioServiceActivity.
class MainActivity: AudioServiceFragmentActivity() {
    private val CHANNEL = "com.anikumo.app/intent"
    private val STORAGE_CHANNEL = "com.anikumo.app/storage"
    private val PIP_CHANNEL = "com.anikumo.app/pip"
    private var intentChannel: MethodChannel? = null
    // Batch 300 (#16): share-sheet text receiver.
    private var shareIntentChannel: MethodChannel? = null
    private var pendingSharedText: String? = null
    private var pipChannel: MethodChannel? = null
    private var downloadDirectoryChannel: MethodChannel? = null
    private var downloadDirectoryHandler: DownloadDirectoryHandler? = null

    private var pipIsPlaying = false
    private var pipDanmakuEnabled = false
    private var pipActionReceiverRegistered = false
    private var autoEnterPipOnHomeGesture = false
    private var pipInPlayerPage = false
    private var pipAspectWidth = 16
    private var pipAspectHeight = 9
    private var pipSourceRect: Rect? = null
    private var inPipMode = false
    private var systemBarsHidden = false
    private var originalWindowBackground: Drawable? = null
    private var windowBackgroundOverridden = false

    private val actionPipPlayPause = "com.anikumo.app.pip.PLAY_PAUSE"
    private val actionPipForward = "com.anikumo.app.pip.FORWARD"
    private val actionPipToggleDanmaku = "com.anikumo.app.pip.TOGGLE_DANMAKU"

    // Ratios outside [1:2.39, 2.39:1] make enterPictureInPictureMode throw.
    private val maxPipAspectRatio = 2.39f

    private val pipActionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: android.content.Context?, intent: Intent?) {
            val action = intent?.action ?: return
            when (action) {
                actionPipPlayPause -> notifyFlutterPipAction("play_pause")
                actionPipForward -> notifyFlutterPipAction("forward")
                actionPipToggleDanmaku -> notifyFlutterPipAction("toggle_danmaku")
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        registerPipActionReceiverIfNeeded()
        // Batch 300 (#16): cold-start share intent.
        pendingSharedText = sharedTextFrom(intent)
    }

    // Batch 300 (#16): share while already running.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val text = sharedTextFrom(intent) ?: return
        val channel = shareIntentChannel
        if (channel != null) {
            channel.invokeMethod("onSharedText", text)
        } else {
            pendingSharedText = text
        }
    }

    private fun sharedTextFrom(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND) return null
        if (intent.type?.startsWith("text/") != true) return null
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
        return if (text.isNullOrEmpty()) null else text
    }

    override fun onDestroy() {
        downloadDirectoryChannel?.setMethodCallHandler(null)
        downloadDirectoryChannel = null
        downloadDirectoryHandler?.dispose()
        downloadDirectoryHandler = null
        unregisterPipActionReceiverIfNeeded()
        // audio_service stays bound for the whole activity lifetime, so its
        // own stopSelf() never destroys a service started for playback.
        stopService(Intent(this, AudioService::class.java))
        super.onDestroy()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applySystemBarsState()
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        syncPictureInPictureMode()
    }

    @Suppress("DEPRECATION")
    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode)
        syncPictureInPictureMode()
    }

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // B375 (#7): if a previous icon switch died with
        // every alias disabled, the launcher entry is
        // gone — re-enable the default on startup.
        healIconState()
        NasCredentialVault.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        downloadDirectoryHandler = DownloadDirectoryHandler(this)
        downloadDirectoryChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, DownloadDirectoryHandler.CHANNEL
        )
        downloadDirectoryChannel?.setMethodCallHandler(downloadDirectoryHandler)
        // B373 (#31): battery level for low-battery mode.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.anikumo.app/battery"
        ).setMethodCallHandler { call, result ->
            if (call.method == "getBattery") {
                val intent = registerReceiver(
                    null, IntentFilter(Intent.ACTION_BATTERY_CHANGED)
                )
                val level = intent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
                val scale = intent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
                val status = intent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
                if (level < 0 || scale <= 0) {
                    result.success(null)
                } else {
                    result.success(
                        mapOf(
                            "level" to (level * 100 / scale),
                            "charging" to (
                                status == BatteryManager.BATTERY_STATUS_CHARGING ||
                                    status == BatteryManager.BATTERY_STATUS_FULL
                                )
                        )
                    )
                }
            } else {
                result.notImplemented()
            }
        }
        val ttsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, TtsHandler.CHANNEL
        )
        ttsChannel.setMethodCallHandler(TtsHandler(this, ttsChannel))
        // Batch 300 (#16): share-sheet text channel.
        shareIntentChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.anikumo.app/share_intent"
        )
        shareIntentChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitialSharedText") {
                val text = pendingSharedText
                pendingSharedText = null
                result.success(text)
            } else {
                result.notImplemented()
            }
        }
        // Batch 314 (#27/#31): gyroscope rotation rates
        // for VR look-around / gyro parallax. Landscape
        // playback: device Y axis is yaw, X axis pitch.
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.anikumo.app/gyro"
        ).setStreamHandler(object : EventChannel.StreamHandler {
            private var listener: SensorEventListener? = null
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                val manager = getSystemService(Context.SENSOR_SERVICE) as SensorManager
                val sensor = manager.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
                if (sensor == null) {
                    events?.error("NO_GYRO", "No gyroscope on this device", null)
                    return
                }
                val handler = Handler(Looper.getMainLooper())
                listener = object : SensorEventListener {
                    override fun onSensorChanged(event: SensorEvent) {
                        val payload = mapOf(
                            "yaw" to event.values[1].toDouble(),
                            "pitch" to event.values[0].toDouble(),
                            "t" to (event.timestamp / 1_000_000L)
                        )
                        handler.post { events?.success(payload) }
                    }
                    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
                }
                manager.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_GAME)
            }
            override fun onCancel(arguments: Any?) {
                val manager = getSystemService(Context.SENSOR_SERVICE) as SensorManager
                listener?.let { manager.unregisterListener(it) }
                listener = null
            }
        })
        intentChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        intentChannel?.setMethodCallHandler { call, result ->
            if (call.method == "openWithMime") {
                val url = call.argument<String>("url")
                val mimeType = call.argument<String>("mimeType")
                if (url != null && mimeType != null) {
                    openWithMime(url, mimeType)
                    result.success(null)
                } else {
                    result.error("INVALID_ARGUMENT", "URL and MIME type required", null)
                }
            } else if (call.method == "getAndroidSdkVersion") {
                val sdkVersion = getAndroidSdkVersion()
                result.success(sdkVersion)
            } else if (call.method == "setSystemBarsHidden") {
                systemBarsHidden = call.arguments as? Boolean ?: false
                applySystemBarsState()
                result.success(null)
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STORAGE_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getAvailableStorage") {
                val path = call.argument<String>("path") ?: filesDir.absolutePath
                val availableBytes = getAvailableStorage(path)
                result.success(availableBytes)
            } else {
                result.notImplemented()
            }
        }

        // Batch 284 (#31): TV detection for TvModeService —
        // the platform's own UI-mode answer, nothing fancier.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.anikumo.app/tv").setMethodCallHandler { call, result ->
            if (call.method == "isTelevision") {
                val uiModeManager = getSystemService(UI_MODE_SERVICE) as? UiModeManager
                val modeType = uiModeManager?.currentModeType ?: Configuration.UI_MODE_TYPE_NORMAL
                result.success(modeType == Configuration.UI_MODE_TYPE_TELEVISION)
            } else {
                result.notImplemented()
            }
        }

        // Batch 298 (#8): floating subtitle window control.
        val subtitleOverlayChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.anikumo.app/subtitle_overlay"
        )
        SubtitleOverlayService.onClosedByUser = {
            runOnUiThread {
                subtitleOverlayChannel.invokeMethod("onClosedByUser", null)
            }
        }
        subtitleOverlayChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "canDrawOverlays" ->
                    result.success(SubtitleOverlayService.canDrawOverlays(this))
                "requestPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                        !Settings.canDrawOverlays(this)
                    ) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:$packageName")
                        )
                        startActivity(intent)
                    }
                    result.success(null)
                }
                "show" -> result.success(
                    SubtitleOverlayService.show(
                        this, call.argument<String>("text") ?: ""
                    )
                )
                "update" -> {
                    SubtitleOverlayService.update(
                        this, call.argument<String>("text") ?: ""
                    )
                    result.success(null)
                }
                "hide" -> {
                    SubtitleOverlayService.hide(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // Batch 298 (#19): launcher icon variants. The
        // aliases carry the LAUNCHER category; MainActivity
        // itself is never disabled, so deep links and
        // share intents keep landing on it.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "com.anikumo.app/app_icon"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getCurrentIcon" -> result.success(currentIconVariant())
                "setIcon" -> {
                    val variant = call.argument<String>("variant") ?: "default"
                    result.success(setIconVariant(variant))
                }
                else -> result.notImplemented()
            }
        }

        // Batch 298 (#11): update install helpers — device
        // ABIs for split selection and the unknown-apps
        // grant for the installer.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "com.anikumo.app/update"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getSupportedAbis" ->
                    result.success(Build.SUPPORTED_ABIS.toList())
                "canRequestPackageInstalls" -> result.success(
                    Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                        packageManager.canRequestPackageInstalls()
                )
                "openInstallPermissionSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")
                        )
                        startActivity(intent)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        pipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PIP_CHANNEL)
        pipChannel?.setMethodCallHandler { call, result ->
            if (call.method == "isPictureInPictureSupported") {
                result.success(isPictureInPictureSupported())
            } else if (call.method == "enterPictureInPictureMode") {
                pipAspectWidth = call.argument<Int>("width") ?: pipAspectWidth
                pipAspectHeight = call.argument<Int>("height") ?: pipAspectHeight
                val entered = enterPictureInPicture()
                result.success(entered)
            } else if (call.method == "updatePictureInPictureActions") {
                val playing = call.argument<Boolean>("playing") ?: false
                val danmakuEnabled = call.argument<Boolean>("danmakuEnabled") ?: false
                pipAspectWidth = call.argument<Int>("width") ?: pipAspectWidth
                pipAspectHeight = call.argument<Int>("height") ?: pipAspectHeight
                updatePipSourceRect(call)
                updatePictureInPictureActions(playing, danmakuEnabled)
                result.success(true)
            } else if (call.method == "setAndroidAutoEnterPIPEnabled") {
                autoEnterPipOnHomeGesture = call.argument<Boolean>("enabled") ?: false
                refreshPictureInPictureParamsIfNeeded()
                result.success(true)
            } else if (call.method == "setAndroidPIPInPlayerPage") {
                pipInPlayerPage = call.argument<Boolean>("inPlayerPage") ?: false
                if (!pipInPlayerPage) {
                    pipSourceRect = null
                }
                refreshWindowBackground()
                refreshPictureInPictureParamsIfNeeded()
                result.success(true)
            } else {
                result.notImplemented()
            }
        }
    }

    private fun openWithMime(url: String, mimeType: String) {
        val intent = Intent()
        intent.action = Intent.ACTION_VIEW
        intent.setDataAndType(Uri.parse(url), mimeType)
        startActivity(intent)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        downloadDirectoryHandler?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        downloadDirectoryHandler?.onRequestPermissionsResult(requestCode)
    }

    private fun getAndroidSdkVersion(): Int {
        return Build.VERSION.SDK_INT
    }

    // System bars belong to the full size window; replayed on leaving PiP.
    private fun applySystemBarsState() {
        if (inPipMode) {
            return
        }
        WindowCompat.setDecorFitsSystemWindows(window, false)
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        if (systemBarsHidden) {
            controller.systemBarsBehavior =
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(WindowInsetsCompat.Type.systemBars())
        } else {
            controller.show(WindowInsetsCompat.Type.systemBars())
        }
    }

    // Either PiP callback may arrive first, depending on the device.
    private fun syncPictureInPictureMode() {
        val current = isInPictureInPictureMode
        if (current != inPipMode) {
            inPipMode = current
            pipChannel?.invokeMethod("onModeChanged", mapOf("isInPipMode" to current))
            refreshWindowBackground()
        }
        applySystemBarsState()
    }

    // Cover the surface with black until Flutter renders the resized frame.
    private fun refreshWindowBackground() {
        val blackBackground = inPipMode || pipInPlayerPage
        if (blackBackground == windowBackgroundOverridden) {
            return
        }
        if (blackBackground) {
            originalWindowBackground = window.decorView.background
            window.setBackgroundDrawable(ColorDrawable(Color.BLACK))
        } else {
            window.setBackgroundDrawable(originalWindowBackground)
            originalWindowBackground = null
        }
        windowBackgroundOverridden = blackBackground
    }

    private fun isPictureInPictureSupported(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return false
        }
        return packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    private fun enterPictureInPicture(): Boolean {
        if (!isPictureInPictureSupported()) {
            return false
        }
        if (isInPictureInPictureMode) {
            return true
        }
        return try {
            enterPictureInPictureMode(buildPictureInPictureParams())
        } catch (e: Exception) {
            false
        }
    }

    private fun updatePictureInPictureActions(
        playing: Boolean,
        danmakuEnabled: Boolean
    ) {
        if (!isPictureInPictureSupported()) {
            return
        }
        pipIsPlaying = playing
        pipDanmakuEnabled = danmakuEnabled
        refreshPictureInPictureParamsIfNeeded()
    }

    // In picture in picture the rect would describe the small window, so the
    // pre-PiP one is kept as the expand back target.
    private fun updatePipSourceRect(call: MethodCall) {
        if (inPipMode) {
            return
        }
        val left = call.argument<Int>("sourceLeft") ?: return
        val top = call.argument<Int>("sourceTop") ?: return
        val right = call.argument<Int>("sourceRight") ?: return
        val bottom = call.argument<Int>("sourceBottom") ?: return
        if (right <= left || bottom <= top) {
            return
        }
        pipSourceRect = Rect(left, top, right, bottom)
    }

    private fun buildPipSourceRectHint(): Rect? {
        val rect = pipSourceRect ?: return null
        val contentView = window.decorView.findViewById<View>(android.R.id.content) ?: return null
        val contentBounds = Rect()
        if (!contentView.getGlobalVisibleRect(contentBounds)) {
            return null
        }
        val hint = Rect(rect)
        hint.offset(contentBounds.left, contentBounds.top)
        if (!hint.intersect(contentBounds) || hint.isEmpty) {
            return null
        }
        return hint
    }

    private fun buildPipAspectRatio(): Rational {
        val width = if (pipAspectWidth > 0) pipAspectWidth else 16
        val height = if (pipAspectHeight > 0) pipAspectHeight else 9
        val ratio = width.toFloat() / height.toFloat()
        return when {
            ratio > maxPipAspectRatio -> Rational(239, 100)
            ratio < 1f / maxPipAspectRatio -> Rational(100, 239)
            else -> Rational(width, height)
        }
    }

    private fun buildPictureInPictureParams(): PictureInPictureParams {
        val actions = buildPipActions()
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(buildPipAspectRatio())
        buildPipSourceRectHint()?.let { builder.setSourceRectHint(it) }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(autoEnterPipOnHomeGesture && pipInPlayerPage)
            // The crossfade alternative is driven by a window snapshot, which
            // holds no video surface and fades through an empty window.
            builder.setSeamlessResizeEnabled(true)
        }
        if (actions.isNotEmpty()) {
            builder.setActions(actions)
        }
        return builder.build()
    }

    private fun refreshPictureInPictureParamsIfNeeded() {
        if (!isPictureInPictureSupported()) {
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                setPictureInPictureParams(buildPictureInPictureParams())
            } catch (e: Exception) {
                // The activity can reject params while it is not resumed.
            }
        }
    }

    private fun buildPipActions(): List<RemoteAction> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return emptyList()
        }

        val allActions = mutableListOf<RemoteAction>(
            createPipAction(
                action = actionPipToggleDanmaku,
                requestCode = 1003,
                iconRes = if (pipDanmakuEnabled) R.drawable.ic_pip_danmaku_on else R.drawable.ic_pip_danmaku_off,
                title = if (pipDanmakuEnabled) "Danmaku On" else "Danmaku Off",
                description = if (pipDanmakuEnabled) "Turn off danmaku" else "Turn on danmaku",
                enabled = true
            ),
            createPipAction(
                action = actionPipPlayPause,
                requestCode = 1001,
                iconRes = if (pipIsPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                title = if (pipIsPlaying) "Pause" else "Play",
                description = if (pipIsPlaying) "Pause playback" else "Play playback",
                enabled = true
            ),
            createPipAction(
                action = actionPipForward,
                requestCode = 1002,
                iconRes = R.drawable.ic_pip_forward_80,
                title = "Forward",
                description = "Forward by custom seconds",
                enabled = true
            )
        )

        val maxActions = maxNumPictureInPictureActions
        if (allActions.size > maxActions) {
            allActions.subList(maxActions, allActions.size).clear()
        }
        return allActions
    }

    private fun createPipAction(
        action: String,
        requestCode: Int,
        iconRes: Int,
        title: String,
        description: String,
        enabled: Boolean
    ): RemoteAction {
        val intent = Intent(action).setPackage(packageName)
        val pendingIntent = PendingIntent.getBroadcast(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return RemoteAction(
            Icon.createWithResource(this, iconRes),
            title,
            description,
            pendingIntent
        ).apply {
            setEnabled(enabled)
        }
    }

    private fun notifyFlutterPipAction(action: String) {
        pipChannel?.invokeMethod("onAction", mapOf("action" to action))
    }

    private fun registerPipActionReceiverIfNeeded() {
        if (pipActionReceiverRegistered || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }
        val filter = IntentFilter().apply {
            addAction(actionPipPlayPause)
            addAction(actionPipForward)
            addAction(actionPipToggleDanmaku)
        }
        ContextCompat.registerReceiver(
            this,
            pipActionReceiver,
            filter,
            ContextCompat.RECEIVER_NOT_EXPORTED
        )
        pipActionReceiverRegistered = true
    }

    private fun unregisterPipActionReceiverIfNeeded() {
        if (!pipActionReceiverRegistered) {
            return
        }
        unregisterReceiver(pipActionReceiver)
        pipActionReceiverRegistered = false
    }

    // Batch 298 (#19): alias component per icon variant.
    private fun iconAliasComponent(variant: String): ComponentName =
        ComponentName(
            packageName,
            when (variant) {
                "sand" -> "com.anikumo.app.MainActivitySand"
                "teal" -> "com.anikumo.app.MainActivityTeal"
                "crimson" -> "com.anikumo.app.MainActivityCrimson"
                "ink" -> "com.anikumo.app.MainActivityInk"
                "sakura" -> "com.anikumo.app.MainActivitySakura"
                else -> "com.anikumo.app.MainActivityDefault"
            }
        )

    private val iconVariants =
        listOf("default", "sand", "teal", "crimson", "ink", "sakura")

    private fun isIconVariantEnabled(variant: String): Boolean {
        val state = packageManager.getComponentEnabledSetting(
            iconAliasComponent(variant)
        )
        // DEFAULT means "as declared in the manifest":
        // only the default alias is declared enabled.
        return state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
            (state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT &&
                variant == "default")
    }

    private fun enabledIconVariants(): List<String> =
        iconVariants.filter { isIconVariantEnabled(it) }

    private fun setIconVariantEnabled(variant: String, enabled: Boolean) {
        packageManager.setComponentEnabledSetting(
            iconAliasComponent(variant),
            if (enabled) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            },
            PackageManager.DONT_KILL_APP
        )
    }

    // B375 (#7): all aliases off (a switch interrupted
    // mid-flight) means no launcher icon at all; turn
    // the default back on. Multiple on is left for the
    // next explicit switch to resolve.
    private fun healIconState() {
        try {
            if (enabledIconVariants().isEmpty()) {
                setIconVariantEnabled("default", true)
            }
        } catch (e: Exception) {
            // Best effort: getCurrentIcon retries the heal.
        }
    }

    private fun currentIconVariant(): String {
        healIconState()
        // Report what is actually enabled, not a guess:
        // after the heal at least one alias is on.
        return enabledIconVariants().firstOrNull() ?: "default"
    }

    private fun setIconVariant(variant: String): Boolean {
        val target = if (variant in iconVariants) variant else "default"
        val previous = enabledIconVariants()
        return try {
            // B375 (#7): enable the target FIRST, then
            // disable the rest — there is never a moment
            // with no launcher icon.
            setIconVariantEnabled(target, true)
            for (candidate in iconVariants) {
                if (candidate != target) {
                    setIconVariantEnabled(candidate, false)
                }
            }
            enabledIconVariants() == listOf(target)
        } catch (e: Exception) {
            // Roll back to the previous enabled set:
            // re-enable it before disabling anything, so
            // the rollback cannot strand the launcher.
            try {
                val restore = previous.ifEmpty { listOf("default") }
                for (candidate in restore) {
                    setIconVariantEnabled(candidate, true)
                }
                for (candidate in iconVariants) {
                    if (candidate !in restore) {
                        setIconVariantEnabled(candidate, false)
                    }
                }
            } catch (rollbackError: Exception) {
                healIconState()
            }
            false
        }
    }

    private fun getAvailableStorage(path: String): Long {
        return try {
            val stat = StatFs(path)
            stat.availableBlocksLong * stat.blockSizeLong
        } catch (e: Exception) {
            -1L
        }
    }
}
