package com.yellowbird.yellowbird

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationAvailability
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.nio.charset.StandardCharsets
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToLong

/**
 * Android Foreground Location Service for reliable YellowBird Driver GPS tracking (§15).
 * Preserves high-accuracy 3s/1.5s collection, >70m coarse jump filtering, single
 * m/s -> km/h speed conversion, persistent notification ("YellowBird – Bus Tracking Active"),
 * WakeLock, SQLite FIFO offline buffering, heartbeat monitoring, and strict capture-time
 * ordering so stale/queued points never regress the live bus marker.
 */
class BackgroundLocationService : Service() {

    interface StatusListener {
        fun onStatusChanged(status: Map<String, Any?>)
    }

    companion object {
        private const val TAG = "YellowBirdBgLoc"

        const val ACTION_START = "com.yellowbird.app.START_TRACKING"
        const val ACTION_STOP = "com.yellowbird.app.STOP_TRACKING"
        const val ACTION_UPDATE_TOKEN = "com.yellowbird.app.UPDATE_TOKEN"

        const val EXTRA_BUS_ID = "busId"
        const val EXTRA_TRIP_ID = "tripId"
        const val EXTRA_DRIVER_ID = "driverId"
        const val EXTRA_DRIVER_USER_ID = "driverUserId"
        const val EXTRA_RTDB_URL = "rtdbUrl"
        const val EXTRA_ID_TOKEN = "idToken"
        const val EXTRA_REFRESH_TOKEN = "refreshToken"
        const val EXTRA_API_KEY = "apiKey"

        const val PREFS_NAME = "yb_bg_tracking_prefs"
        private const val CHANNEL_ID = "yellowbird_tracking"
        private const val NOTIFICATION_ID = 4201
        private const val GPS_INTERVAL_MS = 3000L
        private const val GPS_MIN_INTERVAL_MS = 1500L
        private const val HEARTBEAT_INTERVAL_MS = 10000L
        private const val GPS_STALE_THRESHOLD_MS = 20000L

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        private var statusListener: StatusListener? = null

        fun setStatusListener(listener: StatusListener?) {
            statusListener = listener
        }

        fun isDeviceLocationEnabled(ctx: Context): Boolean {
            val manager = ctx.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return false
            return try {
                LocationManagerCompat.isLocationEnabled(manager)
            } catch (_: Exception) {
                manager.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                    manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            }
        }

        fun buildStatusMap(ctx: Context): Map<String, Any?> {
            val prefs = ctx.getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
            val queue = OfflineGpsQueueHelper(ctx)
            val persistedActive = prefs.getBoolean("is_active_trip", false)
            val locationOn = isDeviceLocationEnabled(ctx)
            return mapOf(
                "isRunning" to isRunning,
                "isTracking" to (isRunning || persistedActive),
                "interruptedWasActive" to (persistedActive && !isRunning),
                "busId" to (prefs.getString(EXTRA_BUS_ID, "") ?: ""),
                "tripId" to (prefs.getString(EXTRA_TRIP_ID, "") ?: ""),
                "queuedCount" to queue.count(),
                "gpsStatus" to (prefs.getString("service_state", if (isRunning) "active" else "stopped") ?: "stopped"),
                "internetOnline" to prefs.getBoolean("internet_online", true),
                "locationEnabled" to locationOn,
                "latitude" to (prefs.getString("last_lat", "0")?.toDoubleOrNull() ?: 0.0),
                "longitude" to (prefs.getString("last_lng", "0")?.toDoubleOrNull() ?: 0.0),
                "speedKmh" to (prefs.getString("last_speed", "0")?.toDoubleOrNull() ?: 0.0),
                "accuracyMeters" to (prefs.getString("last_accuracy", "0")?.toDoubleOrNull() ?: 0.0),
                "heading" to (prefs.getString("last_heading", "0")?.toDoubleOrNull() ?: 0.0),
                "lastGpsAtMs" to prefs.getLong("last_gps_at_ms", 0L),
                "lastHeartbeatAtMs" to prefs.getLong("last_heartbeat_at_ms", 0L),
            )
        }
    }

