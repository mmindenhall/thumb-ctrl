package com.snowlionworks.thumbctrl

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import java.util.UUID

/**
 * Keeps every remembered controller connected and subscribed, each independently.
 *
 * A pending auto-connect alone cannot be relied on after a Bluetooth or device restart, because
 * the stack no longer knows the address type, so missing controllers are also scanned for.
 *
 * All state is confined to the main thread; GATT callbacks are posted to it.
 */
@SuppressLint("MissingPermission") // Every entry point checks permitted().
class Ble(private val context: Context, private val emit: (String, Map<String, Any>) -> Unit) {
    private enum class Phase { IDLE, PENDING, DIRECT, SETUP, READY }

    private inner class Link(val id: String) {
        var gatt: BluetoothGatt? = null
        var phase = Phase.IDLE
        var state = "disconnected"
        var battery: Int? = null
        val retry = Runnable { open(this) }
        val setupTimeout = Runnable { fail(this, "Setup timed out") }
    }

    private val main = Handler(Looper.getMainLooper())
    private val adapter: BluetoothAdapter? = context.getSystemService(BluetoothManager::class.java)?.adapter
    private val prefs = context.getSharedPreferences("controllers", Context.MODE_PRIVATE)
    private val links = LinkedHashMap<String, Link>()
    private val seen = HashMap<String, BluetoothDevice>()
    private var discovering = false
    private var scanningFor = emptySet<String>()
    private val restartReconnectScan = Runnable {
        stopReconnectScan()
        updateReconnectScan()
    }

    private val hasControllers get() = links.isNotEmpty()

    /** Suspends all connecting and reconnect scanning, across restarts, until cleared. */
    var paused = prefs.getBoolean(PAUSED, false)
        set(value) {
            field = value
            prefs.edit().putBoolean(PAUSED, value).apply()
            if (value) {
                stopReconnectScan()
                links.values.forEach {
                    close(it)
                    it.battery = null
                    setState(it, "disconnected", "Auto-connect is off")
                }
            } else {
                refresh()
            }
            syncService()
        }

    /** Profile sync is on, which also needs the process kept alive. */
    var syncing = prefs.getBoolean(SYNCING, false)
        set(value) {
            field = value
            prefs.edit().putBoolean(SYNCING, value).apply()
            syncService()
        }

    val keepAlive get() = syncing || (hasControllers && !paused)

    private fun syncService() {
        KeepAliveService.sync(context, keepAlive)?.let { error(it) }
    }

