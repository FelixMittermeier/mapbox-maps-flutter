package com.mapbox.maps.mapbox_maps

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.util.AttributeSet
import android.util.Log
import android.view.MotionEvent
import android.view.View
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.setViewTreeLifecycleOwner
import com.mapbox.bindgen.Value
import com.mapbox.common.SettingsServiceFactory
import com.mapbox.common.SettingsServiceStorageType
import com.mapbox.maps.MapInitOptions
import com.mapbox.maps.MapView
import com.mapbox.maps.MapboxMap
import com.mapbox.maps.mapbox_maps.annotation.AnnotationController
import com.mapbox.maps.mapbox_maps.http.CustomHttpServiceInterceptor
import com.mapbox.maps.mapbox_maps.pigeons.AttributionSettingsInterface
import com.mapbox.maps.mapbox_maps.pigeons.CompassSettingsInterface
import com.mapbox.maps.mapbox_maps.pigeons.GesturesSettingsInterface
import com.mapbox.maps.mapbox_maps.pigeons.IndoorSelectorSettingsInterface
import com.mapbox.maps.mapbox_maps.pigeons.LogoSettingsInterface
import com.mapbox.maps.mapbox_maps.pigeons.Projection
import com.mapbox.maps.mapbox_maps.pigeons.ScaleBarSettingsInterface
import com.mapbox.maps.mapbox_maps.pigeons.StyleManager
import com.mapbox.maps.mapbox_maps.pigeons._AnimationManager
import com.mapbox.maps.mapbox_maps.pigeons._CameraManager
import com.mapbox.maps.mapbox_maps.pigeons._LocationComponentSettingsInterface
import com.mapbox.maps.mapbox_maps.pigeons._MapInterface
import com.mapbox.maps.mapbox_maps.pigeons._MapRecorderMessenger
import com.mapbox.maps.mapbox_maps.pigeons._PerformanceStatisticsApi
import com.mapbox.maps.mapbox_maps.pigeons._ViewportMessenger
import com.mapbox.maps.plugin.animation.camera
import com.mapbox.maps.plugin.viewport.viewport
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformView
import java.io.ByteArrayOutputStream

class FlutterMapView : MapView {
  constructor(context: Context, mapInitOptions: MapInitOptions) : super(context, mapInitOptions)
  constructor(context: Context, attrs: AttributeSet?) : super(context, attrs)

  // Track expected pointer count to detect wrong events
  private var expectedPointerCount = 0

  // Here we have workaround for issue introduced in Flutter SDK 3.19,
  // when map widget is nested inside a gesture detector with e.g. long press callbacks,
  // then platform view receives following motion event sequence for a zoom(pinch) gesture:
  // DOWN -> MOVE(3-5 events) -> POINTER_DOWN -> MOVE(duplicates of previous move events) -> MOVE(new move events) -> POINTER_UP -> UP
  // While the correct sequence is:
  // DOWN -> POINTER_DOWN -> MOVE -> POINTER_UP -> UP
  @SuppressLint("ClickableViewAccessibility")
  override fun onTouchEvent(event: MotionEvent): Boolean {
    val actionMasked = event.actionMasked
    val actionString = MotionEvent.actionToString(event.action)
    val pointerCount = event.pointerCount

    // For MOVE events, check if pointer count matches expected
    // This filters out both the early MOVE events AND their duplicates
    if (actionMasked == MotionEvent.ACTION_MOVE && expectedPointerCount > 0 && pointerCount != expectedPointerCount) {
      Log.d("NativeView", "✗ Filtered: $actionString, Expected: $expectedPointerCount, Got: $pointerCount, Time: ${event.eventTime}")
      return false // Skip wrong count
    }

    // Update expected pointer count based on action
    when (actionMasked) {
      MotionEvent.ACTION_DOWN -> {
        expectedPointerCount = 1
      }
      MotionEvent.ACTION_POINTER_DOWN -> {
        expectedPointerCount = pointerCount
      }
      MotionEvent.ACTION_POINTER_UP -> {
        expectedPointerCount = pointerCount - 1
      }
      MotionEvent.ACTION_UP -> {
        expectedPointerCount = 0
      }
    }

    return super.onTouchEvent(event)
  }
}

