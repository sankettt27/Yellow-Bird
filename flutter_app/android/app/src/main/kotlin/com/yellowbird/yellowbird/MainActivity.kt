package com.yellowbird.yellowbird

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.ViewGroup
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.google.android.gms.common.api.ResolvableApiException
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.LocationSettingsRequest
import com.google.android.gms.location.Priority
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Main FlutterActivity preserving YellowBird's cold-launch Splash overlay fade (250ms),
 * immersive full-screen edge-to-edge cutout rendering, coordinator single-fix capture,
 * and driver foreground-service tracking bridge.
 */
class MainActivity : FlutterActivity() {
    private var launchImage: LaunchImageView? = null
    private var launchShown = false
    private var dismissingLaunch = false
    private var pendingLocationResult: MethodChannel.Result? = null
    private var pendingBgPermissionResult: MethodChannel.Result? = null
    private var pendingLocationSettingsResult: MethodChannel.Result? = null
    private var pendingBgPermissionCode: Int = 0
    private var statusEventSink: EventChannel.EventSink? = null

    companion object {
        private const val LAUNCH_CHANNEL = "com.yellowbird.app/launch_screen"
        private const val APP_INFO_CHANNEL = "com.yellowbird.app/app_info"
        private const val LOCATION_CHANNEL = "com.yellowbird.app/location"
        private const val BG_TRACKING_CHANNEL = "com.yellowbird.app/background_tracking"
        private const val BG_TRACKING_EVENTS = "com.yellowbird.app/background_tracking_events"
        private const val NOTIFICATIONS_CHANNEL = "com.yellowbird.app/notifications"

        private const val REQ_CODE_LOCATION = 4102
        private const val REQ_CODE_BG_STARTUP_NOTIF = 4103
        private const val REQ_CODE_BG_FOREGROUND = 4104
        private const val REQ_CODE_BG_ALWAYS = 4105
        private const val REQ_CODE_LOCATION_SETTINGS = 4106
        private const val FIX_TIMEOUT_MS = 12000L
        private const val PRE_TRIP_FIX_TIMEOUT_MS = 8000L
        private const val MAX_INITIAL_FIX_AGE_MS = 90000L
    }