    private lateinit var prefs: SharedPreferences
    private lateinit var queueHelper: OfflineGpsQueueHelper
    private lateinit var fusedClient: FusedLocationProviderClient
    private var locationCallback: LocationCallback? = null
    private lateinit var workerThread: HandlerThread
    private lateinit var workerHandler: Handler
    private lateinit var networkExecutor: ExecutorService
    private var connectivityManager: ConnectivityManager? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var wakeLock: PowerManager.WakeLock? = null

    @Volatile private var busId: String = ""
    @Volatile private var tripId: String = ""
    @Volatile private var driverId: String = ""
    @Volatile private var driverUserId: String = ""
    @Volatile private var rtdbUrl: String = ""
    @Volatile private var idToken: String = ""
    @Volatile private var refreshToken: String = ""
    @Volatile private var apiKey: String = ""

    @Volatile private var internetOnline: Boolean = true
    @Volatile private var gpsStatus: String = "acquiring"
    @Volatile private var lastAccuracy: Double = 0.0
    @Volatile private var lastGpsAtMs: Long = 0L
    @Volatile private var lastPublishedCaptureMs: Long = 0L
    @Volatile private var lastHistoryLoggedMs: Long = 0L
    @Volatile private var hasValidFix: Boolean = false
    private var locationProviderReceiver: BroadcastReceiver? = null

    private val heartbeatRunnable = object : Runnable {
        override fun run() {
            if (!isRunning) return
            val now = System.currentTimeMillis()
            refreshLocationAvailabilityState()
            if (isDeviceLocationEnabled(this@BackgroundLocationService) &&
                hasLocationPermission() &&
                hasValidFix &&
                (now - lastGpsAtMs) > GPS_STALE_THRESHOLD_MS
            ) {
                gpsStatus = "gps_lost"
                prefs.edit().putString("service_state", "gps_lost").apply()
                updateNotification("GPS signal lost — waiting to reacquire")
            }
            networkExecutor.execute {
                flushOfflineQueue()
                sendHeartbeat(now)
            }
            emitStatus()
            workerHandler.postDelayed(this, HEARTBEAT_INTERVAL_MS)
        }
    }

    private fun refreshLocationAvailabilityState() {
        val locationOn = isDeviceLocationEnabled(this)
        val hasPerm = hasLocationPermission()
        if (!hasPerm) {
            gpsStatus = "permission_denied"
            prefs.edit().putString("service_state", "permission_denied").apply()
            updateNotification("Location permission missing — grant permission to resume")
        } else if (!locationOn) {
            gpsStatus = "gps_disabled"
            prefs.edit().putString("service_state", "gps_disabled").apply()
            updateNotification("Phone Location is OFF — turn ON Location to resume")
        } else if (gpsStatus == "gps_disabled" || gpsStatus == "permission_denied") {
            gpsStatus = "acquiring"
            prefs.edit().putString("service_state", "acquiring").apply()
            updateNotification("Acquiring GPS signal…")
            startLocationUpdates()
        }
    }

