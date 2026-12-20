// A Dart port of fenshot's board recognition (https://github.com/scoriiu/fenshot, MIT, Copyright (c)
// 2026 Danubian Research AG), itself a port of Elucidation/tensorflow_chessbot (MIT). It finds a
// chessboard in a screenshot or a book page and reads its position with a small tile classifier.
//
// Kept faithful to fenshot (packages/fenshot/src at 9e531ae0), so its tests and fixes carry over:
// detect.ts (finding the board), tiles.ts (the classifier's input), fen.ts (its output), queens.ts
// and recognize.ts (choosing between candidate boxes). Pure Dart, so it runs in an isolate.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:dartchess/dartchess.dart' show Side;

/// A grey picture: its pixels row by row, 0 to 255.
typedef GrayImage = ({Float32List data, int width, int height});

/// A board's box in a picture, in pixels.
typedef BoardBox = ({double x0, double y0, double x1, double y1});

/// What the classifier makes of a board: the FEN piece placement, ranks 8 to 1, always read with
/// White at the bottom.
typedef BoardRead = ({
  String placement,

  /// How sure the classifier is of each square, a1 to h8 rank by rank.
  List<double> confidences,
  double minConfidence,
  double meanConfidence,

  /// The classifier's 13 likelihoods for each of the 64 squares (a1 to h8, in the order of
  /// [kTileLabels]).
  Float32List? probs,

  /// The square (a1 = 0) of a queen turned to the other colour by rule, if one was.
  int? queenTurned,
});

/// A board found in a picture and read.
typedef BoardScan = ({
  BoardRead read,
  BoardBox box,

  /// Whether the read can be trusted: every square read surely, and no other box read nearly as
  /// surely as another position.
  bool reliable,

  /// Whether the read has one king of each colour, as every position does.
  bool plausible,
});

/// Reads the board in a box of a picture, with the tile classifier.
typedef TileClassifier = Future<BoardRead> Function(BoardBox box);

/// Runs some work, in an isolate in the app (finding a board is a lot of arithmetic).
typedef ScanRunner = Future<T> Function<T>(T Function() work);

Future<T> _runHere<T>(T Function() work) async => work();

/// The classifier's classes: an empty square, then the pieces.
const kTileLabels = '1KQRBNPkqrbnp';

/// Below this, a square isn't read surely enough for the board to be trusted.
const kConfidenceFloor = 0.7;

/// The side of the pictures the board is searched in: larger ones are scaled down first.
const kMaxDetectSide = 1600;

/// The classifier's input: 64 squares of 32 by 32 pixels.
const kTileSide = 32;
const kTileInputSize = kTileSide * kTileSide;
const _boardSide = 256;

// JavaScript's Math.round: halves round up, also below 0.
int _round(num x) => (x + 0.5).floor();

double _max(List<double> list, int from, int to) {
  var m = double.negativeInfinity;
  for (var i = from; i < to; i++) {
    if (list[i] > m) m = list[i];
  }
  return m;
}

double _median(List<num> list) {
  final s = [for (final v in list) v.toDouble()]..sort();
  final mid = s.length ~/ 2;
  return s.length.isOdd ? s[mid] : (s[mid - 1] + s[mid]) / 2;
}

// ---------------------------------------------------------------------------------------------
// tiles.ts

/// [rgba] pixels in grey (ITU-R 601 luma).
GrayImage rgbaToGray(Uint8List rgba, int width, int height) {
  final data = Float32List(width * height);
  for (var i = 0; i < width * height; i++) {
    final off = i * 4;
    data[i] = 0.299 * rgba[off] + 0.587 * rgba[off + 1] + 0.114 * rgba[off + 2];
  }
  return (data: data, width: width, height: height);
}

/// [bgra] pixels (as PDFium renders them) in grey (ITU-R 601 luma).
GrayImage bgraToGray(Uint8List bgra, int width, int height) {
  final data = Float32List(width * height);
  for (var i = 0; i < width * height; i++) {
    final off = i * 4;
    data[i] = 0.299 * bgra[off + 2] + 0.587 * bgra[off + 1] + 0.114 * bgra[off];
  }
  return (data: data, width: width, height: height);
}

double _sampleClamped(GrayImage img, int x, int y) {
  final cx = math.min(img.width - 1, math.max(0, x));
  final cy = math.min(img.height - 1, math.max(0, y));
  return img.data[cy * img.width + cx];
}

