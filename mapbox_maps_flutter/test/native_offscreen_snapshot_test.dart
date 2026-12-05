import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:mapbox_maps_flutter_mobile/mapbox_maps_flutter_mobile.dart'
    as mobile;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channelSuffix = 512;
  const channel = MethodChannel('plugins.flutter.io.$channelSuffix');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('offscreen snapshot forwards size and decodes raw pixels', () async {
    late MethodCall receivedCall;
    final pixels = Uint8List.fromList(List<int>.generate(24, (i) => i));
    messenger.setMockMethodCallHandler(channel, (call) async {
      receivedCall = call;
      return <String, Object>{'bytes': pixels, 'width': 3, 'height': 2};
    });

    final map = MapboxMap(mobile.MapboxMap.fromNativeController(channelSuffix));
    final snapshot = await map.snapshotOffscreenRaw(width: 3, height: 2);

    expect(receivedCall.method, 'map#snapshotOffscreenRaw');
    expect(receivedCall.arguments, <String, Object>{'width': 3, 'height': 2});
    expect(snapshot.rgbaBytes, pixels);
    expect(snapshot.width, 3);
    expect(snapshot.height, 2);
  });

  test('offscreen snapshot rejects a malformed native response', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      return <String, Object>{'bytes': Uint8List(3), 'width': 1, 'height': 1};
    });

    final map = MapboxMap(mobile.MapboxMap.fromNativeController(channelSuffix));

    await expectLater(
      map.snapshotOffscreenRaw(width: 1, height: 1),
      throwsA(isA<StateError>()),
    );
  });
}