    override fun onCreate() {
        super.onCreate()
        prefs = getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
        queueHelper = OfflineGpsQueueHelper(this)
        fusedClient = LocationServices.getFusedLocationProviderClient(this)
        networkExecutor = Executors.newSingleThreadExecutor()
        workerThread = HandlerThread("YellowBirdLocationThread").apply { start() }
        workerHandler = Handler(workerThread.looper)
        lastPublishedCaptureMs = prefs.getLong("last_published_capture_ms", 0L)
        createNotificationChannel()
        registerNetworkCallback()
        registerLocationProviderReceiver()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: ACTION_START

        if (action == ACTION_STOP) {
            stopAndCleanup()
            return START_NOT_STICKY
        }

        if (action == ACTION_UPDATE_TOKEN && intent != null) {
            val newIdToken = intent.getStringExtra(EXTRA_ID_TOKEN).orEmpty()
            val newRefresh = intent.getStringExtra(EXTRA_REFRESH_TOKEN).orEmpty()
            if (newIdToken.isNotEmpty()) {
                idToken = newIdToken
                prefs.edit().putString(EXTRA_ID_TOKEN, idToken).apply()
            }
            if (newRefresh.isNotEmpty()) {
                refreshToken = newRefresh
                prefs.edit().putString(EXTRA_REFRESH_TOKEN, refreshToken).apply()
            }
            return START_STICKY
        }

        if (intent != null && intent.action == ACTION_START) {
            busId = intent.getStringExtra(EXTRA_BUS_ID).orEmpty()
            tripId = intent.getStringExtra(EXTRA_TRIP_ID).orEmpty()
            driverId = intent.getStringExtra(EXTRA_DRIVER_ID).orEmpty()
            driverUserId = intent.getStringExtra(EXTRA_DRIVER_USER_ID).orEmpty()
            rtdbUrl = intent.getStringExtra(EXTRA_RTDB_URL).orEmpty()
            idToken = intent.getStringExtra(EXTRA_ID_TOKEN).orEmpty()
            refreshToken = intent.getStringExtra(EXTRA_REFRESH_TOKEN).orEmpty()
            apiKey = intent.getStringExtra(EXTRA_API_KEY).orEmpty()
            // Clear stale coordinates/timestamps from any previous trip so phantom
            // cached fixes never trigger speed/ping increments on trip start.
            lastPublishedCaptureMs = 0L
            lastHistoryLoggedMs = 0L
            lastAccuracy = 0.0
            lastGpsAtMs = 0L
            hasValidFix = false
            gpsStatus = if (isDeviceLocationEnabled(this)) "acquiring" else "gps_disabled"
            clearStaleGpsPrefs()
            saveConfigToPrefs(activeTrip = true)
        } else {
            if (!prefs.getBoolean("is_active_trip", false)) {
                stopSelf()
                return START_NOT_STICKY
            }
            busId = prefs.getString(EXTRA_BUS_ID, "").orEmpty()
            tripId = prefs.getString(EXTRA_TRIP_ID, "").orEmpty()
            driverId = prefs.getString(EXTRA_DRIVER_ID, "").orEmpty()
            driverUserId = prefs.getString(EXTRA_DRIVER_USER_ID, "").orEmpty()
            rtdbUrl = prefs.getString(EXTRA_RTDB_URL, "").orEmpty()
            idToken = prefs.getString(EXTRA_ID_TOKEN, "").orEmpty()
            refreshToken = prefs.getString(EXTRA_REFRESH_TOKEN, "").orEmpty()
            apiKey = prefs.getString(EXTRA_API_KEY, "").orEmpty()
        }

        if (busId.isEmpty() || rtdbUrl.isEmpty()) {
            stopSelf()
            return START_NOT_STICKY
        }

        if (!hasLocationPermission()) {
            gpsStatus = "permission_denied"
            prefs.edit().putString("service_state", "permission_denied").apply()
            emitStatus()
            stopSelf()
            return START_NOT_STICKY
        }

        if (!isDeviceLocationEnabled(this)) {
            gpsStatus = "gps_disabled"
            prefs.edit().putString("service_state", "gps_disabled").apply()
        }

        promoteToForeground()
        acquireWakeLock()
        isRunning = true
        internetOnline = checkCurrentConnectivity()
        prefs.edit().putBoolean("internet_online", internetOnline).apply()
        if (isDeviceLocationEnabled(this)) {
            startLocationUpdates()
        } else {
            updateNotification("Phone Location is OFF — turn ON Location to resume")
        }

        workerHandler.removeCallbacks(heartbeatRunnable)
        workerHandler.postDelayed(heartbeatRunnable, 2000L)
        emitStatus()
        return START_STICKY
    }

    private fun promoteToForeground() {
        val initialDetail = if (isDeviceLocationEnabled(this)) {
            "Acquiring GPS signal…"
        } else {
            "Phone Location is OFF — turn ON Location to resume"
        }
        val notification = buildNotification(initialDetail)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (ex: SecurityException) {
            Log.e(TAG, "Foreground start rejected due to missing permission", ex)
            gpsStatus = "permission_denied"
            stopSelf()
        }
    }

