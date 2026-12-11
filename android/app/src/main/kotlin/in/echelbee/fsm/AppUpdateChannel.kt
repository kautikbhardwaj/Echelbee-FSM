package `in`.echelbee.fsm

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

internal class AppUpdateChannel(
    private val activity: MainActivity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "in.echelbee.fsm/app_updates")

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "installedVersion" -> {
                    val installed = installedPackage()
                    result.success(mapOf("code" to buildCode(installed), "name" to installed.versionName))
                }
                "allowInstalls" -> openInstallSettings(result)
                "downloadAndInstall" -> downloadAndInstall(call, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun canInstall() = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
        activity.packageManager.canRequestPackageInstalls()

    private fun openInstallSettings(result: MethodChannel.Result) {
        if (canInstall()) {
            result.success(true)
            return
        }
        try {
            activity.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}"))
            )
            result.success(false)
        } catch (_: ActivityNotFoundException) {
            result.error("settings_unavailable", "Android could not open the app installation settings.", null)
        } catch (_: SecurityException) {
            result.error("settings_unavailable", "This device restricts app installation settings.", null)
        }
    }

    private fun downloadAndInstall(call: MethodCall, result: MethodChannel.Result) {
        val code = call.argument<Int>("versionCode")
        val size = call.argument<Int>("sizeBytes")
        val hash = call.argument<String>("sha256")
        if (code == null || size == null || size !in 1..MAX_BYTES ||
            hash == null || !Regex("[a-f0-9]{64}").matches(hash)) {
            result.error("invalid_release", "The update details are invalid.", null)
            return
        }
        val installed = installedPackage()
        if (code <= buildCode(installed)) {
            result.error("current_version", "This device already has this build or a newer one.", null)
            return
        }
        if (!canInstall()) {
            result.error("install_permission", "Allow Ech El Bee FSM to install app updates in Android settings.", null)
            return
        }
        if (!downloading.compareAndSet(false, true)) {
            result.error("download_busy", "An update download is already in progress.", null)
            return
        }
        thread(name = "fsm-update") {
            try {
                val apk = downloadApk(code, size.toLong(), hash)
                verifyApk(apk, code, installed)
                activity.runOnUiThread { openInstaller(apk, result) }
            } catch (error: UpdateFailure) {
                activity.runOnUiThread { result.error(error.code, error.message, null) }
            } catch (_: IOException) {
                activity.runOnUiThread {
                    result.error("download_failed", "The update could not be downloaded. Check your connection and try again.", null)
                }
            } catch (_: Exception) {
                activity.runOnUiThread {
                    result.error("update_failed", "The update could not be prepared. Try again or contact your administrator.", null)
                }
            } finally {
                downloading.set(false)
            }
        }
    }

    private fun downloadApk(code: Int, size: Long, hash: String): File {
        val directory = File(activity.cacheDir, "apk-updates")
        if (!directory.isDirectory && !directory.mkdirs()) {
            throw UpdateFailure("storage", "Android could not prepare storage for the update.")
        }
        val apk = File(directory, "EchElBeeFSM_build_${code}.apk")
        if (apk.isFile && apk.length() == size &&
            apk.inputStream().buffered().use { source ->
                val digest = MessageDigest.getInstance("SHA-256")
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val count = source.read(buffer)
                    if (count == -1) break
                    digest.update(buffer, 0, count)
                }
                digest.digest().hex() == hash
            }) return apk
        directory.listFiles()?.filter { it.name.endsWith(".apk") || it.name.endsWith(".partial") }
            ?.forEach { it.delete() }
        if (directory.usableSpace < size) {
            throw UpdateFailure("storage", "Free some phone storage and download the update again.")
        }
        val partial = File(directory, "build-$code.partial")
        val connection = URL("https://echelbee.in/fsm-portal/app-updates/${apk.name}")
            .openConnection() as HttpURLConnection
        connection.instanceFollowRedirects = false
        connection.connectTimeout = 15_000
        connection.readTimeout = 30_000
        try {
            if (connection.responseCode != HttpURLConnection.HTTP_OK) {
                throw UpdateFailure("apk_unavailable", "The update file is unavailable. Contact your administrator.")
            }
            val digest = MessageDigest.getInstance("SHA-256")
            var written = 0L
            var lastProgress = -2
            connection.inputStream.buffered().use { source ->
                partial.outputStream().buffered().use { target ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val count = source.read(buffer)
                        if (count == -1) break
                        written += count
                        if (written > size) throw integrityFailure()
                        target.write(buffer, 0, count)
                        digest.update(buffer, 0, count)
                        val progress = (written * 100 / size).toInt()
                        if (progress >= lastProgress + 2 || progress == 100) {
                            lastProgress = progress
                            activity.runOnUiThread { channel.invokeMethod("downloadProgress", progress) }
                        }
                    }
                }
            }
            if (written != size || digest.digest().hex() != hash) throw integrityFailure()
            if (!partial.renameTo(apk)) throw IOException("Could not prepare the downloaded APK")
            return apk
        } finally {
            connection.disconnect()
            partial.delete()
        }
    }

    private fun integrityFailure() =
        UpdateFailure("invalid_apk", "The downloaded APK did not match the published release.")

    @Suppress("DEPRECATION")
    private fun verifyApk(apk: File, code: Int, installed: PackageInfo) {
        val candidate = activity.packageManager.getPackageArchiveInfo(apk.path, signingFlags())
        if (candidate == null || candidate.packageName != activity.packageName ||
            buildCode(candidate) != code.toLong() || signerFingerprints(candidate).isEmpty() ||
            signerFingerprints(candidate) != signerFingerprints(installed)) {
            apk.delete()
            throw UpdateFailure("invalid_apk", "The file is not a signed update for this Ech El Bee FSM installation.")
        }
        if ((candidate.applicationInfo?.minSdkVersion ?: 0) > Build.VERSION.SDK_INT) {
            throw UpdateFailure("unsupported_android", "This release needs a newer version of Android.")
        }
    }

    private fun openInstaller(apk: File, result: MethodChannel.Result) {
        try {
            if (activity.isFinishing || activity.isDestroyed) {
                result.error("update_paused", "Open the Update screen to continue the installation.", null)
                return
            }
            if (!canInstall()) {
                result.error("install_permission", "Allow app updates in Android settings to continue.", null)
                return
            }
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.downloads", apk)
            val intent = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            activity.startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            result.error("installer_unavailable", "Android could not open the installer for this update.", null)
        }
    }

    @Suppress("DEPRECATION")
    private fun installedPackage() =
        activity.packageManager.getPackageInfo(activity.packageName, signingFlags())

    @Suppress("DEPRECATION")
    private fun signingFlags() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
        PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES

    @Suppress("DEPRECATION")
    private fun buildCode(info: PackageInfo) = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
        info.longVersionCode else info.versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun signerFingerprints(info: PackageInfo): Set<String> {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
            info.signingInfo?.apkContentsSigners else info.signatures
        return signatures.orEmpty().map {
            MessageDigest.getInstance("SHA-256").digest(it.toByteArray()).hex()
        }.toSet()
    }

    private fun ByteArray.hex() = joinToString("") { "%02x".format(it.toInt() and 0xff) }

    private class UpdateFailure(val code: String, override val message: String) : Exception(message)

    companion object {
        private const val MAX_BYTES = 150 * 1024 * 1024
        private val downloading = AtomicBoolean(false)
    }
}
