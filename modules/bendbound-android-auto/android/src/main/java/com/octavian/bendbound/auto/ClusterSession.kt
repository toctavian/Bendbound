package com.octavian.bendbound.auto

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.SystemClock
import androidx.car.app.*
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.Template
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner

// A cluster can outlive the main display or connect first. It has an independent
// following camera, and never starts a second recorder or navigation session.
internal class ClusterSession : Session(), DefaultLifecycleObserver, LocationListener {
    private lateinit var map: AutoMap
    private var route: AutoRoute? = null
    private var fix: Location? = null
    private var listening = false
    private val gps get() = carContext.getSystemService(android.content.Context.LOCATION_SERVICE) as LocationManager
    private val render: () -> Unit = { draw() }
    private val tick = object : Runnable {
        override fun run() {
            Vehicle.notifyPhone?.invoke()
            draw()
            Vehicle.handler.postDelayed(this, 3000)
        }
    }

    override fun onCreateScreen(intent: Intent): Screen {
        map = AutoMap(carContext)
        lifecycle.addObserver(this)
        return object : Screen(carContext) {
            override fun onGetTemplate(): Template = NavigationTemplate.Builder()
                .setActionStrip(ActionStrip.Builder().addAction(Action.APP_ICON).build()).build()
        }
    }
    override fun onCreate(owner: LifecycleOwner) {
        Vehicle.attach(carContext)
        Vehicle.clusters.add(render)
        carContext.getCarService(AppManager::class.java).setSurfaceCallback(map)
        tick.run()
    }

    private fun draw() {
        if (!listening && carContext.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED) {
            try {
                gps.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 0f, this, carContext.mainLooper)
                listening = true
                fix = gps.getLastKnownLocation(LocationManager.GPS_PROVIDER)
            } catch (_: SecurityException) { fix = null }
        }
        val raw = Vehicle.ride.optJSONObject("route")
        if (raw?.optString("id") != route?.id) route = raw?.let(::AutoRoute)
        val fresh = fix?.takeIf { it.hasAccuracy() && it.accuracy <= 65 &&
            SystemClock.elapsedRealtimeNanos() - it.elapsedRealtimeNanos in 0L..15_000_000_000L }
        map.update(route, fresh, Vehicle.library.optString("mapStyleJSON"), Vehicle.library.optString("color", "#009cc5"))
        if (fresh != null) map.center()
    }
    override fun onLocationChanged(location: Location) { fix = location; draw() }
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    override fun onProviderEnabled(provider: String) {}
    override fun onProviderDisabled(provider: String) { fix = null; draw() }

    override fun onDestroy(owner: LifecycleOwner) {
        Vehicle.handler.removeCallbacks(tick)
        Vehicle.clusters.remove(render)
        if (listening) gps.removeUpdates(this)
        map.close()
        Vehicle.detach()
    }
}
