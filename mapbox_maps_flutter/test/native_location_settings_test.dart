import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:mapbox_maps_flutter_mobile/mapbox_maps_flutter_mobile.dart'
    as mobile;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channelSuffix = 314;
  final channel = MethodChannel('plugins.flutter.io.$channelSuffix');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> log;

  setUp(() {
    log = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      log.add(call);
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('custom location update forwards all provider values', () async {
    final map = MapboxMap(mobile.MapboxMap.fromNativeController(channelSuffix));
    final timestamp = DateTime.utc(2026, 8, 17, 12, 34, 56);

    await map.location.updateCustomLocation(
      LocationProviderUpdate(
        coordinate: Point(coordinates: Position(11.5, 48.1)),
        timestamp: timestamp,
        horizontalAccuracy: 4,
        altitude: 520,
        verticalAccuracy: 8,
        speed: 12.5,
        speedAccuracy: 0.8,
        bearing: 91,
        bearingAccuracy: 3,
        floor: 2,
      ),
    );

    expect(log, hasLength(1));
    expect(log.single.method, 'location#updateCustomLocation');
    expect(log.single.arguments, <String, Object?>{
      'longitude': 11.5,
      'latitude': 48.1,
      'timestamp': timestamp.millisecondsSinceEpoch,
      'horizontalAccuracy': 4.0,
      'altitude': 520.0,
      'verticalAccuracy': 8.0,
      'speed': 12.5,
      'speedAccuracy': 0.8,
      'bearing': 91.0,
      'bearingAccuracy': 3.0,
      'floor': 2,
    });
  });

  test('custom provider can be activated before the first fix', () async {
    final map = MapboxMap(mobile.MapboxMap.fromNativeController(channelSuffix));

    await map.location.useCustomLocationProvider();

    expect(log.single.method, 'location#useCustomLocationProvider');
    expect(log.single.arguments, isNull);
  });

  test(
    'restoring the default provider invokes the native controller',
    () async {
      final map = MapboxMap(
        mobile.MapboxMap.fromNativeController(channelSuffix),
      );

      await map.location.restoreDefaultLocationProvider();

      expect(log.single.method, 'location#restoreDefaultLocationProvider');
      expect(log.single.arguments, isNull);
    },
  );

  test(
    'rendered puck listener subscribes, receives positions, and unsubscribes',
    () async {
      final map = MapboxMap(
        mobile.MapboxMap.fromNativeController(channelSuffix),
      );
      Point? renderedPosition;

      await map.location.setPuckPositionChangedListener(
        (point) => renderedPosition = point,
      );

      expect(log.single.method, 'location#setPuckPositionChangedListener');
      expect(log.single.arguments, {'enabled': true});

      await messenger.handlePlatformMessage(
        'plugins.flutter.io.$channelSuffix',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('location#onPuckPositionChanged', {
            'longitude': 11.5,
            'latitude': 48.1,
          }),
        ),
        (_) {},
      );

      expect(renderedPosition?.coordinates.lng, 11.5);
      expect(renderedPosition?.coordinates.lat, 48.1);

      await map.location.setPuckPositionChangedListener(null);

      expect(log.last.method, 'location#setPuckPositionChangedListener');
      expect(log.last.arguments, {'enabled': false});
    },
  );
}
