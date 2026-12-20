import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/board_scan/board_scan.dart';

// fenshot's tests (MIT), ported. The reference image and its tiles were made by the Python pipeline
// fenshot is a port of; the end-to-end reads of its screenshots need the model, which runs only in
// the app.

const _fixtures = 'test/model/board_scan/fixtures';

Map<String, dynamic> _meta() =>
    jsonDecode(File('$_fixtures/example-meta.json').readAsStringSync()) as Map<String, dynamic>;

GrayImage _golden() {
  final meta = _meta();
  final bytes = File('$_fixtures/example-gray.u8.bin').readAsBytesSync();
  return (
    data: Float32List.fromList([for (final b in bytes) b.toDouble()]),
    width: meta['width'] as int,
    height: meta['height'] as int,
  );
}

GrayImage _uniform(int side, double value) =>
    (data: Float32List(side * side)..fillRange(0, side * side, value), width: side, height: side);

/// Likelihoods with every square empty (sure at [emptyP]) but the [pieces] given, by square from
/// a1 = 0.
Float32List _probsFor(Map<int, ({int cls, double p})> pieces, [double emptyP = 1.0]) {
  final probs = Float32List(64 * 13);
  for (var i = 0; i < 64; i++) {
    if (pieces[i] case (:final cls, :final p)) {
      probs[i * 13 + cls] = p;
    } else {
      probs[i * 13] = emptyP;
    }
  }
  return probs;
}

/// Likelihoods for a board given as square → piece, each sure, with some squares' likelihoods given
/// by hand ([doubts]).
Float32List _probsOf(
  Map<String, String> pieces, [
  Map<String, Map<String, double>> doubts = const {},
]) {
  final probs = Float32List(64 * 13);
  for (var i = 0; i < 64; i++) {
    final square = '${'abcdefgh'[i % 8]}${1 + (i >> 3)}';
    if (doubts[square] case final doubt?) {
      doubt.forEach((piece, p) => probs[i * 13 + kTileLabels.indexOf(piece)] = p);
    } else {
      probs[i * 13 + kTileLabels.indexOf(pieces[square] ?? '1')] = 0.99;
    }
  }
  return probs;
}

BoardRead _stub(String placement) => (
  placement: placement,
  confidences: List.filled(64, 0.95),
  minConfidence: 0.95,
  meanConfidence: 0.95,
  probs: null,
  queenTurned: null,
);

