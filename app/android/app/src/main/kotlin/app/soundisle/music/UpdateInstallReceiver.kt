package app.soundisle.music

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build

/**
 * 接收 [PackageInstaller] 会话的安装结果，并转给 Flutter 侧。
 *
 * 走系统会话而不是 `ACTION_VIEW` intent 的原因：intent 只告诉我们「系统安装器
 * 打开了」，装成功、被拦住、签名冲突都无从得知；会话的回调里这些状态齐全。
 * 这个接收器写进清单（静态注册），进程被杀后系统仍能把它拉起来。
 */
class UpdateInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_INSTALL_STATUS) return
        val status = intent.getIntExtra(
            PackageInstaller.EXTRA_STATUS,
            PackageInstaller.STATUS_FAILURE,
        )
        val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE).orEmpty()
        when (status) {
            // 系统要求用户点一下确认，这是正常流程而不是失败。
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                UpdateInstallBridge.report("pending", "等待系统确认安装")
                confirmationIntent(context, intent)?.let { confirm ->
                    runCatching {
                        context.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                }
            }

            PackageInstaller.STATUS_SUCCESS -> {
                UpdateInstallBridge.report("success", "更新包已安装")
            }

            else -> UpdateInstallBridge.report("failed", describe(status, message))
        }
    }

    private fun confirmationIntent(context: Context, intent: Intent): Intent? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_INTENT)
        }

    /** 把系统状态码翻成一句能显示给用户的话。 */
    private fun describe(status: Int, message: String): String {
        val detail = if (message.isBlank()) "" else "：$message"
        return when (status) {
            PackageInstaller.STATUS_FAILURE_BLOCKED -> "安装被系统阻止，可能还没开启「安装未知应用」$detail"
            PackageInstaller.STATUS_FAILURE_ABORTED -> "安装已取消"
            PackageInstaller.STATUS_FAILURE_INVALID -> "安装包无效，请重新下载"
            PackageInstaller.STATUS_FAILURE_CONFLICT -> "与已安装版本的签名或包名不一致，需要先卸载$detail"
            PackageInstaller.STATUS_FAILURE_STORAGE -> "存储空间不足，无法完成安装"
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "安装包与当前系统不兼容$detail"
            else -> "安装失败$detail"
        }
    }

    companion object {
        const val ACTION_INSTALL_STATUS = "app.soundisle.music.action.INSTALL_STATUS"

        /**
         * 结果回传用的 PendingIntent。显式组件 + 可变标志：Android 12 起
         * 隐式的 mutable PendingIntent 会被系统拒绝。
         */
        fun resultIntent(context: Context, sessionId: Int): PendingIntent {
            val intent = Intent(context, UpdateInstallReceiver::class.java)
                .setAction(ACTION_INSTALL_STATUS)
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                flags = flags or PendingIntent.FLAG_MUTABLE
            }
            return PendingIntent.getBroadcast(context, sessionId, intent, flags)
        }
    }
}

/**
 * Flutter 通道的持有者。接收器与 Activity 不在同一个对象里，靠这个小桥接
 * 把结果交回 Dart；Activity 不存在（进程被杀）时静默丢弃，下次启动会重新检查。
 */
object UpdateInstallBridge {
    @Volatile
    var channel: io.flutter.plugin.common.MethodChannel? = null

    fun report(status: String, message: String) {
        val current = channel ?: return
        runCatching {
            current.invokeMethod("installStatus", mapOf("status" to status, "message" to message))
        }
    }
}