    fun start() {
        prefs.getStringSet(IDS, emptySet())!!.forEach { links[it] = Link(it) }
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                when (intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)) {
                    BluetoothAdapter.STATE_ON -> refresh()
                    BluetoothAdapter.STATE_TURNING_OFF, BluetoothAdapter.STATE_OFF -> shutDown()
                }
            }
        }
        // A protected system broadcast, so no export flag is required.
        context.registerReceiver(receiver, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED))
        refresh()
    }

    /** Connects anything idle and matches the foreground service to the remembered set. */
    fun refresh() {
        if (!permitted()) return
        syncService()
        links.values.filter { it.phase == Phase.IDLE }.forEach(::open)
        updateReconnectScan()
    }

    fun status(): String = when {
        adapter == null || !context.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE) -> "Not supported"
        !permitted() -> "Permission required"
        !adapter.isEnabled -> "Bluetooth is off"
        else -> "Ready"
    }

    fun replay() = links.values.forEach { link ->
        emit("state", mapOf("id" to link.id, "state" to link.state))
        link.battery?.let { emit("battery", mapOf("id" to link.id, "level" to it)) }
    }

    fun scan() {
        check(status() == "Ready") { status() }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            check(context.getSystemService(LocationManager::class.java).isLocationEnabled) {
                "Turn on Location to scan for controllers"
            }
        }
        val scanner = checkNotNull(adapter?.bluetoothLeScanner) { "Bluetooth scanner unavailable" }
        stopScan()
        seen.clear()
        discovering = true
        scanner.startScan(null, scanSettings(ScanSettings.SCAN_MODE_LOW_LATENCY), discovery)
    }

    fun stopScan() {
        if (!discovering) return
        discovering = false
        if (permitted()) adapter?.bluetoothLeScanner?.stopScan(discovery)
    }

    fun connect(id: String) {
        require(BluetoothAdapter.checkBluetoothAddress(id)) { "Invalid controller id: $id" }
        check(permitted()) { "Bluetooth permission required" }
        val existing = links[id]
        val link = existing ?: Link(id).also { links[id] = it }
        if (existing == null) {
            val editor = prefs.edit().putStringSet(IDS, links.keys.toSet())
            seen[id]?.name?.let { editor.putString(NAME + id, it) }
            editor.apply()
        }
        syncService()
        if (link.phase == Phase.IDLE) open(link) else emit("state", mapOf("id" to id, "state" to link.state))
    }

    fun forget(id: String) {
        val link = links.remove(id) ?: return
        prefs.edit().putStringSet(IDS, links.keys.toSet()).remove(NAME + id).apply()
        close(link)
        setState(link, "disconnected")
        updateReconnectScan()
        if (!keepAlive) syncService()
    }

    private fun open(link: Link) {
        val adapter = adapter ?: return
        if (paused || !permitted() || !adapter.isEnabled) return
        val scanned = seen[link.id]
        // A just-scanned device can be connected directly; otherwise wait for it to appear.
        connectGatt(link, scanned ?: adapter.getRemoteDevice(link.id), direct = scanned != null)
        updateReconnectScan()
    }

    private fun connectGatt(link: Link, device: BluetoothDevice, direct: Boolean) {
        close(link)
        link.phase = if (direct) Phase.DIRECT else Phase.PENDING
        setState(link, "connecting")
        link.gatt = device.connectGatt(context, !direct, Callback(link), BluetoothDevice.TRANSPORT_LE)
        if (link.gatt == null) fail(link, "Could not start the connection")
    }

    private fun close(link: Link) {
        main.removeCallbacks(link.retry)
        main.removeCallbacks(link.setupTimeout)
        link.phase = Phase.IDLE
        val gatt = link.gatt ?: return
        link.gatt = null
        if (permitted()) {
            gatt.disconnect()
            gatt.close()
        }
    }

    private fun fail(link: Link, detail: String) {
        close(link)
        // A stale scan result must not force another direct attempt on an absent device.
        seen.remove(link.id)
        setState(link, "disconnected", detail)
        main.postDelayed(link.retry, RETRY_MS)
        updateReconnectScan()
    }

    private fun shutDown() {
        discovering = false
        stopReconnectScan()
        seen.clear()
        links.values.forEach {
            close(it)
            setState(it, "disconnected", "Bluetooth is off")
        }
    }

    private fun setState(link: Link, state: String, detail: String? = null) {
        if (link.state == state) return
        link.state = state
        emit(
            "state",
            buildMap {
                put("id", link.id)
                put("state", state)
                if (detail != null) put("detail", detail)
            },
        )
    }

    private fun error(message: String) = emit("error", mapOf("message" to message))

    private fun updateReconnectScan() {
        val missing = links.values
            .filter { !paused && (it.phase == Phase.IDLE || it.phase == Phase.PENDING) }
            .mapTo(HashSet()) { it.id }
        if (missing == scanningFor) return
        stopReconnectScan()
        if (missing.isEmpty() || !permitted() || adapter?.isEnabled != true) return
        val scanner = adapter.bluetoothLeScanner ?: return
        // Filters are required for Android to keep scanning while the screen is off.
        val filters = missing.flatMap { id ->
            listOfNotNull(
                ScanFilter.Builder().setDeviceAddress(id).build(),
                prefs.getString(NAME + id, null)?.let { ScanFilter.Builder().setDeviceName(it).build() },
            )
        } + ScanFilter.Builder().setServiceUuid(ParcelUuid(SERVICE)).build()
        scanner.startScan(filters, scanSettings(ScanSettings.SCAN_MODE_BALANCED), reconnect)
        scanningFor = missing
        // Android demotes long-running scans.
        main.postDelayed(restartReconnectScan, SCAN_RESTART_MS)
    }

    private fun stopReconnectScan() {
        main.removeCallbacks(restartReconnectScan)
        if (scanningFor.isEmpty()) return
        scanningFor = emptySet()
        if (permitted()) adapter?.bluetoothLeScanner?.stopScan(reconnect)
    }

    private fun scanSettings(mode: Int) = ScanSettings.Builder().setScanMode(mode).build()

    private val discovery = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            main.post {
                if (!discovering) return@post
                val name = result.scanRecord?.deviceName ?: if (permitted()) result.device.name else null
                val matches = name?.contains("BC2", true) == true ||
                    name?.contains("CYCPLUS", true) == true ||
                    result.scanRecord?.serviceUuids?.contains(ParcelUuid(SERVICE)) == true
                val id = result.device.address
                if (matches && seen.put(id, result.device) == null) {
                    emit("found", mapOf("id" to id, "name" to (name ?: id)))
                }
            }
        }

        override fun onScanFailed(errorCode: Int) {
            main.post {
                discovering = false
                error("Bluetooth scan failed ($errorCode)")
            }
        }
    }

    private val reconnect = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            main.post {
                if (paused) return@post
                val link = links[result.device.address] ?: return@post
                if (link.phase != Phase.IDLE && link.phase != Phase.PENDING) return@post
                if (!permitted()) return@post
                connectGatt(link, result.device, direct = true)
                updateReconnectScan()
            }
        }

        override fun onScanFailed(errorCode: Int) {
            main.post {
                // The periodic restart retries.
                error("Bluetooth reconnect scan failed ($errorCode)")
            }
        }
    }

    private inner class Callback(private val link: Link) : BluetoothGattCallback() {
        /** Runs [block] on the main thread unless this connection has since been replaced. */
        private fun on(gatt: BluetoothGatt, block: () -> Unit) {
            main.post { if (link.gatt === gatt && permitted()) block() }
        }

        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) = on(gatt) {
            if (status == BluetoothGatt.GATT_SUCCESS && newState == BluetoothProfile.STATE_CONNECTED) {
                link.phase = Phase.SETUP
                setState(link, "connecting")
                updateReconnectScan()
                main.postDelayed(link.setupTimeout, SETUP_TIMEOUT_MS)
                if (!gatt.discoverServices()) fail(link, "Service discovery failed")
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                fail(link, if (status == BluetoothGatt.GATT_SUCCESS) "Disconnected" else "Connection lost (status $status)")
            }
        }

        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) = on(gatt) {
            val tx = gatt.getService(SERVICE)?.getCharacteristic(TX)
            val config = tx?.getDescriptor(CLIENT_CONFIG)
            if (config == null || !gatt.setCharacteristicNotification(tx, true) || !subscribe(gatt, config)) {
                error("${link.id}: button notifications are unavailable")
                fail(link, "Subscription failed")
            }
        }

        override fun onDescriptorWrite(gatt: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) = on(gatt) {
            if (status != BluetoothGatt.GATT_SUCCESS) {
                fail(link, "Subscription failed (status $status)")
                return@on
            }
            main.removeCallbacks(link.setupTimeout)
            link.phase = Phase.READY
            setState(link, "connected")
            gatt.getService(BATTERY_SERVICE)?.getCharacteristic(BATTERY_LEVEL)?.let(gatt::readCharacteristic)
        }

        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray) =
            packet(gatt, characteristic, value)

        @Deprecated("Called instead of the value overload before Android 13")
        @Suppress("DEPRECATION")
        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic) =
            packet(gatt, characteristic, characteristic.value.clone())

        override fun onCharacteristicRead(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray,
            status: Int,
        ) = battery(gatt, characteristic, value, status)

        @Deprecated("Called instead of the value overload before Android 13")
        @Suppress("DEPRECATION")
        override fun onCharacteristicRead(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) =
            battery(gatt, characteristic, characteristic.value?.clone(), status)

        private fun packet(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray) {
            if (characteristic.uuid != TX) return
            on(gatt) { emit("packet", mapOf("id" to link.id, "data" to value)) }
        }

        private fun battery(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray?, status: Int) {
            if (status != BluetoothGatt.GATT_SUCCESS || characteristic.uuid != BATTERY_LEVEL) return
            val level = value?.firstOrNull()?.toInt() ?: return
            on(gatt) {
                link.battery = level
                emit("battery", mapOf("id" to link.id, "level" to level))
            }
        }

        @Suppress("DEPRECATION")
        private fun subscribe(gatt: BluetoothGatt, config: BluetoothGattDescriptor): Boolean {
            val enable = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                return gatt.writeDescriptor(config, enable) == android.bluetooth.BluetoothStatusCodes.SUCCESS
            }
            config.value = enable
            return gatt.writeDescriptor(config)
        }
    }

    private fun permitted() =
        requiredPermissions().all { context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    companion object {
        private val SERVICE = UUID.fromString("6e400001-b5a3-f393-e0a9-e50e24dcca9e")
        private val TX = UUID.fromString("6e400003-b5a3-f393-e0a9-e50e24dcca9e")
        private val CLIENT_CONFIG = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        private val BATTERY_SERVICE = UUID.fromString("0000180f-0000-1000-8000-00805f9b34fb")
        private val BATTERY_LEVEL = UUID.fromString("00002a19-0000-1000-8000-00805f9b34fb")
        private const val IDS = "ids"
        private const val NAME = "name:"
        private const val PAUSED = "paused"
        private const val SYNCING = "syncing"
        private const val RETRY_MS = 2_000L
        private const val SETUP_TIMEOUT_MS = 15_000L
        private const val SCAN_RESTART_MS = 10 * 60_000L

        fun requiredPermissions(): Array<String> =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
            } else {
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
            }

        /** The required permissions plus those requested alongside them. */
        fun requestedPermissions(): Array<String> = when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU ->
                requiredPermissions() + Manifest.permission.POST_NOTIFICATIONS
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> requiredPermissions()
            else -> requiredPermissions() + Manifest.permission.ACCESS_COARSE_LOCATION
        }
    }
}
