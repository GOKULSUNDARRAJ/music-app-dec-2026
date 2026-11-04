package com.example.aruviflutter

import io.flutter.embedding.android.FlutterActivity
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.provider.Settings
import android.media.AudioManager
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.MediaScannerConnection
import android.os.Bundle
import android.os.Build
import android.os.PowerManager
import android.os.Handler
import android.os.Looper
import android.view.WindowManager


class MainActivity : AudioServiceActivity() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: android.net.wifi.WifiManager.WifiLock? = null
    private val unmuteHandler = Handler(Looper.getMainLooper())
    private var savedNotificationVol: Int = -1
    private var savedSystemVol: Int = -1
    private var savedRingVol: Int = -1
    private var isBeepMuted: Boolean = false
    private var isPlaybackCallbackRegistered: Boolean = false

    private val playbackCallback = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        object : AudioManager.AudioPlaybackCallback() {
            override fun onPlaybackConfigChanged(configs: MutableList<android.media.AudioPlaybackConfiguration>?) {
                if (!isBeepMuted) return
                val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
                suppressSystemBeepStreams(am)
            }
        }
    } else null

    private fun suppressSystemBeepStreams(am: AudioManager?) {
        if (am == null) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !isPlaybackCallbackRegistered && playbackCallback != null) {
            try {
                am.registerAudioPlaybackCallback(playbackCallback, unmuteHandler)
                isPlaybackCallbackRegistered = true
            } catch (_: Exception) {}
        }
        // Always keep STREAM_MUSIC unmuted so songs play without interruption
        try { am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_UNMUTE, 0) } catch (_: Exception) {}

        if (!isBeepMuted) {
            try {
                val nVol = am.getStreamVolume(AudioManager.STREAM_NOTIFICATION)
                if (nVol > 0) savedNotificationVol = nVol
            } catch (_: Exception) {}
            try {
                val sVol = am.getStreamVolume(AudioManager.STREAM_SYSTEM)
                if (sVol > 0) savedSystemVol = sVol
            } catch (_: Exception) {}
            try {
                val rVol = am.getStreamVolume(AudioManager.STREAM_RING)
                if (rVol > 0) savedRingVol = rVol
            } catch (_: Exception) {}
            isBeepMuted = true
        }

        // Mute AND zero-out notification/system/ring streams continuously while ambient listening is active
        // so neither the start-listening chime nor the 5s timeout/stop chime can ever play!
        try { am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, 0, 0) } catch (_: Exception) {}
        try { am.adjustStreamVolume(AudioManager.STREAM_NOTIFICATION, AudioManager.ADJUST_MUTE, 0) } catch (_: Exception) {}

        try { am.setStreamVolume(AudioManager.STREAM_SYSTEM, 0, 0) } catch (_: Exception) {}
        try { am.adjustStreamVolume(AudioManager.STREAM_SYSTEM, AudioManager.ADJUST_MUTE, 0) } catch (_: Exception) {}

        try { am.setStreamVolume(AudioManager.STREAM_RING, 0, 0) } catch (_: Exception) {}
        try { am.adjustStreamVolume(AudioManager.STREAM_RING, AudioManager.ADJUST_MUTE, 0) } catch (_: Exception) {}
    }

    private fun restoreSystemBeepStreams(am: AudioManager?) {
        isBeepMuted = false
        if (am == null) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isPlaybackCallbackRegistered && playbackCallback != null) {
            try {
                am.unregisterAudioPlaybackCallback(playbackCallback)
                isPlaybackCallbackRegistered = false
            } catch (_: Exception) {}
        }
        try { am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_UNMUTE, 0) } catch (_: Exception) {}
        try { am.adjustStreamVolume(AudioManager.STREAM_NOTIFICATION, AudioManager.ADJUST_UNMUTE, 0) } catch (_: Exception) {}
        try { am.adjustStreamVolume(AudioManager.STREAM_SYSTEM, AudioManager.ADJUST_UNMUTE, 0) } catch (_: Exception) {}
        try { am.adjustStreamVolume(AudioManager.STREAM_RING, AudioManager.ADJUST_UNMUTE, 0) } catch (_: Exception) {}

        if (savedNotificationVol > 0) {
            try { am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, savedNotificationVol, 0) } catch (_: Exception) {}
        }
        if (savedSystemVol > 0) {
            try { am.setStreamVolume(AudioManager.STREAM_SYSTEM, savedSystemVol, 0) } catch (_: Exception) {}
        }
        if (savedRingVol > 0) {
            try { am.setStreamVolume(AudioManager.STREAM_RING, savedRingVol, 0) } catch (_: Exception) {}
        }
    }

    private fun acquireWakeLock() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Aruvi:VoiceWakeLock")
                wakeLock?.setReferenceCounted(false)
            }
            if (wakeLock?.isHeld != true) {
                wakeLock?.acquire()
            }
        } catch (_: Exception) {}

        try {
            if (wifiLock == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? android.net.wifi.WifiManager
                val lockMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    android.net.wifi.WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                wifiLock = wm?.createWifiLock(lockMode, "Aruvi:VoiceWifiLock")
                wifiLock?.setReferenceCounted(false)
            }
            if (wifiLock?.isHeld != true) {
                wifiLock?.acquire()
            }
        } catch (_: Exception) {}
    }
    private val CHANNEL = "com.saalai.salaimusicapp/bluetooth"
    private val DEEP_LINK_CHANNEL = "com.saalai.salaimusicapp/deeplink"
    private var initialDeepLink: String? = null
    private val scannedDevices = mutableSetOf<Map<String, String>>()
    private var isReceiverRegistered = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            )
        }
        acquireWakeLock()
        intent?.dataString?.let {
            initialDeepLink = it
        }
    }

    override fun onResume() {
        super.onResume()
        acquireWakeLock()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        intent.dataString?.let { uri ->
            flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                MethodChannel(messenger, DEEP_LINK_CHANNEL).invokeMethod("onDeepLink", uri)
            }
        }
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val action = intent.action
            if (BluetoothDevice.ACTION_FOUND == action) {
                val device: BluetoothDevice? = intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                if (device != null) {
                    try {
                        val deviceMap = mapOf(
                            "name" to (device.name ?: "Unknown Device"),
                            "address" to device.address
                        )
                        scannedDevices.add(deviceMap)
                    } catch (e: SecurityException) {
                        // Ignore
                    }
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getConnectedDevice" -> {
                    result.success(getConnectedBluetoothDevice())
                }
                "getPairedDevices" -> {
                    result.success(getPairedBluetoothDevices())
                }
                "startScan" -> {
                    startBluetoothScan()
                    result.success(null)
                }
                "getScannedDevices" -> {
                    result.success(scannedDevices.toList())
                }
                "openBluetoothSettings" -> {
                    val intent = Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
                    startActivity(intent)
                    result.success(null)
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.saalai.salaimusicapp/media").setMethodCallHandler { call, result ->
            if (call.method == "scanFile") {
                val path = call.argument<String>("path")
                if (path != null) {
                    MediaScannerConnection.scanFile(
                        applicationContext,
                        arrayOf(path),
                        arrayOf("image/png")
                    ) { _, _ -> }
                    result.success(true)
                } else {
                    result.error("INVALID_PATH", "Path was null", null)
                }
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.saalai.salaimusicapp/volume").setMethodCallHandler { call, result ->
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            when (call.method) {
                "volumeUp" -> {
                    audioManager?.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_RAISE, AudioManager.FLAG_SHOW_UI)
                    result.success(true)
                }
                "volumeDown" -> {
                    audioManager?.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, AudioManager.FLAG_SHOW_UI)
                    result.success(true)
                }
                "setVolumeLevel" -> {
                    val level = call.argument<Int>("level") ?: 5
                    if (audioManager != null) {
                        val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                        val target = Math.round((level.coerceIn(1, 10).toFloat() / 10f) * maxVol.toFloat()).toInt()
                        audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, target, AudioManager.FLAG_SHOW_UI)
                        result.success(target)
                    } else {
                        result.success(false)
                    }
                }
                "getVolumeLevel" -> {
                    if (audioManager != null) {
                        val current = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                        val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                        val scale10 = if (maxVol > 0) Math.round((current.toFloat() / maxVol.toFloat()) * 10f).toInt() else 5
                        result.success(scale10)
                    } else {
                        result.success(5)
                    }
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEEP_LINK_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialLink" -> {
                    result.success(initialDeepLink)
                    initialDeepLink = null
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        val speechAudioChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.saalai.salaimusicapp/speech_audio")
        speechAudioChannel.setMethodCallHandler { call, result ->
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            when (call.method) {
                "muteBeep" -> {
                    try {
                        acquireWakeLock()
                        unmuteHandler.removeCallbacksAndMessages(null)
                        suppressSystemBeepStreams(am)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "unmuteBeep" -> {
                    try {
                        unmuteHandler.removeCallbacksAndMessages(null)
                        restoreSystemBeepStreams(am)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "isEarPodConnected" -> {
                    result.success(isEarPodOrHeadsetConnected())
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                am?.registerAudioDeviceCallback(object : AudioDeviceCallback() {
                    override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
                        unmuteHandler.post {
                            try {
                                speechAudioChannel.invokeMethod("onEarPodStateChanged", isEarPodOrHeadsetConnected())
                            } catch (_: Exception) {}
                        }
                    }

                    override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
                        unmuteHandler.post {
                            try {
                                speechAudioChannel.invokeMethod("onEarPodStateChanged", isEarPodOrHeadsetConnected())
                            } catch (_: Exception) {}
                        }
                    }
                }, unmuteHandler)
            } catch (_: Exception) {}
        }
    }

    private fun isEarPodOrHeadsetConnected(): Boolean {
        try {
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val devices = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                for (device in devices) {
                    val t = device.type
                    if (t == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                        t == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                        t == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                        t == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                        t == AudioDeviceInfo.TYPE_USB_HEADSET ||
                        (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && (
                            t == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                            t == AudioDeviceInfo.TYPE_BLE_SPEAKER ||
                            t == AudioDeviceInfo.TYPE_BLE_BROADCAST
                        )) ||
                        (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && t == AudioDeviceInfo.TYPE_HEARING_AID)
                    ) {
                        return true
                    }
                }
            }
            @Suppress("DEPRECATION")
            if (audioManager.isBluetoothA2dpOn || audioManager.isBluetoothScoOn || audioManager.isWiredHeadsetOn) {
                return true
            }
        } catch (_: Exception) {}
        return getConnectedBluetoothDevice() != null
    }

    private fun startBluetoothScan() {
        try {
            val bluetoothManager = getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
            val adapter = bluetoothManager.adapter
            if (adapter != null) {
                scannedDevices.clear()
                if (!isReceiverRegistered) {
                    val filter = IntentFilter(BluetoothDevice.ACTION_FOUND)
                    registerReceiver(receiver, filter)
                    isReceiverRegistered = true
                }
                if (adapter.isDiscovering) {
                    adapter.cancelDiscovery()
                }
                adapter.startDiscovery()
            }
        } catch (e: SecurityException) {
            // Missing permissions
        } catch (e: Exception) {
            // Ignore
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        unmuteHandler.removeCallbacksAndMessages(null)
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            restoreSystemBeepStreams(am)
        } catch (_: Exception) {}
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {}
        try {
            if (wifiLock?.isHeld == true) {
                wifiLock?.release()
            }
        } catch (_: Exception) {}
        if (isReceiverRegistered) {
            unregisterReceiver(receiver)
            isReceiverRegistered = false
        }
    }

    private fun getConnectedBluetoothDevice(): Map<String, String>? {
        // Try BluetoothManager first
        try {
            val bluetoothManager = getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
            val a2dpDevices = bluetoothManager.getConnectedDevices(android.bluetooth.BluetoothProfile.A2DP)
            if (a2dpDevices.isNotEmpty()) {
                return mapOf(
                    "name" to (a2dpDevices[0].name ?: "Unknown Device"),
                    "address" to a2dpDevices[0].address
                )
            }
            val headsetDevices = bluetoothManager.getConnectedDevices(android.bluetooth.BluetoothProfile.HEADSET)
            if (headsetDevices.isNotEmpty()) {
                return mapOf(
                    "name" to (headsetDevices[0].name ?: "Unknown Device"),
                    "address" to headsetDevices[0].address
                )
            }
        } catch (e: Exception) {
            // Ignore
        }

        // Fallback to AudioManager
        try {
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val devices = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            for (device in devices) {
                if (device.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    device.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    device.type == AudioDeviceInfo.TYPE_BLE_HEADSET) {
                    
                    var address = ""
                    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
                        try {
                            val method = device.javaClass.getMethod("getAddress")
                            val result = method.invoke(device)
                            if (result is String) {
                                address = result
                            }
                        } catch (e: Exception) {
                            // Ignore
                        }
                    }
                    return mapOf(
                        "name" to device.productName.toString(),
                        "address" to address
                    )
                }
            }
        } catch (e: Exception) {
            // Ignore exceptions
        }
        return null
    }

    private fun getPairedBluetoothDevices(): List<Map<String, String>> {
        val pairedList = mutableListOf<Map<String, String>>()
        try {
            val bluetoothManager = getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
            val adapter = bluetoothManager.adapter
            if (adapter != null) {
                val pairedDevices = adapter.bondedDevices
                for (device in pairedDevices) {
                    val deviceMap = mapOf(
                        "name" to (device.name ?: "Unknown Device"),
                        "address" to device.address
                    )
                    pairedList.add(deviceMap)
                }
            }
        } catch (e: SecurityException) {
            // Missing permissions, return what we can or empty
        } catch (e: Exception) {
            // Ignore other exceptions
        }
        return pairedList
    }
}
