package com.dodroide.app.service

import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import java.net.Inet4Address
import java.net.NetworkInterface

/**
 * Foreground service hosting the persistent PC Mode (Web Remote) notification,
 * active WiFi IPv4/SSID inspection, and "Stop when WiFi changes" monitoring.
 *
 * The embedded HTTP+WebSocket server binds inside the Dart isolate directly to
 * the active WiFi IPv4 address on port 8718.
 */
class PcModeService : Service() {
    companion object {
        const val EXTRA_URL = "url"
        const val EXTRA_IP = "ip"
        const val EXTRA_PORT = "port"
        const val EXTRA_SSID = "ssid"
        const val EXTRA_STOP_ON_WIFI_CHANGE = "stopOnWifiChange"

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        var activeUrl: String = ""
            private set

        @Volatile
        var activePort: Int = 8718
            private set

        @Volatile
        var activeWifiSignature: String? = null
            private set

        const val WIFI_LOST_GRACE_MS = 30_000L

        /** Callback invoked when WiFi changes/disconnects and stopOnWifiChange is true. */
        var onWifiChangedCallback: (() -> Unit)? = null

        /** Returns active WiFi IPv4 address, SSID, and connectivity status without using 0.0.0.0. */
        fun inspectWifi(context: Context): Map<String, Any?> {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val network = cm.activeNetwork
            val caps = if (network != null) cm.getNetworkCapabilities(network) else null
            val hasWifi = caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true

            val wifiIp = if (hasWifi) findWifiIpv4() else null
            var ssid = ""
            if (hasWifi) {
                try {
                    val wm = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                    @Suppress("DEPRECATION")
                    val info = wm.connectionInfo
                    val raw = info?.ssid?.trim('"') ?: ""
                    if (raw.isNotEmpty() && raw != "<unknown ssid>") {
                        ssid = raw
                    }
                } catch (_: Exception) {
                }
            }

            val reason = when {
                !hasWifi -> "No active WiFi connection. Connect phone and PC to the same WiFi network."
                wifiIp.isNullOrBlank() -> "WiFi connected, but no local IPv4 address found."
                else -> null
            }

            return mapOf(
                "hasWifi" to hasWifi,
                "ip" to wifiIp,
                "ssid" to ssid,
                "vpnInterfaces" to findVpnInterfaces(),
                "error" to reason
            )
        }

        /** Discovers active VPN IPv4 interfaces (Tailscale/ZeroTier/WireGuard/tun*) — never 0.0.0.0. */
        fun findVpnInterfaces(): List<Map<String, String>> {
            val out = mutableListOf<Map<String, String>>()
            try {
                val interfaces = NetworkInterface.getNetworkInterfaces() ?: return out
                for (ni in interfaces) {
                    if (!ni.isUp || ni.isLoopback) continue
                    val name = ni.name.lowercase()
                    val isVpn = name.startsWith("tun") ||
                        name.startsWith("tap") ||
                        name.startsWith("wg") ||
                        name.startsWith("tailscale") ||
                        name.startsWith("zt")
                    if (!isVpn) continue
                    for (addr in ni.inetAddresses) {
                        if (addr is Inet4Address && !addr.isLoopbackAddress) {
                            val label = when {
                                name.startsWith("tailscale") -> "Tailscale"
                                name.startsWith("zt") -> "ZeroTier"
                                name.startsWith("wg") -> "WireGuard"
                                else -> "VPN (${ni.name})"
                            }
                            out.add(mapOf("label" to label, "iface" to ni.name, "ip" to (addr.hostAddress ?: "")))
                        }
                    }
                }
            } catch (_: Exception) {}
            return out
        }

        private fun findWifiIpv4(): String? {
            return try {
                val interfaces = NetworkInterface.getNetworkInterfaces() ?: return null
                for (ni in interfaces) {
                    if (!ni.isUp || ni.isLoopback) continue
                    val name = ni.name.lowercase()
                    val isWifiLike = name.startsWith("wlan") || name.startsWith("wifi") || name.startsWith("ap")
                    if (!isWifiLike) continue
                    for (addr in ni.inetAddresses) {
                        if (addr is Inet4Address && !addr.isLoopbackAddress && addr.isSiteLocalAddress) {
                            return addr.hostAddress
                        }
                    }
                }
                null
            } catch (_: Exception) {
                null
            }
        }
    }

    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var wifiReceiver: BroadcastReceiver? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingShutdownRunnable: Runnable? = null
    private var stopOnWifiChange: Boolean = true

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val ip = intent?.getStringExtra(EXTRA_IP) ?: ""
        val port = intent?.getIntExtra(EXTRA_PORT, 8718) ?: 8718
        val ssid = intent?.getStringExtra(EXTRA_SSID) ?: ""
        val url = intent?.getStringExtra(EXTRA_URL)
            ?: if (ip.isNotEmpty()) "http://$ip:$port" else "http://127.0.0.1:$port"
        stopOnWifiChange = intent?.getBooleanExtra(EXTRA_STOP_ON_WIFI_CHANGE, true) ?: true

