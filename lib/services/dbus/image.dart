import 'dart:typed_data';

import 'package:dbus/dbus.dart';
import 'package:flutter/widgets.dart' show IconData;

sealed class DBusImage {
  const DBusImage();
}

class PngDBusImage extends DBusImage {
  final Uint8List bytes;

  const PngDBusImage(this.bytes);
}

/// Pixels sent over D-Bus, converted to tightly packed RGBA8888
/// (`rowStride == width * 4`). Build it only with [rawImageFromNotification]
/// or [rawImageFromArgb32], which check the sender's numbers first.
class RawDBusImage extends DBusImage {
  final int width;
  final int height;
  final int rowStride;
  final bool hasAlpha;
  final Uint8List bytes;

  const RawDBusImage({
    required this.width,
    required this.height,
    required this.rowStride,
    required this.hasAlpha,
    required this.bytes,
  });
}

/// Largest width or height accepted from another process. Notification
/// and tray images are shown at most a few hundred pixels wide; this bounds
/// the memory a client can make the shell allocate (4 MiB per image).
const int maxRawImageSide = 1024;

bool _validSize(int width, int height) =>
    width > 0 && height > 0 && width <= maxRawImageSide && height <= maxRawImageSide;

/// A notification's `image-data` hint (`(iiibiiay)`: width, height, row
/// stride, has alpha, bits per sample, channels, data), as RGBA8888.
/// Returns null when the numbers are inconsistent with each other or with
/// the data, instead of reading past it or allocating what a client asks.
RawDBusImage? rawImageFromNotification({
  required int width,
  required int height,
  required int rowStride,
  required bool hasAlpha,
  required int bitsPerSample,
  required int channels,
  required List<int> data,
}) {
  if (!_validSize(width, height) || bitsPerSample != 8) return null;
  if (channels != (hasAlpha ? 4 : 3)) return null;
  final int rowBytes = width * channels;
  if (rowStride < rowBytes || rowStride > rowBytes + 64) return null;
  if (data.length < rowStride * (height - 1) + rowBytes) return null;

  final Uint8List out = Uint8List(width * height * 4);
  int o = 0;
  for (int y = 0; y < height; y++) {
    int i = y * rowStride;
    for (int x = 0; x < width; x++) {
      out[o++] = data[i++];
      out[o++] = data[i++];
      out[o++] = data[i++];
      out[o++] = hasAlpha ? data[i++] : 255;
    }
  }
  return RawDBusImage(width: width, height: height, rowStride: width * 4, hasAlpha: true, bytes: out);
}

/// A StatusNotifierItem pixmap struct, or null unless it is `(iiay)` with
/// consistent numbers.
RawDBusImage? parseTrayPixmap(DBusStruct pixmap) {
  if (pixmap.signature != DBusSignature('(iiay)')) return null;
  return rawImageFromArgb32(
    width: pixmap.children[0].asInt32(),
    height: pixmap.children[1].asInt32(),
    data: pixmap.children[2].asByteArray().toList(),
  );
}

/// A StatusNotifierItem pixmap (`(iiay)`: width, height, ARGB32 in network
/// byte order), as RGBA8888. Returns null when it is inconsistent.
RawDBusImage? rawImageFromArgb32({required int width, required int height, required List<int> data}) {
  if (!_validSize(width, height) || data.length < width * height * 4) return null;
  final Uint8List out = Uint8List(width * height * 4);
  for (int p = 0; p < width * height * 4; p += 4) {
    out[p] = data[p + 1];
    out[p + 1] = data[p + 2];
    out[p + 2] = data[p + 3];
    out[p + 3] = data[p];
  }
  return RawDBusImage(width: width, height: height, rowStride: width * 4, hasAlpha: true, bytes: out);
}

class RawDBusImageCollection extends DBusImage {
  final Map<int, RawDBusImage> pixmaps;

  const RawDBusImageCollection(this.pixmaps);
}

class NameDBusImage extends DBusImage {
  final String name;

  const NameDBusImage(this.name);
}

class IconDataDBusImage extends DBusImage {
  final IconData data;

  const IconDataDBusImage(this.data);
}
