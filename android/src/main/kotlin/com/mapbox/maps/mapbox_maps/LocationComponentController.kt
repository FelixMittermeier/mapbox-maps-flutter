package com.mapbox.maps.mapbox_maps

import android.content.Context
import com.mapbox.geojson.Point
import com.mapbox.maps.MapView
import com.mapbox.maps.mapbox_maps.mapping.applyFromFLT
import com.mapbox.maps.mapbox_maps.mapping.toFLT
import com.mapbox.maps.mapbox_maps.pigeons.*
import com.mapbox.maps.plugin.LocationPuck2D
import com.mapbox.maps.plugin.LocationPuck3D
import com.mapbox.maps.plugin.PuckBearing as NativePuckBearing
import com.mapbox.maps.plugin.locationcomponent.LocationConsumer
import com.mapbox.maps.plugin.locationcomponent.LocationProvider
import com.mapbox.maps.plugin.locationcomponent.OnIndicatorPositionChangedListener
import com.mapbox.maps.plugin.locationcomponent.createDefault2DPuck
import com.mapbox.maps.plugin.locationcomponent.location

class LocationComponentController(
  private val mapView: MapView,
  private val context: Context
) : _LocationComponentSettingsInterface {
  private var defaultLocationProvider: LocationProvider? = null
  private var customLocationProvider: FlutterLocationProvider? = null
  private var puckPositionChangedListener: OnIndicatorPositionChangedListener? = null

  // `locationPuck` only holds the active type, dropping the other one's
  // config. Cache both so they survive a detour through the other type.
  private var cachedPuck2D: LocationPuck2D? = null
  private var cachedPuck3D: LocationPuck3D? = null

  override fun getSettings(): LocationComponentSettings = mapView.location.toFLT(context)

  override fun updateSettings(settings: LocationComponentSettings, useDefaultPuck2DIfNeeded: Boolean) {
    if (useDefaultPuck2DIfNeeded && mapView.location.locationPuck == null) {
      mapView.location.locationPuck = createDefault2DPuck(withBearing = settings.puckBearingEnabled == true)
    }
    mapView.location.applyFromFLT(settings, useDefaultPuck2DIfNeeded, cachedPuck2D, cachedPuck3D, context)
    (mapView.location.locationPuck as? LocationPuck2D)?.let { cachedPuck2D = it }
    (mapView.location.locationPuck as? LocationPuck3D)?.let { cachedPuck3D = it }
    customLocationProvider?.useDeviceHeading(mapView.location.puckBearing == NativePuckBearing.HEADING)
  }

  fun updateCustomLocation(
    longitude: Double,
    latitude: Double,
    horizontalAccuracy: Double?,
    bearing: Double?
  ) {
    useCustomLocationProvider()
    customLocationProvider!!.update(
      point = Point.fromLngLat(longitude, latitude),
      horizontalAccuracy = horizontalAccuracy,
      bearing = bearing
    )
  }

  fun useCustomLocationProvider() {
    if (customLocationProvider != null) return
    FlutterLocationProvider(
      context = context,
      useDeviceHeading = mapView.location.puckBearing == NativePuckBearing.HEADING
    ).also { provider ->
      defaultLocationProvider = mapView.location.getLocationProvider()
      customLocationProvider = provider
      mapView.location.setLocationProvider(provider)
    }
  }

  fun restoreDefaultLocationProvider() {
    val provider = defaultLocationProvider ?: return
    mapView.location.setLocationProvider(provider)
    disposeCustomLocationProvider()
  }

  fun setPuckPositionChangedListener(listener: ((Point) -> Unit)?) {
    puckPositionChangedListener?.let(mapView.location::removeOnIndicatorPositionChangedListener)
    puckPositionChangedListener = listener?.let { callback ->
      OnIndicatorPositionChangedListener(callback).also {
        mapView.location.addOnIndicatorPositionChangedListener(it)
      }
    }
  }

  fun dispose(restoreDefaultProvider: Boolean) {
    setPuckPositionChangedListener(null)
    if (restoreDefaultProvider) {
      restoreDefaultLocationProvider()
    } else {
      disposeCustomLocationProvider()
    }
  }

  private fun disposeCustomLocationProvider() {
    customLocationProvider?.dispose()
    customLocationProvider = null
    defaultLocationProvider = null
  }
}

private data class FlutterLocationUpdate(
  val point: Point,
  val horizontalAccuracy: Double?,
  val bearing: Double?
)

private class FlutterLocationProvider(
  context: Context,
  useDeviceHeading: Boolean
) : LocationProvider {
  private val consumers = linkedSetOf<LocationConsumer>()
  private val headingProvider = NativeHeadingProvider(context)
  private var lastUpdate: FlutterLocationUpdate? = null
  private var usesDeviceHeading = useDeviceHeading

  override fun registerLocationConsumer(locationConsumer: LocationConsumer) {
    val shouldStartHeading = consumers.isEmpty() && usesDeviceHeading
    consumers.add(locationConsumer)
    lastUpdate?.let { emit(locationConsumer, it) }
    if (usesDeviceHeading) headingProvider.lastHeading?.let { emitHeading(locationConsumer, it) }
    if (shouldStartHeading) headingProvider.start(::updateHeading)
  }

  override fun unRegisterLocationConsumer(locationConsumer: LocationConsumer) {
    consumers.remove(locationConsumer)
    if (consumers.isEmpty()) headingProvider.stop()
  }

  fun update(point: Point, horizontalAccuracy: Double?, bearing: Double?) {
    val update = FlutterLocationUpdate(point, horizontalAccuracy, bearing)
    lastUpdate = update
    consumers.forEach { emit(it, update) }
  }

  fun useDeviceHeading(useDeviceHeading: Boolean) {
    if (usesDeviceHeading == useDeviceHeading) return
    usesDeviceHeading = useDeviceHeading
    if (useDeviceHeading) {
      headingProvider.lastHeading?.let { heading -> consumers.forEach { emitHeading(it, heading) } }
      if (consumers.isNotEmpty()) headingProvider.start(::updateHeading)
    } else {
      headingProvider.stop()
      lastUpdate?.bearing?.let { bearing -> consumers.forEach { emitCourse(it, bearing) } }
    }
  }

  fun dispose() {
    headingProvider.stop()
    consumers.clear()
  }

  private fun emit(consumer: LocationConsumer, update: FlutterLocationUpdate) {
    consumer.onLocationUpdated(update.point) { duration = LOCATION_ANIMATION_DURATION_MILLIS }
    update.horizontalAccuracy?.let { accuracy ->
      consumer.onHorizontalAccuracyRadiusUpdated(accuracy) { duration = LOCATION_ANIMATION_DURATION_MILLIS }
    }
    if (!usesDeviceHeading) update.bearing?.let { emitCourse(consumer, it) }
  }

  private fun updateHeading(heading: Double) {
    if (usesDeviceHeading) consumers.forEach { emitHeading(it, heading) }
  }

  private fun emitHeading(consumer: LocationConsumer, heading: Double) {
    consumer.onBearingUpdated(heading) { duration = HEADING_ANIMATION_DURATION_MILLIS }
  }

  private fun emitCourse(consumer: LocationConsumer, bearing: Double) {
    consumer.onBearingUpdated(bearing) { duration = LOCATION_ANIMATION_DURATION_MILLIS }
  }

  private companion object {
    const val LOCATION_ANIMATION_DURATION_MILLIS = 1_100L
    const val HEADING_ANIMATION_DURATION_MILLIS = 100L
  }
}