        activeUrl = url
        activePort = port
        activeWifiSignature = "$ssid|$ip"
        isRunning = true

        val notif = NotificationManagerHelper.buildPcModeNotification(
            this,
            "PC Mode running — $url",
            "Tap to stop · Port $port"
        )
        startForeground(NotificationManagerHelper.ID_PC_MODE, notif)
        registerWifiMonitor()
        return START_STICKY
    }

    private fun registerWifiMonitor() {
        unregisterWifiMonitor()
        if (!stopOnWifiChange) return
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val req = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .build()
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onLost(network: Network) {
                if (!stopOnWifiChange) return
                // Allow a 30s grace window so brief WiFi blips that return to
                // the same SSID/IP do not kill the PC Mode server (BUG-10).
                cancelPendingShutdown()
                val shutdown = Runnable {
                    if (stopOnWifiChange) {
                        onWifiChangedCallback?.invoke()
                        stopSelf()
                    }
                }
                pendingShutdownRunnable = shutdown
                mainHandler.postDelayed(shutdown, WIFI_LOST_GRACE_MS)
            }

            override fun onAvailable(network: Network) {
                handleWifiCandidate()
            }

            override fun onLinkPropertiesChanged(
                network: Network,
                linkProperties: android.net.LinkProperties
            ) {
                handleWifiCandidate()
            }
        }
        try {
            cm.registerNetworkCallback(req, cb)
            networkCallback = cb
        } catch (_: Exception) {
        }
    }

    private fun handleWifiCandidate() {
        val prev = activeWifiSignature ?: return
        if (prev == "|") return
        val parts = prev.split("|", limit = 2)
        val prevSsid = parts.getOrElse(0) { "" }
        val prevIp = parts.getOrElse(1) { "" }

        val info = inspectWifi(applicationContext)
        val newSsid = (info["ssid"] as? String) ?: ""
        val newIp = (info["ip"] as? String) ?: ""

        // onAvailable() often fires before DHCP assigns IPv4 or before SSID
        // stabilizes; wait for a real IP instead of falsely killing the server (R2-01).
        if (newIp.isEmpty()) return

        val sameIp = prevIp.isNotEmpty() && newIp == prevIp
        val ssidChanged = prevSsid.isNotEmpty() && newSsid.isNotEmpty() && newSsid != prevSsid

        if (sameIp && !ssidChanged) {
            cancelPendingShutdown()
            return
        }
        if (stopOnWifiChange && (!sameIp || ssidChanged)) {
            cancelPendingShutdown()
            onWifiChangedCallback?.invoke()
            stopSelf()
        }
    }

    private fun cancelPendingShutdown() {
        val r = pendingShutdownRunnable ?: return
        pendingShutdownRunnable = null
        mainHandler.removeCallbacks(r)
    }

    private fun unregisterWifiMonitor() {
        cancelPendingShutdown()
        val cb = networkCallback ?: return
        networkCallback = null
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            cm.unregisterNetworkCallback(cb)
        } catch (_: Exception) {
        }
        val rec = wifiReceiver ?: return
        wifiReceiver = null
        try {
            unregisterReceiver(rec)
        } catch (_: Exception) {
        }
    }

    override fun onDestroy() {
        unregisterWifiMonitor()
        isRunning = false
        activeUrl = ""
        activeWifiSignature = null
        super.onDestroy()
    }
}
