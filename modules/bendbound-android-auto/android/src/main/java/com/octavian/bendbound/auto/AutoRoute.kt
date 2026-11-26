package com.octavian.bendbound.auto

import android.location.Location
import androidx.car.app.navigation.model.Maneuver
import org.json.JSONArray
import org.json.JSONObject
import org.maplibre.android.geometry.LatLng
import kotlin.math.*

internal fun JSONArray?.objects() = (0 until (this?.length() ?: 0)).mapNotNull { this?.optJSONObject(it) }

internal class AutoRoute(val json: JSONObject) {
    val id = json.getString("id")
    val title = json.getString("title")
    val points = json.getJSONArray("route").objects().map { LatLng(it.getDouble("latitude"), it.getDouble("longitude")) }
    val turns = json.getJSONArray("maneuvers").objects()
    val cumulative = DoubleArray(points.size)
    init {
        for (i in 1 until points.size) cumulative[i] = cumulative[i - 1] + points[i].distanceTo(points[i - 1])
    }
    private var previous = -1
    data class Progress(val turn: JSONObject?, val toTurn: Double, val remaining: Double, val seconds: Long, val stepSeconds: Long, val message: String?)

    fun progress(fix: Location): Progress {
        val scale = 111195.0
        val lonScale = scale * cos(Math.toRadians(fix.latitude))
        var closest = Double.MAX_VALUE
        var along = 0.0
        var segment = 0
        fun scan(first: Int, last: Int) {
            for (i in first..last) {
                val a = points[i]; val b = points[i + 1]
                val x = (a.longitude - fix.longitude) * lonScale
                val y = (a.latitude - fix.latitude) * scale
                val dx = (b.longitude - a.longitude) * lonScale
                val dy = (b.latitude - a.latitude) * scale
                val len2 = dx * dx + dy * dy
                if (len2 < 0.01) continue
                val t = (-(x * dx + y * dy) / len2).coerceIn(0.0, 1.0)
                val offset = hypot(x + t * dx, y + t * dy)
                if (offset < closest) {
                    closest = offset; segment = i
                    along = cumulative[i] + t * (cumulative[i + 1] - cumulative[i])
                }
            }
        }
        if (previous >= 0) scan(max(0, previous - 8), min(points.size - 2, previous + 30))
        if (closest > 60) scan(0, points.size - 2)
        if (closest > 75) return Progress(null, 0.0, 0.0, 0, 0, "Off route · return to the route when safe")
        previous = segment
        val remaining = max(0.0, cumulative.last() - along)
        if (remaining < 30 && points.last().distanceTo(LatLng(fix.latitude, fix.longitude)) < 40)
            return Progress(null, 0.0, remaining, 0, 0, "Arrived · finish your ride when parked")
        val next = turns.firstOrNull { it.getInt("type") > 3 && cumulative[it.getInt("beginShapeIndex")] >= along - 2 }
        val turnAt = next?.let { cumulative[it.getInt("beginShapeIndex")] } ?: cumulative.last()
        return Progress(next, max(0.0, turnAt - along), remaining,
            travelSeconds(along, cumulative.last()), travelSeconds(along, turnAt), null)
    }

    private fun travelSeconds(from: Double, to: Double): Long {
        val distance = max(0.0, to - from)
        val average = json.getDouble("durationMin") * 60 / cumulative.last().coerceAtLeast(1.0)
        var covered = 0.0
        var seconds = 0.0
        for (turn in turns) {
            val start = cumulative[turn.getInt("beginShapeIndex")]
            val end = cumulative[turn.getInt("endShapeIndex")]
            if (end <= start) continue
            val duration = turn.optDouble("timeSeconds")
            if (!duration.isFinite() || duration < 0) return (distance * average).roundToLong()
            val overlap = max(0.0, min(to, end) - max(from, start))
            covered += overlap
            seconds += duration * overlap / (end - start)
        }
        return (seconds + max(0.0, distance - covered) * average).roundToLong()
    }
}

internal fun turnSymbol(type: Int) = when (type) {
    4 -> Maneuver.TYPE_DESTINATION
    5 -> Maneuver.TYPE_DESTINATION_RIGHT
    6 -> Maneuver.TYPE_DESTINATION_LEFT
    9 -> Maneuver.TYPE_TURN_SLIGHT_RIGHT
    10 -> Maneuver.TYPE_TURN_NORMAL_RIGHT
    11 -> Maneuver.TYPE_TURN_SHARP_RIGHT
    12 -> Maneuver.TYPE_U_TURN_RIGHT
    13 -> Maneuver.TYPE_U_TURN_LEFT
    14 -> Maneuver.TYPE_TURN_SHARP_LEFT
    15 -> Maneuver.TYPE_TURN_NORMAL_LEFT
    16 -> Maneuver.TYPE_TURN_SLIGHT_LEFT
    18 -> Maneuver.TYPE_ON_RAMP_SLIGHT_RIGHT
    19 -> Maneuver.TYPE_ON_RAMP_SLIGHT_LEFT
    20 -> Maneuver.TYPE_OFF_RAMP_SLIGHT_RIGHT
    21 -> Maneuver.TYPE_OFF_RAMP_SLIGHT_LEFT
    23 -> Maneuver.TYPE_KEEP_RIGHT
    24 -> Maneuver.TYPE_KEEP_LEFT
    25 -> Maneuver.TYPE_MERGE_SIDE_UNSPECIFIED
    28 -> Maneuver.TYPE_FERRY_BOAT
    37 -> Maneuver.TYPE_MERGE_RIGHT
    38 -> Maneuver.TYPE_MERGE_LEFT
    7 -> Maneuver.TYPE_NAME_CHANGE
    8, 17, 22 -> Maneuver.TYPE_STRAIGHT
    else -> Maneuver.TYPE_UNKNOWN
}
