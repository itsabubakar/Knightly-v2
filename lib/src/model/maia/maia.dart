import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:dartchess/dartchess.dart' hide File;
import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/common/preloaded_data.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:logging/logging.dart';

final _logger = Logger('Maia');

// Maia 3 (5M), a model of the moves human players of a given rating make (CSSLab, University of
// Toronto; AGPL-3.0), as an ONNX file: https://huggingface.co/bqrio/maia3-onnx. The full
// precision file: the half precision one fails to load with ONNX Runtime's full graph
// optimisations, which the plugin can't turn down.
const _modelFileName = 'maia3-5m.fp32.onnx';
final _modelUrl = Uri.parse(
  'https://huggingface.co/bqrio/maia3-onnx/resolve/main/maia3-5m.fp32.onnx',
);

/// First 12 digits of the SHA256 hash of the model file.
const _modelHash = '02944645ab24';

/// Size in bytes of the model file.
const _modelExpectedSize = 20968519;

/// What the model download costs, formatted.
const maiaModelSizeMB = '${_modelExpectedSize ~/ (1024 * 1024)}MB';

/// The ratings Maia predicts well: below and above, it's given these. Past about 2600 there are too
/// few human games behind it.
const kMaiaMinRating = 600;
const kMaiaMaxRating = 2500;

/// The size of Maia's move vocabulary: from-square × to-square, then 256 promotions.
const kMaiaMoves = 4352;

/// Maia's piece channels: the side to move's pawn, knight, bishop, rook, queen, king, then the
/// opponent's.
const _channelOf = {
  Role.pawn: 0,
  Role.knight: 1,
  Role.bishop: 2,
  Role.rook: 3,
  Role.queen: 4,
  Role.king: 5,
};

/// The promotions in Maia's order.
const _promotionOrder = [Role.queen, Role.rook, Role.bishop, Role.knight];

/// [square] seen from the other side (rank 1 is rank 8).
int _mirror(int square) => square ^ 56;

/// The board of [position] as Maia reads it: 64 squares × 12 piece channels, from the side to
/// move's point of view (for Black, the board is mirrored and the colours swapped).
Float32List maiaTokens(Position position) {
  final tokens = Float32List(64 * 12);
  final black = position.turn == Side.black;
  for (var value = 0; value < 64; value++) {
    final piece = position.board.pieceAt(Square(value));
    if (piece == null) continue;
    final square = black ? _mirror(value) : value;
    final ownPiece = piece.color == position.turn;
    tokens[square * 12 + _channelOf[piece.role]! + (ownPiece ? 0 : 6)] = 1;
  }
  return tokens;
}

/// The index of [uci] (a standard UCI move: castling as e1g1) in Maia's move vocabulary, for
/// [turn] to move.
int maiaIndexOf(String uci, Side turn) {
  int square(String name) => (int.parse(name[1]) - 1) * 8 + (name.codeUnitAt(0) - 97);
  var from = square(uci.substring(0, 2));
  var to = square(uci.substring(2, 4));
  if (turn == Side.black) {
    from = _mirror(from);
    to = _mirror(to);
  }
  if (uci.length == 5) {
    final role = Role.fromChar(uci[4])!;
    return 4096 + ((from % 8) * 8 + (to % 8)) * 4 + _promotionOrder.indexOf(role);
  }
  return from * 64 + to;
}

/// The legal moves of [position] in standard UCI (castling as the king's two squares), each
/// promotion once per piece.
List<String> standardLegalMoves(Position position) {
  final moves = <String>{};
  for (final MapEntry(key: from, value: targets) in position.legalMoves.entries) {
    final piece = position.board.pieceAt(from);
    for (final to in targets.squares) {
      final move = standardUci(position, NormalMove(from: from, to: to));
      if (piece?.role == Role.pawn && (to >> 3 == 7 || to >> 3 == 0)) {
        for (final role in _promotionOrder) {
          moves.add('$move${role.letter}');
        }
      } else {
        moves.add(move);
      }
    }
  }
  return moves.toList();
}

/// [move] in standard UCI: castling, which dartchess gives as the king taking its rook, as the
/// king's move of two squares.
String standardUci(Position position, NormalMove move) {
  final piece = position.board.pieceAt(move.from);
  final target = position.board.pieceAt(move.to);
  if (piece?.role == Role.king && target?.role == Role.rook && target?.color == piece?.color) {
    final rank = move.from >> 3;
    final kingTo = Square(rank * 8 + (move.to % 8 > move.from % 8 ? 6 : 2));
    return '${move.from.name}${kingTo.name}';
  }
  return move.uci;
}

/// The probability of each legal move of [position] (standard UCI), from Maia's [logits].
Map<String, double> maiaProbabilities(Position position, List<double> logits) {
  final moves = standardLegalMoves(position);
  if (moves.isEmpty) return const {};
  final scores = [for (final move in moves) logits[maiaIndexOf(move, position.turn)]];
  final top = scores.reduce(math.max);
  final exps = [for (final score in scores) math.exp(score - top)];
  final sum = exps.reduce((a, b) => a + b);
  return {for (final (i, move) in moves.indexed) move: exps[i] / sum};
}

final maiaServiceProvider = Provider<MaiaService>(MaiaService.new, name: 'MaiaServiceProvider');

