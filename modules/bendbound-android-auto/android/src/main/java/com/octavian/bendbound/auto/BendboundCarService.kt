package com.octavian.bendbound.auto

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.SystemClock
import androidx.car.app.*
import androidx.car.app.model.*
import androidx.car.app.navigation.NavigationManager
import androidx.car.app.navigation.NavigationManagerCallback
import androidx.car.app.navigation.model.*
import androidx.car.app.validation.HostValidator
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import org.json.JSONObject
import java.util.TimeZone
import kotlin.math.roundToInt

class BendboundCarService : CarAppService() {
    override fun createHostValidator() = HostValidator.Builder(this)
        .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample).build()
    override fun onCreateSession(): Session = BendboundSession()
    override fun onCreateSession(sessionInfo: SessionInfo): Session =
        if (sessionInfo.displayType == SessionInfo.DISPLAY_TYPE_CLUSTER) ClusterSession() else BendboundSession()
}

internal class BendboundSession : Session(), DefaultLifecycleObserver, LocationListener {
    lateinit var map: AutoMap
    private val screens get() = carContext.getCarService(ScreenManager::class.java)
    private val navigation get() = carContext.getCarService(NavigationManager::class.java)
    private val gps get() = carContext.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private var speech: CarVoice? = null
    private var cue = ""
    private var cueStage = 0
    private var navigating = false
    private var hostStopped = false
    private var listening = false
    private var navigationIntent: Intent? = null
    var fix: Location? = null
        private set
    var active: AutoRoute? = null
        private set
    var preview: AutoRoute? = null
    var progress: AutoRoute.Progress? = null
        private set
    val paused get() = Vehicle.ride.optBoolean("paused")

    override fun onCreateScreen(intent: Intent): Screen {
        map = AutoMap(carContext)
        lifecycle.addObserver(this)
        onNewIntent(intent)
        return DrivingScreen(this)
    }

    override fun onNewIntent(intent: Intent) {
        if (intent.action == CarContext.ACTION_NAVIGATE && intent.data?.scheme == "geo") {
            navigationIntent = intent
        }
    }

    private fun openRequestedDestination() {
        val data = navigationIntent?.data ?: return
        if (!Vehicle.ready || screens.screenStack.isEmpty()) return
        navigationIntent = null
        if (active != null || Vehicle.ride.optBoolean("recording")) {
            Vehicle.displayError?.invoke("Finish your current ride first.")
            return
        }
        val target = data.encodedSchemeSpecificPart
        // geo: is opaque. Parse the optional query as a query string separately.
        val query = android.net.Uri.parse("https://localhost/?" + target.substringAfter('?', ""))
            .getQueryParameter("q")?.trim()
        val screen = SearchScreen(this)
        screens.push(screen)
        if (!query.isNullOrEmpty()) { screen.search(query); return }
        val pair = target.substringBefore('?').split(',')
        val lat = pair.getOrNull(0)?.toDoubleOrNull()
        val lon = pair.getOrNull(1)?.toDoubleOrNull()
        if (lat != null && lon != null && lat in -90.0..90.0 && lon in -180.0..180.0) {
            screen.plan(JSONObject().put("name", "Dropped pin").put("id", "geo:$lat,$lon")
                .put("latitude", lat).put("longitude", lon))
        }
    }

    override fun onCreate(owner: LifecycleOwner) {
        Vehicle.attach(carContext)
        Vehicle.connected = true
        Vehicle.displayError = { CarToast.makeText(carContext, it, CarToast.LENGTH_LONG).show() }
        Vehicle.updateScreen = ::refresh
        Vehicle.notifyPhone?.invoke()
        carContext.getCarService(AppManager::class.java).setSurfaceCallback(map)
        navigation.setNavigationManagerCallback(object : NavigationManagerCallback {
            override fun onStopNavigation() {
                hostStopped = true
                if (navigating) { navigating = false; speech?.stop(); Vehicle.issue("pause") }
            }
        })
        speech = CarVoice(carContext.applicationContext)
        refresh()
        Vehicle.handler.postDelayed(tick, 3000)
    }

    private val tick = object : Runnable {
        override fun run() {
            Vehicle.notifyPhone?.invoke()
            refresh()
            Vehicle.handler.postDelayed(this, 3000)
        }
    }

