part of mapbox_maps_flutter;

typedef OnPlatformViewCreatedCallback = void Function(int);

class _MapboxMapsPlatform {
  late final MethodChannel _channel = MethodChannel(
      'plugins.flutter.io.${channelSuffix.toString()}',
      const StandardMethodCodec(),
      binaryMessenger);
  final BinaryMessenger binaryMessenger;
  final int channelSuffix;
  OnPuckPositionChangedListener? _onPuckPositionChangedListener;
  OnViewportStatusChangedListener? _onViewportStatusChangedListener;

  _MapboxMapsPlatform(
      {required this.binaryMessenger, required this.channelSuffix}) {
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  _MapboxMapsPlatform.instance(int channelSuffix)
      : this(
            binaryMessenger: ServicesBinding.instance.defaultBinaryMessenger,
            channelSuffix: channelSuffix);

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == 'location#onPuckPositionChanged') {
      final arguments = (call.arguments as Map).cast<String, Object?>();
      final longitude = (arguments['longitude'] as num).toDouble();
      final latitude = (arguments['latitude'] as num).toDouble();
      _onPuckPositionChangedListener?.call(
        Point(coordinates: turf.Position(longitude, latitude)),
      );
      return;
    }
    if (call.method == 'viewport#onStatusChanged') {
      final arguments = (call.arguments as Map).cast<Object?, Object?>();
      _onViewportStatusChangedListener
          ?.call(ViewportStatusChange._fromMap(arguments));
      return;
    }
    print(
        "Handle method call ${call.method}, arguments: ${call.arguments} not supported");
  }

  Widget buildView(
      AndroidPlatformViewHostingMode androidHostingMode,
      Map<String, dynamic> creationParams,
      OnPlatformViewCreatedCallback onPlatformViewCreated,
      Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
      {Key? key}) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      switch (androidHostingMode) {
        case AndroidPlatformViewHostingMode.TLHC_VD:
        case AndroidPlatformViewHostingMode.TLHC_HC:
        case AndroidPlatformViewHostingMode.HC:
          return PlatformViewLink(
            key: key,
            viewType: "plugins.flutter.io/mapbox_maps",
            surfaceFactory: (context, controller) {
              return AndroidViewSurface(
                  controller: controller as AndroidViewController,
                  hitTestBehavior: PlatformViewHitTestBehavior.opaque,
                  gestureRecognizers: gestureRecognizers ?? {});
            },
            onCreatePlatformView: (params) {
              final AndroidViewController controller =
                  _androidViewControllerFactoryForMode(androidHostingMode)(
                id: params.id,
                viewType: 'plugins.flutter.io/mapbox_maps',
                layoutDirection: TextDirection.ltr,
                creationParams: creationParams,
                creationParamsCodec: const MapInterfaces_PigeonCodec(),
                onFocus: () => params.onFocusChanged(true),
              );
              controller.addOnPlatformViewCreatedListener(
                params.onPlatformViewCreated,
              );
              controller.addOnPlatformViewCreatedListener(
                onPlatformViewCreated,
              );

              controller.create();
              return controller;
            },
          );
        case AndroidPlatformViewHostingMode.VD:
          return AndroidView(
            key: key,
            viewType: 'plugins.flutter.io/mapbox_maps',
            onPlatformViewCreated: onPlatformViewCreated,
            gestureRecognizers: gestureRecognizers,
            creationParams: creationParams,
            creationParamsCodec: const MapInterfaces_PigeonCodec(),
          );
      }
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      return UiKitView(
        key: key,
        viewType: 'plugins.flutter.io/mapbox_maps',
        onPlatformViewCreated: onPlatformViewCreated,
        gestureRecognizers: gestureRecognizers,
        creationParams: creationParams,
        creationParamsCodec: const MapInterfaces_PigeonCodec(),
      );
    }
    return Text(
        '$defaultTargetPlatform is not yet supported by the maps plugin');
  }

  AndroidViewController Function(
          {required int id,
          required String viewType,
          required TextDirection layoutDirection,
          dynamic creationParams,
          MessageCodec<dynamic>? creationParamsCodec,
          VoidCallback? onFocus})
      _androidViewControllerFactoryForMode(
          AndroidPlatformViewHostingMode hostingMode) {
    switch (hostingMode) {
      case AndroidPlatformViewHostingMode.TLHC_VD:
        return PlatformViewsService.initAndroidView;
      case AndroidPlatformViewHostingMode.TLHC_HC:
        return PlatformViewsService.initSurfaceAndroidView;
      case AndroidPlatformViewHostingMode.HC:
        return PlatformViewsService.initExpensiveAndroidView;
      case AndroidPlatformViewHostingMode.VD:
        throw "Unexpected hosting mode(VD) when selecting an android view controller";
    }
  }

  Future<void> submitViewSizeHint(
      {required double width, required double height}) {
    return _channel
        .invokeMethod('mapView#submitViewSizeHint', <String, dynamic>{
      'width': width,
      'height': height,
    });
  }

  Future<void> updateCustomLocation(LocationProviderUpdate update) {
    return _channel.invokeMethod(
        'location#updateCustomLocation', update._toMap());
  }

  Future<void> useCustomLocationProvider() {
    return _channel.invokeMethod('location#useCustomLocationProvider');
  }

  Future<void> restoreDefaultLocationProvider() {
    return _channel.invokeMethod('location#restoreDefaultLocationProvider');
  }

  Future<void> setPuckPositionChangedListener(
      OnPuckPositionChangedListener? listener) async {
    final previousListener = _onPuckPositionChangedListener;
    _onPuckPositionChangedListener = listener;
    try {
      await _channel.invokeMethod('location#setPuckPositionChangedListener',
          <String, Object>{'enabled': listener != null});
    } catch (_) {
      _onPuckPositionChangedListener = previousListener;
      rethrow;
    }
  }

  Future<void> updateViewportSettings(ViewportOptions options) {
    return _channel.invokeMethod('viewport#updateSettings', options._toMap());
  }

  Future<ViewportStatus> getViewportStatus() async {
    final result =
        await _channel.invokeMapMethod<Object?, Object?>('viewport#getStatus');
    if (result == null) {
      throw StateError('Native viewport returned no status.');
    }
    return ViewportStatus._fromMap(result);
  }

  Future<void> setViewportStatusChangedListener(
      OnViewportStatusChangedListener? listener) async {
    final previousListener = _onViewportStatusChangedListener;
    _onViewportStatusChangedListener = listener;
    try {
      await _channel.invokeMethod('viewport#setStatusChangedListener',
          <String, Object>{'enabled': listener != null});
    } catch (_) {
      _onViewportStatusChangedListener = previousListener;
      rethrow;
    }
  }

  void dispose() async {
    try {
      await _channel.invokeMethod('platform#releaseMethodChannels');
    } catch (e) {
      print("Error releasing method channels: $e");
    }

    _onPuckPositionChangedListener = null;
    _onViewportStatusChangedListener = null;
    _channel.setMethodCallHandler(null);
  }

  Future<dynamic> createAnnotationManager(String type,
      {String? id, String? belowLayerId}) async {
    try {
      return await _channel
          .invokeMethod('annotation#create_manager', <String, dynamic>{
        'type': type,
        'id': id,
        'belowLayerId': belowLayerId,
      });
    } on PlatformException catch (e) {
      return new Future.error(e);
    }
  }

  Future<void> removeAnnotationManager(String id) {
    try {
      return _channel.invokeMethod(
          'annotation#remove_manager', <String, dynamic>{'id': id});
    } on PlatformException catch (e) {
      return new Future.error(e);
    }
  }

  Future<dynamic> addGestureListeners() async {
    try {
      return await _channel.invokeMethod('gesture#add_listeners');
    } on PlatformException catch (e) {
      return new Future.error(e);
    }
  }

  Future<dynamic> addInteractionsListeners(
      _Interaction interaction, String interactionID) async {
    var interactionPigeon = _InteractionPigeon(
        featuresetDescriptor:
            interaction.featuresetDescriptor?.encode() as List<Object?>?,
        stopPropagation: interaction.stopPropagation,
        interactionType: interaction.interactionType.name,
        identifier: interactionID,
        radius: interaction.radius,
        filter: interaction.filter);
    try {
      return await _channel
          .invokeMethod('interactions#add_interaction', <String, dynamic>{
        'interaction': interactionPigeon.encode(),
      });
    } on PlatformException catch (e) {
      return new Future.error(e);
    }
  }

  Future<dynamic> removeInteractionsListeners(String interactionID) async {
    try {
      return await _channel.invokeMethod('interactions#remove_interaction',
          <String, dynamic>{'identifier': interactionID});
    } on PlatformException catch (e) {
      return new Future.error(e);
    }
  }

  Future<dynamic> removeGestureListeners() async {
    try {
      return await _channel.invokeMethod('gesture#remove_listeners');
    } on PlatformException catch (e) {
      return new Future.error(e);
    }
  }

  Future<Uint8List> snapshot() async {
    try {
      final List<int> data = await _channel.invokeMethod('map#snapshot');
      return Uint8List.fromList(data);
    } on PlatformException catch (e) {
      return new Future.error(e);
    }
  }

  Future<OffscreenMapSnapshot> snapshotOffscreenRaw({
    required int width,
    required int height,
  }) async {
    final value = await _channel.invokeMapMethod<Object?, Object?>(
      'map#snapshotOffscreenRaw',
      <String, Object>{'width': width, 'height': height},
    );
    if (value == null) {
      throw StateError('Native offscreen snapshot returned no data.');
    }
    final bytes = value['bytes'];
    if (bytes is! Uint8List) {
      throw StateError('Native offscreen snapshot returned invalid pixels.');
    }
    final snapshotWidth = value['width'];
    final snapshotHeight = value['height'];
    if (snapshotWidth is! num || snapshotHeight is! num) {
      throw StateError(
          'Native offscreen snapshot returned invalid dimensions.');
    }
    final decodedWidth = snapshotWidth.toInt();
    final decodedHeight = snapshotHeight.toInt();
    if (decodedWidth <= 0 ||
        decodedHeight <= 0 ||
        bytes.lengthInBytes != decodedWidth * decodedHeight * 4) {
      throw StateError(
          'Native offscreen snapshot returned malformed RGBA data.');
    }
    return OffscreenMapSnapshot(
      rgbaBytes: bytes,
      width: decodedWidth,
      height: decodedHeight,
    );
  }
}

/// A registry to hold suffixes for Channels.
///
class _SuffixesRegistry {
  _SuffixesRegistry._instance();

  int _suffix = -1;
  final Set<int> suffixesInUse = {};
  final Set<int> suffixesAvailable = {};

  int getSuffix() {
    int suffix;

    if (suffixesAvailable.isEmpty) {
      _suffix++;
      suffix = _suffix;
    } else {
      suffix = suffixesAvailable.first;
      suffixesAvailable.remove(suffix);
    }
    suffixesInUse.add(suffix);

    return suffix;
  }

  void releaseSuffix(int suffix) {
    suffixesInUse.remove(suffix);
    suffixesAvailable.add(suffix);
  }
}