class MapboxMapController(
  context: Context,
  mapInitOptions: MapInitOptions,
  private val lifecycleProvider: MapboxMapsPlugin.LifecycleProvider,
  messenger: BinaryMessenger,
  channelSuffix: Long,
  pluginVersion: String,
  eventTypes: List<Long>,
  externalMapView: MapView? = null
) : PlatformView,
  DefaultLifecycleObserver,
  MethodChannel.MethodCallHandler {

  private var mapView: MapView? = null
  private var mapboxMap: MapboxMap? = null
  private val ownsMapView: Boolean

  private val methodChannel: MethodChannel
  private val messenger: BinaryMessenger
  private val channelSuffix: String

  private val styleController: StyleController
  private val cameraController: CameraController
  private val projectionController: MapProjectionController
  private val mapInterfaceController: MapInterfaceController
  private val animationController: AnimationController
  private val annotationController: AnnotationController
  private val locationComponentController: LocationComponentController
  private val gestureController: GestureController
  private val interactionsController: InteractionsController
  private val logoController: LogoController
  private val attributionController: AttributionController
  private val scaleBarController: ScaleBarController
  private val compassController: CompassController
  private val indoorSelectorController: IndoorSelectorController
  private val viewportController: ViewportController
  private val performanceStatisticsController: PerformanceStatisticsController
  private val mapRecorderController: MapRecorderController

  private val eventHandler: MapboxEventHandler

  /*
    Mirrors lifecycle of the parent, with one addition - switches to DESTROYED state
    when `dispose` is called.
    `parentLifecycle` is the lifecycle of the Flutter activity, which may live much longer then
    the MapView attached.
  */
  private class LifecycleHelper(
    private var parentLifecycle: Lifecycle,
    private var shouldDestroyOnDestroy: Boolean,
  ) : LifecycleOwner, DefaultLifecycleObserver {

    val lifecycleRegistry: LifecycleRegistry = LifecycleRegistry(this)

    init {
      parentLifecycle.addObserver(this)
    }

    override val lifecycle: Lifecycle
      get() = lifecycleRegistry

    override fun onCreate(owner: LifecycleOwner) {
      lifecycleRegistry.currentState = Lifecycle.State.CREATED
    }

    override fun onStart(owner: LifecycleOwner) {
      lifecycleRegistry.currentState = Lifecycle.State.STARTED
    }

    override fun onResume(owner: LifecycleOwner) {
      lifecycleRegistry.currentState = Lifecycle.State.RESUMED
    }

    override fun onPause(owner: LifecycleOwner) {
      lifecycleRegistry.currentState = Lifecycle.State.STARTED
    }

    override fun onStop(owner: LifecycleOwner) {
      lifecycleRegistry.currentState = Lifecycle.State.CREATED
    }

    override fun onDestroy(owner: LifecycleOwner) = propagateDestroyEvent()

    fun reattach(parent: Lifecycle, destroyWithParent: Boolean) {
      parentLifecycle.removeObserver(this)
      parentLifecycle = parent
      shouldDestroyOnDestroy = destroyWithParent
      parentLifecycle.addObserver(this)
    }

    fun detach() {
      parentLifecycle.removeObserver(this)
      propagateDestroyEvent()
    }

    fun dispose() {
      parentLifecycle.removeObserver(this)
      // Also lets Mapbox unregister its Activity component callbacks. Calling
      // MapView.onDestroy alone stops rendering but leaves those references live.
      lifecycleRegistry.currentState = Lifecycle.State.DESTROYED
    }

    private fun propagateDestroyEvent() {
      lifecycleRegistry.currentState = when (shouldDestroyOnDestroy) {
        true -> Lifecycle.State.DESTROYED
        false -> Lifecycle.State.CREATED
      }
    }
  }

  private var lifecycleHelper: LifecycleHelper? = null

  init {
    this.messenger = messenger
    this.channelSuffix = channelSuffix.toString()
    methodChannel = MethodChannel(messenger, "plugins.flutter.io.$channelSuffix")
    methodChannel.setMethodCallHandler(this)

    val mapView = externalMapView ?: FlutterMapView(context, mapInitOptions)
    ownsMapView = externalMapView == null
    val mapboxMap = mapView.mapboxMap
    this.mapView = mapView
    this.mapboxMap = mapboxMap
    eventHandler = MapboxEventHandler(mapboxMap.styleManager, messenger, eventTypes, this.channelSuffix)
    styleController = StyleController(context, mapboxMap)
    cameraController = CameraController(mapboxMap, context)
    projectionController = MapProjectionController(mapboxMap)
    mapInterfaceController = MapInterfaceController(mapboxMap, mapView, context)
    animationController = AnimationController(mapboxMap, context)
    annotationController = AnnotationController(mapView, messenger, this.channelSuffix)
    locationComponentController = LocationComponentController(mapView, context)
    gestureController = GestureController(mapView, context)
    interactionsController = InteractionsController(mapboxMap, context)
    logoController = LogoController(mapView)
    attributionController = AttributionController(mapView)
    scaleBarController = ScaleBarController(mapView)
    compassController = CompassController(mapView)
    indoorSelectorController = IndoorSelectorController(mapView)
    viewportController = ViewportController(
      mapView.viewport,
      mapView.camera,
      context,
      mapboxMap
    ) { statusChange ->
      methodChannel.invokeMethod("viewport#onStatusChanged", statusChange)
    }
    performanceStatisticsController = PerformanceStatisticsController(mapboxMap, this.messenger, this.channelSuffix)
    mapRecorderController = MapRecorderController(mapboxMap)
    changeUserAgent(pluginVersion)

    StyleManager.setUp(messenger, styleController, this.channelSuffix)
    _CameraManager.setUp(messenger, cameraController, this.channelSuffix)
    Projection.setUp(messenger, projectionController, this.channelSuffix)
    _MapInterface.setUp(messenger, mapInterfaceController, this.channelSuffix)
    _AnimationManager.setUp(messenger, animationController, this.channelSuffix)
    annotationController.setup()
    _LocationComponentSettingsInterface.setUp(messenger, locationComponentController, this.channelSuffix)
    LogoSettingsInterface.setUp(messenger, logoController, this.channelSuffix)
    GesturesSettingsInterface.setUp(messenger, gestureController, this.channelSuffix)
    AttributionSettingsInterface.setUp(messenger, attributionController, this.channelSuffix)
    ScaleBarSettingsInterface.setUp(messenger, scaleBarController, this.channelSuffix)
    CompassSettingsInterface.setUp(messenger, compassController, this.channelSuffix)
    IndoorSelectorSettingsInterface.setUp(messenger, indoorSelectorController, this.channelSuffix)
    _ViewportMessenger.setUp(messenger, viewportController, this.channelSuffix)
    _PerformanceStatisticsApi.setUp(messenger, performanceStatisticsController, this.channelSuffix)
    _MapRecorderMessenger.setUp(messenger, mapRecorderController, this.channelSuffix)
  }

  override fun getView(): View? {
    return mapView
  }

  private var onFlutterViewAttachedCalled = false
  override fun onFlutterViewAttached(flutterView: View) {
    super.onFlutterViewAttached(flutterView)

    if (onFlutterViewAttachedCalled) {
      return
    }

    onFlutterViewAttachedCalled = true

    if (ownsMapView) {
      val context = flutterView.context
      val shouldDestroyOnDestroy = when (context is FlutterActivity) {
        true -> context.shouldDestroyEngineWithHost()
        false -> true
      }
      val parent = lifecycleProvider.getLifecycle()!!
      val helper = lifecycleHelper
      if (helper != null && helper.lifecycle.currentState != Lifecycle.State.DESTROYED) {
        helper.reattach(parent, shouldDestroyOnDestroy)
      } else {
        lifecycleHelper = LifecycleHelper(parent, shouldDestroyOnDestroy)
      }

      mapView?.setViewTreeLifecycleOwner(lifecycleHelper)
    }
  }

  override fun onFlutterViewDetached() {
    super.onFlutterViewDetached()

    onFlutterViewAttachedCalled = false

    if (ownsMapView) {
      // Keep the map's lifecycle owner until actual disposal or reattachment.
      // A retained engine can move the same platform view to a new Activity.
      lifecycleHelper?.detach()
    }
  }

  override fun dispose() {
    if (mapView == null) {
      return
    }

    eventHandler.dispose()
    locationComponentController.dispose(restoreDefaultProvider = !ownsMapView)
    lifecycleHelper?.dispose()
    lifecycleHelper = null
    if (ownsMapView) {
      mapView?.setViewTreeLifecycleOwner(null)
      // A retained Flutter engine can outlive this platform view. Its lifecycle
      // helper deliberately preserves maps on Activity detachment, but disposing
      // an owned map must always release its renderer and native allocations.
      mapView?.onDestroy()
    }
    mapView = null
    mapboxMap = null
    viewportController.dispose()
    methodChannel.setMethodCallHandler(null)

    StyleManager.setUp(messenger, null, channelSuffix)
    _CameraManager.setUp(messenger, null, channelSuffix)
    Projection.setUp(messenger, null, channelSuffix)
    _MapInterface.setUp(messenger, null, channelSuffix)
    _AnimationManager.setUp(messenger, null, channelSuffix)
    annotationController.dispose()
    _LocationComponentSettingsInterface.setUp(messenger, null, channelSuffix)
    LogoSettingsInterface.setUp(messenger, null, channelSuffix)
    GesturesSettingsInterface.setUp(messenger, null, channelSuffix)
    CompassSettingsInterface.setUp(messenger, null, channelSuffix)
    IndoorSelectorSettingsInterface.setUp(messenger, null, channelSuffix)
    ScaleBarSettingsInterface.setUp(messenger, null, channelSuffix)
    AttributionSettingsInterface.setUp(messenger, null, channelSuffix)
    _ViewportMessenger.setUp(messenger, null, channelSuffix)
    _PerformanceStatisticsApi.setUp(messenger, null, channelSuffix)
    _MapRecorderMessenger.setUp(messenger, null, channelSuffix)
    mapRecorderController.dispose()
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "annotation#create_manager" -> {
        annotationController.handleCreateManager(call, result)
      }
      "annotation#remove_manager" -> {
        annotationController.handleRemoveManager(call, result)
      }
      "gesture#add_listeners" -> {
        gestureController.addListeners(messenger, channelSuffix)
        result.success(null)
      }
      "gesture#remove_listeners" -> {
        gestureController.removeListeners()
        result.success(null)
      }
      "interactions#add_interaction" -> {
        interactionsController.addInteraction(messenger, channelSuffix, call)
        result.success(null)
      }
      "interactions#remove_interaction" -> {
        interactionsController.removeInteraction(call)
        result.success(null)
      }
      "platform#releaseMethodChannels" -> {
        dispose()
        result.success(null)
      }
      "map#snapshot" -> {
        val mapView = mapView
        val snapshot = mapView?.snapshot()
        if (mapView == null) {
          result.error("2342345", "Failed to create snapshot: map view is not found.", null)
        } else if (snapshot == null) {
          result.error("2342345", "Failed to create snapshot: snapshotting timed out.", null)
        } else {
          val byteArray = ByteArrayOutputStream().also { stream ->
            snapshot.compress(Bitmap.CompressFormat.PNG, 100, stream)
          }.toByteArray()

          result.success(byteArray)
        }
      }
      "mapView#submitViewSizeHint" -> {
        result.success(null) // no-op on this platform
      }
      "location#updateCustomLocation" -> {
        val longitude = call.argument<Number>("longitude")?.toDouble()
        val latitude = call.argument<Number>("latitude")?.toDouble()
        if (longitude == null || latitude == null || !longitude.isFinite() || !latitude.isFinite() || longitude !in -180.0..180.0 || latitude !in -90.0..90.0) {
          result.error("INVALID_LOCATION", "A finite longitude and latitude in range are required.", null)
          return
        }
        val horizontalAccuracy = call.argument<Number>("horizontalAccuracy")?.toDouble()?.takeIf { it.isFinite() && it >= 0 }
        val bearing = call.argument<Number>("bearing")?.toDouble()?.takeIf { it.isFinite() && it >= 0 }?.rem(360.0)
        locationComponentController.updateCustomLocation(longitude, latitude, horizontalAccuracy, bearing)
        result.success(null)
      }
      "location#useCustomLocationProvider" -> {
        locationComponentController.useCustomLocationProvider()
        result.success(null)
      }
      "location#restoreDefaultLocationProvider" -> {
        locationComponentController.restoreDefaultLocationProvider()
        result.success(null)
      }
      "location#setPuckPositionChangedListener" -> {
        val enabled = call.argument<Boolean>("enabled") == true
        locationComponentController.setPuckPositionChangedListener(if (enabled) { point ->
          methodChannel.invokeMethod(
            "location#onPuckPositionChanged",
            mapOf("longitude" to point.longitude(), "latitude" to point.latitude())
          )
        } else null)
        result.success(null)
      }
      "viewport#updateSettings" -> {
        val transitionsToIdle =
          call.argument<Boolean>("transitionsToIdleUponUserInteraction")
        if (transitionsToIdle == null) {
          result.error(
            "INVALID_VIEWPORT_OPTIONS",
            "transitionsToIdleUponUserInteraction is required.",
            null
          )
          return
        }
        viewportController.updateSettings(transitionsToIdle)
        result.success(null)
      }
      "viewport#getStatus" -> {
        result.success(viewportController.getStatus())
      }
      "viewport#setStatusChangedListener" -> {
        viewportController.setStatusChangedListener(
          call.argument<Boolean>("enabled") == true
        )
        result.success(null)
      }
      "map#setCustomHeaders" -> {
        try {
          val headers = call.argument<Map<String, String>>("headers")
          headers?.let {
            CustomHttpServiceInterceptor.getInstance().setCustomHeaders(headers)
            result.success(null)
          } ?: run {
            result.error("INVALID_ARGUMENTS", "Headers cannot be null", null)
          }
        } catch (e: Exception) {
          result.error("HEADER_ERROR", e.message, null)
        }
      }
      "map#setCustomHeadersForHost" -> {
        try {
          val host = call.argument<String>("host")
          val headers = call.argument<Map<String, String>>("headers")
          if (host.isNullOrEmpty() || headers == null) {
            result.error("INVALID_ARGUMENTS", "host and headers cannot be null", null)
          } else {
            CustomHttpServiceInterceptor.getInstance().setCustomHeaders(host, headers)
            result.success(null)
          }
        } catch (e: Exception) {
          result.error("HEADER_ERROR", e.message, null)
        }
      }
      "map#clearCustomHeaders" -> {
        try {
          CustomHttpServiceInterceptor.getInstance().clearCustomHeaders()
          result.success(null)
        } catch (e: Exception) {
          result.error("HEADER_ERROR", e.message, null)
        }
      }
      "map#setMaxRequestsPerHost" -> {
        try {
          val max = call.argument<Int>("max")
          if (max == null) {
            result.error("INVALID_ARGUMENTS", "max cannot be null", null)
          } else {
            com.mapbox.common.HttpServiceFactory.setMaxRequestsPerHost(max.toByte())
            result.success(null)
          }
        } catch (e: Exception) {
          result.error("MAX_REQUESTS_PER_HOST_ERROR", e.message, null)
        }
      }
      else -> {
        result.notImplemented()
      }
    }
  }

  private fun changeUserAgent(version: String) {
    SettingsServiceFactory.getInstance(SettingsServiceStorageType.NON_PERSISTENT)
      .set("com.mapbox.common.telemetry.internal.custom_user_agent_fragment", Value.valueOf("FlutterPlugin/$version"))
  }
}