/// The board in [box] of [img], resized to 256 by 256 (bilinear), from 0 to 1.
Float32List extractBoardImage(GrayImage img, BoardBox box) {
  final cw = box.x1 - box.x0;
  final ch = box.y1 - box.y0;
  final out = Float32List(_boardSide * _boardSide);
  for (var ty = 0; ty < _boardSide; ty++) {
    final sy = box.y0 + ((ty + 0.5) * ch) / _boardSide - 0.5;
    final fy = sy.floor();
    final wy = sy - fy;
    for (var tx = 0; tx < _boardSide; tx++) {
      final sx = box.x0 + ((tx + 0.5) * cw) / _boardSide - 0.5;
      final fx = sx.floor();
      final wx = sx - fx;
      final v =
          _sampleClamped(img, fx, fy) * (1 - wx) * (1 - wy) +
          _sampleClamped(img, fx + 1, fy) * wx * (1 - wy) +
          _sampleClamped(img, fx, fy + 1) * (1 - wx) * wy +
          _sampleClamped(img, fx + 1, fy + 1) * wx * wy;
      out[ty * _boardSide + tx] = v / 255;
    }
  }
  return out;
}

/// The 256 by 256 [board] cut into the classifier's input: 64 squares, a1 first, 32 by 32 each.
Float32List boardToTiles(Float32List board) {
  final out = Float32List(64 * kTileInputSize);
  for (var rank = 0; rank < 8; rank++) {
    for (var file = 0; file < 8; file++) {
      final tile = rank * 8 + file;
      final srcY0 = (7 - rank) * kTileSide;
      final srcX0 = file * kTileSide;
      for (var y = 0; y < kTileSide; y++) {
        final srcRow = (srcY0 + y) * _boardSide + srcX0;
        final dstRow = tile * kTileInputSize + y * kTileSide;
        for (var x = 0; x < kTileSide; x++) {
          out[dstRow + x] = board[srcRow + x];
        }
      }
    }
  }
  return out;
}

/// The classifier's input for the board in [box] of [img].
Float32List extractTiles(GrayImage img, BoardBox box) => boardToTiles(extractBoardImage(img, box));

// ---------------------------------------------------------------------------------------------
// fen.ts

String _compressEmpty(String placement) =>
    placement.replaceAllMapped(RegExp('1{2,}'), (m) => '${m.group(0)!.length}');

/// The classifier's output, 13 likelihoods for each square from a1, as a read.
BoardRead probsToPlacement(Float32List probs) {
  final names = <String>[];
  final confidences = <double>[];
  for (var i = 0; i < 64; i++) {
    var best = -1.0;
    var bestIdx = 0;
    for (var c = 0; c < 13; c++) {
      final p = probs[i * 13 + c];
      if (p > best) {
        best = p;
        bestIdx = c;
      }
    }
    names.add(kTileLabels[bestIdx]);
    confidences.add(best);
  }
  final ranks = [for (var r = 7; r >= 0; r--) names.sublist(r * 8, r * 8 + 8).join()];
  return (
    placement: _compressEmpty(ranks.join('/')),
    confidences: confidences,
    minConfidence: confidences.reduce(math.min),
    meanConfidence: confidences.sum / confidences.length,
    probs: probs,
    queenTurned: null,
  );
}

/// A placement from the classes (indices in [kTileLabels]) of the 64 squares, a1 first.
String placementOfTiles(List<int> tiles) => _compressEmpty(
  [for (var r = 7; r >= 0; r--) tiles.sublist(r * 8, r * 8 + 8).map((c) => kTileLabels[c]).join()]
      .join('/'),
);

/// [placement] turned round (a board pictured with Black at the bottom).
String flipPlacement(String placement) =>
    placement.split('/').reversed.map((rank) => rank.split('').reversed.join()).join('/');

/// The average rank of each colour's pawns in [placement], null for a colour with none.
({double? white, double? black}) _meanPawnRanks(String placement) {
  final white = <int>[];
  final black = <int>[];
  for (final (i, row) in placement.split('/').indexed) {
    final rank = 8 - i;
    for (final ch in row.split('')) {
      if (ch == 'P') white.add(rank);
      if (ch == 'p') black.add(rank);
    }
  }
  double? mean(List<int> xs) => xs.isEmpty ? null : xs.sum / xs.length;
  return (white: mean(white), black: mean(black));
}

