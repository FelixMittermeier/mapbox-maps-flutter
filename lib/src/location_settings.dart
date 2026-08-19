part of mapbox_maps_flutter;

/// A location update supplied by an application instead of the platform's
/// default location provider.
///
/// The native location component uses these values for its puck and viewport
/// animations. Android currently consumes [coordinate], [horizontalAccuracy],
/// and [bearing]; the remaining metadata is forwarded to the iOS location
/// model. [bearing] is the course over ground in degrees clockwise from true
/// north, not the device's compass orientation.
class LocationProviderUpdate {
  const LocationProviderUpdate({
    required this.coordinate,
    required this.timestamp,
    this.horizontalAccuracy,
    this.altitude,
    this.verticalAccuracy,
    this.speed,
    this.speedAccuracy,
    this.bearing,
    this.bearingAccuracy,
    this.floor,
  });

  final Point coordinate;

  /// The time at which the location was determined. Used on iOS.
  final DateTime timestamp;
  final double? horizontalAccuracy;

  /// Used on iOS.
  final double? altitude;

  /// Used on iOS.
  final double? verticalAccuracy;

  /// Used on iOS.
  final double? speed;

  /// Used on iOS.
  final double? speedAccuracy;

  /// Course over ground in degrees clockwise from true north.
  final double? bearing;

  /// Used on iOS.
  final double? bearingAccuracy;

  /// Used on iOS.
  final int? floor;

  Map<String, Object?> _toMap() => <String, Object?>{
        'longitude': coordinate.coordinates.lng.toDouble(),
        'latitude': coordinate.coordinates.lat.toDouble(),
        'timestamp': timestamp.millisecondsSinceEpoch,
        'horizontalAccuracy': horizontalAccuracy,
        'altitude': altitude,
        'verticalAccuracy': verticalAccuracy,
        'speed': speed,
        'speedAccuracy': speedAccuracy,
        'bearing': bearing,
        'bearingAccuracy': bearingAccuracy,
        'floor': floor,
      };
}

/// Shows a location puck on the map.
class LocationSettings {
  final _LocationComponentSettingsInterface _api;
  final _MapboxMapsPlatform _platform;

  LocationSettings._(this._api, this._platform);

  /// Returns the currently applied settings, populated with default
  /// values for any fields not explicitly modified via [updateSettings].
  Future<LocationComponentSettings> getSettings() async {
    return _api.getSettings();
  }

  /// Partially updates the configuration, modifying only explicitly provided fields in [settings] while preserving the rest.
  ///
  /// Call [getSettings] to retrieve the full resulting configuration.
  ///
  /// Note: If no [LocationComponentSettings.locationPuck] is specified and none has been
  /// configured yet, Mapbox's built-in default puck is shown.
  Future<void> updateSettings(LocationComponentSettings settings) async {
    // Omitting locationPuck leaves the current puck untouched, meaning after
    // update puck is at its previous value or platform default if no puck has
    // been set yet.
    final useDefaultPuck2D = settings.locationPuck == null ||
        settings.locationPuck?.locationPuck2D is DefaultLocationPuck2D;
    settings.locationPuck?.locationPuck3D?.modelUri =
        await MapboxMapsOptions._getFlutterAssetPath(
      settings.locationPuck?.locationPuck3D?.modelUri,
    );
    await _api.updateSettings(settings, useDefaultPuck2D);
  }

  /// Drives the native puck and FollowPuck viewport with an
  /// application-supplied location.
  ///
  /// The first update replaces the default native location provider for this
  /// map. Native interpolation and device-heading remain active without
  /// starting the default GPS source. On Android, heading-driven FollowPuck
  /// requires `PuckBearing.HEADING` in the location settings.
  Future<void> updateCustomLocation(LocationProviderUpdate update) {
    return _platform.updateCustomLocation(update);
  }

  /// Activates the custom provider before its first location update.
  Future<void> useCustomLocationProvider() {
    return _platform.useCustomLocationProvider();
  }

  /// Restores the platform's default native location provider.
  Future<void> restoreDefaultLocationProvider() {
    return _platform.restoreDefaultLocationProvider();
  }

  /// Subscribes to the interpolated coordinate currently used to render the
  /// location puck. Pass `null` to stop receiving updates.
  ///
  /// Use this instead of raw provider updates to keep route lines and other
  /// map content visually attached to the animated puck.
  Future<void> setPuckPositionChangedListener(
      OnPuckPositionChangedListener? listener) {
    return _platform.setPuckPositionChangedListener(listener);
  }
}

/// Default 2D location indicator appearance.
class DefaultLocationPuck2D extends LocationPuck2D {
  /// Creates an instance of the default 2D location indicator,
  /// allowing to customize apects of it([topImage], [bearingImage], [opacity] etc.).
  DefaultLocationPuck2D(
      {super.topImage,
      super.bearingImage,
      super.shadowImage,
      super.scaleExpression,
      super.opacity});
}
