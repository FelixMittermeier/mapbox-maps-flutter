part of 'package:mapbox_maps_flutter_mobile/mapbox_maps_flutter_mobile.dart';

class _NativeViewportManager implements ViewportManager {
  _NativeViewportManager(this._messenger, this._platform);

  final _ViewportMessenger _messenger;
  final _MapboxMapsPlatform _platform;

  @override
  Future<void> updateSettings(ViewportOptions options) {
    return _platform.updateViewportSettings(options);
  }

  @override
  Future<ViewportStatus> getStatus() {
    return _platform.getViewportStatus();
  }

  @override
  Future<void> setStatusChangedListener(
    OnViewportStatusChangedListener? listener,
  ) {
    return _platform.setViewportStatusChangedListener(listener);
  }

  /// Transitions the native viewport manager to [state].
  @override
  Future<bool> transitionTo(
    ViewportState state, {
    ViewportTransition? transition,
  }) {
    return _messenger.transition(state._toStorage(), transition?._toStorage());
  }
}
