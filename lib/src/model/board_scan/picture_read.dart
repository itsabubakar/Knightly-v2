import 'dart:typed_data';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:lichess_mobile/src/model/board_editor/board_vision.dart';
import 'package:lichess_mobile/src/model/board_scan/board_scan.dart';
import 'package:lichess_mobile/src/model/board_scan/board_scanner.dart';
import 'package:logging/logging.dart';

final _logger = Logger('PictureRead');

/// The board read in a picture (a screenshot, a photo of a book or a board).
typedef PictureRead = ({
  /// The FEN piece placement, ranks 8 to 1, White at the bottom.
  String placement,

  /// The side at the bottom of the picture: the side to play, in a puzzle's screenshot.
  Side bottom,

  /// The squares the reader isn't sure of ("d7"), with how sure it is of each, from 0 to 1.
  IMap<String, double> unsure,

  /// Whether the board was read by the photo reader, which doesn't say how sure it is.
  bool byPhotoReader,
});

/// The read of a flat board (a screenshot, a printed diagram) by fenshot's reader, turned the
/// right way round.
PictureRead pictureReadOf(BoardRead read) {
  final (:placement, :orientation) = resolveOrientation(read.placement);
  final flipped = orientation == Side.black;
  return (
    placement: placement,
    bottom: orientation,
    unsure: {
      for (final (i, c) in read.confidences.indexed)
        if (c < kConfidenceFloor) _squareName(flipped ? 63 - i : i): c,
    }.lock,
    byPhotoReader: false,
  );
}

String _squareName(int square) => '${'abcdefgh'[square % 8]}${square ~/ 8 + 1}';

/// [read] turned round by hand: the reader took the side at the bottom for the wrong one.
PictureRead turnedRound(PictureRead read) => (
  placement: flipPlacement(read.placement),
  bottom: read.bottom.opposite,
  unsure: {for (final MapEntry(:key, :value) in read.unsure.entries) _turnedSquare(key): value}
      .lock,
  byPhotoReader: read.byPhotoReader,
);

String _turnedSquare(String name) =>
    '${'hgfedcba'['abcdefgh'.indexOf(name[0])]}${9 - int.parse(name.substring(1))}';

/// Where the board was found in a picture, in fractions of its width and height (0 to 1).
typedef PictureBox = ({double left, double top, double right, double bottom});

/// Reads the board in [picture]: first as a flat board with [scanner], then, if none is found,
/// with the [photoReader] (only given once its model is on the phone). Null when no board is found.
///
/// The [box] where the board was found comes with a flat board's read, not the photo reader's.
Future<({PictureRead read, PictureBox? box})?> readPicture(
  Uint8List picture, {
  required BoardScanner scanner,
  BoardReader? photoReader,
}) async {
  try {
    final found = await scanner.scanImage(picture);
    if (found != null && found.scan.plausible) {
      final (:scan, :width, :height) = found;
      return (
        read: pictureReadOf(scan.read),
        box: (
          left: scan.box.x0 / width,
          top: scan.box.y0 / height,
          right: scan.box.x1 / width,
          bottom: scan.box.y1 / height,
        ),
      );
    }
  } catch (e, st) {
    _logger.warning('Could not scan the picture for a board:', e, st);
  }
  if (photoReader == null) return null;
  try {
    final (:placement, :orientation) = resolveOrientation(await photoReader.readPlacement(picture));
    return (
      read: (
        placement: placement,
        bottom: orientation,
        unsure: const IMapConst<String, double>({}),
        byPhotoReader: true,
      ),
      box: null,
    );
  } catch (e, st) {
    _logger.warning('Could not read the board in the picture:', e, st);
    return null;
  }
}

/// What castling [placement] allows, from its kings and rooks: "both sides can", "White can",
/// "Black can" or "none".
String castlingLine(String placement) {
  final rights = inferCastling(placement);
  final white = rights.contains('K') || rights.contains('Q');
  final black = rights.contains('k') || rights.contains('q');
  return switch ((white, black)) {
    (true, true) => 'both sides can',
    (true, false) => 'White can',
    (false, true) => 'Black can',
    (false, false) => 'none',
  };
}