/// [placement] the right way round, and whether it was pictured from Black's side: White's pawns
/// stand lower than Black's in any natural position. Without pawns of both colours it's left as
/// read, from White's side.
({String placement, Side orientation}) resolveOrientation(String placement) {
  double? naturalness(String p) {
    final (:white, :black) = _meanPawnRanks(p);
    if (white == null || black == null) return null;
    return black - white;
  }

  final asRead = naturalness(placement);
  final rotated = flipPlacement(placement);
  final asRotated = naturalness(rotated);
  if (asRead != null && asRotated != null && asRotated > asRead) {
    return (placement: rotated, orientation: Side.black);
  }
  return (placement: placement, orientation: Side.white);
}

// ---------------------------------------------------------------------------------------------
// queens.ts

final _whiteQueen = kTileLabels.indexOf('Q');
final _blackQueen = kTileLabels.indexOf('q');
const _queenSeen = 0.1;
const _queenGlimpsed = 0.03;
const _queenClearer = 3;

/// A queen read in the wrong colour: two queens of one colour and none of the other, when the
/// classifier saw the other colour on one of them. Its square and its class, null when none.
({int at, int to})? queenToTurn(List<int> tiles, Float32List probs) {
  for (final (mine, other) in [(_whiteQueen, _blackQueen), (_blackQueen, _whiteQueen)]) {
    final on = [
      for (var i = 0; i < 64; i++)
        if (tiles[i] == mine) i,
    ];
    if (on.length != 2 || tiles.contains(other)) continue;
    double seen(int i) => probs[i * 13 + other];
    final (turn, stay) = seen(on[0]) > seen(on[1]) ? (on[0], on[1]) : (on[1], on[0]);
    if (seen(turn) >= _queenSeen ||
        (seen(turn) >= _queenGlimpsed && seen(turn) >= seen(stay) * _queenClearer)) {
      return (at: turn, to: other);
    }
  }
  return null;
}

/// [read] with a queen of the wrong colour turned ([queenToTurn]).
BoardRead withQueenTurned(BoardRead read) {
  final probs = read.probs;
  if (probs == null || read.queenTurned != null) return read;
  final tiles = <int>[];
  for (var i = 0; i < 64; i++) {
    var top = 0;
    for (var c = 1; c < 13; c++) {
      if (probs[i * 13 + c] > probs[i * 13 + top]) top = c;
    }
    tiles.add(top);
  }
  if (placementOfTiles(tiles) != read.placement) return read;
  final turned = queenToTurn(tiles, probs);
  if (turned == null) return read;
  tiles[turned.at] = turned.to;
  final confidences = [...read.confidences];
  confidences[turned.at] =
      probs[turned.at * 13 + _whiteQueen] + probs[turned.at * 13 + _blackQueen];
  return (
    placement: placementOfTiles(tiles),
    confidences: confidences,
    minConfidence: confidences.reduce(math.min),
    meanConfidence: confidences.sum / confidences.length,
    probs: probs,
    queenTurned: turned.at,
  );
}

// ---------------------------------------------------------------------------------------------
// compose.ts

String _expandRank(String rank) =>
    rank.replaceAllMapped(RegExp(r'\d'), (m) => '.' * int.parse(m.group(0)!));

/// The castling rights of [placement], from the kings and rooks on their squares.
String inferCastling(String placement) {
  final rows = placement.split('/');
  if (rows.length != 8) return '-';
  final white = _expandRank(rows[7]);
  final black = _expandRank(rows[0]);
  var rights = '';
  if (white.length == 8 && white[4] == 'K') {
    if (white[7] == 'R') rights += 'K';
    if (white[0] == 'R') rights += 'Q';
  }
  if (black.length == 8 && black[4] == 'k') {
    if (black[7] == 'r') rights += 'k';
    if (black[0] == 'r') rights += 'q';
  }
  return rights.isEmpty ? '-' : rights;
}

/// A full FEN for [placement] with [turn] ("w" or "b") to play.
String placementToFen(String placement, String turn) =>
    '$placement $turn ${inferCastling(placement)} - 0 1';

// ---------------------------------------------------------------------------------------------
// detect.ts

const _peakKeepRatio = 0.2;
const _minSeqLen = 7;
const _errPx = 5;

Float32List _gradientRows(GrayImage img) {
  final (:data, :width, :height) = img;
  final out = Float32List(width * height);
  for (var x = 0; x < width; x++) {
    out[x] = data[width + x] - data[x];
    final last = (height - 1) * width;
    out[last + x] = data[last + x] - data[last - width + x];
  }
  for (var y = 1; y < height - 1; y++) {
    for (var x = 0; x < width; x++) {
      out[y * width + x] = (data[(y + 1) * width + x] - data[(y - 1) * width + x]) / 2;
    }
  }
  return out;
}

