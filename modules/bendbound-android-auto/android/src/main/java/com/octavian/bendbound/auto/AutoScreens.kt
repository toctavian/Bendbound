package com.octavian.bendbound.auto

import androidx.car.app.Screen
import androidx.car.app.model.*
import androidx.car.app.navigation.model.*
import org.json.JSONObject
import kotlin.math.roundToInt

internal class LibraryScreen(val session: BendboundSession) : Screen(session.carContext) {
    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        session.active?.let { list.addItem(Row.Builder().setTitle("Current ride")
            .setOnClickListener { screenManager.push(DrivingScreen(session)) }.build()) }
        list.addItem(Row.Builder().setTitle("Search destinations").setOnClickListener {
            screenManager.push(SearchScreen(session))
        }.build())
        val routes = Vehicle.library.optJSONArray("routes").objects()
        for (route in routes) list.addItem(Row.Builder().setTitle(route.getString("title"))
            .addText("${route.optDouble("distanceKm").roundToInt()} km · ${route.optDouble("durationMin").roundToInt()} min")
            .setOnClickListener {
                if (session.active != null || Vehicle.ride.optBoolean("recording")) Vehicle.displayError?.invoke("Finish the current ride first.")
                else session.showPreview(AutoRoute(route))
            }.build())
        if (routes.isEmpty()) list.addItem(Row.Builder().setTitle(if (Vehicle.ready) "Save a routed tour on your phone" else "Open Bendbound on your phone while parked").build())
        return ListTemplate.Builder().setTitle("Bendbound").setHeaderAction(Action.APP_ICON).setSingleList(list.build()).build()
    }
}

internal class DrivingScreen(val session: BendboundSession) : Screen(session.carContext) {
    override fun onGetTemplate(): Template {
        val route = session.active ?: session.preview
        val actions = ActionStrip.Builder()
        val nav = NavigationTemplate.Builder()
        if (!Vehicle.ready && route != null) {
            return NavigationTemplate.Builder()
                .setNavigationInfo(MessageInfo.Builder("Restoring your ride…").build())
                .setActionStrip(ActionStrip.Builder().addAction(button("Recenter") { session.map.center() }).build())
                .build()
        }
        if (route == null) {
            actions.addAction(button("Routes") { screenManager.push(LibraryScreen(session)) })
            actions.addAction(button("Search") { screenManager.push(SearchScreen(session)) })
            actions.addAction(button("Recenter") { session.map.center() })
            if (!Vehicle.ready) nav.setNavigationInfo(MessageInfo.Builder("Loading your routes…").build())
        } else if (session.active == null) {
            nav.setNavigationInfo(MessageInfo.Builder(route.title)
                .setText("${route.json.optDouble("distanceKm").roundToInt()} km · ${route.json.optDouble("durationMin").roundToInt()} min").build())
            actions.addAction(button("Start") { Vehicle.issue("start", route.json) })
            actions.addAction(button("Close") { session.preview = null; session.map.center(); session.refresh() })
        } else {
            val guide = session.progress
            val status = when {
                session.paused -> "Ride paused"
                guide == null -> "Waiting for precise GPS"
                else -> guide.message
            }
            val turn = guide?.turn
            if (status != null || turn == null) nav.setNavigationInfo(MessageInfo.Builder(status ?: "Continue on the route").build())
            else nav.setNavigationInfo(RoutingInfo.Builder().setCurrentStep(step(turn), distance(guide.toTurn)).build())
            if (guide != null && guide.message == null) nav.setDestinationTravelEstimate(estimate(guide.remaining, guide.seconds))
            actions.addAction(button(if (Vehicle.voice) "Mute" else "Unmute") { Vehicle.issue("voice") })
            actions.addAction(button("Finish") { screenManager.push(FinishScreen(session)) })
        }
        if (route != null) actions.addAction(button("View") { screenManager.push(ViewScreen(session)) })
        nav.setActionStrip(actions.build())
        nav.setMapActionStrip(ActionStrip.Builder().addAction(Action.PAN).build())
        return nav.build()
    }
}

internal class ViewScreen(val session: BendboundSession) : Screen(session.carContext) {
    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        list.addItem(Row.Builder().setTitle("Route overview").setOnClickListener { session.map.overview(); screenManager.pop() }.build())
        list.addItem(Row.Builder().setTitle("Recenter on rider").setOnClickListener { session.map.center(); screenManager.pop() }.build())
        return ListTemplate.Builder().setTitle("Map view").setHeaderAction(Action.BACK).setSingleList(list.build()).build()
    }
}

internal class FinishScreen(val session: BendboundSession) : Screen(session.carContext) {
    override fun onGetTemplate(): Template = MessageTemplate.Builder("Finish this ride?")
        .setHeaderAction(Action.BACK).addAction(button("End and save") { Vehicle.issue("end") })
        .addAction(button("Discard ride") { Vehicle.issue("discard") }).build()
}

internal class SearchScreen(val session: BendboundSession) : Screen(session.carContext) {
    private var results = listOf<JSONObject>()
    private var message = "Enter a destination"
    private var loading = false
    private var sequence = 0
    fun search(query: String) = ask(query, null)
    fun plan(place: JSONObject) = ask(null, place)
    private fun ask(query: String?, place: JSONObject?) {
        val fix = session.currentFix()
        if (fix == null || !Vehicle.ready || session.active != null || Vehicle.ride.optBoolean("recording")) {
            message = when { session.active != null || Vehicle.ride.optBoolean("recording") -> "Finish the current ride first."
                !Vehicle.ready -> "Open Bendbound on your phone while parked."
                else -> "Waiting for precise GPS. Grant location access on your phone." }
            results = emptyList(); loading = false; invalidate(); return
        }
        val index = ++sequence
        loading = true; invalidate()
        val payload = JSONObject().put("kind", if (place == null) "search" else "route")
            .put("query", query).put("destination", place)
            .put("center", JSONObject().put("latitude", fix.latitude).put("longitude", fix.longitude))
        Vehicle.ask(payload) { response ->
            if (index == sequence && screenManager.top === this) {
                loading = false
                message = response.optString("error", "No destinations found")
                results = response.optJSONArray("places").objects()
                invalidate()
                response.optJSONObject("route")?.let { session.showPreview(AutoRoute(it)) }
            }
        }
    }
    override fun onGetTemplate(): Template {
        val search = SearchTemplate.Builder(object : SearchTemplate.SearchCallback {
            override fun onSearchTextChanged(text: String) {
                val index = ++sequence
                if (text.trim().length < 2) {
                    results = emptyList(); loading = false; message = "Enter a destination"; invalidate(); return
                }
                Vehicle.handler.postDelayed({
                    if (index == sequence && screenManager.top === this@SearchScreen) ask(text.trim(), null)
                }, 400)
            }
            override fun onSearchSubmitted(text: String) { if (text.isNotBlank()) ask(text.trim(), null) }
        }).setHeaderAction(Action.BACK).setSearchHint("Search destinations")
        if (loading) return search.setLoading(true).build()
        val list = ItemList.Builder().setNoItemsMessage(message)
        results.forEach { place ->
            val row = Row.Builder().setTitle(place.getString("name")).setOnClickListener { ask(null, place) }
            place.optString("address").takeIf { it.isNotBlank() }?.let { row.addText(it) }
            list.addItem(row.build())
        }
        return search.setItemList(list.build()).build()
    }
}
