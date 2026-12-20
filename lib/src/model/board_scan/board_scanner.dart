import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/board_scan/board_scan.dart';
import 'package:logging/logging.dart';

final _logger = Logger('BoardScanner');

/// fenshot's tile classifier (MIT), shipped with the app: 1.3 MB.
const _modelAsset = 'assets/fenshot/chess-tiles-v2.onnx';

/// A provider for a [BoardScanner].
///
/// The scanner keeps the model in memory once it has read a first board, until the provider is
/// disposed: watch it for as long as more pictures may come.
final boardScannerProvider = Provider.autoDispose<BoardScanner>((Ref ref) {
  final scanner = BoardScanner();
  ref.onDispose(() => unawaited(scanner.close()));
  return scanner;
}, name: 'BoardScannerProvider');

Future<T> _inIsolate<T>(T Function() work) => Isolate.run(work);

// Work sent to an isolate is made in functions of their own, so its closure holds only its data.
Future<Float32List> _tilesIn(GrayImage gray, BoardBox box) =>
    Isolate.run(() => extractTiles(gray, box));

Future<GrayImage> _grayIn(Uint8List rgba, int width, int height) =>
    Isolate.run(() => rgbaToGray(rgba, width, height));

/// Finds chessboards in screenshots and book pages, and reads their positions, with fenshot's
/// board finder ([recognizeGray]) and tile classifier. Made for flat, printed or on-screen boards;
/// camera photos are better read by [BoardReader].
class BoardScanner() {
  Future<OrtSession>? _session;
  bool _closed = false;

  Future<OrtSession> _loadSession() async {
    final stopwatch = Stopwatch()..start();
    final session = await OnnxRuntime().createSessionFromAsset(
      _modelAsset,
      options: OrtSessionOptions(intraOpNumThreads: math.min(2, Platform.numberOfProcessors)),
    );
    _logger.info('Loaded the board scan model in ${stopwatch.elapsedMilliseconds}ms');
    return session;
  }

  Future<OrtSession> _sessionOrLoad() async {
    if (_closed) throw StateError('The board scanner is closed.');
    // A load that failed is not kept, so that the next scan tries again.
    final pending = _session ??= _loadSession();
    try {
      return await pending;
    } catch (_) {
      if (identical(_session, pending)) _session = null;
      rethrow;
    }
  }

  /// Reads the board in [box] of [gray].
  Future<BoardRead> _classify(GrayImage gray, BoardBox box) async {
    final session = await _sessionOrLoad();
    final tiles = await _tilesIn(gray, box);
    final tensor = await OrtValue.fromList(tiles, const [64, kTileInputSize]);
    try {
      final outputs = await session.run({'tiles': tensor});
      try {
        final probs = await outputs['probs']?.asFlattenedList();
        if (probs == null || probs.length != 64 * kTileLabels.length) {
          throw Exception('Unexpected model output.');
        }
        return probsToPlacement(
          Float32List.fromList([for (final p in probs) (p as num).toDouble()]),
        );
      } finally {
        await Future.wait(outputs.values.map((value) => value.dispose()));
      }
    } finally {
      await tensor.dispose();
    }
  }

  /// The board in the picture [imageBytes] (a PNG or JPEG screenshot), null if there is none. Its
  /// box is in the pixels of the picture as scanned: at most [kMaxDetectSide] on its longer side.
  Future<({BoardScan scan, int width, int height})?> scanImage(Uint8List imageBytes) async {
    final gray = await _grayOf(imageBytes);
    final scan = await scanGray(gray);
    return scan == null ? null : (scan: scan, width: gray.width, height: gray.height);
  }

  /// The board in [gray], null if there is none.
  Future<BoardScan?> scanGray(GrayImage gray) =>
      recognizeGray(gray, (box) => _classify(gray, box), run: _inIsolate);

  /// Every board in [gray], a book page.
  Future<List<BoardScan>> scanPage(GrayImage gray) =>
      recognizeAllGray(gray, (box) => _classify(gray, box), run: _inIsolate);

  /// [imageBytes] decoded, scaled down to at most [kMaxDetectSide] on its longer side, in grey.
  Future<GrayImage> _grayOf(Uint8List imageBytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(imageBytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final scale = math.min(1.0, kMaxDetectSide / math.max(descriptor.width, descriptor.height));
    final codec = await descriptor.instantiateCodec(
      targetWidth: (descriptor.width * scale).round(),
      targetHeight: (descriptor.height * scale).round(),
    );
    final ByteData? rgba;
    final int width;
    final int height;
    try {
      final frame = await codec.getNextFrame();
      width = frame.image.width;
      height = frame.image.height;
      rgba = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      frame.image.dispose();
    } finally {
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
    }
    if (rgba == null) throw Exception('Could not decode the picture.');
    final pixels = rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes);
    return await _grayIn(pixels, width, height);
  }

  /// Releases the model. The scanner cannot be used afterwards.
  Future<void> close() async {
    _closed = true;
    final pending = _session;
    _session = null;
    if (pending == null) return;
    try {
      await (await pending).close();
    } catch (e, st) {
      _logger.warning('Could not release the board scan model:', e, st);
    }
  }
}