Float32List _gradientCols(GrayImage img) {
  final (:data, :width, :height) = img;
  final out = Float32List(width * height);
  for (var y = 0; y < height; y++) {
    final row = y * width;
    out[row] = data[row + 1] - data[row];
    out[row + width - 1] = data[row + width - 1] - data[row + width - 2];
    for (var x = 1; x < width - 1; x++) {
      out[row + x] = (data[row + x + 1] - data[row + x - 1]) / 2;
    }
  }
  return out;
}

Float64List _houghResponse(Float32List grad, int width, int height, {required bool rows}) {
  final n = rows ? height : width;
  final pos = Float64List(n);
  final neg = Float64List(n);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final g = grad[y * width + x];
      final i = rows ? y : x;
      if (g > 0) {
        pos[i] += g;
      } else {
        neg[i] -= g;
      }
    }
  }
  return Float64List.fromList([for (var i = 0; i < n; i++) pos[i] * neg[i]]);
}

Float64List _nonmaxSuppress(Float64List arr, [int winsize = 5]) {
  final out = Float64List.fromList(arr);
  final n = arr.length;
  for (var i = 0; i < n; i++) {
    final left = i == 0 ? 0.0 : _max(arr, math.max(0, i - winsize), i);
    final right = i >= n - 2 ? 0.0 : _max(arr, i + 1, math.min(n - 1, i + winsize));
    if (arr[i] < left || arr[i] <= right) out[i] = 0;
  }
  return out;
}

List<List<int>> _getAllSequences(List<int> seq) {
  if (seq.length < _minSeqLen) return [];
  final seqs = <List<int>>[];
  for (var i = 0; i < seq.length - 1; i++) {
    for (var j = i + 1; j < seq.length; j++) {
      var duplicate = false;
      for (final prev in seqs) {
        for (var k = 0; k < prev.length - 1; k++) {
          if (seq[i] == prev[k] && seq[j] == prev[k + 1]) duplicate = true;
        }
      }
      if (duplicate) continue;
      final d = seq[j] - seq[i];
      if (d < _errPx) continue;
      final s = [seq[i], seq[j]];
      var n = s.last + d;
      for (;;) {
        var bestIdx = 0;
        var bestDist = double.infinity;
        for (var k = 0; k < seq.length; k++) {
          final dist = (seq[k] - n).abs();
          if (dist < bestDist) {
            bestDist = dist.toDouble();
            bestIdx = k;
          }
        }
        if (bestDist >= _errPx) break;
        n = seq[bestIdx];
        s.add(n);
        n = s.last + d;
      }
      if (s.length >= _minSeqLen) seqs.add(s);
    }
  }
  return seqs;
}

({List<int> seq, List<double> vals}) _trimSequence(List<int> seq, List<double> vals) {
  var s = seq;
  var v = vals;
  if (s.length > 9) {
    while (s.length > 7) {
      if (v.first > v.last) {
        s = s.sublist(0, s.length - 1);
        v = v.sublist(0, v.length - 1);
      } else {
        s = s.sublist(1);
        v = v.sublist(1);
      }
    }
  }
  return (seq: s, vals: v);
}

double _checkerboardScore(GrayImage img, double x0, double y0, double x1, double y1) {
  final w = x1 - x0;
  final h = y1 - y0;
  if (w <= 0 || h <= 0) return 0;
  var score = 0.0;
  for (var ty = 0; ty < 64; ty++) {
    final sy = (y0 + ((ty * h) / 64).floor()).floor();
    for (var tx = 0; tx < 64; tx++) {
      final sx = (x0 + ((tx * w) / 64).floor()).floor();
      var px = 0.0;
      if (sx >= 0 && sx < img.width && sy >= 0 && sy < img.height) {
        px = img.data[sy * img.width + sx];
      }
      final parity = ((tx ~/ 8) + (ty ~/ 8)).isEven ? 1 : -1;
      score += (parity * px) / 64;
    }
  }
  return score;
}

const _maxCandidateSeqs = 5;

typedef _CandidateSequence = ({List<int> trimmed, List<int> full});

