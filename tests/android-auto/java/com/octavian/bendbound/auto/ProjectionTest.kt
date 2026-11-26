package com.octavian.bendbound.auto

import android.app.ActivityManager
import android.database.sqlite.SQLiteDatabase
import org.json.JSONObject
import android.graphics.Bitmap
import android.location.Location
import android.location.LocationListener
import java.io.File
import android.content.Intent
import android.graphics.PixelFormat
import android.graphics.Rect
import android.media.ImageReader
import android.os.SystemClock
import androidx.car.app.*
import androidx.car.app.model.*
import androidx.car.app.navigation.model.MessageInfo
import androidx.car.app.navigation.model.RoutingInfo
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.car.app.testing.*
import androidx.lifecycle.Lifecycle
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ProjectionTest {
    private val device = InstrumentationRegistry.getInstrumentation()
    private var details: () -> String = { "" }
    private fun main(action: () -> Unit) = device.runOnMainSync(action)
    private fun waitFor(description: String, check: () -> Boolean) {
        val deadline = SystemClock.elapsedRealtime() + 60000
        do {
            var done = false
            main { done = check() }
            if (done) return
            SystemClock.sleep(250)
        } while (SystemClock.elapsedRealtime() < deadline)
        var diagnostic = ""
        main { diagnostic = details() }
        fail("$description. $diagnostic")
    }

    private fun captureRoute(display: ImageReader, filename: String) {
        waitFor("Map did not render tiles and a route on $filename") {
            display.acquireLatestImage()?.use { image ->
                val plane = image.planes[0]
                val colors = mutableSetOf<Int>()
                var routePixels = 0
                var landOrWater = 0
                for (y in 20 until image.height - 30 step 3) for (x in 20 until image.width - 20 step 3) {
                    val offset = y * plane.rowStride + x * plane.pixelStride
                    colors.add(plane.buffer.getInt(offset))
                    val r = plane.buffer.get(offset).toInt() and 255
                    val g = plane.buffer.get(offset + 1).toInt() and 255
                    val b = plane.buffer.get(offset + 2).toInt() and 255
                    if (r > 220 && g in 35..75 && b in 50..95) routePixels++
                    if ((g > r + 5 && g > b + 5) || (b > r + 18 && g > r + 12)) landOrWater++
                }
                if (colors.size > 100 && routePixels > 30 && landOrWater > 150) {
                    val bitmap = Bitmap.createBitmap(plane.rowStride / plane.pixelStride, image.height, Bitmap.Config.ARGB_8888)
                    plane.buffer.rewind()
                    bitmap.copyPixelsFromBuffer(plane.buffer)
                    File(device.targetContext.getExternalFilesDir(null), filename).outputStream().use {
                        Bitmap.createBitmap(bitmap, 0, 0, image.width, image.height).compress(Bitmap.CompressFormat.PNG, 100, it)
                    }
                    true
                } else false
            } ?: false
        }
    }

    private fun stored(key: String): JSONObject? {
        val path = File(device.targetContext.filesDir, "SQLite/ExpoSQLiteStorage")
        if (!path.isFile) return null
        return SQLiteDatabase.openDatabase(path.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            db.rawQuery("SELECT value FROM storage WHERE key = ?", arrayOf(key)).use { cursor ->
                if (cursor.moveToFirst()) JSONObject(cursor.getString(0)) else null
            }
        }
    }

    @Test fun carFirstLibraryMapAndCommands() {
        lateinit var host: TestCarContext
        lateinit var session: Session
        lateinit var display: ImageReader
        val callback = object : OnDoneCallback {}
        fun template() = host.getCarService(ScreenManager::class.java).top.onGetTemplate()
        fun rows() = (template() as ListTemplate).singleList!!.items.filterIsInstance<Row>()
        fun press(title: String) {
            (template() as NavigationTemplate).actionStrip!!.actions.first { it.title.toString() == title }
                .onClickDelegate!!.sendClick(callback)
        }
        fun fix(lat: Double = 51.5078, lon: Double = -0.1277, age: Long = 0) {
            (session as LocationListener).onLocationChanged(Location("gps").apply {
                latitude = lat; longitude = lon; accuracy = 4f
                elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos() - age; time = System.currentTimeMillis()
            })
        }
        fun connect() {
            host = TestCarContext.createCarContext(device.targetContext)
            session = BendboundCarService().onCreateSession()
            session.setCarContextInternal(host)
            session.setLifecycleRegistryInternal(host.lifecycleOwner.registry)
            host.lifecycleOwner.registry.currentState = Lifecycle.State.CREATED
            host.getCarService(ScreenManager::class.java).push(session.onCreateScreen(Intent()))
            host.lifecycleOwner.registry.currentState = Lifecycle.State.RESUMED
            details = {
                val view = template()
                val status = when (view) {
                    is SearchTemplate -> view.itemList?.noItemsMessage.toString()
                    is NavigationTemplate -> view.actionStrip?.actions?.joinToString { it.title.toString() }
                    is MessageTemplate -> view.message.toString()
                    else -> view.javaClass.simpleName
                }
                "Screen: $status. Toast: ${host.getCarService(TestAppManager::class.java).toastsShown.lastOrNull()}"
            }
            display = ImageReader.newInstance(800, 480, PixelFormat.RGBA_8888, 3)
            val surface = host.getCarService(TestAppManager::class.java).surfaceCallback!!
            surface.onSurfaceAvailable(SurfaceContainer(display.surface, 800, 480, 160))
            surface.onVisibleAreaChanged(Rect(180, 0, 800, 480))
        }
        main { connect(); press("Routes") }
        try {
            waitFor("Car-first React bridge did not supply a routed tour") {
                rows().any { it.onClickDelegate != null && it.title.toString() != "Search destinations" }
            }
            main {
                rows().first { it.onClickDelegate != null && it.title.toString() != "Search destinations" }
                    .onClickDelegate!!.sendClick(callback)
                assertTrue(template() is NavigationTemplate)
            }
            captureRoute(display, "car-route-surface.png")
            main {
                press("View")
                rows().first { it.title.toString().startsWith("Recenter") }.onClickDelegate!!.sendClick(callback)
                press("Start")
            }
            waitFor("Car start did not reach the durable recorder") {
                (template() as? NavigationTemplate)?.actionStrip?.actions?.any { it.title.toString() == "Finish" } == true
            }
            waitFor("Car start did not foreground the location service") {
                device.targetContext.getSystemService(ActivityManager::class.java).getRunningServices(100).any {
                    it.service.className == RideForegroundService::class.java.name && it.foreground
                }
            }
            lateinit var clusterHost: TestCarContext
            lateinit var clusterDisplay: ImageReader
            main {
                clusterHost = TestCarContext.createCarContext(device.targetContext)
                val cluster = BendboundCarService().onCreateSession(SessionInfo(SessionInfo.DISPLAY_TYPE_CLUSTER, "dashboard"))
                cluster.setCarContextInternal(clusterHost)
                cluster.setLifecycleRegistryInternal(clusterHost.lifecycleOwner.registry)
                clusterHost.lifecycleOwner.registry.currentState = Lifecycle.State.CREATED
                val clusterScreen = cluster.onCreateScreen(Intent())
                clusterHost.getCarService(ScreenManager::class.java).push(clusterScreen)
                clusterHost.lifecycleOwner.registry.currentState = Lifecycle.State.RESUMED
                assertTrue(clusterScreen.onGetTemplate() is NavigationTemplate)
                clusterDisplay = ImageReader.newInstance(640, 360, PixelFormat.RGBA_8888, 3)
                clusterHost.getCarService(TestAppManager::class.java).surfaceCallback!!
                    .onSurfaceAvailable(SurfaceContainer(clusterDisplay.surface, 640, 360, 160))
                val points = GuidanceTest.activeRoute().getJSONArray("route")
                val middle = points.getJSONObject(points.length() / 2)
                (cluster as LocationListener).onLocationChanged(Location("gps").apply {
                    latitude = middle.getDouble("latitude")
                    longitude = middle.getDouble("longitude")
                    accuracy = 4f; elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
                })
            }
            try {
                captureRoute(clusterDisplay, "cluster-route-surface.png")
            } finally {
                main { clusterHost.lifecycleOwner.registry.currentState = Lifecycle.State.DESTROYED; clusterDisplay.close() }
            }
            main {
                val start = GuidanceTest.activeRoute().getJSONArray("route").getJSONObject(0)
                fix(start.getDouble("latitude"), start.getDouble("longitude"))
                assertTrue((template() as NavigationTemplate).navigationInfo is RoutingInfo)
                fix(age = 30_000_000_000)
                assertTrue(((template() as NavigationTemplate).navigationInfo as MessageInfo).title.toString().contains("GPS"))
                fix(0.0, 0.0)
                assertTrue(((template() as NavigationTemplate).navigationInfo as MessageInfo).title.toString().contains("Off route"))
                val nav = template() as NavigationTemplate
                press(if (nav.actionStrip!!.actions.any { it.title.toString() == "Mute" }) "Mute" else "Unmute")
            }
            waitFor("Mute not acknowledged") {
                (template() as NavigationTemplate).actionStrip!!.actions.any { it.title.toString() == "Unmute" }
            }
            val rideKey = "bendbound-ride-recording-v1"
            val startedAt = stored(rideKey)!!.getJSONObject("active").getJSONObject("session").getLong("startedAt")
            main {
                host.lifecycleOwner.registry.currentState = Lifecycle.State.DESTROYED
                display.close()
            }
            waitFor("Disconnect stopped the foreground service or replaced the active ride") {
                val state = stored(rideKey)?.optJSONObject("active")?.getJSONObject("session")
                state?.getLong("startedAt") == startedAt && !state.isNull("activeSince") &&
                    device.targetContext.getSystemService(ActivityManager::class.java).getRunningServices(100).any {
                        it.service.className == RideForegroundService::class.java.name && it.foreground
                    }
            }
            main { connect() }
            waitFor("Reconnect did not recover the same active ride") {
                val nav = template() as? NavigationTemplate
                nav?.actionStrip?.actions?.any { it.title.toString() == "Finish" } == true &&
                    stored(rideKey)?.optJSONObject("active")?.getJSONObject("session")?.getLong("startedAt") == startedAt
            }
            main {
                press("Finish")
                (template() as MessageTemplate).actions.first { it.title.toString() == "End and save" }.onClickDelegate!!.sendClick(callback)
            }
            waitFor("Finish did not return to the map") {
                (template() as? NavigationTemplate)?.actionStrip?.actions?.any { it.title.toString() == "Search" } == true
            }
            waitFor("Saved recording was not committed to the phone tour library") {
                val tours = stored("bendbound-state-v2")?.optJSONArray("tours") ?: return@waitFor false
                (0 until tours.length()).count {
                    tours.optJSONObject(it)?.optJSONObject("recording")?.optLong("startedAt") == startedAt
                } == 1 && stored(rideKey)?.isNull("active") == true
            }
            main {
                press("Search")
                fix()
                (template() as SearchTemplate).searchCallbackDelegate.sendSearchSubmitted("Hyde Park Corner", callback)
            }
            waitFor("Destination search did not return places") {
                (template() as SearchTemplate).itemList?.items?.isNotEmpty() == true
            }
            main {
                fix()
                ((template() as SearchTemplate).itemList!!.items.first() as Row).onClickDelegate!!.sendClick(callback)
            }
            waitFor("Choosing a destination did not produce a route preview") {
                (template() as? NavigationTemplate)?.actionStrip?.actions?.any { it.title.toString() == "Start" } == true
            }
            main {
                press("Close")
                session.onNewIntent(Intent(CarContext.ACTION_NAVIGATE, android.net.Uri.parse("geo:51.5028,-0.1526")))
                fix()
            }
            waitFor("Navigation intent did not produce a route preview") {
                (template() as? NavigationTemplate)?.actionStrip?.actions?.any { it.title.toString() == "Start" } == true
            }
        } finally {
            main { host.lifecycleOwner.registry.currentState = Lifecycle.State.DESTROYED; display.close() }
        }
    }
}