/// Provides Maia's model: downloaded on first use, and checked.
class MaiaService(final Ref _ref) {
  final ValueNotifier<double> _downloadProgress = ValueNotifier(0.0);
  bool _modelVerified = false;

  /// Progress of the model download, from 0 to 1.
  ValueListenable<double> get downloadProgress => _downloadProgress;

  String get modelPath => _modelFile.path;

  File get _modelFile {
    final directory = _ref.read(preloadedDataProvider).requireValue.appSupportDirectory;
    if (directory == null) throw Exception('App support directory is null.');
    return File('${directory.path}/maia/$_modelFileName');
  }

  /// Whether the model is on disk and intact; a file that fails the checksum is deleted.
  Future<bool> isModelReady() async {
    if (_modelVerified) return true;
    final file = _modelFile;
    if (!await file.exists()) return false;
    final path = file.path;
    _modelVerified = await Isolate.run(() => _checksumMatches(path, _modelHash));
    if (!_modelVerified) {
      _logger.warning('The Maia model is corrupted, deleting it.');
      await file.delete();
    }
    return _modelVerified;
  }

  /// Downloads the model, returning whether it's then ready to use.
  Future<bool> downloadModel() async {
    final file = _modelFile;
    await file.parent.create(recursive: true);
    _downloadProgress.value = 0.0;
    final downloaded = await downloadFile(
      _ref.read(defaultClientProvider),
      _modelUrl,
      file,
      expectedLength: _modelExpectedSize,
      onProgress: (received, length) => _downloadProgress.value = received / length,
    );
    return downloaded && await isModelReady();
  }
}

bool _checksumMatches(String filePath, String expectedHash) {
  final bytes = File(filePath).readAsBytesSync();
  return sha256.convert(bytes).toString().substring(0, 12) == expectedHash;
}

/// Asks Maia, through ONNX Runtime, how likely each move is for players of given ratings.
abstract interface class MaiaPredictor() {
  /// The probability of each legal move of [position] (standard UCI), for each of [ratings]: a
  /// player rated `self` against one rated `opponent`. One run of the model for them all.
  Future<List<Map<String, double>>> predict(
    Position position,
    List<({int self, int opponent})> ratings,
  );

  Future<void> close();
}

/// [MaiaPredictor] on the model of [_service]: loaded on the first prediction, kept until [close].
class OnnxMaiaPredictor(final MaiaService _service) implements MaiaPredictor {
  Future<OrtSession>? _session;

  Future<OrtSession> _load() => OnnxRuntime().createSession(
    _service.modelPath,
    options: OrtSessionOptions(intraOpNumThreads: math.min(4, Platform.numberOfProcessors)),
  );

  @override
  Future<List<Map<String, double>>> predict(
    Position position,
    List<({int self, int opponent})> ratings,
  ) async {
    if (ratings.isEmpty) return const [];
    final pending = _session ??= _load();
    final OrtSession session;
    try {
      session = await pending;
    } catch (_) {
      if (identical(_session, pending)) _session = null;
      rethrow;
    }
    double clamp(int rating) => rating.clamp(kMaiaMinRating, kMaiaMaxRating).toDouble();
    final n = ratings.length;
    final board = maiaTokens(position);
    // The same board once per rating: a batch of n.
    final batch = Float32List(n * board.length);
    for (var i = 0; i < n; i++) {
      batch.setAll(i * board.length, board);
    }
    final tokens = await OrtValue.fromList(batch, [n, 64, 12]);
    final selfElo = await OrtValue.fromList(
      Float32List.fromList([for (final r in ratings) clamp(r.self)]),
      [n],
    );
    final opponentElo = await OrtValue.fromList(
      Float32List.fromList([for (final r in ratings) clamp(r.opponent)]),
      [n],
    );
    try {
      final outputs = await session.run({
        'tokens': tokens,
        'elo_self': selfElo,
        'elo_oppo': opponentElo,
      });
      try {
        final logits = await outputs['logits_move']?.asFlattenedList();
        if (logits == null || logits.length != n * kMaiaMoves) {
          throw Exception('Unexpected Maia output.');
        }
        final values = [for (final v in logits) (v as num).toDouble()];
        return [
          for (var i = 0; i < n; i++)
            maiaProbabilities(position, values.sublist(i * kMaiaMoves, (i + 1) * kMaiaMoves)),
        ];
      } finally {
        await Future.wait(outputs.values.map((value) => value.dispose()));
      }
    } finally {
      await Future.wait([tokens.dispose(), selfElo.dispose(), opponentElo.dispose()]);
    }
  }

  @override
  Future<void> close() async {
    final pending = _session;
    _session = null;
    if (pending == null) return;
    try {
      await (await pending).close();
    } catch (e, st) {
      _logger.warning('Could not release the Maia model:', e, st);
    }
  }
}

/// The predictor the comparison uses; replaced in tests.
final maiaPredictorProvider = Provider.autoDispose<MaiaPredictor>((Ref ref) {
  final predictor = OnnxMaiaPredictor(ref.read(maiaServiceProvider));
  ref.onDispose(() => unawaited(predictor.close()));
  return predictor;
}, name: 'MaiaPredictorProvider');
