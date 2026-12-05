import 'package:turf/turf.dart';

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

  Map<String, Object?> toMap() => <String, Object?>{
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

typedef OnPuckPositionChangedListener = void Function(Point coordinate);