void main() {
  group('finding the board', () {
    test('the reference corners on the reference image', () {
      final corners = findChessboardCorners(_golden())!;
      final [x0, y0, x1, y1] = (_meta()['corners'] as List<dynamic>).cast<int>();
      expect((corners.x0 - x0).abs(), lessThanOrEqualTo(2));
      expect((corners.y0 - y0).abs(), lessThanOrEqualTo(2));
      expect((corners.x1 - x1).abs(), lessThanOrEqualTo(2));
      expect((corners.y1 - y1).abs(), lessThanOrEqualTo(2));
    });

    test('tiles close to the reference ones', () {
      final [x0, y0, x1, y1] = (_meta()['corners'] as List<dynamic>).cast<int>();
      final tiles = extractTiles(_golden(), (
        x0: x0.toDouble(),
        y0: y0.toDouble(),
        x1: x1.toDouble(),
        y1: y1.toDouble(),
      ));
      final golden = File('$_fixtures/example-tiles.f32.bin')
          .readAsBytesSync()
          .buffer
          .asFloat32List();
      expect(tiles.length, golden.length);
      var maxDiff = 0.0;
      var sumDiff = 0.0;
      for (var i = 0; i < tiles.length; i++) {
        final d = (tiles[i] - golden[i]).abs();
        if (d > maxDiff) maxDiff = d;
        sumDiff += d;
      }
      expect(sumDiff / tiles.length, lessThan(0.01));
      expect(maxDiff, lessThan(0.25));
    });

    test('tiles from 0 to 1 even with corners off the picture', () {
      final tiles = extractTiles(_uniform(100, 128), (x0: -10, y0: -10, x1: 110, y1: 110));
      expect(tiles.length, 64 * kTileInputSize);
      for (var i = 0; i < tiles.length; i += 997) {
        expect(tiles[i], inInclusiveRange(0, 1));
      }
    });

    test('no board in a uniform picture, or a tiny one', () {
      expect(findChessboardCorners(_uniform(400, 90)), isNull);
      expect(findChessboardCorners(_uniform(16, 0)), isNull);
    });

    test('no board: no read, and the classifier not asked', () async {
      var calls = 0;
      final result = await recognizeGray(_uniform(200, 50), (_) async {
        calls++;
        return probsToPlacement(_probsFor({}));
      });
      expect(result, isNull);
      expect(calls, 0);
    });
  });

  group('a read without both kings', () {
    test('kept as a last resort, marked implausible', () async {
      final result = await recognizeGray(_golden(), (_) async => _stub('3p4/8/8/3qBB1p/8/8/8/8'));
      expect(result!.plausible, isFalse);
    });

    test('a read with both kings: plausible at once', () async {
      final result = await recognizeGray(_golden(), (_) async => _stub('4k3/8/8/8/8/8/8/4K3'));
      expect(result!.plausible, isTrue);
    });

    test('its box masked, the search goes on to the real board', () async {
      final g = _golden();
      final w = g.width * 2;
      final data = Float32List(w * g.height);
      for (var y = 0; y < g.height; y++) {
        final row = g.data.sublist(y * g.width, (y + 1) * g.width);
        data.setAll(y * w, row);
        data.setAll(y * w + g.width, row);
      }
      final result = await recognizeGray((
        data: data,
        width: w,
        height: g.height,
      ), (box) async => _stub(box.x0 < g.width ? '3p4/8/8/3qBB1p/8/8/8/8' : '4k3/8/8/8/8/8/8/4K3'));
      expect(result!.read.placement, '4k3/8/8/8/8/8/8/4K3');
      expect(result.plausible, isTrue);
    });
  });

  test('every board of a page: two side by side', () async {
    final g = _golden();
    final w = g.width * 2;
    final data = Float32List(w * g.height);
    for (var y = 0; y < g.height; y++) {
      final row = g.data.sublist(y * g.width, (y + 1) * g.width);
      data.setAll(y * w, row);
      data.setAll(y * w + g.width, row);
    }
    final scans = await recognizeAllGray((
      data: data,
      width: w,
      height: g.height,
    ), (_) async => _stub('4k3/8/8/8/8/8/8/4K3'));
    expect(scans, hasLength(2));
    expect(scans.map((s) => s.box.x0 < g.width).toSet(), {true, false});
  });

  test('grey from BGRA, as a PDF page is rendered', () {
    final g = bgraToGray(Uint8List.fromList([0, 0, 255, 255, 255, 0, 0, 255]), 2, 1);
    expect(g.data[0], closeTo(0.299 * 255, 1e-3));
    expect(g.data[1], closeTo(0.114 * 255, 1e-3));
  });

  group("the classifier's output", () {
    test('an empty board', () {
      final r = probsToPlacement(_probsFor({}));
      expect(r.placement, '8/8/8/8/8/8/8/8');
      expect(r.minConfidence, 1);
      expect(r.meanConfidence, 1);
    });

    test('the pieces on their squares, and the weakest square', () {
      final r = probsToPlacement(_probsFor({4: (cls: 1, p: 0.95), 60: (cls: 7, p: 0.9)}));
      expect(r.placement, '4k3/8/8/8/8/8/8/4K3');
      expect(r.minConfidence, closeTo(0.9, 1e-5));
      final weak = probsToPlacement(_probsFor({0: (cls: 1, p: 0.4)}, 0.8));
      expect(weak.minConfidence, closeTo(0.4, 1e-5));
      expect(weak.meanConfidence, closeTo((0.4 + 63 * 0.8) / 64, 1e-5));
    });

    test('grey from RGBA: ITU-R 601 luma', () {
      final g = rgbaToGray(
        Uint8List.fromList([255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255]),
        4,
        1,
      );
      expect(g.data[0], closeTo(0.299 * 255, 1e-3));
      expect(g.data[1], closeTo(0.587 * 255, 1e-3));
      expect(g.data[2], closeTo(0.114 * 255, 1e-3));
      expect(g.data[3], closeTo(255, 1e-3));
    });
  });

  group('which way round', () {
    const start = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR';
    test('flipping', () {
      expect(flipPlacement(flipPlacement(start)), start);
      expect(flipPlacement(start), 'RNBKQBNR/PPPPPPPP/8/8/8/8/pppppppp/rnbkqbnr');
    });

    test("from the pawns: White's lower than Black's", () {
      expect(resolveOrientation(start), (placement: start, orientation: Side.white));
      expect(
        resolveOrientation('r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R').orientation,
        Side.white,
      );
      const blackPovRead = '2K2R2/1P5P/1bPr2P1/4p3/8/7N/pp6/1k6';
      expect(resolveOrientation(blackPovRead), (
        placement: flipPlacement(blackPovRead),
        orientation: Side.black,
      ));
      expect(resolveOrientation('4k3/8/8/8/8/8/8/4K3').orientation, Side.white);
    });
  });

  group('a queen read in the wrong colour', () {
    const kings = {'e1': 'K', 'e8': 'k'};
    test('the queen also seen in the other colour is turned', () {
      final read = withQueenTurned(
        probsToPlacement(
          _probsOf(
            {...kings, 'd8': 'q'},
            {
              'f3': {'q': 0.846, 'Q': 0.071},
            },
          ),
        ),
      );
      expect(read.placement, '3qk3/8/8/8/8/5Q2/8/4K3');
      expect(read.queenTurned, 21);
      expect(read.confidences[21], closeTo(0.917, 1e-3));
    });

    test('two sure queens of one colour (a promotion) are left', () {
      final read = withQueenTurned(probsToPlacement(_probsOf({...kings, 'd8': 'q', 'f3': 'q'})));
      expect(read.placement, '3qk3/8/8/8/8/5q2/8/4K3');
      expect(read.queenTurned, isNull);
    });

    test('nor two doubted alike, nor a queen of each colour, nor three', () {
      const doubt = {'q': 0.9, 'Q': 0.04};
      expect(
        withQueenTurned(probsToPlacement(_probsOf(kings, {'d8': doubt, 'f3': doubt}))).queenTurned,
        isNull,
      );
      expect(
        withQueenTurned(
          probsToPlacement(
            _probsOf(
              {...kings, 'd8': 'q'},
              {
                'd1': {'Q': 0.6, 'q': 0.3},
              },
            ),
          ),
        ).queenTurned,
        isNull,
      );
      expect(
        withQueenTurned(
          probsToPlacement(
            _probsOf(
              {...kings, 'a8': 'q', 'b8': 'q'},
              {
                'f3': {'q': 0.6, 'Q': 0.3},
              },
            ),
          ),
        ).queenTurned,
        isNull,
      );
    });
  });

  group('a full FEN', () {
    const start = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR';
    test('castling from the kings and rooks at home', () {
      expect(inferCastling(start), 'KQkq');
      expect(inferCastling('rnbqkbn1/pppppppp/7r/8/8/8/PPPPPPPP/RNBQKBNR'), 'KQq');
      expect(inferCastling('rnbq1bnr/ppppkppp/8/8/8/8/PPPPKPPP/RNBQ1BNR'), '-');
      expect(inferCastling('8/8/8'), '-');
      expect(inferCastling('r1bq1rk1/pppp1ppp/2n2n2/2b1p3/2B1P3/2NP1N2/PPP2PPP/R1BQ1RK1'), '-');
    });

    test('six fields', () {
      expect(placementToFen(start, 'w'), '$start w KQkq - 0 1');
      const noCastle = 'rnbq1bnr/ppppkppp/8/8/8/8/PPPPKPPP/RNBQ1BNR';
      expect(placementToFen(noCastle, 'b'), '$noCastle b - - 0 1');
    });
  });
}
