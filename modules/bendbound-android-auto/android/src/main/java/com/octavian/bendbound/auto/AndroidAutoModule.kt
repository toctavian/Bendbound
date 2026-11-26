package com.octavian.bendbound.auto

import expo.modules.kotlin.functions.Queues
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition
import org.json.JSONObject
import android.os.Handler
import android.os.Looper
import java.util.UUID
import android.content.Context
import com.facebook.react.ReactApplication
import com.facebook.react.interfaces.fabric.ReactSurface

// All accesses are serialized on the main looper. The phone acknowledges a car
// command only after the shared recorder has applied it.
internal object Vehicle {
    val handler = Handler(Looper.getMainLooper())
    private var displays = 0
    private var bridge: ReactSurface? = null
    val clusters = mutableSetOf<() -> Unit>()
    private val releaseIdleBridge = Runnable {
        if (displays == 0 && !hasRide() && pending.isEmpty()) {
            ready = false
            bridge?.stop()
            bridge = null
        }
    }

    private fun hasRide() = ride.optJSONObject("route") != null || ride.optBoolean("recording")

    fun attach(context: Context) {
        displays++
        handler.removeCallbacks(releaseIdleBridge)
        if (bridge == null) {
            val app = context.applicationContext as ReactApplication
            bridge = app.reactHost?.createSurface(context.applicationContext, "BendboundAndroidAuto", null)
            bridge?.start()
        }
    }

    fun detach() {
        displays--
        releaseBridgeWhenIdle()
    }

    fun releaseBridgeWhenIdle() {
        // Keep the same bridge across projection reconnects during a recording.
        if (displays == 0 && !hasRide() && pending.isEmpty()) {
            handler.postDelayed(releaseIdleBridge, 1000)
        }
    }
    fun refreshDisplays() {
        updateScreen?.invoke()
        clusters.toList().forEach { it() }
    }
    var library = JSONObject()
    var ride = JSONObject()
    var connected = false
    var ready = false
    var notifyPhone: (() -> Unit)? = null
    var updateScreen: (() -> Unit)? = null
    var displayError: ((String) -> Unit)? = null
    var revision = 0
    data class Command(val revision: Int, val name: String, val route: JSONObject?, val voice: Boolean)
    val pending = ArrayDeque<Command>()
    var lastRide = ""
    var voice = true
    var request: JSONObject? = null
    var reply: ((JSONObject) -> Unit)? = null

    fun issue(action: String, selection: JSONObject? = null) {
        if (!ready || notifyPhone == null) {
            displayError?.invoke("Open Bendbound on your phone while parked.")
            return
        }
        revision++
        if (action == "voice") voice = !voice
        pending.addLast(Command(revision, action, selection, voice))
        notifyPhone?.invoke()
    }

    fun ask(payload: JSONObject, callback: (JSONObject) -> Unit) {
        val id = UUID.randomUUID().toString()
        request = payload.put("id", id)
        reply = callback
        notifyPhone?.invoke()
        handler.postDelayed({
            if (request?.optString("id") == id) finish(id, JSONObject().put("error", "Open Bendbound on your phone and try again."))
        }, 20000)
    }

    fun finish(id: String, result: JSONObject) {
        if (request?.optString("id") != id) return
        val callback = reply
        reply = null
        request = null
        callback?.invoke(result)
    }

    fun state() = JSONObject().put("connected", connected).put("revision", pending.firstOrNull()?.revision ?: revision)
        .put("command", pending.firstOrNull()?.name ?: "none").put("route", pending.firstOrNull()?.route).put("voice", pending.firstOrNull()?.voice ?: voice)
        .put("request", request).put("paused", ride.optBoolean("paused")).toString()
}

class AndroidAutoModule : Module() {
    override fun definition() = ModuleDefinition {
        Name("BendboundAndroidAuto")
        Events("stateChanged")
        OnStartObserving { Vehicle.notifyPhone = { sendEvent("stateChanged") } }
        OnStopObserving { Vehicle.notifyPhone = null; Vehicle.ready = false }
        AsyncFunction("startRecordingService") { promise: expo.modules.kotlin.Promise ->
            RideForegroundService.start(requireNotNull(appContext.reactContext), promise)
        }.runOnQueue(Queues.MAIN)
        AsyncFunction("stopRecordingService") {
            val context = requireNotNull(appContext.reactContext)
            context.stopService(android.content.Intent(context, RideForegroundService::class.java))
            Unit
        }.runOnQueue(Queues.MAIN)
        AsyncFunction("getState") { Vehicle.state() }.runOnQueue(Queues.MAIN)
        AsyncFunction("setLibrary") { json: String ->
            Vehicle.library = JSONObject(json)
            if (Vehicle.pending.none { it.name == "voice" }) Vehicle.voice = Vehicle.library.optBoolean("voice", true)
            Vehicle.refreshDisplays()
        }.runOnQueue(Queues.MAIN)
        AsyncFunction("syncRide") { json: String, revision: Int ->
            if (revision == (Vehicle.pending.firstOrNull()?.revision ?: Vehicle.revision)) {
                val changed = Vehicle.lastRide != json || Vehicle.pending.isNotEmpty() || !Vehicle.ready
                Vehicle.pending.removeFirstOrNull()
                if (Vehicle.lastRide != json) { Vehicle.lastRide = json; Vehicle.ride = JSONObject(json) }
                Vehicle.ready = true
                if (changed) {
                    Vehicle.refreshDisplays()
                    Vehicle.releaseBridgeWhenIdle()
                }
                if (Vehicle.pending.isNotEmpty()) Vehicle.notifyPhone?.invoke()
            }
        }.runOnQueue(Queues.MAIN)
        AsyncFunction("completeRequest") { id: String, json: String -> Vehicle.finish(id, JSONObject(json)) }.runOnQueue(Queues.MAIN)
        AsyncFunction("reportError") { message: String -> Vehicle.displayError?.invoke(message) }.runOnQueue(Queues.MAIN)
    }
}
