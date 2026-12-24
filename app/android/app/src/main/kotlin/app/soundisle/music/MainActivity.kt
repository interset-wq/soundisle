package app.soundisle.music

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.PackageInstaller
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import com.ryanheise.audioservice.SoundisleAudioBridge
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

/**
 * Hosts Flutter and the embedded Go music core.
 *
 * The Go core is linked in as a gomobile AAR (see scripts/build_mobile_core.sh).
 * It is located through reflection so the project still compiles before the AAR
 * has been generated (for example during `flutter analyze` on a fresh checkout).
 */
class MainActivity : AudioServiceActivity() {
    private val channelName = "app.soundisle/backend"
    private val storageChannelName = "app.soundisle/storage"
    private val permissionChannelName = "app.soundisle/permissions"
    private val mediaChannelName = "app.soundisle/media"
    private val updateChannelName = "app.soundisle/update"
    private val toolsChannelName = "app.soundisle/tools"
    private val shareChannelName = "app.soundisle/share"
    private val backgroundChannelName = "app.soundisle/background"
    private val mainHandler = Handler(Looper.getMainLooper())
    private var platformTools: PlatformTools? = null

    private companion object {
        const val AUDIO_CHANNEL_ID = "app.soundisle.channel.audio"
        const val TEST_CHANNEL_ID = "app.soundisle.channel.test"
        const val TEST_NOTIFICATION_ID = 4301

        // audio_service uses this fixed id for the media notification.
        const val MEDIA_NOTIFICATION_ID = 1124

        // Public music folder for exports. The legacy folder is only read
        // during import so files exported by older releases are not lost.
        const val EXPORT_FOLDER = "Soundisle"
        const val LEGACY_EXPORT_FOLDER = "声屿"
        const val EXPORT_RELATIVE_PATH = "Music/Soundisle"
        const val LEGACY_EXPORT_RELATIVE_PATH = "Music/声屿"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result -> handle(call, result) }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, storageChannelName)
            .setMethodCallHandler { call, result -> handleStorage(call, result) }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, permissionChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestStartupPermissions" -> {
                        requestStartupPermissions()
                        result.success(true)
                    }
                    "notificationStatus" -> result.success(notificationStatus())
                    "requestNotificationPermission" -> {
                        requestNotificationPermission()
                        result.success(true)
                    }
                    "sendTestNotification" -> result.success(sendTestNotification())
                    "openChannelSettings" -> {
                        openChannelSettings()
                        result.success(true)
                    }
                    "openNotificationSettings" -> {
                        openNotificationSettings()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        val mediaChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mediaChannelName)
        mediaChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "stopSession" -> result.success(
                    SoundisleAudioBridge.stopSession(this)
                )
                "watchSession" -> result.success(
                    SoundisleAudioBridge.watchSession(this) {
                        // The engine may already be detaching when the service
                        // is destroyed; never let the callback crash the app.
                        try {
                            mediaChannel.invokeMethod("sessionStopped", null)
                        } catch (_: Exception) {
                        }
                    }
                )
                else -> result.notImplemented()
            }
        }
        platformTools = PlatformTools(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareText" -> shareText(call, result)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, backgroundChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setActive" -> setBackgroundTaskActive(call, result)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, updateChannelName)
            .also { UpdateInstallBridge.channel = it }
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Returns "started" when the install session was handed to the
                    // system, "permission" when the user still has to allow installs
                    // for this app, or a human readable error string.
                    "installApk" -> result.success(installApk(call))
                    "openInstallSettings" -> {
                        openInstallSettings()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Hands a downloaded APK to the system package installer.
     *
     * 首选 [PackageInstaller] 会话：APK 字节直接写进系统会话，不经过
     * FileProvider，也不依赖 ROM 是否注册 `ACTION_VIEW`，装成功还是被拦住由
     * [UpdateInstallReceiver] 回传。会话建立失败（少数 ROM 会拒绝）时退回
     * `ACTION_VIEW` intent，至少还能把系统安装器叫起来。
     */
    private fun installApk(call: MethodCall): String {
        val path = call.argument<String>("path")
        if (path.isNullOrBlank()) return "缺少安装包路径"
        val file = File(path)
        if (!file.isFile) return "安装包不存在，请重新下载"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            return "permission"
        }
        return try {
            commitInstallSession(file)
            "started"
        } catch (error: Throwable) {
            runCatching { openInstallerIntent(file) }
                .map { "started" }
                .getOrElse { error.message ?: "无法唤起系统安装器" }
        }
    }

    /** 把 APK 写进系统安装会话并提交，结果由 [UpdateInstallReceiver] 回调。 */
    private fun commitInstallSession(file: File) {
        val installer = packageManager.packageInstaller
        // 上一次等确认时进程被杀，会话仍归系统所有；开新会话前先清掉遗留的。
        installer.mySessions.forEach { session ->
            runCatching { installer.abandonSession(session.sessionId) }
        }
        val params = PackageInstaller.SessionParams(
            PackageInstaller.SessionParams.MODE_FULL_INSTALL,
        ).apply {
            setAppPackageName(packageName)
            setSize(file.length())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                setInstallReason(PackageManager.INSTALL_REASON_USER)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                // 只是请求；不是 installer of record 或 ROM 强制确认时仍会回调
                // PENDING_USER_ACTION。
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                setPackageSource(PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE)
            }
        }
        var sessionId = -1
        var committed = false
        try {
            sessionId = installer.createSession(params)
            installer.openSession(sessionId).use { session ->
                file.inputStream().use { input ->
                    session.openWrite("base.apk", 0, file.length()).use { output ->
                        input.copyTo(output, 64 * 1024)
                        output.flush()
                        session.fsync(output)
                    }
                }
                val result = UpdateInstallReceiver.resultIntent(this, sessionId)
                session.commit(result.intentSender)
                committed = true
            }
        } catch (error: Throwable) {
            // commit 之后会话就归系统管了，close 失败也不能再 abandon。
            if (sessionId >= 0 && !committed) {
                runCatching { installer.abandonSession(sessionId) }
            }
            throw error
        }
    }

    /** 兜底路径：用 FileProvider 交给系统安装器。 */
    private fun openInstallerIntent(file: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    /** Opens the per-app "install unknown apps" switch. */
    private fun openInstallSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
            .setData(Uri.parse("package:$packageName"))
        runCatching { startActivity(intent) }
    }

    private fun setBackgroundTaskActive(call: MethodCall, result: MethodChannel.Result) {
        val active = call.argument<Boolean>("active") ?: false
        val title = call.argument<String>("title") ?: "声屿正在处理任务"
        val text = call.argument<String>("text") ?: "下载或导出进行中，离开应用后会继续"
        try {
            if (active) {
                BackgroundTaskService.start(this, title, text)
            } else {
                BackgroundTaskService.stop(this)
            }
            result.success(true)
        } catch (error: Throwable) {
            // Never fail the Dart side because of a platform notification issue.
            result.success(false)
        }
    }

    /** Opens the system share sheet with plain text (song or playlist info). */
    private fun shareText(call: MethodCall, result: MethodChannel.Result) {
        val text = call.argument<String>("text")
        if (text.isNullOrBlank()) {
            result.error("bad_args", "text is required", null)
            return
        }
        val subject = call.argument<String>("subject")
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, text)
            if (!subject.isNullOrBlank()) putExtra(Intent.EXTRA_SUBJECT, subject)
        }
        try {
            startActivity(Intent.createChooser(send, "分享"))
            result.success(true)
        } catch (error: Throwable) {
            result.error("share_failed", error.message ?: "无法打开系统分享", null)
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> startCore(call, result)
            "stop" -> {
                try {
                    coreClass().getMethod("stop").invoke(null)
                    result.success(true)
                } catch (error: Throwable) {
                    result.success(true)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun handleStorage(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "exportAudio" -> exportAudio(call, result)
            "exportDocument" -> exportDocument(call, result)
            "importExported" -> importExported(call, result)
            "importPickedAudio" -> importPickedAudio(call, result)
            else -> result.notImplemented()
        }
    }

    /** Reports why the media notification may be missing (permission/channel). */
    private fun notificationStatus(): Map<String, Any> {
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ActivityCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        val channel = manager.getNotificationChannel(AUDIO_CHANNEL_ID)
        val active = manager.activeNotifications
        val mediaActive = active.any { it.id == MEDIA_NOTIFICATION_ID }
        return mapOf(
            "granted" to (granted && manager.areNotificationsEnabled()),
            "permissionGranted" to granted,
            "appEnabled" to manager.areNotificationsEnabled(),
            "channelExists" to (channel != null),
            "channelImportance" to (channel?.importance ?: -1),
            "activeNotifications" to active.size,
            "mediaNotificationActive" to mediaActive,
            "channelEnabled" to (channel == null || channel.importance > 0),
        )
    }

    /**
     * Asks for the Android 13+ notification permission again. Safe to call on
     * every playback: the system ignores it once the permission is granted and
     * simply returns the current state after a permanent denial.
     */
    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (ActivityCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            4203,
        )
    }

    /**
     * Posts a normal notification so the user can tell whether notifications
     * work at all on this device, independently of the media session.
     */
    private fun sendTestNotification(): Map<String, Any> {
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val permissionGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ActivityCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        if (!permissionGranted) {
            return mapOf("posted" to false, "reason" to "permission")
        }
        if (!manager.areNotificationsEnabled()) {
            return mapOf("posted" to false, "reason" to "app_disabled")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val existing = manager.getNotificationChannel(TEST_CHANNEL_ID)
            if (existing == null) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        TEST_CHANNEL_ID,
                        "通知测试",
                        NotificationManager.IMPORTANCE_DEFAULT,
                    ).apply {
                        description = "用于确认通知权限与显示是否正常"
                    },
                )
            } else if (existing.importance == NotificationManager.IMPORTANCE_NONE) {
                return mapOf("posted" to false, "reason" to "channel_disabled")
            }
        }
        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val contentIntent = if (launch != null) {
            PendingIntent.getActivity(
                this,
                0,
                launch,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        } else {
            null
        }
        val notification = NotificationCompat.Builder(this, TEST_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_soundisle)
            .setContentTitle("声屿通知测试")
            .setContentText("能看到这条通知，说明通知权限与渠道正常")
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
            .build()
        manager.notify(TEST_NOTIFICATION_ID, notification)
        return mapOf("posted" to true, "reason" to "ok")
    }

    /** Opens the system screen for the media notification channel. */
    private fun openChannelSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, AUDIO_CHANNEL_ID)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(Uri.parse("package:$packageName"))
        }
        runCatching { startActivity(intent) }
    }

    /**
     * Android 13+ needs an explicit notification permission before the media
     * session can show playback controls. Android 9 and older need write access
     * so downloads can be exported to the public Music folder.
     */
    private fun requestStartupPermissions() {
        val wanted = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            wanted.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.P) {
            wanted.add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
        }
        val missing = wanted.filter {
            ActivityCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isNotEmpty()) {
            ActivityCompat.requestPermissions(this, missing.toTypedArray(), 4201)
        }
    }

    private fun openNotificationSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(Uri.parse("package:$packageName"))
        }
        startActivity(intent)
    }

    /**
     * Copies a downloaded file from the app-private directory into the shared
     * Music collection so file managers and other music apps can see it.
     */
    private fun exportAudio(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path")
        val fileName = call.argument<String>("fileName")
        val mimeType = call.argument<String>("mimeType") ?: "audio/mpeg"
        if (path.isNullOrBlank() || fileName.isNullOrBlank()) {
            result.error("bad_args", "path and fileName are required", null)
            return
        }
        val source = File(path)
        if (!source.isFile) {
            result.error("missing_file", "下载文件不存在：$path", null)
            return
        }
        Thread {
            try {
                val location = exportToMediaStore(source, fileName, mimeType)
                // Lyrics and cover art live next to the private audio file.
                // Publish them too so a file manager / other player sees the
                // complete download, not just the bare track.
                exportSidecars(source, fileName)
                mainHandler.post { result.success(location) }
            } catch (error: Throwable) {
                val message = error.message ?: error.toString()
                mainHandler.post { result.error("export_failed", message, null) }
            }
        }.start()
    }

    /**
     * Saves a small UTF-8 text document (for example a backup JSON) into the
     * shared Downloads collection so file managers can find it and the user
     * can move it to another device.
     */
    private fun exportDocument(call: MethodCall, result: MethodChannel.Result) {
        val fileName = call.argument<String>("fileName")
        val content = call.argument<String>("content")
        val mimeType = call.argument<String>("mimeType") ?: "application/json"
        if (fileName.isNullOrBlank() || fileName.contains('/') || fileName.contains('\\') || content == null) {
            result.error("bad_args", "fileName and content are required", null)
            return
        }
        Thread {
            try {
                val location = exportTextDocument(fileName, content, mimeType)
                mainHandler.post { result.success(location) }
            } catch (error: Throwable) {
                val message = error.message ?: error.toString()
                mainHandler.post { result.error("export_failed", message, null) }
            }
        }.start()
    }

    private fun exportTextDocument(fileName: String, content: String, mimeType: String): String {
        val bytes = content.toByteArray(Charsets.UTF_8)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val relative = "${Environment.DIRECTORY_DOWNLOADS}/$EXPORT_FOLDER/"
            val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
            runCatching {
                contentResolver.delete(
                    collection,
                    "${MediaStore.Downloads.RELATIVE_PATH}=? AND ${MediaStore.Downloads.DISPLAY_NAME}=?",
                    arrayOf(relative, fileName),
                )
            }
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                put(MediaStore.Downloads.RELATIVE_PATH, relative)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(collection, values)
                ?: throw IOException("无法在下载目录中创建文件")
            try {
                contentResolver.openOutputStream(uri)?.use { output -> output.write(bytes) }
                    ?: throw IOException("无法写入下载目录")
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
            } catch (error: Throwable) {
                contentResolver.delete(uri, null, null)
                throw error
            }
            return "${Environment.DIRECTORY_DOWNLOADS}/$EXPORT_FOLDER/$fileName"
        }
        val base = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir
        val dir = File(base, EXPORT_FOLDER).apply { mkdirs() }
        val target = File(dir, fileName)
        target.writeBytes(bytes)
        return target.absolutePath
    }

    private fun exportToMediaStore(source: File, fileName: String, mimeType: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            // Every app start re-exports finished downloads. When the published
            // copy already has the same size, leave it alone instead of deleting
            // and rewriting the whole file (and triggering a media rescan).
            if (mediaStoreEntryMatches(collection, fileName, source.length())) {
                return "$EXPORT_RELATIVE_PATH/$fileName"
            }
            // Re-exporting a changed file must not leave "Song (1).mp3" behind.
            runCatching {
                contentResolver.delete(
                    collection,
                    "${MediaStore.Audio.Media.RELATIVE_PATH}=? AND ${MediaStore.Audio.Media.DISPLAY_NAME}=?",
                    arrayOf("$EXPORT_RELATIVE_PATH/", fileName),
                )
            }
            val values = ContentValues().apply {
                put(MediaStore.Audio.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Audio.Media.MIME_TYPE, mimeType)
                put(MediaStore.Audio.Media.RELATIVE_PATH, EXPORT_RELATIVE_PATH)
                put(MediaStore.Audio.Media.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(collection, values)
                ?: throw IOException("无法在系统音乐库中创建文件")
            try {
                contentResolver.openOutputStream(uri)?.use { output ->
                    source.inputStream().use { input -> input.copyTo(output, 128 * 1024) }
                } ?: throw IOException("无法写入系统音乐库")
                values.clear()
                values.put(MediaStore.Audio.Media.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
            } catch (error: Throwable) {
                contentResolver.delete(uri, null, null)
                throw error
            }
            return "$EXPORT_RELATIVE_PATH/$fileName"
        }
        @Suppress("DEPRECATION")
        val musicDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC)
        val targetDir = File(musicDir, EXPORT_FOLDER).apply { mkdirs() }
        val target = File(targetDir, fileName)
        if (isUpToDateCopy(source, target)) return target.absolutePath
        source.inputStream().use { input ->
            target.outputStream().use { output -> input.copyTo(output, 128 * 1024) }
        }
        MediaScannerConnection.scanFile(this, arrayOf(target.absolutePath), arrayOf(mimeType), null)
        return target.absolutePath
    }

    /** Checks a MediaStore collection for an entry with the same name and size. */
    private fun mediaStoreEntryMatches(collection: Uri, fileName: String, size: Long): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        val projection = arrayOf(MediaStore.MediaColumns.SIZE)
        val selection =
            "${MediaStore.MediaColumns.RELATIVE_PATH}=? AND ${MediaStore.MediaColumns.DISPLAY_NAME}=?"
        return runCatching {
            contentResolver.query(
                collection,
                projection,
                selection,
                arrayOf("$EXPORT_RELATIVE_PATH/", fileName),
                null,
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    if (cursor.getLong(0) == size) return@use true
                }
                false
            } ?: false
        }.getOrDefault(false)
    }

    /** True when [target] already holds an unchanged copy of [source]. */
    private fun isUpToDateCopy(source: File, target: File): Boolean =
        target.isFile &&
            target.length() == source.length() &&
            target.lastModified() >= source.lastModified()

    /** Publishes `.lrc` and `<name>.cover.*` next to the exported audio file. */
    private fun exportSidecars(source: File, audioFileName: String) {
        val sourceBase = File(
            source.parentFile,
            source.name.substringBeforeLast('.', source.name),
        ).absolutePath
        val targetBase = audioFileName.substringBeforeLast('.', audioFileName)
        val items = mutableListOf<Pair<File, String>>()
        File("$sourceBase.lrc").takeIf { it.isFile }?.let { items.add(it to "$targetBase.lrc") }
        for (ext in listOf("jpg", "jpeg", "png", "webp", "gif")) {
            File("$sourceBase.cover.$ext").takeIf { it.isFile }?.let {
                items.add(it to "$targetBase.cover.$ext")
            }
        }
        for ((file, name) in items) {
            // A missing lyric/cover must never fail the audio export.
            runCatching { exportSidecarToMediaStore(file, name) }
        }
    }

    private fun exportSidecarToMediaStore(source: File, fileName: String) {
        val extension = fileName.substringAfterLast('.', "").lowercase()
        val mime = when (extension) {
            "lrc" -> "text/plain"
            "png" -> "image/png"
            "webp" -> "image/webp"
            "gif" -> "image/gif"
            else -> "image/jpeg"
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            // Sidecars rarely change after a download finishes; skip the
            // rewrite when the published copy already matches.
            if (mediaStoreEntryMatches(collection, fileName, source.length())) return
            runCatching {
                contentResolver.delete(
                    collection,
                    "${MediaStore.MediaColumns.RELATIVE_PATH}=? AND ${MediaStore.MediaColumns.DISPLAY_NAME}=?",
                    arrayOf("$EXPORT_RELATIVE_PATH/", fileName),
                )
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, EXPORT_RELATIVE_PATH)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(collection, values)
                ?: throw IOException("无法在系统音乐目录中创建 $fileName")
            try {
                contentResolver.openOutputStream(uri)?.use { output ->
                    source.inputStream().use { input -> input.copyTo(output, 64 * 1024) }
                } ?: throw IOException("无法写入 $fileName")
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
            } catch (error: Throwable) {
                contentResolver.delete(uri, null, null)
                throw error
            }
            return
        }
        @Suppress("DEPRECATION")
        val musicDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC)
        val targetDir = File(musicDir, EXPORT_FOLDER).apply { mkdirs() }
        val target = File(targetDir, fileName)
        if (isUpToDateCopy(source, target)) return
        source.inputStream().use { input ->
            target.outputStream().use { output -> input.copyTo(output, 64 * 1024) }
        }
        MediaScannerConnection.scanFile(this, arrayOf(target.absolutePath), arrayOf(mime), null)
    }

    private class ImportCandidate(
        val name: String,
        val size: Long,
        val open: () -> java.io.InputStream,
    )

    private data class PendingImport(val dir: String, val result: MethodChannel.Result)

    private data class PendingAudioPick(val dir: String, val result: MethodChannel.Result)

    private var pendingImport: PendingImport? = null

    private var pendingAudioPick: PendingAudioPick? = null

    private fun audioReadPermission(): String = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> Manifest.permission.READ_MEDIA_AUDIO
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> Manifest.permission.READ_EXTERNAL_STORAGE
        else -> Manifest.permission.WRITE_EXTERNAL_STORAGE
    }

    /**
     * Copies tracks that were exported to `Music/Soundisle` (or the legacy
     * `Music/声屿` folder) back into the app-private download directory.
     * Uninstalling clears the private directory, so this is how a fresh
     * install restores the local library.
     */
    private fun importExported(call: MethodCall, result: MethodChannel.Result) {
        val dir = call.argument<String>("dir")
        if (dir.isNullOrBlank()) {
            result.error("bad_args", "dir is required", null)
            return
        }
        val permission = audioReadPermission()
        val granted = ActivityCompat.checkSelfPermission(this, permission) ==
            PackageManager.PERMISSION_GRANTED
        if (!granted) {
            pendingImport?.result?.error("superseded", "新的导入请求已开始", null)
            pendingImport = PendingImport(dir, result)
            ActivityCompat.requestPermissions(this, arrayOf(permission), 4302)
            return
        }
        runImport(dir, result)
    }

    /**
     * Opens the system document picker filtered to audio and streams the chosen
     * files into the app-private download directory (the local library root).
     * Streaming avoids loading whole tracks into memory the way file_selector
     * does on Android.
     */
    private fun importPickedAudio(call: MethodCall, result: MethodChannel.Result) {
        val dir = call.argument<String>("dir")
        if (dir.isNullOrBlank()) {
            result.error("bad_args", "dir is required", null)
            return
        }
        pendingAudioPick?.result?.error("superseded", "新的导入已开始", null)
        val pending = PendingAudioPick(dir, result)
        pendingAudioPick = pending
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "audio/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, 4303)
        } catch (error: Throwable) {
            if (pendingAudioPick === pending) pendingAudioPick = null
            result.error("picker_unavailable", error.message ?: "无法打开文件选择器", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 4303) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val pending = pendingAudioPick ?: return
        pendingAudioPick = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            pending.result.success(null)
            return
        }
        val uris = mutableListOf<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (index in 0 until clip.itemCount) {
                uris.add(clip.getItemAt(index).uri)
            }
        }
        data.data?.let { uris.add(it) }
        if (uris.isEmpty()) {
            pending.result.success(null)
            return
        }
        Thread {
            try {
                val summary = importPickedUris(uris, File(pending.dir))
                mainHandler.post { pending.result.success(summary) }
            } catch (error: Throwable) {
                mainHandler.post {
                    pending.result.error(
                        "import_failed",
                        error.message ?: error.toString(),
                        null,
                    )
                }
            }
        }.start()
    }

    private fun importPickedUris(uris: List<Uri>, targetDir: File): Map<String, Any> {
        if (!targetDir.isDirectory && !targetDir.mkdirs()) {
            throw IOException("无法创建本地曲库目录：${targetDir.absolutePath}")
        }
        targetDir.listFiles()
            ?.filter { it.isFile && it.name.endsWith(".import") }
            ?.forEach { it.delete() }
        var imported = 0
        var skipped = 0
        var failed = 0
        for (uri in uris) {
            var staging: File? = null
            try {
                val name = queryPickName(uri)
                if (name.isNullOrBlank() || !isAudioName(name)) {
                    failed++
                    continue
                }
                val temp = File(targetDir, "picked-${System.nanoTime()}.import")
                staging = temp
                contentResolver.openInputStream(uri)?.use { input ->
                    temp.outputStream().use { output -> input.copyTo(output, 128 * 1024) }
                } ?: throw IOException("无法读取 $name")
                val target = resolveImportTarget(targetDir, name, temp.length())
                if (target == null) {
                    temp.delete()
                    skipped++
                    continue
                }
                if (!temp.renameTo(target)) {
                    throw IOException("无法写入 ${target.name}")
                }
                staging = null
                imported++
            } catch (_: Throwable) {
                staging?.delete()
                failed++
            }
        }
        return mapOf(
            "found" to uris.size,
            "imported" to imported,
            "skipped" to skipped,
            "failed" to failed,
        )
    }

    private fun queryPickName(uri: Uri): String? {
        contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0) return cursor.getString(index)
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != 4302) return
        val pending = pendingImport ?: return
        pendingImport = null
        val granted = grantResults.isNotEmpty() &&
            grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        if (granted) {
            runImport(pending.dir, pending.result)
        } else {
            pending.result.error(
                "permission_denied",
                "需要「音乐和音频」权限才能读取 Music/Soundisle 中的文件",
                null,
            )
        }
    }

    private fun runImport(dir: String, result: MethodChannel.Result) {
        Thread {
            try {
                val summary = importFromMusicFolder(File(dir))
                mainHandler.post { result.success(summary) }
            } catch (error: Throwable) {
                mainHandler.post {
                    result.error("import_failed", error.message ?: error.toString(), null)
                }
            }
        }.start()
    }

    private fun importFromMusicFolder(targetDir: File): Map<String, Any> {
        if (!targetDir.isDirectory && !targetDir.mkdirs()) {
            throw IOException("无法创建下载目录：${targetDir.absolutePath}")
        }
        // Leftovers from an interrupted import.
        targetDir.listFiles()
            ?.filter { it.isFile && it.name.endsWith(".import") }
            ?.forEach { it.delete() }
        val candidates = listExportedAudio()
        var imported = 0
        var skipped = 0
        var failed = 0
        for (candidate in candidates) {
            var temp: File? = null
            try {
                val target = resolveImportTarget(targetDir, candidate.name, candidate.size)
                if (target == null) {
                    skipped++
                    continue
                }
                // Stage under a temp name so an interrupted import never shows
                // up as a truncated song in the local library.
                val staging = File(targetDir, target.name + ".import")
                temp = staging
                staging.delete()
                candidate.open().use { input ->
                    staging.outputStream().use { output -> input.copyTo(output, 128 * 1024) }
                }
                if (!staging.renameTo(target)) {
                    throw IOException("无法写入 ${target.name}")
                }
                imported++
            } catch (_: Throwable) {
                temp?.delete()
                failed++
            }
        }
        // Bring back lyrics/cover art saved next to the exported tracks. These
        // are optional: a missing or unreadable sidecar never fails an import.
        runCatching { importSidecars(targetDir) }
        return mapOf(
            "found" to candidates.size,
            "imported" to imported,
            "skipped" to skipped,
            "failed" to failed,
        )
    }

    /** Returns null when an identical file is already imported. */
    private fun resolveImportTarget(dir: File, rawName: String, size: Long): File? {
        val name = rawName.substringAfterLast('/').substringAfterLast('\\').ifBlank { "audio.mp3" }
        val base = File(name).nameWithoutExtension.ifBlank { "audio" }
        val ext = File(name).extension.ifBlank { "mp3" }
        for (index in 0..99) {
            val candidate = File(dir, if (index == 0) "$base.$ext" else "$base ($index).$ext")
            if (!candidate.exists()) return candidate
            if (candidate.isFile && candidate.length() == size) return null
        }
        throw IOException("同名文件过多：$base.$ext")
    }

    private fun listExportedAudio(): List<ImportCandidate> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val out = mutableListOf<ImportCandidate>()
            val projection = arrayOf(
                MediaStore.Audio.Media._ID,
                MediaStore.Audio.Media.DISPLAY_NAME,
                MediaStore.Audio.Media.SIZE,
            )
            val selection =
                "${MediaStore.Audio.Media.RELATIVE_PATH} LIKE ? OR ${MediaStore.Audio.Media.RELATIVE_PATH} LIKE ?"
            contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                projection,
                selection,
                arrayOf("$EXPORT_RELATIVE_PATH/%", "$LEGACY_EXPORT_RELATIVE_PATH/%"),
                null,
            )?.use { cursor ->
                val idColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val nameColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME)
                val sizeColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
                while (cursor.moveToNext()) {
                    val name = cursor.getString(nameColumn) ?: continue
                    if (!isAudioName(name)) continue
                    val uri = ContentUris.withAppendedId(
                        MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                        cursor.getLong(idColumn),
                    )
                    out.add(
                        ImportCandidate(name, cursor.getLong(sizeColumn)) {
                            contentResolver.openInputStream(uri)
                                ?: throw IOException("无法读取 $name")
                        },
                    )
                }
            }
            return out
        }
        val musicDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC)
        return listOf(EXPORT_FOLDER, LEGACY_EXPORT_FOLDER)
            .map { File(musicDir, it) }
            .filter { it.isDirectory }
            .flatMap { it.listFiles()?.toList().orEmpty() }
            .filter { it.isFile && isAudioName(it.name) }
            .map { file ->
                ImportCandidate(file.name, file.length()) { file.inputStream() }
            }
    }

    private fun isAudioName(name: String): Boolean =
        name.substringAfterLast('.', "").lowercase() in setOf(
            "mp3", "flac", "m4a", "aac", "ogg", "opus", "wav", "wma",
        )

    private data class SidecarCandidate(
        val name: String,
        val size: Long,
        val open: () -> java.io.InputStream,
    )

    private fun listExportedSidecars(): List<SidecarCandidate> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val out = mutableListOf<SidecarCandidate>()
            val projection = arrayOf(
                MediaStore.MediaColumns._ID,
                MediaStore.MediaColumns.DISPLAY_NAME,
                MediaStore.MediaColumns.SIZE,
            )
            val selection =
                "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ? OR ${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?"
            runCatching {
                contentResolver.query(
                    MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
                    projection,
                    selection,
                    arrayOf("$EXPORT_RELATIVE_PATH/%", "$LEGACY_EXPORT_RELATIVE_PATH/%"),
                    null,
                )?.use { cursor ->
                    val idColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                    val nameColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
                    val sizeColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
                    val collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                    while (cursor.moveToNext()) {
                        val name = cursor.getString(nameColumn) ?: continue
                        if (!isSidecarName(name)) continue
                        val uri = ContentUris.withAppendedId(collection, cursor.getLong(idColumn))
                        out.add(
                            SidecarCandidate(name, cursor.getLong(sizeColumn)) {
                                contentResolver.openInputStream(uri)
                                    ?: throw IOException("无法读取 $name")
                            },
                        )
                    }
                }
            }
            return out
        }
        val musicDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC)
        return listOf(EXPORT_FOLDER, LEGACY_EXPORT_FOLDER)
            .map { File(musicDir, it) }
            .filter { it.isDirectory }
            .flatMap { it.listFiles()?.toList().orEmpty() }
            .filter { it.isFile && isSidecarName(it.name) }
            .map { file ->
                SidecarCandidate(file.name, file.length()) { file.inputStream() }
            }
    }

    private fun isSidecarName(name: String): Boolean =
        name.endsWith(".lrc", ignoreCase = true) || name.contains(".cover.", ignoreCase = true)

    private fun importSidecars(targetDir: File) {
        // Build the audio stem set once; checking every sidecar against every
        // audio file would turn a 1000-file library into a quadratic scan.
        val audioStems = targetDir.listFiles()
            ?.asSequence()
            ?.filter { it.isFile && isAudioName(it.name) }
            ?.map { it.name.substringBeforeLast('.', it.name) }
            ?.toSet()
            ?: emptySet()
        if (audioStems.isEmpty()) return
        for (sidecar in listExportedSidecars()) {
            val name = sidecar.name.substringAfterLast('/').substringAfterLast('\\')
            if (name.isBlank()) continue
            val stem = when {
                name.endsWith(".lrc", ignoreCase = true) -> name.dropLast(4)
                else -> name.substringBeforeLast(".cover.", "")
            }
            if (stem.isBlank()) continue
            // Only restore a sidecar when its audio file is present locally;
            // otherwise it would be an orphan the library cannot use.
            if (stem !in audioStems) continue

            val target = File(targetDir, name)
            if (target.isFile && target.length() == sidecar.size) continue
            try {
                val staging = File(targetDir, "$name.import")
                staging.delete()
                sidecar.open().use { input ->
                    staging.outputStream().use { output -> input.copyTo(output, 64 * 1024) }
                }
                if (!staging.renameTo(target)) throw IOException("无法写入 $name")
            } catch (_: Throwable) {
                // Keep the existing sidecar if any; audio import already won.
            }
        }
    }

    private fun startCore(call: MethodCall, result: MethodChannel.Result) {
        val dataDir = call.argument<String>("dataDir")
        val token = call.argument<String>("token")
        if (dataDir.isNullOrBlank() || token.isNullOrBlank()) {
            result.error("bad_args", "dataDir and token are required", null)
            return
        }
        Thread {
            try {
                val dir = File(dataDir).apply { mkdirs() }
                val method = coreClass().getMethod("start", String::class.java, String::class.java)
                val port = (method.invoke(null, dir.absolutePath, token) as Number).toInt()
                mainHandler.post { result.success(port) }
            } catch (error: Throwable) {
                val message = when {
                    error is ClassNotFoundException ->
                        "音乐核心未集成：请先运行 scripts/build_mobile_core.sh android 生成 AAR"
                    error.cause != null -> error.cause!!.message ?: error.cause.toString()
                    else -> error.message ?: error.toString()
                }
                mainHandler.post { result.error("core_error", message, null) }
            }
        }.start()
    }

    // gomobile appends the Go package name to -javapkg, so the generated class
    // lives at app.soundisle.core.mobile.Mobile.
    private fun coreClass(): Class<*> = Class.forName("app.soundisle.core.mobile.Mobile")
}