List<_CandidateSequence> _rankedPeakSequences(Float64List hough) {
  final suppressed = _nonmaxSuppress(hough);
  final peak = _max(suppressed, 0, suppressed.length);
  if (peak <= 0) return [];
  final positions = <int>[];
  final values = <double>[];
  for (var i = 0; i < suppressed.length; i++) {
    final v = suppressed[i] / peak;
    if (v >= _peakKeepRatio) {
      positions.add(i);
      values.add(v);
    }
  }
  final seqs = _getAllSequences(positions);
  if (seqs.isEmpty) return [];
  final valueAt = {for (final (i, p) in positions.indexed) p: values[i]};
  final scored = [
    for (final seq in seqs)
      () {
        final vals = [for (final p in seq) valueAt[p] ?? 0.0];
        final trimmed = _trimSequence(seq, vals);
        return (
          candidate: (trimmed: trimmed.seq, full: seq),
          score: trimmed.vals.sum / trimmed.vals.length,
        );
      }(),
  ];
  // Stable, as JavaScript's sort.
  mergeSort(scored, compare: (a, b) => b.score.compareTo(a.score));
  final unique = <_CandidateSequence>[];
  for (final (:candidate, score: _) in scored) {
    if (!unique.any((u) => const ListEquality<int>().equals(u.full, candidate.full))) {
      unique.add(candidate);
    }
    if (unique.length >= _maxCandidateSeqs) break;
  }
  return unique;
}

/// [box] moved a few pixels to where it best matches a checkerboard: the peak search can be off by
/// a fraction of a square on boards full of edges (hatched book diagrams).
BoardBox snapCorners(GrayImage img, BoardBox box) {
  final tile = (box.x1 - box.x0) / 8;
  final radius = math.max(2, _round(tile / 3));
  var bestDx = 0;
  var bestDy = 0;
  var bestScore = double.negativeInfinity;
  void evalAt(int dx, int dy) {
    final score = _checkerboardScore(img, box.x0 + dx, box.y0 + dy, box.x1 + dx, box.y1 + dy);
    if (score > bestScore) {
      bestScore = score;
      bestDx = dx;
      bestDy = dy;
    }
  }

  for (var dy = -radius; dy <= radius; dy += 2) {
    for (var dx = -radius; dx <= radius; dx += 2) {
      evalAt(dx, dy);
    }
  }
  final cx = bestDx;
  final cy = bestDy;
  for (var dy = cy - 2; dy <= cy + 2; dy++) {
    for (var dx = cx - 2; dx <= cx + 2; dx++) {
      evalAt(dx, dy);
    }
  }
  return (x0: box.x0 + bestDx, y0: box.y0 + bestDy, x1: box.x1 + bestDx, y1: box.y1 + bestDy);
}

({BoardBox box, double score})? _reconstructSquareBoard(
  GrayImage img,
  List<int> good, {
  required bool alongX,
}) {
  final tile = _median([for (var i = 1; i < good.length; i++) good[i] - good[i - 1]]);
  if (!(tile > 0)) return null;
  final gA = good.first;
  final gB = good.last;
  if (gB - gA <= 0) return null;
  final pad = _round(tile);
  final extents = <(int, int)>[(gA, gB)];
  for (var k = 0; k + 7 <= good.length; k++) {
    final e = (good[k] - pad, good[k + 6] + pad);
    if (!extents.any((x) => (x.$1 - e.$1).abs() <= 2 && (x.$2 - e.$2).abs() <= 2)) {
      extents.add(e);
    }
  }
  final limit = alongX ? img.height : img.width;
  BoardBox? best;
  var bestScore = double.negativeInfinity;
  for (final (eA, eB) in extents) {
    final span = eB - eA;
    final step = math.max(2, _round(tile / 8));
    for (var start = -span; start <= limit; start += step) {
      final wA = start.toDouble();
      final wB = (start + span).toDouble();
      final BoardBox box = alongX
          ? (x0: eA.toDouble(), y0: wA, x1: eB.toDouble(), y1: wB)
          : (x0: wA, y0: eA.toDouble(), x1: wB, y1: eB.toDouble());
      final score = _checkerboardScore(img, box.x0, box.y0, box.x1, box.y1);
      if (score > bestScore) {
        bestScore = score;
        best = box;
      }
    }
  }
  return best == null ? null : (box: best, score: bestScore);
}

BoardBox? _reconstructFromCandidates(
  GrayImage img,
  List<_CandidateSequence> candidates, {
  required bool alongX,
}) {
  BoardBox? best;
  var bestScore = double.negativeInfinity;
  for (final (:full, trimmed: _) in candidates) {
    final r = _reconstructSquareBoard(img, full, alongX: alongX);
    if (r != null && r.score > bestScore) {
      bestScore = r.score;
      best = r.box;
    }
  }
  return best;
}