    private fun enterFullscreen() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val lp = window.attributes
            lp.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            window.attributes = lp
        }
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.systemBarsBehavior =
            WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        controller.hide(WindowInsetsCompat.Type.systemBars())
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) enterFullscreen()
    }

    private fun dismissLaunchImage() {
        runOnUiThread {
            val image = launchImage
            if (image != null && !dismissingLaunch) {
                dismissingLaunch = true
                image.animate()
                    .alpha(0f)
                    .setDuration(250L)
                    .withEndAction {
                        (image.parent as? ViewGroup)?.removeView(image)
                        launchImage = null
                    }
                    .start()
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LAUNCH_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "ready") {
                    dismissLaunchImage()
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_INFO_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppVersion" -> {
                        try {
                            val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                packageManager.getPackageInfo(
                                    packageName,
                                    PackageManager.PackageInfoFlags.of(0)
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                packageManager.getPackageInfo(packageName, 0)
                            }
                            val vCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                pkgInfo.longVersionCode.toString()
                            } else {
                                @Suppress("DEPRECATION")
                                pkgInfo.versionCode.toString()
                            }
                            result.success(
                                mapOf(
                                    "versionName" to (pkgInfo.versionName ?: "1.0.8"),
                                    "versionCode" to vCode
                                )
                            )
                        } catch (_: Exception) {
                            result.success(mapOf("versionName" to "1.0.8", "versionCode" to "9"))
                        }
                    }
                    "openMailto" -> {
                        val email = call.argument<String>("email")?.trim().orEmpty()
                        if (email.isEmpty()) {
                            result.success(false)
                        } else {
                            try {
                                val intent = Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:$email")).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(intent)
                                result.success(true)
                            } catch (_: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFICATIONS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ensureChannel" -> {
                        TripAlertNotifier.ensureAlertsChannel(this)
                        result.success(true)
                    }
                    "showAlert" -> {
                        val id = call.argument<String>("id").orEmpty()
                        val title = call.argument<String>("title").orEmpty()
                        val body = call.argument<String>("body").orEmpty()
                        val dedupKey = call.argument<String>("dedupKey")
                        val shown = TripAlertNotifier.showTripAlert(
                            this,
                            id = id,
                            title = title,
                            body = body,
                            dedupKey = dedupKey,
                        )
                        result.success(shown)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LOCATION_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "captureCurrentLocation") {
                    handleCaptureLocation(result)
                } else {
                    result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, BG_TRACKING_EVENTS)
            .setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                        statusEventSink = events
                        BackgroundLocationService.setStatusListener(
                            object : BackgroundLocationService.StatusListener {
                                override fun onStatusChanged(status: Map<String, Any?>) {
                                    statusEventSink?.success(status)
                                }
                            },
                        )
                        events?.success(BackgroundLocationService.buildStatusMap(this@MainActivity))
                    }

                    override fun onCancel(arguments: Any?) {
                        statusEventSink = null
                        BackgroundLocationService.setStatusListener(null)
                    }
                },
            )

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BG_TRACKING_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkPermissionsStatus" -> result.success(collectTrackingPermissions())
                    "requestStartupPermissions" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) !=
                            PackageManager.PERMISSION_GRANTED
                        ) {
                            requestBgPermissions(
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                REQ_CODE_BG_STARTUP_NOTIF,
                                result,
                            )
                        } else {
                            result.success(collectTrackingPermissions())
                        }
                    }
                    "requestForegroundPermissions" -> {
                        if (hasLocationPermission()) {
                            result.success(collectTrackingPermissions())
                        } else {
                            val perms = mutableListOf(
                                Manifest.permission.ACCESS_FINE_LOCATION,
                                Manifest.permission.ACCESS_COARSE_LOCATION,
                            )
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                perms.add(Manifest.permission.POST_NOTIFICATIONS)
                            }
                            requestBgPermissions(perms.toTypedArray(), REQ_CODE_BG_FOREGROUND, result)
                        }
                    }
                    "requestBackgroundPermission" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                            result.success(collectTrackingPermissions())
                        } else if (ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.ACCESS_BACKGROUND_LOCATION,
                            ) == PackageManager.PERMISSION_GRANTED ||
                            !hasLocationPermission()
                        ) {
                            result.success(collectTrackingPermissions())
                        } else {
                            requestBgPermissions(
                                arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION),
                                REQ_CODE_BG_ALWAYS,
                                result,
                            )
                        }
                    }
                    "ensureDeviceLocationEnabled" -> ensureDeviceLocationEnabled(result)
                    "acquireInitialGpsFix" -> acquireInitialGpsFix(result)
                    "openLocationSettings" -> {
                        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                            data = Uri.fromParts("package", packageName, null)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(null)
                    }
                    "openDeviceLocationSettings" -> {
                        val intent = Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(null)
                    }
                    "openBatteryOptimizationSettings" -> {
                        openBatteryOptimizationSettings()
                        result.success(null)
                    }
                    "startTrackingService" -> {
                        val busId = call.argument<String>("busId").orEmpty()
                        val rtdbUrl = call.argument<String>("rtdbUrl").orEmpty()
                        if (busId.isEmpty() || rtdbUrl.isEmpty()) {
                            result.error("INVALID_ARGS", "busId and rtdbUrl are required", null)
                            return@setMethodCallHandler
                        }
                        val svcIntent = Intent(this, BackgroundLocationService::class.java).apply {
                            action = BackgroundLocationService.ACTION_START
                            putExtra(BackgroundLocationService.EXTRA_BUS_ID, busId)
                            putExtra(BackgroundLocationService.EXTRA_TRIP_ID, call.argument<String>("tripId").orEmpty())
                            putExtra(BackgroundLocationService.EXTRA_DRIVER_ID, call.argument<String>("driverId").orEmpty())
                            putExtra(BackgroundLocationService.EXTRA_DRIVER_USER_ID, call.argument<String>("driverUserId").orEmpty())
                            putExtra(BackgroundLocationService.EXTRA_RTDB_URL, rtdbUrl)
                            putExtra(BackgroundLocationService.EXTRA_ID_TOKEN, call.argument<String>("idToken").orEmpty())
                            putExtra(BackgroundLocationService.EXTRA_REFRESH_TOKEN, call.argument<String>("refreshToken").orEmpty())
                            putExtra(BackgroundLocationService.EXTRA_API_KEY, call.argument<String>("apiKey").orEmpty())
                        }
                        ContextCompat.startForegroundService(this, svcIntent)
                        result.success(BackgroundLocationService.buildStatusMap(this))
                    }
                    "stopTrackingService" -> {
                        val svcIntent = Intent(this, BackgroundLocationService::class.java).apply {
                            action = BackgroundLocationService.ACTION_STOP
                        }
                        startService(svcIntent)
                        result.success(BackgroundLocationService.buildStatusMap(this))
                    }
                    "updateAuthTokens" -> {
                        if (BackgroundLocationService.isRunning) {
                            val svcIntent = Intent(this, BackgroundLocationService::class.java).apply {
                                action = BackgroundLocationService.ACTION_UPDATE_TOKEN
                                putExtra(BackgroundLocationService.EXTRA_ID_TOKEN, call.argument<String>("idToken").orEmpty())
                                putExtra(BackgroundLocationService.EXTRA_REFRESH_TOKEN, call.argument<String>("refreshToken").orEmpty())
                            }
                            startService(svcIntent)
                        }
                        result.success(null)
                    }
                    "getServiceStatus" -> result.success(BackgroundLocationService.buildStatusMap(this))
                    else -> result.notImplemented()
                }
            }
    }

    private fun collectTrackingPermissions(): Map<String, Any> {
        val fine = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        val background = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_BACKGROUND_LOCATION) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            fine || coarse
        }
        val notifications = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        var batteryIgnored = true
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
        if (pm != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            batteryIgnored = pm.isIgnoringBatteryOptimizations(packageName)
        }
        return mapOf(
            "fineLocation" to fine,
            "coarseLocation" to coarse,
            "backgroundLocation" to background,
            "notifications" to notifications,
            "batteryOptimizationIgnored" to batteryIgnored,
            "locationServicesEnabled" to isDeviceLocationEnabled(),
            "gpsProviderEnabled" to isGpsProviderEnabled(),
            "sdkInt" to Build.VERSION.SDK_INT,
        )
    }

    private fun isDeviceLocationEnabled(): Boolean {
        val manager = getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return false
        return try {
            LocationManagerCompat.isLocationEnabled(manager)
        } catch (_: Exception) {
            manager.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        }
    }

    private fun isGpsProviderEnabled(): Boolean {
        val manager = getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return false
        return try {
            manager.isProviderEnabled(LocationManager.GPS_PROVIDER)
        } catch (_: Exception) {
            false
        }
    }

    private fun ensureDeviceLocationEnabled(result: MethodChannel.Result) {
        if (isDeviceLocationEnabled() && isGpsProviderEnabled()) {
            result.success(collectTrackingPermissions())
            return
        }
        val locationRequest = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 3000L).build()
        val settingsReq = LocationSettingsRequest.Builder()
            .addLocationRequest(locationRequest)
            .setAlwaysShow(true)
            .build()

        LocationServices.getSettingsClient(this)
            .checkLocationSettings(settingsReq)
            .addOnSuccessListener {
                result.success(collectTrackingPermissions())
            }
            .addOnFailureListener { ex ->
                if (ex is ResolvableApiException) {
                    if (pendingLocationSettingsResult != null) {
                        result.success(collectTrackingPermissions())
                        return@addOnFailureListener
                    }
                    pendingLocationSettingsResult = result
                    try {
                        ex.startResolutionForResult(this, REQ_CODE_LOCATION_SETTINGS)
                    } catch (_: Exception) {
                        pendingLocationSettingsResult = null
                        result.success(collectTrackingPermissions())
                    }
                } else {
                    result.success(collectTrackingPermissions())
                }
            }
    }

    @SuppressLint("MissingPermission")
    private fun acquireInitialGpsFix(result: MethodChannel.Result) {
        if (!hasLocationPermission()) {
            result.error(
                "PERMISSION_DENIED",
                "Location permission is required before starting a trip.",
                null,
            )
            return
        }
        if (!isDeviceLocationEnabled()) {
            result.error(
                "GPS_DISABLED",
                "Phone Location is turned OFF. Turn on Location to start your trip.",
                null,
            )
            return
        }

        val fusedClient = LocationServices.getFusedLocationProviderClient(this)
        val handler = Handler(Looper.getMainLooper())
        var completed = false

        fun finishWithLocation(loc: Location?) {
            if (completed) return
            completed = true
            handler.removeCallbacksAndMessages(null)
            if (loc == null || (loc.latitude == 0.0 && loc.longitude == 0.0)) {
                result.error(
                    "NO_GPS_FIX",
                    "Could not get a live GPS lock yet. Make sure phone Location is ON (High Accuracy) and try Start Trip again.",
                    null,
                )
                return
            }
            val nowMs = System.currentTimeMillis()
            val fixTime = if (loc.time > 0L) loc.time else nowMs
            if (nowMs - fixTime > MAX_INITIAL_FIX_AGE_MS) {
                result.error(
                    "NO_GPS_FIX",
                    "Only an outdated GPS fix is available. Step into clear sky view and tap Start Trip again.",
                    null,
                )
                return
            }
            result.success(
                mapOf(
                    "latitude" to loc.latitude,
                    "longitude" to loc.longitude,
                    "accuracyMeters" to (if (loc.hasAccuracy()) loc.accuracy.toDouble() else 0.0),
                    "speedKmh" to 0.0,
                    "capturedAtMs" to fixTime,
                ),
            )
        }

        handler.postDelayed({
            if (!completed) {
                finishWithLocation(null)
            }
        }, PRE_TRIP_FIX_TIMEOUT_MS)

        try {
            fusedClient.getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, null)
                .addOnSuccessListener { loc ->
                    if (completed) return@addOnSuccessListener
                    if (loc != null && !(loc.latitude == 0.0 && loc.longitude == 0.0)) {
                        finishWithLocation(loc)
                    } else {
                        fusedClient.lastLocation
                            .addOnSuccessListener { lastLoc -> finishWithLocation(lastLoc) }
                            .addOnFailureListener { finishWithLocation(null) }
                    }
                }
                .addOnFailureListener {
                    if (!completed) finishWithLocation(null)
                }
        } catch (_: Exception) {
            finishWithLocation(null)
        }
    }

    private fun requestBgPermissions(
        permissions: Array<String>,
        code: Int,
        result: MethodChannel.Result,
    ) {
        if (pendingBgPermissionResult != null) {
            result.error("BUSY", "A permission prompt is already open.", null)
            return
        }
        pendingBgPermissionResult = result
        pendingBgPermissionCode = code
        ActivityCompat.requestPermissions(this, permissions, code)
    }

    private fun openBatteryOptimizationSettings() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                if (pm != null && !pm.isIgnoringBatteryOptimizations(packageName)) {
                    val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                        data = Uri.parse("package:$packageName")
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(intent)
                    return
                }
            }
        } catch (_: Exception) {
        }
        val fallback = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(fallback)
    }

    private fun hasLocationPermission(): Boolean {
        val fine = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
        return fine || coarse
    }

    private fun handleCaptureLocation(result: MethodChannel.Result) {
        if (!hasLocationPermission()) {
            if (pendingLocationResult != null) {
                result.error("BUSY", "Location permission prompt already active.", null)
                return
            }
            pendingLocationResult = result
            ActivityCompat.requestPermissions(
                this,
                arrayOf(
                    Manifest.permission.ACCESS_FINE_LOCATION,
                    Manifest.permission.ACCESS_COARSE_LOCATION,
                ),
                REQ_CODE_LOCATION,
            )
            return
        }
        captureSingleFix(result)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_CODE_LOCATION) {
            val result = pendingLocationResult
            pendingLocationResult = null
            if (result != null) {
                if (hasLocationPermission()) {
                    captureSingleFix(result)
                } else {
                    result.error(
                        "PERMISSION_DENIED",
                        "Precise location permission is required to capture pickup stops.",
                        null,
                    )
                }
            }
        } else if (requestCode == pendingBgPermissionCode && pendingBgPermissionResult != null) {
            val result = pendingBgPermissionResult
            pendingBgPermissionResult = null
            pendingBgPermissionCode = 0
            result?.success(collectTrackingPermissions())
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_CODE_LOCATION_SETTINGS) {
            val result = pendingLocationSettingsResult
            pendingLocationSettingsResult = null
            result?.success(collectTrackingPermissions())
        }
    }

    @SuppressLint("MissingPermission")
    private fun captureSingleFix(result: MethodChannel.Result) {
        val manager = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        if (manager == null) {
            result.error("UNAVAILABLE", "Location service unavailable on device.", null)
            return
        }

        val gpsEnabled = manager.isProviderEnabled(LocationManager.GPS_PROVIDER)
        val networkEnabled = manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        val provider = when {
            gpsEnabled -> LocationManager.GPS_PROVIDER
            networkEnabled -> LocationManager.NETWORK_PROVIDER
            else -> null
        }

        if (provider == null) {
            result.error(
                "GPS_DISABLED",
                "Device location is turned off. Enable GPS in Settings and try again.",
                null,
            )
            return
        }

        var completed = false
        val handler = Handler(Looper.getMainLooper())

        fun deliverLocation(loc: Location?) {
            if (completed) return
            completed = true
            handler.removeCallbacksAndMessages(null)
            if (loc == null || (loc.latitude == 0.0 && loc.longitude == 0.0)) {
                result.error(
                    "NO_FIX",
                    "Could not acquire a valid GPS fix. Move to an open area and try again.",
                    null,
                )
            } else {
                result.success(
                    mapOf(
                        "latitude" to loc.latitude,
                        "longitude" to loc.longitude,
                        "accuracyMeters" to loc.accuracy.toDouble(),
                    ),
                )
            }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val cancelSignal = CancellationSignal()
            handler.postDelayed({
                cancelSignal.cancel()
                val fallback = manager.getLastKnownLocation(provider)
                    ?: manager.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
                deliverLocation(fallback)
            }, FIX_TIMEOUT_MS)
            manager.getCurrentLocation(
                provider,
                cancelSignal,
                ContextCompat.getMainExecutor(this),
            ) { loc ->
                if (loc != null) {
                    deliverLocation(loc)
                } else if (provider == LocationManager.GPS_PROVIDER && networkEnabled) {
                    manager.getCurrentLocation(
                        LocationManager.NETWORK_PROVIDER,
                        cancelSignal,
                        ContextCompat.getMainExecutor(this),
                    ) { netLoc ->
                        deliverLocation(netLoc)
                    }
                } else {
                    deliverLocation(null)
                }
            }
        } else {
            @Suppress("DEPRECATION")
            val listener = object : LocationListener {
                override fun onLocationChanged(location: Location) {
                    manager.removeUpdates(this)
                    deliverLocation(location)
                }

                override fun onProviderDisabled(p: String) {}
                override fun onProviderEnabled(p: String) {}
                @Deprecated("Deprecated in API 29")
                override fun onStatusChanged(p: String?, status: Int, extras: Bundle?) {}
            }
            handler.postDelayed({
                manager.removeUpdates(listener)
                val fallback = manager.getLastKnownLocation(provider)
                    ?: manager.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
                deliverLocation(fallback)
            }, FIX_TIMEOUT_MS)

            @Suppress("DEPRECATION")
            manager.requestSingleUpdate(provider, listener, Looper.getMainLooper())
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enterFullscreen()
        super.onCreate(savedInstanceState)
        enterFullscreen()
        TripAlertNotifier.ensureAlertsChannel(this)
        if (!launchShown) {
            launchShown = true
            val overlay = LaunchImageView(this).apply {
                setBackgroundColor(Color.WHITE)
                setWillNotDraw(false)
            }
            launchImage = overlay
            addContentView(overlay, ViewGroup.LayoutParams(-1, -1))
            overlay.bringToFront()
        }
    }

    override fun onResume() {
        super.onResume()
        enterFullscreen()
    }

    override fun onDestroy() {
        BackgroundLocationService.setStatusListener(null)
        super.onDestroy()
    }
}
