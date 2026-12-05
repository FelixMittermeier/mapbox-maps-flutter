import 'package:flutter/foundation.dart';
import 'package:mapbox_maps_flutter_platform_interface/mapbox_maps_flutter_platform_interface_internal.dart';

/// Shows a location puck on the map.
class LocationSettingsManager {
  final LocationSettingsPlatformInterface _impl;

  @internal
  LocationSettingsManager(this._impl);

  /// Returns [LocationComponentSettings] allowing to show location indicator on the map,
  /// customize indicator's appearance and position.
  Future<LocationComponentSettings> getSettings() => _impl.getSettings();

  /// Accepts an instance of [LocationComponentSettings] allowing to apply
  /// location indicator configuration changes. Fields and the platforms
  /// each applies to:
  ///
  /// ```dart
  /// LocationComponentSettings(
  ///   enabled: true,                       // Android, iOS, web
  ///   pulsingEnabled: true,                // Android, iOS  (web: always on)
  ///   pulsingColor: 0xFFFF0000,            // Android, iOS
  ///   pulsingMaxRadius: 20.0,              // Android, iOS
  ///   showAccuracyRing: true,              // Android, iOS, web
  ///   accuracyRingColor: 0xFF00FF00,       // Android, iOS
  ///   accuracyRingBorderColor: 0xFF000000, // Android, iOS
  ///   layerAbove: 'some-layer',            // Android
  ///   layerBelow: 'some-layer',            // Android
  ///   puckBearingEnabled: true,            // Android, iOS, web
  ///   puckBearing: PuckBearing.HEADING,    // Android, iOS  (web: always HEADING)
  ///   slot: 'top',                         // Android, iOS
  ///   locationPuck: LocationPuck(...),     // Android, iOS
  /// )
  /// ```
  Future<void> updateSettings(LocationComponentSettings settings) =>
      _impl.updateSettings(settings);
  NativeLocationProvider get _nativeProvider {
    final provider = _impl;
    if (provider is NativeLocationProvider) {
      return provider as NativeLocationProvider;
    }
    throw UnsupportedError('Custom location providers require a mobile map.');
  }

  /// Drives the native puck and FollowPuck viewport with an
  /// application-supplied location.
  ///
  /// The first update replaces the default native location provider for this
  /// map. Native interpolation and device-heading remain active without
  /// starting the default GPS source. On Android, heading-driven FollowPuck
  /// requires `PuckBearing.HEADING` in the location settings.
  Future<void> updateCustomLocation(LocationProviderUpdate update) {
    return _nativeProvider.updateCustomLocation(update);
  }

  /// Activates the custom provider before its first location update.
  Future<void> useCustomLocationProvider() {
    return _nativeProvider.useCustomLocationProvider();
  }

  /// Restores the platform's default native location provider.
  Future<void> restoreDefaultLocationProvider() {
    return _nativeProvider.restoreDefaultLocationProvider();
  }

  /// Subscribes to the interpolated coordinate currently used to render the
  /// location puck. Pass `null` to stop receiving updates.
  ///
  /// Use this instead of raw provider updates to keep route lines and other
  /// map content visually attached to the animated puck.
  Future<void> setPuckPositionChangedListener(
    OnPuckPositionChangedListener? listener,
  ) {
    return _nativeProvider.setPuckPositionChangedListener(listener);
  }
}

/// Deprecated: Use [LocationSettingsManager] instead.
@Deprecated('Use LocationSettingsManager instead.')
typedef LocationSettings = LocationSettingsManager;
