import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:mapbox_maps_flutter_mobile/mapbox_maps_flutter_mobile.dart'
    as mobile;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channelSuffix = 2718;
  const channelName =
      'dev.flutter.pigeon.mapbox_maps_flutter._ViewportMessenger.transition.$channelSuffix';
  const methodChannel = MethodChannel('plugins.flutter.io.$channelSuffix');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  ByteData? message;
  late List<MethodCall> methodLog;
  late Map<String, Object?> statusResponse;

  setUp(() {
    message = null;
    methodLog = <MethodCall>[];
    statusResponse = <String, Object?>{
      'kind': 'state',
      'stateKind': 'followPuck',
    };
    messenger.setMockMessageHandler(channelName, (data) async {
      message = data;
      return const StandardMessageCodec().encodeMessage(<Object?>[true]);
    });
    messenger.setMockMethodCallHandler(methodChannel, (call) async {
      methodLog.add(call);
      if (call.method == 'viewport#getStatus') {
        return statusResponse;
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMessageHandler(channelName, null);
    messenger.setMockMethodCallHandler(methodChannel, null);
  });

  test('viewport transition invokes the native viewport messenger', () async {
    final map = MapboxMap(mobile.MapboxMap.fromNativeController(channelSuffix));

    expect(await map.viewport.transitionTo(const IdleViewportState()), isTrue);
    expect(message, isNotNull);
  });

  test('viewport options are sent to the native viewport manager', () async {
    final map = MapboxMap(mobile.MapboxMap.fromNativeController(channelSuffix));

    await map.viewport.updateSettings(
      const ViewportOptions(transitionsToIdleUponUserInteraction: false),
    );

    expect(methodLog.single.method, 'viewport#updateSettings');
    expect(methodLog.single.arguments, <String, Object?>{
      'transitionsToIdleUponUserInteraction': false,
    });
  });

  test('current native viewport status is decoded', () async {
    final map = MapboxMap(mobile.MapboxMap.fromNativeController(channelSuffix));

    final status = await map.viewport.getStatus();

    expect(status.kind, ViewportStatusKind.state);
    expect(status.stateKind, ViewportStateKind.followPuck);
    expect(status.isFollowingPuck, isTrue);
  });

  test('unsupported native viewport states are decoded consistently', () async {
    statusResponse = <String, Object?>{'kind': 'state', 'stateKind': 'camera'};
    final map = MapboxMap(mobile.MapboxMap.fromNativeController(channelSuffix));

    final status = await map.viewport.getStatus();

    expect(status.kind, ViewportStatusKind.state);
    expect(status.stateKind, ViewportStateKind.unknown);
    expect(status.isFollowingPuck, isFalse);
  });

  test(
    'viewport status listener subscribes, decodes changes, and unsubscribes',
    () async {
      final map = MapboxMap(
        mobile.MapboxMap.fromNativeController(channelSuffix),
      );
      ViewportStatusChange? received;

      await map.viewport.setStatusChangedListener(
        (change) => received = change,
      );

      expect(methodLog.single.method, 'viewport#setStatusChangedListener');
      expect(methodLog.single.arguments, <String, Object>{'enabled': true});

      await messenger.handlePlatformMessage(
        'plugins.flutter.io.$channelSuffix',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('viewport#onStatusChanged', <String, Object>{
            'from': <String, Object>{
              'kind': 'state',
              'stateKind': 'followPuck',
            },
            'to': <String, Object>{'kind': 'idle'},
            'reason': 'idleRequested',
          }),
        ),
        (_) {},
      );

      expect(received?.from.isFollowingPuck, isTrue);
      expect(received?.to.kind, ViewportStatusKind.idle);
      expect(received?.reason, ViewportStatusChangeReason.idleRequested);

      await map.viewport.setStatusChangedListener(null);
      expect(methodLog.last.method, 'viewport#setStatusChangedListener');
      expect(methodLog.last.arguments, <String, Object>{'enabled': false});
    },
  );
}
