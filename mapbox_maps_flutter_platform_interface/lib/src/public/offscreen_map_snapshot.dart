import 'dart:typed_data';

/// A logical-resolution RGBA8888 frame rendered independently of the live
/// platform view.
class OffscreenMapSnapshot {
  const OffscreenMapSnapshot({
    required this.rgbaBytes,
    required this.width,
    required this.height,
  });

  final Uint8List rgbaBytes;
  final int width;
  final int height;
}
