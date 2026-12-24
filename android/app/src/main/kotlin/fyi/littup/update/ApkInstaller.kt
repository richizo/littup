package fyi.littup.update

import android.app.Activity
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.Settings
import android.system.ErrnoException
import android.system.OsConstants
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

private class InstallFailure(val code: String) : Exception(code)

/**
 * Installs the update APK through PackageInstaller. The path is fixed and
 * never comes from Dart, and the APK is checked here (package, version,
 * versionCode, signing certificate) before the system prompt is ever shown.
 */
class ApkInstaller(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "fyi.littup/update"

        @Volatile
        var current: ApkInstaller? = null
    }

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var channel: MethodChannel? = null

    // Touched on the main thread only. [attempt] changes on every install,
    // prepareTarget and clear, so a late callback from an older attempt can
    // never answer or commit the current one.
    private var pendingResult: MethodChannel.Result? = null
    private var sessionId = -1
    private var attempt = 0

    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL).also { it.setMethodCallHandler(this) }
        current = this
    }

    fun dispose() {
        channel?.setMethodCallHandler(null)
        channel = null
        if (current === this) current = null
        pendingResult = null
        worker.shutdown()
    }

    private val updateDir get() = File(activity.cacheDir, "updates")
    private val apk get() = File(updateDir, "update.apk")

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "canInstall" -> result.success(canInstall())
            "openInstallSettings" -> openInstallSettings(result)
            "prepareTarget" -> prepareTarget(result)
            "verify" -> {
                val version = call.argument<String>("versionName")
                runOnWorker(result) { verify(version) }
            }
            "install" -> install(
                call.argument<String>("versionName"),
                call.argument<String>("sha256"),
                call.argument<Number>("size")?.toLong(),
                result,
            )
            "clear" -> {
                resetAttempt()
                abandonSessions()
                apk.delete()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // Before API 26 there is no per-app "unknown sources" switch.
    private fun canInstall() =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            activity.packageManager.canRequestPackageInstalls()

    private fun openInstallSettings(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${activity.packageName}"),
            )
            try {
                activity.startActivity(intent)
            } catch (e: Exception) {
                result.error("failed", null, null)
                return
            }
        }
        result.success(null)
    }

    private fun resetAttempt() {
        attempt++
        sessionId = -1
        pendingResult?.error("aborted", null, null)
        pendingResult = null
    }

    private fun prepareTarget(result: MethodChannel.Result) {
        resetAttempt()
        try {
            updateDir.mkdirs()
            apk.delete()
            result.success(apk.absolutePath)
        } catch (e: Exception) {
            result.error("failed", null, null)
        }
    }

    private fun runOnWorker(result: MethodChannel.Result, block: () -> Unit) {
        worker.execute {
            val code = try {
                block()
                null
            } catch (e: InstallFailure) {
                e.code
            } catch (e: Exception) {
                if (isNoSpace(e)) "storage" else "failed"
            }
            main.post {
                if (code == null) result.success(null) else result.error(code, null, null)
            }
        }
    }

    private fun signingFlags(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            // Android 9 may return null signingInfo for an archive unless the
            // legacy flag is also set; both are requested.
            @Suppress("DEPRECATION")
            PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES
        } else {
            @Suppress("DEPRECATION")
            PackageManager.GET_SIGNATURES
        }

    private fun versionCodeOf(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }

    @Suppress("DEPRECATION")
    private fun legacySignatures(info: PackageInfo): Set<Signature> =
        info.signatures?.toSet() ?: emptySet()

    private fun verify(versionName: String?) {
        val file = apk
        if (!file.isFile || versionName.isNullOrEmpty()) throw InstallFailure("unreadable")
        val pm = activity.packageManager
        val flags = signingFlags()
        @Suppress("DEPRECATION")
        val archive = pm.getPackageArchiveInfo(file.absolutePath, flags)
            ?: throw InstallFailure("unreadable")
        if (archive.packageName != activity.packageName) throw InstallFailure("wrong_package")
        if (archive.versionName != versionName) throw InstallFailure("wrong_version")
        @Suppress("DEPRECATION")
        val installed = pm.getPackageInfo(activity.packageName, flags)
        if (versionCodeOf(archive) <= versionCodeOf(installed)) throw InstallFailure("not_newer")
        if (!sameSigner(archive, installed)) throw InstallFailure("wrong_signature")
    }

    private fun sameSigner(archive: PackageInfo, installed: PackageInfo): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val archiveSigning = archive.signingInfo
            val installedSigning = installed.signingInfo
            if (archiveSigning != null && installedSigning != null) {
                if (archiveSigning.hasMultipleSigners() || installedSigning.hasMultipleSigners()) {
                    return false
                }
                // The installed certificate may be an older one that the new
                // APK's lineage still carries (legitimate key rotation).
                val history = archiveSigning.signingCertificateHistory ?: return false
                val currentInstalled = installedSigning.apkContentsSigners.singleOrNull()
                    ?: return false
                return history.any { it == currentInstalled }
            }
        }
        // Legacy comparison: on API 28+ only when the installed app has never
        // rotated its key; otherwise the same-bytes check could accept an APK
        // signed by an older certificate of the lineage.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            installed.signingInfo?.hasPastSigningCertificates() == true
        ) {
            return false
        }
        val a = legacySignatures(archive)
        val b = legacySignatures(installed)
        return a.isNotEmpty() && a == b
    }

    private fun install(
        versionName: String?,
        sha256: String?,
        size: Long?,
        result: MethodChannel.Result,
    ) {
        abandonSessions()
        pendingResult?.error("aborted", null, null)
        pendingResult = result
        sessionId = -1
        val mine = ++attempt
        worker.execute {
            try {
                if (sha256.isNullOrEmpty() || size == null) throw InstallFailure("failed")
                verify(versionName)
                if (apk.length() != size) throw InstallFailure("integrity")
                checkFreeSpace(size)
                val id = createSession(sha256, size)
                main.post {
                    if (mine != attempt) {
                        abandon(id)
                    } else {
                        sessionId = id
                        commit(id, mine)
                    }
                }
            } catch (e: InstallFailure) {
                main.post { finish(mine, e.code) }
            } catch (e: Exception) {
                main.post { finish(mine, if (isNoSpace(e)) "storage" else "failed") }
            }
        }
    }

    // The session is staged on the data partition and the APK is copied into
    // it, so about twice the size must be free besides the cached file.
    private fun checkFreeSpace(size: Long) {
        val free = StatFs(Environment.getDataDirectory().path).availableBytes
        if (free < size * 2) throw InstallFailure("storage")
    }

    private fun isNoSpace(error: Throwable): Boolean {
        var t: Throwable? = error
        while (t != null) {
            if (t is ErrnoException && t.errno == OsConstants.ENOSPC) return true
            val m = t.message
            if (m != null && (m.contains("ENOSPC") || m.contains("No space left"))) return true
            t = t.cause
        }
        return false
    }

    private fun abandon(id: Int) {
        try {
            activity.packageManager.packageInstaller.abandonSession(id)
        } catch (_: Exception) {
        }
    }

    private fun abandonSessions() {
        val installer = activity.packageManager.packageInstaller
        for (s in installer.mySessions) {
            try {
                installer.abandonSession(s.sessionId)
            } catch (_: Exception) {
            }
        }
    }

    private fun createSession(expectedSha256: String, size: Long): Int {
        val file = apk
        val installer = activity.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(activity.packageName)
        params.setSize(file.length())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            params.setInstallReason(PackageManager.INSTALL_REASON_USER)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
        }
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                // Hashed while copied: what Android gets is exactly what the
                // published digest describes, even if the file changes after
                // the checks above.
                val digest = MessageDigest.getInstance("SHA-256")
                var copied = 0L
                session.openWrite("base.apk", 0, size).use { out ->
                    file.inputStream().use { input ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            digest.update(buffer, 0, n)
                            out.write(buffer, 0, n)
                            copied += n
                        }
                    }
                    session.fsync(out)
                }
                val actual = digest.digest().joinToString("") { "%02x".format(it) }
                if (copied != size || actual != expectedSha256) throw InstallFailure("integrity")
            }
        } catch (e: Exception) {
            abandon(id)
            throw e
        }
        return id
    }

    private fun commit(id: Int, mine: Int) {
        // Explicit intent to a non-exported receiver; mutable only because the
        // system must fill in the status extras (API 31+ requires saying so).
        val intent = Intent(activity, InstallStatusReceiver::class.java)
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags = flags or PendingIntent.FLAG_MUTABLE
        val sender = PendingIntent.getBroadcast(activity, id, intent, flags).intentSender
        try {
            if (mine != attempt) return abandon(id)
            activity.packageManager.packageInstaller.openSession(id).use { it.commit(sender) }
        } catch (e: Exception) {
            finish(mine, "failed")
        }
    }

    fun onStatus(status: Int, id: Int, confirm: Intent?) {
        main.post {
            // Only the live session of the current attempt may act.
            if (id < 0 || id != sessionId || pendingResult == null) return@post
            val mine = attempt
            when (status) {
                PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                    if (confirm == null) return@post finish(mine, "failed")
                    try {
                        activity.startActivity(confirm)
                        channel?.invokeMethod("promptShown", null)
                    } catch (e: Exception) {
                        finish(mine, "failed")
                    }
                }
                PackageInstaller.STATUS_SUCCESS -> finish(mine, null)
                PackageInstaller.STATUS_FAILURE_ABORTED -> finish(mine, "aborted")
                PackageInstaller.STATUS_FAILURE_BLOCKED -> finish(mine, "blocked")
                PackageInstaller.STATUS_FAILURE_CONFLICT -> finish(mine, "conflict")
                PackageInstaller.STATUS_FAILURE_INVALID -> finish(mine, "invalid")
                PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> finish(mine, "incompatible")
                PackageInstaller.STATUS_FAILURE_STORAGE -> finish(mine, "storage")
                else -> finish(mine, "failed")
            }
        }
    }

    private fun finish(forAttempt: Int, errorCode: String?) {
        if (forAttempt != attempt) return
        apk.delete()
        val result = pendingResult ?: return
        pendingResult = null
        sessionId = -1
        if (errorCode == null) result.success(null) else result.error(errorCode, null, null)
    }
}