BoardBox _repairParity(GrayImage img, BoardBox box) {
  final score = _checkerboardScore(img, box.x0, box.y0, box.x1, box.y1);
  if (score >= 0) return box;
  final tile = _round((box.x1 - box.x0) / 8);
  var best = box;
  var bestScore = score;
  for (final (sx, sy) in [(tile, 0), (-tile, 0), (0, tile), (0, -tile)]) {
    final BoardBox c = (x0: box.x0 + sx, y0: box.y0 + sy, x1: box.x1 + sx, y1: box.y1 + sy);
    final s = _checkerboardScore(img, c.x0, c.y0, c.x1, c.y1);
    if (s > bestScore) {
      bestScore = s;
      best = c;
    }
  }
  return best;
}

GrayImage _boxBlur(GrayImage img, int radius) {
  final (width: w, height: h, :data) = img;
  final span = 2 * radius + 1;
  final tmp = Float32List(w * h);
  final out = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    var acc = 0.0;
    for (var x = -radius; x <= radius; x++) {
      acc += data[row + math.min(w - 1, math.max(0, x))];
    }
    for (var x = 0; x < w; x++) {
      tmp[row + x] = acc / span;
      acc += data[row + math.min(w - 1, x + radius + 1)] - data[row + math.max(0, x - radius)];
    }
  }
  for (var x = 0; x < w; x++) {
    var acc = 0.0;
    for (var y = -radius; y <= radius; y++) {
      acc += tmp[math.min(h - 1, math.max(0, y)) * w + x];
    }
    for (var y = 0; y < h; y++) {
      out[y * w + x] = acc / span;
      acc += tmp[math.min(h - 1, y + radius + 1) * w + x] - tmp[math.max(0, y - radius) * w + x];
    }
  }
  return (data: out, width: w, height: h);
}

const _backgroundSamples = [(0.16, 0.16), (0.84, 0.16), (0.16, 0.84), (0.84, 0.84)];

double? _tileBackground(GrayImage img, double x, double y, double tw, double th, int patch) {
  final vals = <double>[];
  for (final (fx, fy) in _backgroundSamples) {
    final cx = _round(x + fx * tw);
    final cy = _round(y + fy * th);
    var sum = 0.0;
    var n = 0;
    for (var py = math.max(0, cy - patch); py <= math.min(img.height - 1, cy + patch); py++) {
      for (var px = math.max(0, cx - patch); px <= math.min(img.width - 1, cx + patch); px++) {
        sum += img.data[py * img.width + px];
        n++;
      }
    }
    if (n > 0) vals.add(sum / n);
  }
  return vals.length < 2 ? null : _median(vals);
}

/// How much [box] looks like a chessboard, whatever stands on it, from -1 to 1: how its squares'
/// backgrounds follow a chessboard's colouring.
double boardness(GrayImage img, BoardBox box) {
  final tw = (box.x1 - box.x0) / 8;
  final th = (box.y1 - box.y0) / 8;
  if (tw < 6 || th < 6) return -1;
  final patch = math.max(1, _round(tw / 10));
  final backgrounds = <double>[];
  final colours = <double>[];
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < 8; c++) {
      final bg = _tileBackground(img, box.x0 + c * tw, box.y0 + r * th, tw, th, patch);
      if (bg == null) continue;
      backgrounds.add(bg);
      colours.add((r + c).isEven ? 1 : -1);
    }
  }
  if (backgrounds.length < 48) return -1;
  final meanBg = backgrounds.sum / backgrounds.length;
  final meanCol = colours.sum / colours.length;
  var cov = 0.0;
  var varBg = 0.0;
  var varCol = 0.0;
  for (var i = 0; i < backgrounds.length; i++) {
    cov += (backgrounds[i] - meanBg) * (colours[i] - meanCol);
    varBg += math.pow(backgrounds[i] - meanBg, 2);
    varCol += math.pow(colours[i] - meanCol, 2);
  }
  return varBg > 0 && varCol > 0 ? cov / math.sqrt(varBg * varCol) : 0;
}

const _blurRadii = [1, 2, 3, 4];
const _halfResAbove = 1000;
const _halfResBlurRadii = [0, 1, 2];
const _maxAspectError = 0.08;
const _minBoardness = 0.5;

bool _sameBox(BoardBox a, BoardBox b) =>
    (a.x0 - b.x0).abs() <= 1 &&
    (a.y0 - b.y0).abs() <= 1 &&
    (a.x1 - b.x1).abs() <= 1 &&
    (a.y1 - b.y1).abs() <= 1;