    private fun listen() {
        if (listening || carContext.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return
        try {
            gps.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 0f, this, carContext.mainLooper)
            listening = true
            fix = gps.getLastKnownLocation(LocationManager.GPS_PROVIDER)
        } catch (_: SecurityException) { fix = null }
    }

    fun currentFix() = fix?.takeIf { it.hasAccuracy() && it.accuracy <= 65 &&
        SystemClock.elapsedRealtimeNanos() - it.elapsedRealtimeNanos in 0L..15_000_000_000L }

    override fun onLocationChanged(location: Location) { fix = location; refresh() }
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    override fun onProviderEnabled(provider: String) {}
    override fun onProviderDisabled(provider: String) { fix = null; refresh() }

    fun refresh() {
        listen()
        val raw = Vehicle.ride.optJSONObject("route")
        val switched = raw?.optString("id") != active?.id
        if (switched) {
            active = raw?.let(::AutoRoute); cue = ""; cueStage = 0; hostStopped = false
            preview = null
            if (screens.screenStack.isNotEmpty()) screens.popToRoot()
            if (active != null) map.center()
        }
        val route = active
        val fresh = currentFix()
        progress = if (fresh != null && route != null && !paused) route.progress(fresh) else null
        if (paused) hostStopped = false
        val shouldNavigate = Vehicle.ready && route != null && !paused && !hostStopped
        if (shouldNavigate != navigating) {
            navigating = shouldNavigate
            if (navigating) navigation.navigationStarted() else { navigation.navigationEnded(); speech?.stop() }
        }
        openRequestedDestination()
        val guide = progress
        if (navigating && guide != null && guide.message == null && route != null) {
            val trip = Trip.Builder().addDestination(Destination.Builder().setName(route.title).build(), estimate(guide.remaining, guide.seconds))
            guide.turn?.let { turn ->
                trip.addStep(step(turn), estimate(guide.toTurn, guide.stepSeconds))
                val stage = when { guide.toTurn < 45 -> 2; guide.toTurn < 250 -> 1; else -> 0 }
                val key = "${route.id}:${turn.optInt("beginShapeIndex")}"
                if (Vehicle.voice && stage > 0 && (cue != key || stage > cueStage)) {
                    val words = turn.optString("spokenInstruction").ifBlank { turn.getString("instruction") }
                    if (speech?.say(if (stage == 2) words else "In ${guide.toTurn.roundToInt()} metres. $words") == true) {
                        cue = key; cueStage = stage
                    }
                }
            }
            navigation.updateTrip(trip.build())
        } else if (navigating) {
            navigation.updateTrip(Trip.Builder().setLoading(true).build())
            speech?.stop()
        }
        if (!Vehicle.voice) speech?.stop()
        map.update(preview ?: route, fresh, Vehicle.library.optString("mapStyleJSON"), Vehicle.library.optString("color", "#009cc5"))
        if (screens.screenStack.isNotEmpty()) screens.top.invalidate()
    }

    fun showPreview(route: AutoRoute) {
        preview = route
        screens.popToRoot()
        refresh()
        map.overview()
    }

    override fun onDestroy(owner: LifecycleOwner) {
        Vehicle.handler.removeCallbacks(tick)
        Vehicle.connected = false; Vehicle.updateScreen = null; Vehicle.displayError = null
        Vehicle.request = null; Vehicle.reply = null; Vehicle.notifyPhone?.invoke()
        if (listening) gps.removeUpdates(this)
        if (navigating) navigation.navigationEnded()
        speech?.close()
        Vehicle.detach()
        map.close()
    }
}

internal fun distance(metres: Double): Distance = if (metres < 1000)
    Distance.create(metres.coerceAtLeast(0.0).roundToInt().toDouble(), Distance.UNIT_METERS)
else Distance.create((metres / 100).roundToInt() / 10.0, Distance.UNIT_KILOMETERS)

internal fun estimate(metres: Double, seconds: Long) = TravelEstimate.Builder(distance(metres),
    DateTimeWithZone.create(System.currentTimeMillis() + seconds * 1000, TimeZone.getDefault()))
    .setRemainingTimeSeconds(seconds).build()

internal fun step(turn: JSONObject) = Step.Builder(turn.getString("instruction"))
    .setManeuver(Maneuver.Builder(turnSymbol(turn.getInt("type"))).build()).build()

internal fun button(title: String, click: () -> Unit) = Action.Builder().setTitle(title).setOnClickListener(click).build()
