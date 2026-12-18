
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';


/// Student image limits (shared by the phone app and the desktop app).
const kMaxImageWidth = 1080;
const kTargetImageBytes = 400 * 1024; // < 400 KB after compression

/// Canvas pictures stay PNG (sharp lines) up to this size, else JPEG.
const kTargetCircuitPngBytes = 600 * 1024;

/// Detects the real type from the first bytes.
/// Returns 'image/jpeg', 'image/png', 'image/webp',
/// 'application/pdf' or null.
String? sniffMime(Uint8List b) {
  // JPEG
  if (b.length >= 3 &&
      b[0] == 0xFF &&
      b[1] == 0xD8 &&
      b[2] == 0xFF) {
    return 'image/jpeg';
  }

  // PNG
  if (b.length >= 8 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47 &&
      b[4] == 0x0D &&
      b[5] == 0x0A &&
      b[6] == 0x1A &&
      b[7] == 0x0A) {
    return 'image/png';
  }

  // WebP
  if (b.length >= 12 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x45 &&
      b[10] == 0x42 &&
      b[11] == 0x50) {
    return 'image/webp';
  }

  // PDF
  if (b.length >= 4 &&
      b[0] == 0x25 &&
      b[1] == 0x50 &&
      b[2] == 0x44 &&
      b[3] == 0x46) {
    return 'application/pdf';
  }

  return null;
}

/// Detects animated WebP using its VP8X animation flag.
///
/// WebP extended header:
/// Byte 20, bit 1 (0x02) indicates animation.
///
/// This checks the actual file contents rather than the filename.
bool isAnimatedWebP(Uint8List b) {
  if (b.length < 21) return false;

  // Check RIFF signature.
  if (b[0] != 0x52 ||
      b[1] != 0x49 ||
      b[2] != 0x46 ||
      b[3] != 0x46) {
    return false;
  }

  // Check WEBP signature.
  if (b[8] != 0x57 ||
      b[9] != 0x45 ||
      b[10] != 0x42 ||
      b[11] != 0x50) {
    return false;
  }

  // Check VP8X extended WebP header.
  if (b[12] != 0x56 ||
      b[13] != 0x50 ||
      b[14] != 0x38 ||
      b[15] != 0x58) {
    return false;
  }

  // Animation flag.
  return (b[20] & 0x02) != 0;
}

class _CompressArgs {
  final Uint8List bytes;
  final int maxWidth;
  final int targetBytes;

  const _CompressArgs(
    this.bytes,
    this.maxWidth,
    this.targetBytes,
  );
}

/// Compresses normal images.
///
/// Animated WebP is returned unchanged to preserve:
/// - All animation frames.
/// - Frame durations.
/// - Animation sequence.
/// - Looping information.
///
/// Normal JPEG, PNG and static WebP images are resized
/// and converted to JPEG.
///
/// Runs image processing in a background isolate.
Future<Uint8List> compressImage(
  Uint8List input, {
  int maxWidth = kMaxImageWidth,
  int targetBytes = kTargetImageBytes,
}) async {
  final mime = sniffMime(input);

  if (mime == null || mime == 'application/pdf') {
    throw const FormatException(
      'Only JPEG, PNG or WebP images are allowed.',
    );
  }

  // CRITICAL:
  // Never decode and re-encode animated WebP as JPEG.
  // JPEG does not support animation.
  if (mime == 'image/webp' && isAnimatedWebP(input)) {
    return input;
  }

  return compute(
    _compress,
    _CompressArgs(input, maxWidth, targetBytes),
  );
}

/// Actual normal-image compression.
Uint8List _compress(_CompressArgs a) {
  final mime = sniffMime(a.bytes);

  if (mime == null || mime == 'application/pdf') {
    throw const FormatException(
      'Only JPEG, PNG or WebP images are allowed.',
    );
  }

  var image = img.decodeImage(a.bytes);

  if (image == null) {
    throw const FormatException(
      'Could not read this image.',
    );
  }

  image = img.bakeOrientation(image);

  // JPEG has no alpha channel.
  // Flatten transparent PNG/WebP onto white.
  if (image.hasAlpha) {
    final bg = img.Image(
      width: image.width,
      height: image.height,
    );

    img.fill(
      bg,
      color: img.ColorRgb8(255, 255, 255),
    );

    img.compositeImage(bg, image);
    image = bg;
  }

  var width = math.min(image.width, a.maxWidth);

  Uint8List out = Uint8List(0);

  for (var round = 0; round < 6; round++) {
    final resized = image.width > width
        ? img.copyResize(
            image,
            width: width,
            interpolation: img.Interpolation.average,
          )
        : image;

    for (final q in const [85, 75, 65, 55, 45, 35]) {
      out = Uint8List.fromList(
        img.encodeJpg(
          resized,
          quality: q,
        ),
      );

      if (out.length <= a.targetBytes) {
        return out;
      }
    }

    // Still too large: shrink and retry.
    width = math.max(
      320,
      (width * 0.8).round(),
    );
  }

  return out;
}

/// Compression for VoltSim circuit screenshots.
///
/// Keeps PNG when small enough because JPEG damages:
/// - Thin circuit wires.
/// - Component symbols.
/// - Small text.
/// - Flat colours.
///
/// Falls back to JPEG only when necessary.
Future<Uint8List> compressCircuitPicture(Uint8List png) {
  return compute(_compressCircuit, png);
}

Uint8List _compressCircuit(Uint8List input) {
  var image = img.decodeImage(input);

  if (image == null) {
    throw const FormatException(
      'Could not read this image.',
    );
  }

  if (image.width > kMaxImageWidth) {
    image = img.copyResize(
      image,
      width: kMaxImageWidth,
      interpolation: img.Interpolation.average,
    );
  }

  // The circuit canvas is opaque.
  // Drop alpha to reduce PNG size.
  final rgb = image.numChannels == 4
      ? image.convert(numChannels: 3)
      : image;

  final asPng = Uint8List.fromList(
    img.encodePng(
      rgb,
      level: 9,
    ),
  );

  if (asPng.length <= kTargetCircuitPngBytes) {
    return asPng;
  }

  // Try high-quality JPEG.
  for (final q in const [92, 88, 82, 75]) {
    final jpg = Uint8List.fromList(
      img.encodeJpg(
        rgb,
        quality: q,
      ),
    );

    if (jpg.length <= kTargetImageBytes) {
      return jpg;
    }
  }

  // Final fallback.
  return _compress(
    _CompressArgs(
      input,
      kMaxImageWidth,
      kTargetImageBytes,
    ),
  );
}

/// Asks the user to select one image from the gallery.
///
/// Returns null if the user cancels.
Future<Uint8List?> pickRawImage() async {
  final file = await ImagePicker().pickImage(
    source: ImageSource.gallery,
  );

  if (file == null) return null;

  return file.readAsBytes();
}