GrayImage _halve(GrayImage img) {
  final w = img.width >> 1;
  final h = img.height >> 1;
  final out = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    final top = 2 * y * img.width;
    final bottom = top + img.width;
    for (var x = 0; x < w; x++) {
      out[y * w + x] =
          (img.data[top + 2 * x] +
              img.data[top + 2 * x + 1] +
              img.data[bottom + 2 * x] +
              img.data[bottom + 2 * x + 1]) /
          4;
    }
  }
  return (data: out, width: w, height: h);
}

/// The second look: boards found on blurred copies of [img], where the hatching of printed dark
/// squares melts to grey and the grid shows again. Square boxes that look like a board, not in
/// [known].
List<BoardBox> findBlurredBoardCandidates(GrayImage img, [List<BoardBox> known = const []]) {
  final found = <BoardBox>[];
  void consider(BoardBox box) {
    final w = box.x1 - box.x0;
    final h = box.y1 - box.y0;
    if (w <= 0 || (w - h).abs() / w > _maxAspectError) return;
    if (known.any((k) => _sameBox(k, box)) || found.any((f) => _sameBox(f, box))) return;
    if (boardness(img, box) < _minBoardness) return;
    found.add(box);
  }

  final half = math.max(img.width, img.height) > _halfResAbove;
  final base = half ? _halve(img) : img;
  final scale = half ? 2 : 1;
  BoardBox up(BoardBox b) =>
      (x0: b.x0 * scale, y0: b.y0 * scale, x1: b.x1 * scale, y1: b.y1 * scale);
  for (final radius in half ? _halfResBlurRadii : _blurRadii) {
    final blurred = radius > 0 ? _boxBlur(base, radius) : base;
    final box = findChessboardCorners(blurred);
    if (box == null) continue;
    consider(up(box));
    consider(up(snapCorners(blurred, box)));
  }
  return found;
}

/// The box of the chessboard in [img], from the evenly spaced lines of its grid; null when there
/// is none.
BoardBox? findChessboardCorners(GrayImage img) {
  final houghRows = _houghResponse(_gradientRows(img), img.width, img.height, rows: true);
  final houghCols = _houghResponse(_gradientCols(img), img.width, img.height, rows: false);
  final candidatesY = _rankedPeakSequences(houghRows);
  final candidatesX = _rankedPeakSequences(houghCols);
  final linesY = candidatesY.firstOrNull?.trimmed;
  final linesX = candidatesX.firstOrNull?.trimmed;

  if (linesX != null && linesY == null) {
    final r = _reconstructFromCandidates(img, candidatesX, alongX: true);
    return r == null ? null : _repairParity(img, r);
  }
  if (linesY != null && linesX == null) {
    final r = _reconstructFromCandidates(img, candidatesY, alongX: false);
    return r == null ? null : _repairParity(img, r);
  }
  if (linesX == null || linesY == null) return null;

  final dx = _median([for (var i = 1; i < linesX.length; i++) linesX[i] - linesX[i - 1]]);
  final dy = _median([for (var i = 1; i < linesY.length; i++) linesY[i] - linesY[i - 1]]);
  final subX = [for (var k = 0; k + 7 <= linesX.length; k++) linesX.sublist(k, k + 7)];
  final subY = [for (var k = 0; k + 7 <= linesY.length; k++) linesY.sublist(k, k + 7)];

  BoardBox? best;
  var bestScore = double.negativeInfinity;
  for (final sx in subX) {
    for (final sy in subY) {
      final x0 = _round(sx[0] - dx).toDouble();
      final x1 = _round(sx[6] + dx).toDouble();
      final y0 = _round(sy[0] - dy).toDouble();
      final y1 = _round(sy[6] + dy).toDouble();
      final score = _checkerboardScore(img, x0, y0, x1, y1);
      if (score > bestScore) {
        bestScore = score;
        best = (x0: x0, y0: y0, x1: x1, y1: y1);
      }
    }
  }
  return best == null ? null : _repairParity(img, best);
}

// ---------------------------------------------------------------------------------------------
// recognize.ts

const _emptyPlacement = '8/8/8/8/8/8/8/8';
const _maxScanPasses = 3;
const _settledBoardness = 0.8;
const _contestMargin = 0.03;

bool _isPlausible(String placement) =>
    'K'.allMatches(placement).length == 1 && 'k'.allMatches(placement).length == 1;

typedef _Read = ({BoardRead result, BoardBox box});

Future<List<_Read>> _readAll(List<BoardBox> boxes, TileClassifier classify) async => [
  for (final box in boxes) (result: await classify(box), box: box),
];

_Read? _mostConfident(List<_Read> reads) {
  _Read? best;
  for (final r in reads) {
    if (best == null || r.result.meanConfidence > best.result.meanConfidence) best = r;
  }
  return best;
}

