package com.octavian.bendbound.auto;

import android.location.Location;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import static org.junit.Assert.*;

@RunWith(AndroidJUnit4.class)
public class GuidanceTest {
    private static Location fix(double lon, double lat) {
        Location point = new Location("gps");
        point.setLongitude(lon);
        point.setLatitude(lat);
        return point;
    }

    @Test public void turnsTimesAndArrivalFollowTheRoute() throws Exception {
        JSONArray points = new JSONArray();
        JSONArray turns = new JSONArray();
        for (int i = 0; i < 4; i++) {
            points.put(new JSONObject().put("latitude", 51).put("longitude", i * .01));
            turns.put(new JSONObject().put("type", new int[]{1, 10, 15, 4}[i])
                .put("beginShapeIndex", i).put("endShapeIndex", Math.min(3, i + 1))
                .put("timeSeconds", new int[]{30, 60, 90, 0}[i]));
        }
        AutoRoute route = new AutoRoute(new JSONObject().put("id", "fixture").put("title", "Test")
            .put("durationMin", 3).put("route", points).put("maneuvers", turns));
        AutoRoute.Progress first = route.progress(fix(.005, 51));
        assertEquals(10, first.getTurn().getInt("type"));
        assertEquals(15, first.getStepSeconds());
        assertEquals(165, first.getSeconds());
        assertEquals(15, route.progress(fix(.012, 51)).getTurn().getInt("type"));
        assertTrue(route.progress(fix(.012, 51.02)).getMessage().contains("Off route"));
        assertEquals(4, route.progress(fix(.025, 51)).getTurn().getInt("type"));
        assertTrue(route.progress(fix(.03, 51)).getMessage().contains("Arrived"));
    }

    static JSONObject activeRoute() throws Exception {
        return Vehicle.INSTANCE.getRide().getJSONObject("route");
    }
}
