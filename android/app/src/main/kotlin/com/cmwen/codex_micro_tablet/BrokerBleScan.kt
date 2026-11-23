package com.cmwen.codex_micro_tablet

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothManager
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import io.flutter.plugin.common.MethodChannel

/** One foreground scan for the C3 broker status packet. */
@SuppressLint("MissingPermission")
class BrokerBleScan(private val activity: Activity) {
    private val handler = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var scanner: BluetoothLeScanner? = null
    private var callback: ScanCallback? = null
    private var expectedIp: String? = null

    private val permission: String
        get() = if (Build.VERSION.SDK_INT >= 31) Manifest.permission.BLUETOOTH_SCAN
            else Manifest.permission.ACCESS_FINE_LOCATION

    fun check(ip: String?, result: MethodChannel.Result) {
        if (pending != null) {
            result.error("scan_busy", "A BLE scan is already running.", null)
            return
        }
        pending = result
        expectedIp = ip
        if (activity.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(arrayOf(permission), REQUEST_PERMISSION)
        } else {
            start()
        }
    }

    fun onPermissionResult() {
        if (pending == null) return
        if (activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            start()
        } else {
            fail("Android needs permission for the BLE check.")
        }
    }

    private fun start() {
        if (Build.VERSION.SDK_INT < 31 &&
            activity.getSystemService(LocationManager::class.java)?.isLocationEnabled != true) {
            fail("Turn on Android Location to scan for BLE on this version.")
            return
        }
        val bleScanner = activity.getSystemService(BluetoothManager::class.java)
            ?.adapter?.bluetoothLeScanner
        if (bleScanner == null) {
            fail("Turn on Bluetooth to check the broadcast.")
            return
        }

        val scanCallback = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                if (callback !== this) return
                val bytes = result.scanRecord?.getServiceData(STATUS_UUID) ?: return
                if (bytes.size != 7 || bytes[0] != 1.toByte()) return
                val ip = bytes.slice(3..6).joinToString(".") { (it.toInt() and 0xff).toString() }
                if (expectedIp != null && expectedIp != ip) return
                finish()?.success(bytes)
            }

            override fun onScanFailed(errorCode: Int) {
                if (callback !== this) return
                fail("Android BLE scan failed (code $errorCode).")
            }
        }
        scanner = bleScanner
        callback = scanCallback
        try {
            bleScanner.startScan(
                emptyList(),
                ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(),
                scanCallback,
            )
            handler.postDelayed({ finish()?.success(null) }, SCAN_DURATION_MS)
        } catch (_: SecurityException) {
            fail("Android did not allow the BLE scan.")
        } catch (_: IllegalStateException) {
            fail("Bluetooth became unavailable during the scan.")
        }
    }

    fun stop() {
        finish()?.error("scan_cancelled", "BLE check stopped.", null)
    }

    private fun fail(message: String) {
        finish()?.error("scan_failed", message, null)
    }

    private fun finish(): MethodChannel.Result? {
        val result = pending
        pending = null
        expectedIp = null
        handler.removeCallbacksAndMessages(null)
        callback?.let { active -> runCatching { scanner?.stopScan(active) } }
        scanner = null
        callback = null
        return result
    }

    companion object {
        const val REQUEST_PERMISSION = 432
        private const val SCAN_DURATION_MS = 8000L
        private val STATUS_UUID = ParcelUuid.fromString("9527370c-b9ac-4ef1-a8da-199d1428135c")
    }
}