List<BoardBox> _firstLookBoxes(GrayImage gray) {
  final corners = findChessboardCorners(gray);
  if (corners == null) return [];
  final snapped = snapCorners(gray, corners);
  return snapped == corners ? [corners] : [corners, snapped];
}

BoardScan _toScan(_Read read, {required bool reliable}) => (
  read: read.result,
  box: read.box,
  reliable: reliable,
  plausible: _isPlausible(read.result.placement),
);

// Each piece of work handed to [run] is made in a function of its own, so its closure holds only
// the picture (it may be sent to an isolate).
Future<List<BoardBox>> _firstLook(GrayImage gray, ScanRunner run) =>
    run(() => _firstLookBoxes(gray));

Future<List<BoardBox>> _secondLook(GrayImage gray, List<BoardBox> known, ScanRunner run) =>
    run(() => findBlurredBoardCandidates(gray, known));

Future<double> _boardnessOf(GrayImage gray, BoardBox box, ScanRunner run) =>
    run(() => boardness(gray, box));

Future<BoardScan?> _scanOnce(GrayImage gray, TileClassifier classify, ScanRunner run) async {
  final boxes = await _firstLook(gray, run);
  final reads = await _readAll(boxes, classify);
  final first = _mostConfident(reads);
  if (first != null &&
      first.result.minConfidence >= kConfidenceFloor &&
      _isPlausible(first.result.placement) &&
      await _boardnessOf(gray, first.box, run) >= _settledBoardness) {
    return _toScan(first, reliable: true);
  }
  reads.addAll(await _readAll(await _secondLook(gray, boxes, run), classify));
  final best = _mostConfident(reads);
  if (best == null) return null;
  final contested = reads.any(
    (r) =>
        r.result.placement != best.result.placement &&
        r.result.meanConfidence >= best.result.meanConfidence - _contestMargin,
  );
  return _toScan(best, reliable: best.result.minConfidence >= kConfidenceFloor && !contested);
}

/// [gray] with [box] flattened to grey, so the board in it isn't found again.
GrayImage maskRegion(GrayImage gray, BoardBox box) {
  final data = Float32List.fromList(gray.data);
  final x0 = math.max(0, box.x0.floor());
  final y0 = math.max(0, box.y0.floor());
  final x1 = math.min(gray.width, box.x1.ceil());
  final y1 = math.min(gray.height, box.y1.ceil());
  for (var y = y0; y < y1; y++) {
    if (x1 > x0) data.fillRange(y * gray.width + x0, y * gray.width + x1, 128);
  }
  return (data: data, width: gray.width, height: gray.height);
}

BoardScan _settled(BoardScan scan) {
  final turned = withQueenTurned(scan.read);
  return identical(turned, scan.read)
      ? scan
      : (read: turned, box: scan.box, reliable: false, plausible: _isPlausible(turned.placement));
}

/// Finds the board in [gray] and reads it with [classify]: the box found and its grid-snapped
/// variant are both read, and the more confident read wins. A read without one king of each colour
/// is likely not the board meant (a decorative board, page furniture): its box is masked and the
/// picture searched again. Null when no board is found.
///
/// The arithmetic runs through [run] (in an isolate in the app).
Future<BoardScan?> recognizeGray(
  GrayImage gray,
  TileClassifier classify, {
  ScanRunner run = _runHere,
}) async {
  var working = gray;
  BoardScan? fallback;
  for (var pass = 0; pass < _maxScanPasses; pass++) {
    final result = await _scanOnce(working, classify, run);
    if (result == null) break;
    if (result.plausible) return _settled(result);
    final fallbackIsEmpty = fallback == null || fallback.read.placement == _emptyPlacement;
    if (fallbackIsEmpty && (fallback == null || result.read.placement != _emptyPlacement)) {
      fallback = result;
    }
    working = maskRegion(working, result.box);
  }
  return fallback == null ? null : _settled(fallback);
}

/// Every board in [gray] (a book page may have several): each board found is masked and the
/// picture searched again, until no board with both kings is found, or [max] are.
Future<List<BoardScan>> recognizeAllGray(
  GrayImage gray,
  TileClassifier classify, {
  ScanRunner run = _runHere,
  int max = 12,
}) async {
  final found = <BoardScan>[];
  var working = gray;
  while (found.length < max) {
    final scan = await recognizeGray(working, classify, run: run);
    if (scan == null || !scan.plausible) break;
    found.add(scan);
    working = maskRegion(working, scan.box);
  }
  return found;
}
