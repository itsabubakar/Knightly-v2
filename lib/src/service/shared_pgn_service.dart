import 'dart:async';
import 'dart:io';

import 'package:dartchess/dartchess.dart'
    show Chess, Move, PgnChildNode, PgnGame, PgnNodeData, Position, Setup;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/view/board_editor/picture_screens.dart';
import 'package:lichess_mobile/src/view/book/books_screen.dart';
import 'package:lichess_mobile/src/view/more/import_pgn_screen.dart';
import 'package:logging/logging.dart';

final _logger = Logger('SharedPgn');

const _methods = MethodChannel('mobile.lichess.org/share');
const _events = EventChannel('mobile.lichess.org/share/events');

/// Knightly: one position shared into the app, as a puzzle to make: where it comes from, the
/// opponent's move that sets it up (played first), the move to find and the rest of the solution.
typedef SharedPosition = ({
  Position position,
  PuzzleSource? source,
  PuzzleSetup? setup,
  Move? answer,
  IList<String> line,
});

/// Knightly: the position in [text] shared into the app, when it is one position rather than a
/// game: a FEN, or a PGN with a FEN (e.g. a Chess Tempo problem), with where it comes from (the
/// PGN's Site). A PGN's moves are its solution: the first is the [SharedPosition.answer], the others
/// the [SharedPosition.line]. Chess Tempo's FEN is the position before the opponent's last move: its
/// first move is the opponent's, the [SharedPosition.setup], and the puzzle starts after it. Null
/// for anything else (a game).
@visibleForTesting
SharedPosition? sharedPosition(String text) {
  Position? positionOf(String fen) {
    try {
      return Chess.fromSetup(Setup.parseFen(fen.trim()));
    } catch (_) {
      return null;
    }
  }

  final trimmed = text.trim();
  if (!trimmed.startsWith('[')) {
    final position = positionOf(trimmed);
    if (position == null) return null;
    return (
      position: position,
      source: null,
      setup: null,
      answer: null,
      line: const IListConst<String>([]),
    );
  }
  try {
    if (PgnGame.parseMultiGameLazy(trimmed).length != 1) return null;
    final game = PgnGame.parsePgn(trimmed);
    final fen = game.headers['FEN'];
    if (fen == null) return null;
    final start = positionOf(fen);
    if (start == null) return null;
    final site = (game.headers['Site'] ?? '').toLowerCase();
    final source = site.contains('chesstempo')
        ? PuzzleSource.chessTempo
        : site.contains('chess.com')
        ? PuzzleSource.chessCom
        : null;
    // The moves, as UCI, played through from the start. Chess Tempo gives the whole solution as a
    // variation of the main line's move (1.Kf6 Rg3 (1...Rg3 2.f4 h4 ...)): of the branches with
    // the main line's move, the longest is followed.
    var position = start;
    final moves = <String>[];
    var children = game.moves.children;
    while (children.isNotEmpty) {
      final san = children.first.data.san;
      final node = children
          .where((child) => child.data.san == san)
          .reduce((a, b) => _depth(b) > _depth(a) ? b : a);
      final move = position.parseSan(san);
      // Moves that aren't legal here: a game, not a problem.
      if (move == null) return null;
      moves.add(move.uci);
      position = position.play(move);
      children = node.children;
    }
    final setup = source == PuzzleSource.chessTempo && moves.isNotEmpty
        ? (fen: start.fen, move: moves.removeAt(0))
        : null;
    final puzzle = setup == null ? start : start.play(Move.parse(setup.move)!);
    return (
      position: puzzle,
      source: source,
      setup: setup,
      answer: moves.isEmpty ? null : Move.parse(moves.first),
      line: moves.skip(1).toIList(),
    );
  } catch (_) {
    return null;
  }
}

/// The number of moves along [node]'s main line, [node] included.
int _depth(PgnChildNode<PgnNodeData> node) {
  var depth = 1;
  var children = node.children;
  while (children.isNotEmpty) {
    depth++;
    children = children.first.children;
  }
  return depth;
}

final sharedPgnServiceProvider = Provider<SharedPgnService>((ref) {
  final service = SharedPgnService(ref);
  ref.onDispose(() => service.dispose());
  return service;
});

/// Handles PGN content shared into the app from other apps or opened from a
/// `.pgn` file, routing it to the import screen.
///
/// Knightly: also pictures shared into the app (on Android), one or several, whose boards are read
/// and checked on the picture screens, and a PDF or EPUB book shared or opened, added to Books and opened. The
/// native side copies the file into the app's cache and delivers it as a map: its `kind` (image,
/// pdf or epub), `path` and `name`.
///
/// The native side (Android [MainActivity], iOS [AppDelegate] + Share Extension)
/// reads the shared file content and delivers it as a plain [String], either as
/// the initial value the app was cold-started with or through an event stream
/// while the app is already running.
class SharedPgnService(final Ref ref) {
  StreamSubscription<dynamic>? _subscription;

  Future<void> start() async {
    // Handle the PGN the app was cold-started with (if any) after the first
    // frame so the navigator is ready.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final pgn = await _methods.invokeMethod<String>('getInitialPgn');
        if (pgn != null) _handlePgn(pgn);
      } catch (e, st) {
        _logger.severe('Error handling initial shared PGN:', e, st);
      }
      try {
        final file = await _methods.invokeMapMethod<String, String>('getInitialFile');
        if (file != null) await _handleFile(file);
      } on MissingPluginException {
        // No shared files on this platform.
      } catch (e, st) {
        _logger.severe('Error handling initial shared file:', e, st);
      }
    });

    // PGN shared while the app is already running.
    _subscription = _events.receiveBroadcastStream().listen((event) {
      if (event is String) _handlePgn(event);
      if (event is Map) unawaited(_handleFile(event.cast<String, String>()));
    }, onError: (Object e, StackTrace st) => _logger.severe('Error in shared PGN stream:', e, st));
  }

  void _handlePgn(String pgnText) {
    final context = ref.read(currentNavigatorKeyProvider).currentContext;
    if (context == null || !context.mounted) return;
    // Knightly: one position (a FEN, or a problem with no moves) gets the position sheet.
    final shared = sharedPosition(pgnText);
    if (shared != null) {
      unawaited(
        showPositionSheet(context, shared.position, source: shared.source, answer: shared.answer),
      );
      return;
    }
    ImportPgnScreen.handlePgnText(context, pgnText);
  }

  Future<void> _handleFile(Map<String, String> file) async {
    final path = file['path'];
    if (path == null) return;
    final bytes = await File(path).readAsBytes();
    final context = ref.read(currentNavigatorKeyProvider).currentContext;
    if (context == null || !context.mounted) return;
    switch (file['kind']) {
      case 'image':
        // Several pictures shared at once come with all their paths, one per line.
        final paths = file['paths']?.split('\n') ?? [path];
        final pictures = [
          bytes,
          for (final other in paths.skip(1)) await File(other).readAsBytes(),
        ];
        if (!context.mounted) return;
        await openPictures(Navigator.of(context), pictures);
      case final kind && ('pdf' || 'epub'):
        // The book's format goes by the end of its name.
        final name = file['name'] ?? 'Book';
        await openSharedBook(
          context,
          name.toLowerCase().endsWith('.$kind') ? name : '$name.$kind',
          bytes,
        );
    }
  }

  void dispose() {
    _subscription?.cancel();
  }
}
