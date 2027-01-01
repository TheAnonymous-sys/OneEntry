package com.junxu.yibi

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.CalendarContract
import android.provider.OpenableColumns
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.RecognitionService
import android.speech.SpeechRecognizer
import android.util.Log
import androidx.annotation.RequiresApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var speechPermissionResult: MethodChannel.Result? = null
    private var fileResult: MethodChannel.Result? = null
    private var pendingSaveBytes: ByteArray? = null
    private var speechChannel: MethodChannel? = null
    private var speechRecognizer: SpeechRecognizer? = null
    private var lastPartialText: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Scheduling, permissions and notification taps belong to Flutter.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "systemTimeZone" -> result.success(java.util.TimeZone.getDefault().id)
                "openDailyCalendarDraft" -> {
                    val start = call.argument<Number>("start")?.toLong()
                    val opened = start != null && openDailyCalendarDraft(start)
                    result.success(opened)
                }
                "openAppDetails" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("unavailable", "App details unavailable", null)
                    }
                }
                "openNotificationSettings" -> {
                    openNotificationSettings()
                    result.success(null)
                }
                "retireLegacyAlarms" -> {
                    retireLegacyAlarms()
                    result.success(null)
                }
                "nextOwnAlarmClock" -> {
                    // Only return this app's next user-visible alarm, never another app's.
                    val alarm = getSystemService(android.app.AlarmManager::class.java).nextAlarmClock
                    result.success(alarm?.takeIf { it.showIntent?.creatorPackage == packageName }?.triggerTime)
                }
                "notificationDiagnostics" -> {
                    val active = getSystemService(android.app.NotificationManager::class.java)
                        .activeNotifications.associate { it.id.toString() to it.postTime }
                    val restricted = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
                        getSystemService(android.app.ActivityManager::class.java).isBackgroundRestricted
                    val submitted = getSharedPreferences("oneentry_delivery", MODE_PRIVATE)
                        .getLong("submitted", 0L)
                    result.success(mapOf("active" to active, "restricted" to restricted,
                        "manualBackground" to (Build.MANUFACTURER.equals("vivo", true) || Build.BRAND.equals("iQOO", true)),
                        "submitted" to submitted))
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FILE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "openFile" -> openFile(call.argument<List<String>>("mimeTypes") ?: listOf("*/*"), result)
                "saveFile" -> saveFile(
                    call.argument<String>("name") ?: "oneentry-backup.json",
                    call.argument<String>("mimeType") ?: "application/octet-stream",
                    call.argument<ByteArray>("bytes") ?: ByteArray(0),
                    result,
                )
                else -> result.notImplemented()
            }
        }
        speechChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SPEECH_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestPermission" -> requestSpeechPermission(result)
                    "hasPermission" -> result.success(
                        checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED,
                    )
                    "openPermissionSettings" -> {
                        openAppPermissionSettings()
                        result.success(null)
                    }
                    "isAvailable" -> result.success(SpeechRecognizer.isRecognitionAvailable(this))
                    "start" -> result.success(startSpeechRecognition())
                    "stop" -> {
                        sendSpeechEvent("processing")
                        speechRecognizer?.stopListening()
                        result.success(null)
                    }
                    "cancel" -> {
                        speechRecognizer?.cancel()
                        releaseSpeechRecognizer()
                        sendSpeechEvent("idle")
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            LAUNCHER_ICON_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getMode" -> result.success(
                    getSharedPreferences(LAUNCHER_ICON_PREFS, MODE_PRIVATE)
                        .getString("mode", "theme"),
                )
                "setMode" -> {
                    val mode = call.argument<String>("mode") ?: "theme"
                    val themeKey = call.argument<String>("themeKey") ?: "green"
                    runCatching {
                        applyLauncherIcon(resolveLauncherIcon(mode, themeKey))
                        getSharedPreferences(LAUNCHER_ICON_PREFS, MODE_PRIVATE)
                            .edit()
                            .putString("mode", mode)
                            .apply()
                    }.onSuccess {
                        result.success(true)
                    }.onFailure { error ->
                        Log.w(LAUNCHER_ICON_LOG_TAG, "Unable to change launcher icon", error)
                        result.success(false)
                    }
                }
                "syncTheme" -> {
                    val themeKey = call.argument<String>("themeKey") ?: "green"
                    val mode = getSharedPreferences(LAUNCHER_ICON_PREFS, MODE_PRIVATE)
                        .getString("mode", "theme") ?: "theme"
                    if (mode == "theme") {
                        runCatching {
                            applyLauncherIcon(resolveLauncherIcon(mode, themeKey))
                        }.onFailure { error ->
                            Log.w(LAUNCHER_ICON_LOG_TAG, "Unable to sync launcher icon", error)
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_INFO_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getVersion" -> {
                    val info = packageManager.getPackageInfo(packageName, 0)
                    val buildNumber = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        info.longVersionCode
                    } else {
                        @Suppress("DEPRECATION")
                        info.versionCode.toLong()
                    }
                    result.success(
                        mapOf(
                            "name" to (info.versionName ?: "unknown"),
                            "build" to buildNumber,
                            "abis" to Build.SUPPORTED_ABIS.toList(),
                        ),
                    )
                }
                "openReleaseUrl" -> {
                    val rawUrl = call.argument<String>("url").orEmpty()
                    val uri = runCatching { Uri.parse(rawUrl) }.getOrNull()
                    val segments = uri?.pathSegments.orEmpty()
                    val allowed = uri?.scheme == "https" &&
                        uri.host.equals("github.com", ignoreCase = true) &&
                        segments.size >= 2 &&
                        (
                            segments[0].equals("TheAnonymous-sys", ignoreCase = true) ||
                                segments[0].equals("JX-Lab", ignoreCase = true)
                        ) &&
                        segments[1].equals("OneEntry", ignoreCase = true)
                    if (!allowed) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    val opened = runCatching {
                        startActivity(Intent(Intent.ACTION_VIEW, uri))
                    }.isSuccess
                    result.success(opened)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun resolveLauncherIcon(mode: String, themeKey: String): String {
        val requested = when {
            mode == "theme" -> themeKey
            mode.startsWith("preset:") -> mode.removePrefix("preset:")
            else -> "green"
        }
        return requested.takeIf { it in LAUNCHER_ICON_KEYS } ?: "green"
    }

    private fun applyLauncherIcon(key: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            applyLauncherIconApi33(key)
            return
        }
        packageManager.setComponentEnabledSetting(
            launcherIconComponent(key),
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP,
        )
        LAUNCHER_ICON_KEYS.filterNot { it == key }.forEach { iconKey ->
            packageManager.setComponentEnabledSetting(
                launcherIconComponent(iconKey),
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP,
            )
        }
    }

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private fun applyLauncherIconApi33(key: String) {
        packageManager.setComponentEnabledSettings(
            LAUNCHER_ICON_KEYS.map { iconKey ->
                PackageManager.ComponentEnabledSetting(
                    launcherIconComponent(iconKey),
                    if (iconKey == key) {
                        PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                    } else {
                        PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                    },
                    PackageManager.DONT_KILL_APP,
                )
            },
        )
    }

    private fun launcherIconComponent(key: String) = ComponentName(
        this,
        "${javaClass.name.substringBeforeLast('.')}.Icon${key.replaceFirstChar { it.uppercase() }}",
    )

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_RECORD_AUDIO) {
            speechPermissionResult?.success(
                grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED,
            )
            speechPermissionResult = null
        }
    }

    private fun requestSpeechPermission(result: MethodChannel.Result) {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        if (speechPermissionResult != null) {
            result.error("permission_in_progress", "A microphone permission request is already active", null)
            return
        }
        speechPermissionResult = result
        requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_RECORD_AUDIO)
    }

    private fun startSpeechRecognition(): Boolean {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            sendSpeechEvent("error", message = "需要麦克风权限")
            return false
        }
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            sendSpeechEvent("error", message = "当前设备没有可用的语音识别服务")
            return false
        }
        ensureSpeechRecognizer()
        lastPartialText = null
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS, 1_500L)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1_500L)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 1_000L)
        }
        return try {
            speechRecognizer?.startListening(intent)
            sendSpeechEvent("listening")
            true
        } catch (error: Exception) {
            sendSpeechEvent("error", message = error.message ?: "无法启动语音识别")
            false
        }
    }

    private fun ensureSpeechRecognizer() {
        if (speechRecognizer != null) return
        val service = preferredRecognitionService()
        Log.i(SPEECH_LOG_TAG, "Using recognition service: ${service?.flattenToShortString() ?: "system default"}")
        val recognizer = if (service == null) {
            SpeechRecognizer.createSpeechRecognizer(this)
        } else {
            SpeechRecognizer.createSpeechRecognizer(this, service)
        }
        speechRecognizer = recognizer.apply {
            setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) = sendSpeechEvent("listening")
                override fun onBeginningOfSpeech() = sendSpeechEvent("listening")
                override fun onRmsChanged(rmsdB: Float) = Unit
                override fun onBufferReceived(buffer: ByteArray?) = Unit
                override fun onEndOfSpeech() = sendSpeechEvent("processing")

                override fun onError(error: Int) {
                    Log.w(SPEECH_LOG_TAG, "Speech recognition error: $error")
                    val partial = lastPartialText?.trim().orEmpty()
                    if (
                        partial.isNotEmpty() &&
                        (error == SpeechRecognizer.ERROR_NO_MATCH ||
                            error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT)
                    ) {
                        sendSpeechEvent("result", text = partial)
                    } else {
                        sendSpeechEvent("error", message = speechErrorMessage(error))
                    }
                    releaseSpeechRecognizer()
                }

                override fun onResults(results: Bundle?) {
                    val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    val text = matches?.firstOrNull()?.trim().orEmpty()
                        .ifEmpty { lastPartialText?.trim().orEmpty() }
                    if (text.isEmpty()) {
                        sendSpeechEvent("error", message = "没有听清，请再试一次")
                    } else {
                        Log.i(SPEECH_LOG_TAG, "Speech recognition result received")
                        sendSpeechEvent("result", text = text)
                    }
                    releaseSpeechRecognizer()
                }

                override fun onPartialResults(partialResults: Bundle?) {
                    lastPartialText = partialResults
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull()
                        ?.trim()
                        ?.takeIf { it.isNotEmpty() }
                        ?: lastPartialText
                }
                override fun onEvent(eventType: Int, params: Bundle?) = Unit
            })
        }
    }

    private fun preferredRecognitionService(): ComponentName? {
        val googleService = ComponentName(
            "com.google.android.googlequicksearchbox",
            "com.google.android.voicesearch.serviceapi.GoogleRecognitionService",
        )
        val googleAvailable = runCatching {
            packageManager.getServiceInfo(googleService, PackageManager.MATCH_ALL)
        }.isSuccess
        if (googleAvailable) return googleService

        val services = packageManager.queryIntentServices(
            Intent(RecognitionService.SERVICE_INTERFACE),
            PackageManager.MATCH_ALL,
        ).mapNotNull { resolveInfo ->
            val info = resolveInfo.serviceInfo ?: return@mapNotNull null
            ComponentName(info.packageName, info.name)
        }
        Log.i(
            SPEECH_LOG_TAG,
            "Visible recognition services: ${services.joinToString { it.flattenToShortString() }}",
        )
        return services.firstOrNull {
            it.packageName == "com.google.android.googlequicksearchbox"
        } ?: services.firstOrNull {
            val name = it.className.lowercase()
            !name.contains("wakeup") && !name.contains("copilot")
        }
    }

    private fun sendSpeechEvent(status: String, text: String? = null, message: String? = null) {
        speechChannel?.invokeMethod(
            "speechEvent",
            mapOf("status" to status, "text" to text, "message" to message),
        )
    }

    private fun releaseSpeechRecognizer() {
        speechRecognizer?.destroy()
        speechRecognizer = null
        lastPartialText = null
    }

    private fun speechErrorMessage(error: Int): String = when (error) {
        SpeechRecognizer.ERROR_AUDIO -> "麦克风录音失败"
        SpeechRecognizer.ERROR_CLIENT -> "系统语音服务启动失败，请检查手机的语音输入服务"
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "需要麦克风权限"
        SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "语音识别网络不可用"
        SpeechRecognizer.ERROR_NO_MATCH -> "没有听清，请再试一次"
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "语音识别正在忙，请稍后重试"
        SpeechRecognizer.ERROR_SERVER -> "语音识别服务暂时不可用"
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "没有听到语音"
        else -> "语音识别失败（$error）"
    }

    // Cancel pre-plugin PendingIntents by their original identities. Never create one.
    private fun retireLegacyAlarms() {
        val prefs = getSharedPreferences("oneentry_reminders", MODE_PRIVATE)
        if (prefs.getBoolean("plugin_migrated", false)) return
        val manager = getSystemService(android.app.AlarmManager::class.java)
        fun retire(code: Int, action: String) {
            val intent = Intent("com.junxu.yibi.$action")
                .setClassName(this, "com.junxu.yibi.ReminderReceiver")
            val flags = android.app.PendingIntent.FLAG_NO_CREATE or android.app.PendingIntent.FLAG_IMMUTABLE
            val token = android.app.PendingIntent.getBroadcast(this, code, intent, flags) ?: return
            manager.cancel(token)
            token.cancel()
        }
        retire(2101, "DAILY_REMINDER")
        retire(2102, "RECURRING_REMINDER")
        retire(2103, "DAILY_REMINDER_FALLBACK")
        for (code in 2110..2116) retire(code, "DAILY_REMINDER")
        prefs.edit().putBoolean("plugin_migrated", true).apply()
    }

    // The user chooses a calendar, reminder offset and whether to save.
    // Never read calendar data or include ledger content in the intent.
    private fun openDailyCalendarDraft(start: Long): Boolean {
        val events = CalendarContract.Events.CONTENT_URI
        for (action in listOf(Intent.ACTION_INSERT, Intent.ACTION_EDIT)) {
            val draft = Intent(action).apply {
                if (action == Intent.ACTION_INSERT) data = events
                else type = "vnd.android.cursor.item/event"
                putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, start)
                putExtra(CalendarContract.EXTRA_EVENT_END_TIME, start + 5 * 60_000L)
                putExtra(CalendarContract.Events.TITLE, "记账提醒")
                putExtra(CalendarContract.Events.RRULE, "FREQ=DAILY")
                putExtra(CalendarContract.Events.AVAILABILITY, CalendarContract.Events.AVAILABILITY_FREE)
            }
            try {
                startActivity(draft)
                return true
            } catch (_: android.content.ActivityNotFoundException) {
                // Some devices expose only the older edit intent.
            } catch (_: SecurityException) {
                return false
            }
        }
        return false
    }

    private fun openNotificationSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return openAppPermissionSettings()
        val manager = getSystemService(android.app.NotificationManager::class.java)
        val channel = "ledger_reminders"
        val intent = if (manager.areNotificationsEnabled() && manager.getNotificationChannel(channel) != null) {
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_CHANNEL_ID, channel)
        } else {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
        }
        try {
            startActivity(intent.putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
        } catch (_: android.content.ActivityNotFoundException) {
            openAppPermissionSettings()
        }
    }

    private fun openAppPermissionSettings() {
        startActivity(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
            },
        )
    }

    private fun openFile(mimeTypes: List<String>, result: MethodChannel.Result) {
        if (fileResult != null) {
            result.error("picker_in_progress", "A file picker is already active", null)
            return
        }
        fileResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = if (mimeTypes.size == 1) mimeTypes.first() else "*/*"
            if (mimeTypes.size > 1) putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes.toTypedArray())
        }
        startActivityForResult(intent, REQUEST_OPEN_FILE)
    }

    private fun saveFile(name: String, mimeType: String, bytes: ByteArray, result: MethodChannel.Result) {
        if (fileResult != null) {
            result.error("picker_in_progress", "A file picker is already active", null)
            return
        }
        fileResult = result
        pendingSaveBytes = bytes
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, name)
        }
        startActivityForResult(intent, REQUEST_SAVE_FILE)
    }

    @Deprecated("Deprecated in Android SDK but required by FlutterActivity compatibility")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_OPEN_FILE && requestCode != REQUEST_SAVE_FILE) return
        val result = fileResult
        fileResult = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            pendingSaveBytes = null
            result?.success(null)
            return
        }
        val uri = data.data!!
        try {
            if (requestCode == REQUEST_SAVE_FILE) {
                contentResolver.openOutputStream(uri, "w")!!.use { it.write(pendingSaveBytes ?: ByteArray(0)) }
                pendingSaveBytes = null
                result?.success(true)
            } else {
                val bytes = contentResolver.openInputStream(uri)!!.use { it.readBytes() }
                    val name = displayName(uri)
                    val dataBytes = if (name.endsWith(".csv", ignoreCase = true) &&
                        runCatching { Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)) }.isFailure) {
                        java.nio.charset.Charset.forName("GB18030").newDecoder()
                            .decode(java.nio.ByteBuffer.wrap(bytes)).toString().toByteArray(Charsets.UTF_8)
                    } else bytes
                    result?.success(mapOf("name" to name, "bytes" to dataBytes))
            }
        } catch (error: Exception) {
            pendingSaveBytes = null
            result?.error("file_io_failed", error.message, null)
        }
    }

    private fun displayName(uri: Uri): String {
        var cursor: Cursor? = null
        return try {
            cursor = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            if (cursor != null && cursor.moveToFirst()) cursor.getString(0) else "import-file"
        } finally {
            cursor?.close()
        }
    }

    override fun onDestroy() {
        releaseSpeechRecognizer()
        speechChannel = null
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "com.junxu.yibi/notifications"
        private const val FILE_CHANNEL = "com.junxu.yibi/files"
        private const val SPEECH_CHANNEL = "com.junxu.yibi/speech"
        private const val LAUNCHER_ICON_CHANNEL = "com.junxu.yibi/launcher_icon"
        private const val APP_INFO_CHANNEL = "com.junxu.yibi/app_info"
        private const val LAUNCHER_ICON_PREFS = "launcher_icon"
        private const val LAUNCHER_ICON_LOG_TAG = "OneEntryIcon"
        private val LAUNCHER_ICON_KEYS = listOf(
            "teal",
            "indigo",
            "green",
            "blue",
            "cyan",
            "purple",
            "orange",
            "rose",
        )
        private const val REQUEST_OPEN_FILE = 902
        private const val REQUEST_SAVE_FILE = 903
        private const val REQUEST_RECORD_AUDIO = 904
        private const val SPEECH_LOG_TAG = "OneEntrySpeech"
    }
}