    private fun buildNotification(detailText: String): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pendingIntent = PendingIntent.getActivity(this, 0, launchIntent, piFlags)

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("SKH Transit – Bus Tracking Active")
            .setContentText(detailText)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(pendingIntent)
            .build()
    }

    private fun updateNotification(detailText: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        if (nm != null && isRunning) {
            nm.notify(NOTIFICATION_ID, buildNotification(detailText))
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "SKH Transit Live Bus Tracking",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Persistent notification while bus route tracking is active"
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.createNotificationChannel(channel)
        }
    }

    private fun acquireWakeLock() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "YellowBird::GpsTrackingWakeLock")
                wakeLock?.setReferenceCounted(false)
            }
            if (wakeLock?.isHeld == false) {
                wakeLock?.acquire(4 * 60 * 60 * 1000L)
            }
        } catch (ex: Exception) {
            Log.w(TAG, "WakeLock acquire warning", ex)
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {
        }
    }

    private fun hasLocationPermission(): Boolean {
        val fine = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION)
        val coarse = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION)
        return fine == PackageManager.PERMISSION_GRANTED || coarse == PackageManager.PERMISSION_GRANTED
    }

    private fun clearStaleGpsPrefs() {
        prefs.edit()
            .remove("last_lat")
            .remove("last_lng")
            .remove("last_speed")
            .remove("last_accuracy")
            .remove("last_heading")
            .remove("last_gps_at_ms")
            .remove("last_heartbeat_at_ms")
            .apply()
    }

    private fun startLocationUpdates() {
        stopLocationUpdates()
        val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, GPS_INTERVAL_MS)
            .setMinUpdateIntervalMillis(GPS_MIN_INTERVAL_MS)
            .setWaitForAccurateLocation(false)
            .build()

        locationCallback = object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                val loc = result.lastLocation ?: return
                handleLocationFix(loc)
            }

            override fun onLocationAvailability(availability: LocationAvailability) {
                if (!isRunning) return
                refreshLocationAvailabilityState()
                emitStatus()
            }
        }

        try {
            fusedClient.requestLocationUpdates(request, locationCallback!!, workerThread.looper)
        } catch (ex: SecurityException) {
            Log.e(TAG, "Location updates permission error", ex)
            gpsStatus = "permission_denied"
            emitStatus()
        }
    }

    private fun stopLocationUpdates() {
        val cb = locationCallback
        if (cb != null) {
            try {
                fusedClient.removeLocationUpdates(cb)
            } catch (_: Exception) {
            }
            locationCallback = null
        }
    }

    private fun handleLocationFix(loc: Location) {
        val lat = loc.latitude
        val lng = loc.longitude
        val acc = if (loc.hasAccuracy()) loc.accuracy.toDouble() else 0.0
        if (lat == 0.0 && lng == 0.0) return

        val captureMs = if (loc.time > 0L) loc.time else System.currentTimeMillis()
        // Reject out-of-order OS location deliveries and sudden >70m coarse jumps after pinpoint lock.
        if (hasValidFix && captureMs <= lastGpsAtMs) return
        if (hasValidFix && lastAccuracy > 0.0 && lastAccuracy < 15.0 && acc > 70.0 && (captureMs - lastGpsAtMs) < 30000L) {
            return
        }

        // Convert speed once (m/s -> km/h), preserving exact single conversion semantics (§15).
        val rawSpeedKmh = if (loc.hasSpeed()) max(0.0, loc.speed * 3.6) else 0.0
        val speedKmh = (rawSpeedKmh * 10.0).roundToLong() / 10.0
        val heading = if (loc.hasBearing()) loc.bearing.toDouble() else 0.0

        hasValidFix = true
        lastAccuracy = acc
        lastGpsAtMs = captureMs
        gpsStatus = "active"

        prefs.edit()
            .putString("last_lat", lat.toString())
            .putString("last_lng", lng.toString())
            .putString("last_speed", speedKmh.toString())
            .putString("last_accuracy", acc.toString())
            .putString("last_heading", heading.toString())
            .putString("service_state", "active")
            .putLong("last_gps_at_ms", captureMs)
            .apply()

        val livePayload = JSONObject().apply {
            put("bus_id", busId)
            put("trip_id", tripId)
            put("driver_id", driverId)
            put("driver_user_id", driverUserId)
            put("latitude", lat)
            put("longitude", lng)
            put("speed", speedKmh)
            put("heading", heading.roundToLong())
            put("accuracy", acc.roundToLong())
            put("status", "in_progress")
            put("event_type", "LOCATION_UPDATE")
            put("gps_status", "active")
            put("service_state", "active")
            put("location_enabled", true)
            put("background_service", true)
            put("internet_online", internetOnline)
            put("heartbeat_at_ms", System.currentTimeMillis())
            put("updated_at_ms", captureMs)
        }

        val payloadStr = livePayload.toString()
        networkExecutor.execute { pushOrQueueLocation(captureMs, payloadStr) }

        val queued = queueHelper.count()
        if (!internetOnline || queued > 0) {
            updateNotification("Offline buffering • $queued GPS points queued")
        } else {
            updateNotification("Live GPS active • ±${acc.roundToLong()}m • ${speedKmh.roundToLong()} km/h")
        }
        emitStatus()
    }

    private fun pushOrQueueLocation(recordedAtMs: Long, payloadJson: String) {
        if (!internetOnline) {
            queueHelper.enqueue(busId, recordedAtMs, payloadJson)
            emitStatus()
            return
        }

        if (queueHelper.count() > 0) {
            flushOfflineQueue()
        }

        val endpoint = "${trimSlash(rtdbUrl)}/live_buses/$busId.json"
        if (httpPatchWithRefresh(endpoint, payloadJson)) {
            if (recordedAtMs > lastPublishedCaptureMs) {
                lastPublishedCaptureMs = recordedAtMs
                prefs.edit().putLong("last_published_capture_ms", lastPublishedCaptureMs).apply()
            }
            if (lastHistoryLoggedMs == 0L || (recordedAtMs - lastHistoryLoggedMs) >= 4000L) {
                val histBody = JSONObject().apply {
                    put(recordedAtMs.toString(), JSONObject(payloadJson))
                }.toString()
                val histEndpoint = "${trimSlash(rtdbUrl)}/bus_history/$busId.json"
                if (httpPatchWithRefresh(histEndpoint, histBody)) {
                    lastHistoryLoggedMs = recordedAtMs
                }
            }
            recordHeartbeatSuccess(System.currentTimeMillis())
        } else {
            queueHelper.enqueue(busId, recordedAtMs, payloadJson)
        }
        emitStatus()
    }

    private fun flushOfflineQueue() {
        if (!internetOnline || rtdbUrl.isEmpty() || busId.isEmpty()) return

        while (internetOnline) {
            val batch = queueHelper.peekBatch(50)
            if (batch.isEmpty()) break

            try {
                val historyMap = JSONObject()
                var latest: OfflineGpsQueueHelper.QueuedPoint? = null
                for (pt in batch) {
                    val obj = JSONObject(pt.payloadJson).apply {
                        put("synced_from_offline", true)
                    }
                    historyMap.put(pt.recordedAtMs.toString(), obj)
                    latest = pt
                }

                val histUrl = "${trimSlash(rtdbUrl)}/bus_history/$busId.json"
                if (!httpPatchWithRefresh(histUrl, historyMap.toString())) break

                // Only update live_buses if this buffered capture timestamp is strictly newer
                // than the latest capture already published live (prevents backward marker jumps).
                if (latest != null && latest.recordedAtMs > lastPublishedCaptureMs) {
                    val liveObj = JSONObject(latest.payloadJson).apply {
                        put("heartbeat_at_ms", System.currentTimeMillis())
                        put("internet_online", true)
                        put("queued_count", max(0, queueHelper.count() - batch.size))
                    }
                    val liveUrl = "${trimSlash(rtdbUrl)}/live_buses/$busId.json"
                    if (httpPatchWithRefresh(liveUrl, liveObj.toString())) {
                        lastPublishedCaptureMs = latest.recordedAtMs
                        prefs.edit().putLong("last_published_capture_ms", lastPublishedCaptureMs).apply()
                    }
                }

                queueHelper.deleteBatch(batch)
                recordHeartbeatSuccess(System.currentTimeMillis())
            } catch (ex: Exception) {
                Log.w(TAG, "Offline queue flush warning", ex)
                break
            }
        }

        if (isRunning && queueHelper.count() == 0 && hasValidFix) {
            updateNotification("Live GPS active • Synced")
        }
        emitStatus()
    }

    private fun sendHeartbeat(nowMs: Long) {
        if (!internetOnline || rtdbUrl.isEmpty() || busId.isEmpty()) return
        try {
            val locationOn = isDeviceLocationEnabled(this) && hasLocationPermission()
            val effectiveState = when {
                !hasLocationPermission() -> "permission_denied"
                !isDeviceLocationEnabled(this) -> "gps_disabled"
                gpsStatus == "gps_lost" -> "gps_lost"
                !hasValidFix -> "acquiring"
                else -> "active"
            }
            val hb = JSONObject().apply {
                put("bus_id", busId)
                put("trip_id", tripId)
                put("driver_id", driverId)
                put("driver_user_id", driverUserId)
                put("status", "in_progress")
                put("gps_status", effectiveState)
                put("service_state", effectiveState)
                put("location_enabled", locationOn)
                put("background_service", true)
                put("internet_online", internetOnline)
                put("queued_count", queueHelper.count())
                put("heartbeat_at_ms", nowMs)
            }
            val url = "${trimSlash(rtdbUrl)}/live_buses/$busId.json"
            if (httpPatchWithRefresh(url, hb.toString())) {
                recordHeartbeatSuccess(System.currentTimeMillis())
            }
        } catch (_: Exception) {
        }
    }

    private fun recordHeartbeatSuccess(ts: Long) {
        prefs.edit().putLong("last_heartbeat_at_ms", ts).apply()
    }

    private fun httpPatchWithRefresh(baseUrl: String, jsonBody: String): Boolean {
        var status = executeHttp("PATCH", appendAuth(baseUrl), jsonBody)
        if (status == 401 && refreshFirebaseIdToken()) {
            status = executeHttp("PATCH", appendAuth(baseUrl), jsonBody)
        }
        return status in 200..299
    }

    private fun appendAuth(url: String): String {
        if (idToken.isEmpty()) return url
        return "$url${if (url.contains("?")) "&" else "?"}auth=$idToken"
    }

    private fun executeHttp(method: String, targetUrl: String, body: String): Int {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(targetUrl).openConnection() as HttpURLConnection).apply {
                connectTimeout = 10000
                readTimeout = 10000
                setRequestProperty("Content-Type", "application/json; charset=UTF-8")
                if (method == "PATCH") {
                    requestMethod = "POST"
                    setRequestProperty("X-HTTP-Method-Override", "PATCH")
                } else {
                    requestMethod = method
                }
                doOutput = true
                outputStream.use { os: OutputStream ->
                    os.write(body.toByteArray(StandardCharsets.UTF_8))
                }
            }
            conn.responseCode
        } catch (_: Exception) {
            -1
        } finally {
            conn?.disconnect()
        }
    }

    private fun refreshFirebaseIdToken(): Boolean {
        if (refreshToken.isEmpty() || apiKey.isEmpty()) return false
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL("https://securetoken.googleapis.com/v1/token?key=$apiKey").openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 10000
                readTimeout = 10000
                setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                doOutput = true
                val form = "grant_type=refresh_token&refresh_token=$refreshToken"
                outputStream.use { it.write(form.toByteArray(StandardCharsets.UTF_8)) }
            }
            if (conn.responseCode != 200) return false
            val raw = BufferedReader(InputStreamReader(conn.inputStream, StandardCharsets.UTF_8)).use { it.readText() }
            val resp = JSONObject(raw)
            val newId = resp.optString("id_token", "")
            val newRef = resp.optString("refresh_token", "")
            if (newId.isNotEmpty()) {
                idToken = newId
                if (newRef.isNotEmpty()) refreshToken = newRef
                prefs.edit()
                    .putString(EXTRA_ID_TOKEN, idToken)
                    .putString(EXTRA_REFRESH_TOKEN, refreshToken)
                    .apply()
                true
            } else {
                false
            }
        } catch (ex: Exception) {
            Log.w(TAG, "Firebase token refresh warning", ex)
            false
        } finally {
            conn?.disconnect()
        }
    }

    private fun registerLocationProviderReceiver() {
        try {
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) {
                    if (!isRunning) return
                    refreshLocationAvailabilityState()
                    networkExecutor.execute {
                        sendHeartbeat(System.currentTimeMillis())
                    }
                    emitStatus()
                }
            }
            locationProviderReceiver = receiver
            val filter = IntentFilter().apply {
                addAction(LocationManager.PROVIDERS_CHANGED_ACTION)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT) {
                    addAction(LocationManager.MODE_CHANGED_ACTION)
                }
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("DEPRECATION")
                registerReceiver(receiver, filter)
            }
        } catch (ex: Exception) {
            Log.w(TAG, "Location provider receiver registration warning", ex)
        }
    }

    private fun registerNetworkCallback() {
        try {
            connectivityManager = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    internetOnline = true
                    prefs.edit().putBoolean("internet_online", true).apply()
                    if (isRunning) {
                        networkExecutor.execute {
                            flushOfflineQueue()
                            sendHeartbeat(System.currentTimeMillis())
                        }
                    }
                    emitStatus()
                }

                override fun onLost(network: Network) {
                    internetOnline = checkCurrentConnectivity()
                    prefs.edit().putBoolean("internet_online", internetOnline).apply()
                    if (!internetOnline && isRunning) {
                        updateNotification("Internet lost — saving GPS offline (${queueHelper.count()} queued)")
                    }
                    emitStatus()
                }
            }
            networkCallback = cb
            connectivityManager?.registerDefaultNetworkCallback(cb)
        } catch (ex: Exception) {
            Log.w(TAG, "Connectivity callback registration warning", ex)
        }
    }

    private fun checkCurrentConnectivity(): Boolean {
        val cm = connectivityManager ?: return true
        return try {
            val net = cm.activeNetwork ?: return false
            val caps = cm.getNetworkCapabilities(net) ?: return false
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        } catch (_: Exception) {
            true
        }
    }

    private fun saveConfigToPrefs(activeTrip: Boolean) {
        val state = when {
            !activeTrip -> "stopped"
            !isDeviceLocationEnabled(this) -> "gps_disabled"
            else -> "active"
        }
        prefs.edit()
            .putBoolean("is_active_trip", activeTrip)
            .putString(EXTRA_BUS_ID, busId)
            .putString(EXTRA_TRIP_ID, tripId)
            .putString(EXTRA_DRIVER_ID, driverId)
            .putString(EXTRA_DRIVER_USER_ID, driverUserId)
            .putString(EXTRA_RTDB_URL, rtdbUrl)
            .putString(EXTRA_ID_TOKEN, idToken)
            .putString(EXTRA_REFRESH_TOKEN, refreshToken)
            .putString(EXTRA_API_KEY, apiKey)
            .putString("service_state", state)
            .putLong("last_published_capture_ms", lastPublishedCaptureMs)
            .apply()
    }

    private fun emitStatus() {
        statusListener ?: return
        val status = buildStatusMap(this)
        Handler(Looper.getMainLooper()).post {
            statusListener?.onStatusChanged(status)
        }
    }

    private fun stopAndCleanup() {
        isRunning = false
        stopLocationUpdates()
        workerHandler.removeCallbacks(heartbeatRunnable)
        val endedBusId = busId
        val endedTripId = tripId
        val endedRtdbUrl = rtdbUrl

        lastPublishedCaptureMs = 0L
        hasValidFix = false
        lastGpsAtMs = 0L
        lastAccuracy = 0.0
        clearStaleGpsPrefs()
        saveConfigToPrefs(activeTrip = false)

        if (endedBusId.isNotEmpty() && endedRtdbUrl.isNotEmpty()) {
            networkExecutor.execute {
                flushOfflineQueue()
                try {
                    val endObj = JSONObject().apply {
                        put("bus_id", endedBusId)
                        put("trip_id", endedTripId)
                        put("status", "completed")
                        put("event_type", "TRIP_ENDED")
                        put("service_state", "stopped")
                        put("background_service", false)
                        put("queued_count", 0)
                        put("heartbeat_at_ms", System.currentTimeMillis())
                        put("updated_at_ms", System.currentTimeMillis())
                    }
                    httpPatchWithRefresh("${trimSlash(endedRtdbUrl)}/live_buses/$endedBusId.json", endObj.toString())
                } catch (_: Exception) {
                }
            }
        }

        emitStatus()
        releaseWakeLock()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        isRunning = false
        stopLocationUpdates()
        workerHandler.removeCallbacks(heartbeatRunnable)
        val cb = networkCallback
        if (cb != null) {
            try {
                connectivityManager?.unregisterNetworkCallback(cb)
            } catch (_: Exception) {
            }
        }
        val providerReceiver = locationProviderReceiver
        if (providerReceiver != null) {
            try {
                unregisterReceiver(providerReceiver)
            } catch (_: Exception) {
            }
        }
        releaseWakeLock()
        workerThread.quitSafely()
        networkExecutor.shutdown()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun trimSlash(url: String): String = if (url.endsWith("/")) url.dropLast(1) else url
}
