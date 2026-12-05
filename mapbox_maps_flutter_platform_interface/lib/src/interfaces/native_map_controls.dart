import '../public/location_provider_update.dart';
import '../public/offscreen_map_snapshot.dart';
import '../public/viewport/viewport_state.dart';
import '../public/viewport/viewport_status.dart';
import '../public/viewport/viewport_transition.dart';

/// Controls the location provider and observes the rendered puck on a native map.
abstract interface class NativeLocationProvider {
  Future<void> useCustomLocationProvider();
  Future<void> updateCustomLocation(LocationProviderUpdate update);
  Future<void> restoreDefaultLocationProvider();
  Future<void> setPuckPositionChangedListener(
    OnPuckPositionChangedListener? listener,
  );
}

abstract interface class ViewportManager {
  Future<void> updateSettings(ViewportOptions options);
  Future<ViewportStatus> getStatus();
  Future<void> setStatusChangedListener(
    OnViewportStatusChangedListener? listener,
  );
  Future<bool> transitionTo(
    ViewportState state, {
    ViewportTransition? transition,
  });
}

abstract interface class NativeMapControls {
  ViewportManager get viewport;
  Future<OffscreenMapSnapshot> snapshotOffscreenRaw({
    required int width,
    required int height,
  });
}
