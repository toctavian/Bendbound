package com.octavian.bendbound.auto

import android.app.Presentation
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.view.Gravity
import android.widget.FrameLayout
import android.widget.TextView
import android.graphics.Rect
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.location.Location
import androidx.car.app.SurfaceCallback
import androidx.car.app.SurfaceContainer
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.maps.*
import org.maplibre.android.style.layers.*
import org.maplibre.android.style.layers.PropertyFactory.*
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.*

internal class AutoMap(private val context: Context) : SurfaceCallback {
    private var ownedSurface: android.view.Surface? = null
    private var display: VirtualDisplay? = null
    private var window: Presentation? = null
    private var attribution: TextView? = null
    private var view: MapView? = null
    private var map: MapLibreMap? = null
    private var styleJson = ""
    private var drawnId: String? = null
    private var drawnColor = ""
    private var route: AutoRoute? = null
    private var fix: Location? = null
    private var color = "#008fb3"
    private var follow = true
    private var bearing = 0.0
    private var motorcycle = ""
    private var loadedMotorcycle = ""
    private var visible = Rect()
    private var surfaceWidth = 0
    private var surfaceHeight = 0

    override fun onSurfaceAvailable(container: SurfaceContainer) {
        close()
        surfaceWidth = container.width; surfaceHeight = container.height
        val surface = container.surface ?: return
        ownedSurface = surface
        val manager = context.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
        display = manager.createVirtualDisplay("Bendbound map", container.width, container.height,
            container.dpi, surface, DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION)
        val screen = Presentation(context, display?.display ?: return)
        window = screen
        MapLibre.getInstance(context.applicationContext)
        val widget = MapView(screen.context, MapLibreMapOptions.createFromAttributes(screen.context).textureMode(true))
        view = widget
        val frame = FrameLayout(screen.context)
        frame.addView(widget)
        attribution = TextView(screen.context).apply {
            text = "© OpenStreetMap contributors · OpenFreeMap"
            textSize = 11f
            setTextColor(android.graphics.Color.DKGRAY)
            setShadowLayer(2f, 0f, 0f, android.graphics.Color.WHITE)
            frame.addView(this, FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.END))
        }
        screen.setContentView(frame)
        screen.show()
        widget.onCreate(null); widget.onStart(); widget.onResume()
        widget.getMapAsync {
            if (view !== widget) return@getMapAsync
            map = it
            it.uiSettings.isCompassEnabled = false
            it.uiSettings.isAttributionEnabled = false
            it.moveCamera(CameraUpdateFactory.newLatLngZoom(LatLng(51.5074, -0.1278), 10.0))
            applyPadding()
            loadStyle()
        }
    }

    fun update(next: AutoRoute?, location: Location?, libraryStyle: String, routeColor: String) {
        val changed = route?.id != next?.id
        motorcycle = Vehicle.library.optString("motorcycle", "adventure")
        if (location?.hasBearing() == true && location.speed > 1.5f) bearing = location.bearing.toDouble()
        route = next; fix = location; color = routeColor
        if (libraryStyle != styleJson) { styleJson = libraryStyle; loadStyle(); return }
        draw()
        if (follow && fix != null) center() else if (changed) overview()
    }

    private fun loadStyle() {
        if (styleJson.isEmpty()) return
        map?.setStyle(Style.Builder().fromJson(styleJson)) {
            drawnId = null; loadedMotorcycle = ""
            it.addSource(GeoJsonSource("auto-route"))
            it.addLayer(LineLayer("auto-route", "auto-route").withProperties(lineColor(color), lineWidth(5f), lineCap("round"), lineJoin("round")))
            it.addSource(GeoJsonSource("auto-position"))
            it.addLayer(CircleLayer("auto-position", "auto-position").withProperties(circleRadius(7f), circleColor("#009bc5"), circleStrokeColor("#ffffff"), circleStrokeWidth(2f)))
            it.addLayer(SymbolLayer("auto-bike", "auto-position").withProperties(
                iconImage("rider-bike"), iconAllowOverlap(true), iconIgnorePlacement(true),
                iconRotationAlignment("map")))
            draw()
            if (follow && fix != null) center() else overview()
        }
    }

    private fun draw() {
        val style = map?.style ?: return
        if (motorcycle != loadedMotorcycle && style.getLayer("auto-bike") != null) {
            // Metro already packages the phone motorcycle artwork as Android drawables.
            val id = context.resources.getIdentifier("assets_motorcycles_$motorcycle", "drawable", context.packageName)
            val bitmap = if (id != 0) BitmapFactory.decodeResource(context.resources, id,
                BitmapFactory.Options().apply { inScaled = false; inSampleSize = 4 }) else null
            if (bitmap != null) {
                val height = 64
                val width = (height * bitmap.width / bitmap.height).coerceAtLeast(1)
                style.addImage("rider-bike", Bitmap.createScaledBitmap(bitmap, width, height, true))
                style.getLayerAs<SymbolLayer>("auto-bike")?.setProperties(iconSize(0.5f))
                style.getLayerAs<CircleLayer>("auto-position")?.setProperties(circleOpacity(0f), circleStrokeOpacity(0f))
            }
            loadedMotorcycle = motorcycle
        }
        style.getLayerAs<SymbolLayer>("auto-bike")?.setProperties(iconRotate(bearing.toFloat()))
        val path = route
        if (path?.id != drawnId) {
            val geometry = path?.let { LineString.fromLngLats(it.points.map { p -> Point.fromLngLat(p.longitude, p.latitude) }) }
            val source = style.getSourceAs<GeoJsonSource>("auto-route")
            if (geometry != null) source?.setGeoJson(geometry) else source?.setGeoJson(FeatureCollection.fromFeatures(emptyArray<Feature>()))
            drawnId = path?.id
        }
        if (color != drawnColor) {
            style.getLayerAs<LineLayer>("auto-route")?.setProperties(lineColor(color))
            drawnColor = color
        }
        val position = style.getSourceAs<GeoJsonSource>("auto-position")
        val point = fix
        if (point != null) position?.setGeoJson(Point.fromLngLat(point.longitude, point.latitude))
        else position?.setGeoJson(FeatureCollection.fromFeatures(emptyArray<Feature>()))
    }

    fun center() {
        follow = true
        val point = fix ?: return
        if (point.hasBearing() && point.speed > 1.5f) bearing = point.bearing.toDouble()
        map?.moveCamera(CameraUpdateFactory.newCameraPosition(CameraPosition.Builder()
            .target(LatLng(point.latitude, point.longitude)).zoom(15.5).bearing(bearing).build()))
    }

    fun overview() {
        val path = route ?: return
        follow = false
        map?.moveCamera(CameraUpdateFactory.newLatLngBounds(LatLngBounds.Builder().includes(path.points).build(), 32))
    }

    override fun onVisibleAreaChanged(area: Rect) {
        visible = Rect(area)
        applyPadding()
    }
    private fun applyPadding() {
        if (visible.isEmpty) return
        val right = (surfaceWidth - visible.right).coerceAtLeast(0)
        val bottom = (surfaceHeight - visible.bottom).coerceAtLeast(0)
        map?.setPadding(visible.left, visible.top, right, bottom)
        attribution?.translationX = -right.toFloat() - 5
        attribution?.translationY = -bottom.toFloat() - 3
    }
    override fun onScroll(distanceX: Float, distanceY: Float) {
        follow = false
        map?.scrollBy(-distanceX, -distanceY)
    }
    override fun onScale(focusX: Float, focusY: Float, scaleFactor: Float) {
        if (scaleFactor > 0) map?.moveCamera(CameraUpdateFactory.zoomBy(kotlin.math.log2(scaleFactor.toDouble())))
    }
    override fun onSurfaceDestroyed(container: SurfaceContainer) { close() }
    fun close() {
        view?.apply { onPause(); onStop(); onDestroy() }
        window?.dismiss(); display?.release(); ownedSurface?.release(); ownedSurface = null
        attribution = null; window = null; display = null; view = null; map = null; drawnId = null
    }
}
