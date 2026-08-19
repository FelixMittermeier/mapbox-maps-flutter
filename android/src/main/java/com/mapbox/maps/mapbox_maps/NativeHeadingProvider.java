package com.mapbox.maps.mapbox_maps;

import android.content.Context;

import com.mapbox.maps.plugin.locationcomponent.LocationCompassEngine;

/**
 * Exposes Mapbox's compass-only engine to the custom location provider.
 *
 * <p>The Maps SDK keeps this engine Kotlin-internal. This fork deliberately
 * targets its ABI-callable, mangled methods under the strict 11.28.3 dependency
 * pin. That preserves the SDK's orientation and sensor fallback behavior
 * without subscribing its default GPS provider.</p>
 */
final class NativeHeadingProvider {
  interface Listener {
    void onHeading(double heading);
  }

  private final LocationCompassEngine compassEngine;
  private LocationCompassEngine.CompassListener compassListener;
  private Double lastHeading;

  NativeHeadingProvider(Context context) {
    compassEngine = new LocationCompassEngine(context);
  }

  Double getLastHeading() {
    return lastHeading;
  }

  void start(Listener listener) {
    if (compassListener != null) {
      return;
    }
    compassListener = heading -> {
      double normalizedHeading = (heading % 360.0 + 360.0) % 360.0;
      lastHeading = normalizedHeading;
      listener.onHeading(normalizedHeading);
    };
    compassEngine.addCompassListener$plugin_locationcomponent_release(compassListener);
  }

  void stop() {
    if (compassListener == null) {
      return;
    }
    compassEngine.removeCompassListener$plugin_locationcomponent_release(compassListener);
    compassListener = null;
  }
}
