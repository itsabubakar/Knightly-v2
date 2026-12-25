import 'dart:async';

import 'package:collection/collection.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_preferences.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_source.dart';
import 'package:lichess_mobile/src/model/analysis/common_analysis_state.dart';
import 'package:lichess_mobile/src/model/analysis/forecast.dart';
import 'package:lichess_mobile/src/model/analysis/opening_explorer_mixin.dart';
import 'package:lichess_mobile/src/model/analysis/server_analysis_mixin.dart';
import 'package:lichess_mobile/src/model/board_api/board_api.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/eval.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/node.dart';
import 'package:lichess_mobile/src/model/common/socket.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';
import 'package:lichess_mobile/src/model/correspondence/correspondence_premoves.dart';
import 'package:lichess_mobile/src/model/engine/evaluation_mixin.dart';
import 'package:lichess_mobile/src/model/engine/evaluation_preferences.dart';
import 'package:lichess_mobile/src/model/engine/position_evaluator.dart';
import 'package:lichess_mobile/src/model/game/exported_game.dart';
import 'package:lichess_mobile/src/model/game/game.dart';
import 'package:lichess_mobile/src/model/game/game_repository.dart';
import 'package:lichess_mobile/src/model/game/game_repository_providers.dart';
import 'package:lichess_mobile/src/model/game/game_socket_events.dart';
import 'package:lichess_mobile/src/model/game/playable_game.dart';
import 'package:lichess_mobile/src/model/game/player.dart';
import 'package:lichess_mobile/src/model/local_analysis/move_comments.dart';
import 'package:lichess_mobile/src/model/tv/tv_socket_events.dart';
import 'package:lichess_mobile/src/model/ui_events.dart';
import 'package:lichess_mobile/src/network/connectivity.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/network/socket.dart';
import 'package:lichess_mobile/src/service/account_service.dart';
import 'package:lichess_mobile/src/service/move_feedback.dart';
import 'package:lichess_mobile/src/service/server_analysis_service.dart';
import 'package:lichess_mobile/src/service/sound_service.dart';

part 'analysis_controller.freezed.dart';

final _dateFormat = DateFormat('yyyy.MM.dd');

@freezed
sealed class const AnalysisOptions._() with _$AnalysisOptions {
  const factory standalone({
    required Variant variant,
    @Default(null) int? initialMoveCursor,
    @Default(Side.white) Side orientation,
  }) = Standalone;

  const factory pgn({
    required StringId id,
    required Side orientation,
    int? initialMoveCursor,
    required String pgn,
    required Variant variant,
    required bool isComputerAnalysisAllowed,

    /// Whether the time on the board counts as analysis time (Knightly's session clock): not for a
    /// correspondence game going on, where the board is only for trying moves.
    @Default(true) bool countsAnalysisTime,

    /// Knightly: a correspondence game going on, whose lines can be saved as premoves from the
    /// move menu (kept on the phone and played through the Board API). [id] is the game's id and
    /// [orientation] the user's side.
    @Default(false) bool correspondencePremoves,
  }) = Pgn;

  const factory archivedGame({
    required Side orientation,
    int? initialMoveCursor,
    required GameId gameId,
  }) = ArchivedGame;

  const factory activeCorrespondenceGame({
    required Side orientation,
    int? initialMoveCursor,
    required GameFullId gameFullId,
  }) = ActiveCorrespondenceGame;

  bool get isLichessGameAnalysis => this is ArchivedGame;

  GameId? get gameId => switch (this) {
    ArchivedGame(:final gameId) => gameId,
    Pgn() || Standalone() => null,
    ActiveCorrespondenceGame(:final gameFullId) => gameFullId.gameId,
  };

  StringId get contextId => switch (this) {
    ArchivedGame(:final gameId) => gameId,
    Pgn(:final id) => id,
    Standalone() => const StringId('standalone'),
    ActiveCorrespondenceGame(:final gameFullId) => gameFullId.gameId,
  };
}

enum AnalysisGameResult() {
  whiteWins,
  blackWins,
  draw,
  other;

  static AnalysisGameResult resultFromPgnResult(String? result) {
    return switch (result) {
      '1-0' => AnalysisGameResult.whiteWins,
      '0-1' => AnalysisGameResult.blackWins,
      '½-½' => AnalysisGameResult.draw,
      '1/2-1/2' => AnalysisGameResult.draw,
      _ => AnalysisGameResult.other,
    };
  }

  String? resultToString(Side side) => switch (this) {
    whiteWins => side == Side.white ? '1' : '0',
    blackWins => side == Side.white ? '0' : '1',
    draw => '½',
    other => null,
  };
}

/// A provider for [AnalysisController].
final analysisControllerProvider = AsyncNotifierProvider.autoDispose
    .family<AnalysisController, AnalysisState, AnalysisOptions>(
      AnalysisController.new,
      name: 'AnalysisControllerProvider',
    );

({Root root, UciPath path, Variant variant})? _savedStandalone;

@visibleForTesting
void clearSavedStandaloneAnalysis() {
  _savedStandalone = null;
}

class AnalysisController(final AnalysisOptions options)
    extends AsyncNotifier<AnalysisState>
    with
        EngineEvaluationMixin,
        ServerAnalysisMixin<AnalysisState>,
        OpeningExplorerMixin<AnalysisState>
    implements PgnTreeNotifier, MoveCommentNotifier, PremoveMenuNotifier {
  static final Uri socketUri = Uri(path: '/analysis/socket/v5');

  StreamSubscription<SocketEvent>? _socketSubscription;

  late Root _root;
  late Variant _variant;
  late UciPath _currentPath;

  @override
  @protected
  late SocketClient socketClient;

  @override
  @protected
  Root get positionTree => _root;

  GameRepository get _gameRepository => ref.read(gameRepositoryProvider);

  @override
  Future<AnalysisState> build() async {
    ref.onDispose(() {
      _socketSubscription?.cancel();
    });

    socketClient = ref.watch(socketPoolProvider).open(AnalysisController.socketUri);
    _socketSubscription?.cancel();
    _socketSubscription = socketClient.stream.listen(_handleSocketEvent);

    isOnline(ref.read(defaultClientProvider)).then((online) {
      if (!ref.mounted) return;
      if (!online) {
        socketClient.close();
      }
    });

    late final String pgn;
    late final LightOpening? opening;
    late final PlayersAnalysis? playersAnalysis;
    late final Division? division;
    late final PlayableGame? activeCorrespondenceGame;

    ExportedGame? archivedGame;

    switch (options) {
      case ArchivedGame(:final gameId):
        {
          archivedGame = await ref.watch(archivedGameProvider(gameId).future);
          _variant = archivedGame!.meta.variant;
          pgn = archivedGame.makePgn();
          opening = archivedGame.data.opening;
          division = archivedGame.meta.division;
          playersAnalysis = archivedGame.playersAnalysis;
          activeCorrespondenceGame = null;
        }
      case Pgn(:final variant, pgn: final gamePgn):
        {
          _variant = variant;
          pgn = gamePgn;
          opening = null;
          division = null;
          playersAnalysis = null;
          activeCorrespondenceGame = null;
        }
      case Standalone(:final variant):
        {
          _variant = _savedStandalone != null ? _savedStandalone!.variant : variant;
          pgn = '';
          opening = null;
          division = null;
          playersAnalysis = null;
          activeCorrespondenceGame = null;

          // We want to keep the standalone analysis session alive even if the user navigates away
          ref.onCancel(() {
            if (_root.mainline.isNotEmpty) {
              _savedStandalone = (root: _root, path: _currentPath, variant: _variant);
            }
          });
        }
      case ActiveCorrespondenceGame(:final gameFullId):
        {
          final game = await _gameRepository.getActiveCorrespondenceGame(gameFullId);
          _variant = game.meta.variant;
          pgn = game.makePgn();
          opening = game.meta.opening;
          division = null;
          playersAnalysis = null;
          activeCorrespondenceGame = game;
        }
    }

    UciPath path = UciPath.empty;
    Move? lastMove;

    final game = PgnGame.parsePgn(
      pgn,
      initHeaders: () => options.isLichessGameAnalysis
          ? {}
          : {
              'Event': '?',
              'Site': '?',
              'Date': _dateFormat.format(DateTime.now()),
              'Variant': _variant.pgnName,
              'Round': '?',
              'White': '?',
              'Black': '?',
              'Result': '*',
              'WhiteElo': '?',
              'BlackElo': '?',
            },
    );

    final pgnHeaders = IMap(game.headers);
    final rootComments = IList(game.comments.map((c) => PgnComment.fromPgn(c)));

    final isGameFinished = pgnHeaders['Result'] != '*';

    final isComputerAnalysisAllowed = switch (options) {
      Pgn(:final isComputerAnalysisAllowed) => isComputerAnalysisAllowed,
      ArchivedGame() => isGameFinished || archivedGame?.source == .import,
      Standalone() => true,
      ActiveCorrespondenceGame() => false,
    };

    _root = switch (options) {
      Standalone() when _savedStandalone != null => _savedStandalone!.root,
      _ => Root.fromPgnGame(
        game,
        isLichessAnalysis: options.isLichessGameAnalysis,
        onVisitNode: (root, branch, isMainline) {
          if (isMainline &&
              options.initialMoveCursor != null &&
              branch.position.ply <= root.position.ply + options.initialMoveCursor!) {
            path = path + branch.id;
            lastMove = branch.sanMove.move;
          }
        },
      ),
    };

    final currentPath = switch (options) {
      Standalone() when _savedStandalone != null => _savedStandalone!.path,
      _ => options.initialMoveCursor == null ? _root.mainlinePath : path,
    };
    final currentNode = _root.nodeAt(currentPath);

    late final Forecast? forecast;

    if (activeCorrespondenceGame != null) {
      // Premove paths are saved on the server, so if the user has already added some premoves on web,
      // we need to add them to our tree here as well.
      final lastMainlineNode = _root.mainline.lastOrNull ?? _root;
      // Adding nodes in the loop below changes _root.mainline, so save the current mainline path here
      final gameMainlinePath = _root.mainlinePath;

      final paths = <UciPath>[];
      for (final line
          in (activeCorrespondenceGame.correspondenceForecast ??
              const IList<IList<SanMove>>.empty())) {
        var position = lastMainlineNode.position;
        final nodes = <Branch>[];
        for (final sanMove in line) {
          position = position.playUnchecked(sanMove.move);
          nodes.add(Branch(position: position, sanMove: sanMove));
        }
        _root.addNodesAt(gameMainlinePath, nodes);

        paths.add(UciPath.fromUciMoves(line.map((sanMove) => sanMove.move.uci)));
      }

      forecast = Forecast(onMyTurn: activeCorrespondenceGame.isMyTurn, lines: paths.lock);
    } else if (options case Pgn(correspondencePremoves: true, :final id)) {
      // Knightly: the premoves saved on the phone, added to the tree as lines from the game's
      // position, if they're still from it.
      final live = _root.mainline.lastOrNull ?? _root;
      final gameMainlinePath = _root.mainlinePath;
      final isMyTurn = live.position.turn == options.orientation;
      final saved = await readPremoves(
        await ref.read(knightlyDatabaseProvider.future),
        GameId(id.value),
      );
      final paths = <UciPath>[];
      if (saved != null && !isMyTurn && _samePosition(saved.fen, live.position.fen)) {
        for (final line in saved.lines) {
          var position = live.position;
          final nodes = <Branch>[];
          for (final uci in line) {
            final move = Move.parse(uci);
            if (move == null || !position.isLegal(move)) break;
            final (next, san) = position.makeSan(move);
            nodes.add(Branch(position: next, sanMove: SanMove(san, move)));
            position = next;
          }
          if (nodes.length != line.length) continue;
          _root.addNodesAt(gameMainlinePath, nodes);
          paths.add(UciPath.fromUciMoves(line));
        }
      }
      forecast = Forecast(onMyTurn: isMyTurn, lines: paths.lock);
    } else {
      forecast = null;
    }

    // don't use ref.watch here: we don't want to invalidate state when the
    // analysis preferences change
    final prefs = ref.read(analysisPreferencesProvider);

    final analysisState = AnalysisState(
      variant: _variant,
      gameId: options.gameId,
      archivedGame: archivedGame,
      currentPath: currentPath,
      clocks: _getClocks(currentPath),
      mainlineClocks: _getMainlineClocks(),
      pathToLiveMove: forecast != null && options is Pgn
          ? _root.mainlinePath
          : isGameFinished || options is Standalone || options is Pgn
          ? null
          : currentPath,
      forecast: forecast,
      isOnMainline: _root.isOnMainline(currentPath),
      root: _root.view,
      currentNode: AnalysisCurrentNode.fromNode(currentNode),
      pgnHeaders: pgnHeaders,
      pgnRootComments: rootComments,
      lastMove: lastMove,
      pov: _variant == Variant.racingKings ? Side.white : options.orientation,
      contextOpening: opening,
      isComputerAnalysisAllowed: isComputerAnalysisAllowed,
      isServerAnalysisEnabled: prefs.enableServerAnalysis,
      evaluationContext: EvaluationContext(
        id: options.contextId,
        variant: _variant,
        initialPosition: _root.position,
      ),
      playersAnalysis: playersAnalysis,
      acplChartData: playersAnalysis != null ? makeAcplChartData() : null,
      division: division,
    );

    // We need to define the state value in the build method because `requestEval` require the state
    // to have a value.
    state = AsyncData(analysisState);
    _currentPath = analysisState.currentPath;

    // The user's comments on the moves, saved on the phone.
    unawaited(_restoreMoveComments());

    // Knightly's own computer analysis, saved on the phone: when lichess has none, or over
    // lichess's unless the user chose lichess's (the switch of the results).
    if (analysisState.serverAnalysisSource != null &&
        (!analysisState.hasServerAnalysis ||
            ref.read(analysisSourceChoiceProvider(analysisState.gameId!)) !=
                AnalysisSource.lichess)) {
      unawaited(
        ref
            .read(serverAnalysisServiceProvider)
            .restoreLocalAnalysis(analysisState.gameId!)
            .catchError((Object e) => debugPrint('Could not restore the analysis: $e')),
      );
    }

    socketClient.firstConnection
        .timeout(const Duration(seconds: 3))
        .onError((_, _) {})
        .whenComplete(() {
          if (!ref.mounted) return;
          if (state.requireValue.isEngineAvailable(evaluationPrefs)) {
            requestEval();
          } else if (options case ActiveCorrespondenceGame(:final gameFullId)) {
            socketClient.send('startWatching', gameFullId.gameId.value);
          }
        });

    return analysisState;
  }

  void clearSavedStandaloneAnalysis() {
    _savedStandalone = null;
    ref.invalidateSelf();
  }

  Future<void> onFocusRegained() async {
    if (options case ActiveCorrespondenceGame(:final gameFullId)) {
      final updatedGame = await _gameRepository.getActiveCorrespondenceGame(gameFullId);
      _addNewLiveMoves(
        updatedGame.steps
            // Skip one more step, since the first one is the initial position
            .skip(1 + state.requireValue.pathToLiveMove!.size)
            .map((step) => step.sanMove!.move),
      );
    }
  }

  void _addNewLiveMoves(Iterable<Move> moves) {
    final newLiveMovePath = _root.addMovesAt(state.requireValue.pathToLiveMove!, moves);

    _root.promoteAt(newLiveMovePath!, toMainline: true);
    _setPath(
      // If the move cursor was on the live move, follow the game and move to the new live move.
      // Otherwise, stay on the current path.
      state.requireValue.pathToLiveMove == state.requireValue.currentPath
          ? newLiveMovePath
          : state.requireValue.currentPath,
      shouldRecomputeRootView: true,
      shouldForceShowVariation: true,
    );

    state = AsyncData(
      state.requireValue.copyWith(
        forecast: moves.fold(
          state.requireValue.forecast,
          (forecast, move) => forecast!.playMove(move),
        ),
        pathToLiveMove: newLiveMovePath,
      ),
    );
  }

  void _handleSocketEvent(SocketEvent event) {
    if (!state.hasValue) {
      return;
    }

    switch (event.topic) {
      case 'fen':
        _handleFenEvent(FenSocketEvent.fromJson(event.data as Map<String, dynamic>));
    }
  }

  void _handleFenEvent(FenSocketEvent fenEvent) {
    final isNewMove =
        fenEvent.id == options.gameId &&
        state.requireValue.liveMoveNode != null &&
        // The server sends an initial FEN event on connection, ignore that here
        !state.requireValue.liveMoveNode!.position.fen.startsWith(fenEvent.fen);

    if (!isNewMove) {
      return;
    }

    _addNewLiveMoves([fenEvent.lastMove]);
  }

  @override
  void onCurrentPathEvalChanged(bool isSameEvalString) {
    _refreshCurrentNode(recomputeCurrentEval: !isSameEvalString);
  }

  @override
  void onAllEvalsChanged() => _refreshCurrentNode(recomputeRootView: true);

  /// Refreshes the current node, and the view of the tree: the whole of it with
  /// [recomputeRootView], or only the eval of the current node with [recomputeCurrentEval] (the
  /// engine's updates: copying the whole tree for each made long analysed games freeze).
  void _refreshCurrentNode({bool recomputeRootView = false, bool recomputeCurrentEval = false}) {
    final current = state.requireValue;
    final node = _root.nodeAt(current.currentPath);
    state = AsyncData(
      current.copyWith(
        root: recomputeRootView
            ? _root.view
            : recomputeCurrentEval
            ? current.root.withEvalAt(current.currentPath, node.eval)
            : current.root,
        currentNode: AnalysisCurrentNode.fromNode(node),
      ),
    );
  }

  void onUserMove(Move move, {bool shouldReplace = false}) {
    if (!state.requireValue.currentPosition.isLegal(move)) return;

    final (newPath, isNewNode) = _root.addMoveAt(
      state.requireValue.currentPath,
      move,
      replace: shouldReplace,
      isUserAdded: options.isLichessGameAnalysis,
    );
    if (newPath != null) {
      _setPath(newPath, shouldRecomputeRootView: isNewNode, shouldForceShowVariation: true);
    }
  }

  void userPrevious({bool fastSeek = false}) {
    _setPath(
      state.requireValue.currentPath.penultimate,
      isNavigating: true,
      keepCollapsed: fastSeek,
    );
  }

  void userNext({bool fastSeek = false}) {
    final curState = state.requireValue;
    if (!curState.currentNode.hasChild) return;
    _setPath(
      curState.currentPath + _root.nodeAt(curState.currentPath).children.first.id,
      isNavigating: true,
      keepCollapsed: fastSeek,
    );
  }

  void jumpToNthNodeOnMainline(int n) {
    UciPath path = _root.mainlinePath;
    while (!path.penultimate.isEmpty) {
      path = path.penultimate;
    }
    Node? node = _root.nodeAt(path);
    int count = 0;

    while (node != null && count < n) {
      if (node.children.isNotEmpty) {
        path = path + node.children.first.id;
        node = _root.nodeAt(path);
        count++;
      } else {
        break;
      }
    }

    if (node != null) {
      userJump(path);
    }
  }

  void toggleBoard() {
    final curState = state.requireValue;
    state = AsyncData(curState.copyWith(pov: curState.pov.opposite));
  }

  @override
  void userJump(UciPath path) {
    _setPath(path);
  }

  @override
  void expandVariations(UciPath path) {
    final node = _root.nodeAt(path);

    final childrenToShow = _root.isOnMainline(path) ? node.children.skip(1) : node.children;

    for (final child in childrenToShow) {
      child.isCollapsed = false;
      for (final grandChild in child.children) {
        grandChild.isCollapsed = false;
      }
    }
    state = AsyncData(state.requireValue.copyWith(root: _root.view));
  }

  @override
  void collapseVariations(UciPath path) {
    final node = _root.nodeAt(path);

    for (final child in node.children) {
      child.isCollapsed = true;
    }

    state = AsyncData(state.requireValue.copyWith(root: _root.view));
  }

  @override
  void promoteVariation(UciPath path, bool toMainline) {
    _root.promoteAt(path, toMainline: toMainline);
    final curState = state.requireValue;
    state = AsyncData(
      curState.copyWith(isOnMainline: _root.isOnMainline(curState.currentPath), root: _root.view),
    );
  }

  @override
  void deleteFromHere(UciPath path) {
    _root.deleteAt(path);
    _setPath(path.penultimate, shouldRecomputeRootView: true);
  }

  /// The game the user's comments on the moves are saved for: a game's analysis only.
  StringId? get _commentsGameId => switch (options) {
    ArchivedGame(:final gameId) => gameId,
    ActiveCorrespondenceGame(:final gameFullId) => gameFullId.gameId,
    Pgn(:final id) => id,
    Standalone() => null,
  };

  @override
  bool get canCommentMoves => _commentsGameId != null;

  Future<void> _restoreMoveComments() async {
    final gameId = _commentsGameId;
    if (gameId == null) return;
    try {
      final db = await ref.read(knightlyDatabaseProvider.future);
      if (!ref.mounted) return;
      await applySavedMoveComments(db, gameId, _root);
      if (!ref.mounted || !state.hasValue) return;
      final current = state.requireValue;
      state = AsyncData(
        current.copyWith(
          root: _root.view,
          currentNode: AnalysisCurrentNode.fromNode(_root.nodeAt(current.currentPath)),
        ),
      );
    } catch (e) {
      debugPrint('Could not read the move comments: $e');
    }
  }

  @override
  Future<void> setMoveComment(UciPath path, String text) async {
    final gameId = _commentsGameId;
    final node = _root.nodeAt(path);
    if (gameId == null || node is! Branch) return;
    setBranchComment(node, text);
    final current = state.requireValue;
    state = AsyncData(
      current.copyWith(
        root: _root.view,
        currentNode: AnalysisCurrentNode.fromNode(_root.nodeAt(current.currentPath)),
      ),
    );
    await saveMoveComment(
      await ref.read(knightlyDatabaseProvider.future),
      gameId,
      movesTo(_root, path),
      text,
    );
  }

  @override
  String makeLinePgn(UciPath path, {required bool includeVariations}) => _root.makeLinePgn(
    path,
    variant: state.requireValue.variant,
    includeVariations: includeVariations,
  );

  void addCurrentPathAsPremove() {
    state = AsyncData(
      state.requireValue.copyWith(
        forecast: state.requireValue.forecast!.add(
          state.requireValue.currentPath.stripPrefix(state.requireValue.pathToLiveMove!),
        ),
      ),
    );

    if (!state.requireValue.forecast!.onMyTurn) {
      _syncForecast();
    }
  }

  void playPendingMoveAndSaveForecast() {
    if (!state.hasValue || state.requireValue.pendingMove == null) return;

    final moveToPlay = state.requireValue.pendingMove!.move;

    final newForecast = state.requireValue.forecast!.playMove(moveToPlay);

    final newLiveMovePath = UciPath.join(
      state.requireValue.pathToLiveMove!,
      UciPath.fromId(UciCharPair.fromUci(moveToPlay.uci)),
    );

    _gameRepository.saveForecast(
      gameId: (options as ActiveCorrespondenceGame).gameFullId,
      forecast: newForecast.toApiForecast(_root.branchAt(newLiveMovePath)!.view),
      moveToPlay: moveToPlay,
    );

    state = AsyncData(
      state.requireValue.copyWith(
        forecast: state.requireValue.forecast!.playMove(moveToPlay),
        pathToLiveMove: newLiveMovePath,
      ),
    );
  }

  /// Whether the FENs [a] and [b] are the same position (the pieces and the side to move).
  static bool _samePosition(String a, String b) =>
      a.split(' ').take(2).join(' ') == b.split(' ').take(2).join(' ');

  /// The moves of [line] (from the live move) as UCI.
  List<String> _ucisOf(UciPath live, UciPath line) => [
    for (var k = 1; k <= line.size; k++)
      _root.branchAt(UciPath.join(live, UciPath(line.value.substring(0, 2 * k))))!.sanMove.move.uci,
  ];

  /// The move [k] (from 1) of [line] from the live move, in words with its number: "11…Kg6".
  String _lineMove(UciPath live, UciPath line, int k) {
    final before = UciPath.join(live, UciPath(line.value.substring(0, 2 * (k - 1))));
    final position = before.isEmpty ? _root.position : _root.branchAt(before)!.position;
    final move = _root.branchAt(UciPath.join(live, UciPath(line.value.substring(0, 2 * k))))!;
    return numberedSan(position, move.sanMove.move);
  }

  /// The opponent's name, from the game's headers.
  String get _opponentName {
    final side = options.orientation.opposite == Side.white ? 'White' : 'Black';
    final name = state.requireValue.pgnHeaders.get(side);
    return name == null || name == '?' ? 'your opponent' : name;
  }

  /// Saves Knightly's premoves on the phone, from the live position (the opponent to move).
  Future<void> _saveLocalPremoves() async {
    final value = state.requireValue;
    final live = value.pathToLiveMove;
    final forecast = value.forecast;
    if (live == null || forecast == null || forecast.onMyTurn || options is! Pgn) return;
    final gameId = GameId((options as Pgn).id.value);
    final position = live.isEmpty ? _root.position : _root.branchAt(live)!.position;
    final lines = [for (final line in forecast.lines) _ucisOf(live, line).toIList()].toIList();
    await savePremoves(await ref.read(knightlyDatabaseProvider.future), gameId, (
      fen: position.fen,
      lines: lines,
    ));
    ref.invalidate(savedPremovesProvider(gameId));
  }

  @override
  PremoveMenuAction? premoveActionAt(UciPath path) {
    final value = state.value;
    final live = value?.pathToLiveMove;
    final forecast = value?.forecast;
    if (options is! Pgn || live == null || forecast == null) return null;
    if (path == live || !path.contains(live)) return null;
    final line = path.stripPrefix(live);
    final opponent = _opponentName;
    if (forecast.lines.firstWhereOrNull((saved) => saved.contains(line)) case final saved?) {
      return (
        kind: PremoveMenuKind.remove,
        label: 'Remove premove',
        detail: 'Saved · played if $opponent plays ${_lineMove(live, saved, 1)}',
      );
    }
    // A line ending with the user's move, not saved yet.
    final endsWithMine = forecast.onMyTurn ? line.size.isOdd : line.size.isEven;
    if (!endsWithMine || !forecast.isCandidate(line)) return null;
    if (!forecast.onMyTurn) {
      return (
        kind: PremoveMenuKind.save,
        label: 'Save as premove',
        detail: 'Played if $opponent plays ${_lineMove(live, line, 1)}',
      );
    }
    final first = _lineMove(live, line, 1);
    return line.size == 1
        ? (kind: PremoveMenuKind.playAndSave, label: 'Play $first', detail: 'Sent to the game now')
        : (
            kind: PremoveMenuKind.playAndSave,
            label: 'Play $first, save the rest',
            detail:
                '${first.split(' ').last} now · ${_lineMove(live, line, 3)} if $opponent plays '
                '${_lineMove(live, line, 2)}',
          );
  }

  @override
  Future<void> applyPremoveAction(UciPath path) async {
    final action = premoveActionAt(path);
    final value = state.value;
    final live = value?.pathToLiveMove;
    final forecast = value?.forecast;
    if (action == null || live == null || forecast == null) return;
    final line = path.stripPrefix(live);
    switch (action.kind) {
      case PremoveMenuKind.save:
        state = AsyncData(value!.copyWith(forecast: forecast.add(line)));
        await _saveLocalPremoves();
      case PremoveMenuKind.remove:
        removePremovePath(forecast.lines.firstWhere((saved) => saved.contains(line)));
      case PremoveMenuKind.playAndSave:
        final firstPath = UciPath.join(live, UciPath.fromId(line.head!));
        final move = _root.branchAt(firstPath)!.sanMove.move;
        final withLine = line.size >= 3 ? forecast.add(line) : forecast;
        final gameId = GameId((options as Pgn).id.value);
        try {
          await ref.read(boardApiRepositoryProvider).move(gameId, move.uci);
        } catch (_) {
          ref.read(uiEventBusProvider).emit(const ShowErrorEvent('The move was not sent.'));
          return;
        }
        if (!ref.mounted) return;
        _root.promoteAt(firstPath, toMainline: true);
        state = AsyncData(
          state.requireValue.copyWith(forecast: withLine.playMove(move), pathToLiveMove: firstPath),
        );
        _setPath(
          state.requireValue.currentPath,
          shouldRecomputeRootView: true,
          shouldForceShowVariation: true,
        );
        await _saveLocalPremoves();
    }
  }

  void removePremovePath(UciPath path) {
    state = AsyncData(
      state.requireValue.copyWith(forecast: state.requireValue.forecast!.remove(path)),
    );

    _syncForecast();
  }

  void _syncForecast() {
    if (options is Pgn) {
      unawaited(_saveLocalPremoves());
      return;
    }
    final pathToLiveMove = state.requireValue.pathToLiveMove!;

    _gameRepository.saveForecast(
      gameId: (options as ActiveCorrespondenceGame).gameFullId,
      forecast: state.requireValue.forecast!.toApiForecast(
        pathToLiveMove.isEmpty ? _root.view : _root.branchAt(pathToLiveMove)!.view,
      ),
    );
  }

  void updatePgnHeader(String key, String value) {
    final headers = state.requireValue.pgnHeaders.add(key, value);
    state = AsyncData(state.requireValue.copyWith(pgnHeaders: headers));
  }

  @override
  void refreshCurrentBranchOpening() {
    final curState = state.requireValue;
    state = AsyncData(
      curState.copyWith(
        currentNode: AnalysisCurrentNode.fromNode(_root.nodeAt(curState.currentPath)),
        currentBranchOpening: currentBranchOpeningAt(curState.currentPath),
      ),
    );
  }

  /// Makes a full PGN string (including headers and comments) of the current game state.
  String makeExportPgn() {
    final curState = state.requireValue;
    return _root.makePgn(curState.pgnHeaders, curState.pgnRootComments);
  }

  /// Makes a PGN string up to the current node only.
  String makeCurrentNodePgn() {
    final nodes = _root.branchesOn(state.requireValue.currentPath);
    return nodes.map((node) => node.sanMove.san).join(' ');
  }

  Future<void> toggleBookmark() async {
    if (state.hasValue) {
      final game = state.requireValue.archivedGame;
      if (game == null) return;
      final toggledBookmark = !(game.data.bookmarked ?? false);
      await ref.read(accountServiceProvider).setGameBookmark(game.id, bookmark: toggledBookmark);
      if (!ref.mounted) return;
      state = AsyncValue.data(
        state.requireValue.copyWith(
          archivedGame: state.requireValue.archivedGame?.copyWith(
            data: game.data.copyWith(bookmarked: toggledBookmark),
          ),
        ),
      );
    }
  }

  void _setPath(
    UciPath path, {
    bool shouldForceShowVariation = false,
    bool shouldRecomputeRootView = false,

    /// Whether the user is navigating through the moves (as opposed to playing a move).
    bool isNavigating = false,
    bool keepCollapsed = false,
  }) {
    _currentPath = path;
    final curState = state.requireValue;
    final pathChange = curState.currentPath != path;
    final (currentNode, opening) = nodeOpeningAt(_root, path);

    bool pathWasExpanded = false;
    if (pathChange && !keepCollapsed) {
      for (final child in currentNode.children) {
        if (child.isCollapsed) {
          child.isCollapsed = false;
          pathWasExpanded = true;
        }
      }
    }

    // always show variation if the user plays a move
    if (shouldForceShowVariation && currentNode is Branch && currentNode.isCollapsed) {
      _root.updateAt(path, (node) {
        if (node is Branch) node.isCollapsed = false;
      });
    }

    // root view is only used to display move list, so we need to
    // recompute the root view only when the nodelist length changes
    // or a variation is hidden/shown
    final rootView = shouldForceShowVariation || shouldRecomputeRootView || pathWasExpanded
        ? _root.view
        : curState.root;

    final isForward = path.size > curState.currentPath.size;
    if (currentNode is Branch) {
      // normal move feedback
      if (!isNavigating && isForward) {
        final isCheck = currentNode.sanMove.isCheck;
        if (currentNode.sanMove.isCapture) {
          ref.read(moveFeedbackServiceProvider).captureFeedback(curState.variant, check: isCheck);
        } else {
          ref.read(moveFeedbackServiceProvider).moveFeedback(check: isCheck);
        }
      }
      // if navigating and an actually movement occurred, only sound feedback
      else if (pathChange) {
        final soundService = ref.read(soundServiceProvider);
        if (currentNode.sanMove.isCapture) {
          soundService.playCaptureSound(curState.variant);
        } else {
          soundService.play(Sound.move);
        }
      }

      maybeFetchOpeningAt(currentNode, path);

      state = AsyncData(
        curState.copyWith(
          currentPath: path,
          clocks: _getClocks(path),
          isOnMainline: _root.isOnMainline(path),
          currentNode: AnalysisCurrentNode.fromNode(currentNode),
          currentBranchOpening: opening,
          lastMove: currentNode.sanMove.move,
          root: rootView,
        ),
      );
    } else {
      state = AsyncData(
        curState.copyWith(
          currentPath: path,
          clocks: _getClocks(path),
          isOnMainline: _root.isOnMainline(path),
          currentNode: AnalysisCurrentNode.fromNode(currentNode),
          currentBranchOpening: opening,
          lastMove: null,
          root: rootView,
        ),
      );
    }

    if (pathChange) {
      state = AsyncData(state.requireValue.copyWith(engineInThreatMode: false));
      requestEval();
    }
  }

  /// The clock left after each mainline move, null unless every one of them carries a reading.
  IList<Duration>? _getMainlineClocks() {
    final clocks = _root.mainline.map((branch) => branch.clock).toIList();
    return clocks.isEmpty || clocks.any((clock) => clock == null)
        ? null
        : clocks.map((clock) => clock!).toIList();
  }

  /// The clocks to show either side of the board at [path].
  ///
  /// The node holds the clock of the side that has just moved, so the side to move is shown the
  /// clock of its parent — the last reading it had.
  ({Duration? parentClock, Duration? clock}) _getClocks(UciPath path) {
    final node = _root.nodeAt(path);
    final parent = _root.parentAt(path);

    return (
      parentClock: (parent is Branch) ? parent.clock : null,
      clock: (node is Branch) ? node.clock : null,
    );
  }

  @override
  UciPath? get pathKeptOnAnalysisUpdate => state.value?.currentPath;

  @override
  Future<void> requestServerAnalysis([Side? side]) async {
    super.requestServerAnalysis(side ?? options.orientation);
  }

  @override
  Future<void> onServerAnalysisEvent(ServerEvalEvent event) async {
    state = AsyncData(
      state.requireValue.copyWith(
        acplChartData: makeAcplChartData(),
        playersAnalysis: event.analysis != null
            ? (white: event.analysis!.white, black: event.analysis!.black)
            : null,
        root: _root.view,
      ),
    );
  }
}

@freezed
sealed class const AnalysisState._()
    with
        _$AnalysisState,
        AnalysisExplosionMixin,
        EvaluationMixinState<AnalysisState>,
        ServerAnalysisMixinState,
        OpeningExplorerMixinState
    implements CommonAnalysisState {
  @override
  ViewRoot get analysisRoot => root;

  @override
  AnalysisState withThreatMode(bool engineInThreatMode) =>
      copyWith(engineInThreatMode: engineInThreatMode);

  const factory({
    /// The ID of the game if it's a lichess game.
    required GameId? gameId,

    /// The archived game if it's a finished lichess game.
    ExportedGame? archivedGame,

    /// The variant of the analysis.
    required Variant variant,

    /// Immutable view of the whole tree
    required ViewRoot root,

    /// The current node in the analysis view.
    ///
    /// This is an immutable copy of the actual [Node] at the `currentPath`.
    /// We don't want to use [Node.view] here because it'd copy the whole tree
    /// under the current node and it's expensive.
    required AnalysisCurrentNode currentNode,

    /// The path to the current node in the analysis view.
    required UciPath currentPath,

    /// The clocks at the current node, if the analysed game carries any.
    required ({Duration? parentClock, Duration? clock})? clocks,

    /// The clock left after each mainline move, if every one of them carries a reading.
    ///
    /// Read off the tree once, when the analysis is loaded, so moves added since are not part of
    /// it — the same way [archivedGame] holds the game as it was played.
    IList<Duration>? mainlineClocks,

    /// If this is a correspondence game, the path to the last move that has been played.
    required UciPath? pathToLiveMove,

    /// If this is a correspondence game, stores the current set of conditional premoves.
    required Forecast? forecast,

    /// Whether the current path is on the mainline.
    required bool isOnMainline,

    /// The side to display the board from.
    required Side pov,

    /// Whether computer evaluation is allowed for this analysis.
    ///
    /// Acts on both local and server analysis.
    required bool isComputerAnalysisAllowed,

    /// Whether the user has enabled server analysis.
    required bool isServerAnalysisEnabled,

    /// The context that the local engine is initialized with.
    required EvaluationContext evaluationContext,

    /// The last move played.
    Move? lastMove,

    /// Opening of the analysis context (from lichess archived games).
    Opening? contextOpening,

    /// The opening of the current branch.
    Opening? currentBranchOpening,

    /// Optional server analysis to display player stats.
    PlayersAnalysis? playersAnalysis,

    /// Optional game division data, given by the server for finished games (even without server analysis)
    Division? division,

    /// Optional ACPL chart data of the game, coming from lichess server analysis.
    IList<ExternalEval>? acplChartData,

    /// The PGN headers of the game.
    required IMap<String, String> pgnHeaders,

    /// The PGN comments of the game.
    ///
    /// This field is only used with user submitted PGNS.
    IList<PgnComment>? pgnRootComments,

    @Default(false) bool engineInThreatMode,
  }) = _AnalysisState;

  @override
  bool get alwaysRequestCloudEval => false;

  /// The clock left after each mainline move, empty if the game was played without one.
  ///
  /// A lichess game is authoritative about its own clocks; anything else is read off the tree.
  IList<Duration> get chartClocks =>
      archivedGame?.clocks ?? mainlineClocks ?? const IListConst<Duration>([]);

  /// The time spent on each mainline move, empty if the game was played without a clock.
  IList<Duration> get chartMoveTimes =>
      archivedGame?.moveTimes ?? moveTimesFromClocks(mainlineClocks, _pgnClockIncrement);

  /// The increment of a game analysed from a PGN, read off its `TimeControl` header.
  Duration get _pgnClockIncrement {
    final timeControl = pgnHeaders['TimeControl'];
    final increment = timeControl != null && timeControl.contains('+')
        ? int.tryParse(timeControl.split('+').last)
        : null;
    return Duration(seconds: increment ?? 0);
  }

  /// Whether the analysis is for a lichess game.
  bool get isLichessGameAnalysis => gameId != null;

  /// Non-null if server analysis is allowed for this analysis.
  ///
  /// It must be a finished lichess game or an imported game.
  @override
  ServerAnalysisSource? get serverAnalysisSource =>
      gameId != null && (pgnHeaders['Result'] != '*' || archivedGame?.source == .import)
      ? ServerAnalysisSource.game(gameId: gameId!)
      : null;

  /// Whether the user can request server analysis and has not yet done so.
  bool get canRequestServerAnalysis => serverAnalysisSource != null && !hasServerAnalysis;

  /// Whether the server analysis is available.
  bool get hasServerAnalysis => playersAnalysis != null;

  /// Whether an evaluation can be available
  bool hasAvailableEval(EngineEvaluationPrefState prefs) =>
      isEngineAvailable(prefs) ||
      (isComputerAnalysisAllowed && isServerAnalysisEnabled && hasServerAnalysis);

  /// Whether the engine is allowed for this analysis.
  bool get isEngineAllowed => isComputerAnalysisAllowed;

  ViewNode? get liveMoveNode => pathToLiveMove != null
      ? pathToLiveMove!.isEmpty
            ? root
            : root.branchesOn(pathToLiveMove!).last
      : null;

  bool get branchedOffFromLiveMove =>
      forecast != null &&
      pathToLiveMove != null &&
      currentPath != pathToLiveMove &&
      currentPath.contains(pathToLiveMove!);

  /// If the current node branches off from the live move and is not yet saved as a premove,
  /// the part of [AnalysisState.currentPath] that would be saved as a premove line. null otherwise.
  UciPath? get currentPremoveCandidate {
    if (!branchedOffFromLiveMove) {
      return null;
    }

    final candidate = currentPath.stripPrefix(pathToLiveMove!);
    return forecast!.isCandidate(candidate) ? candidate : null;
  }

  IList<PgnCommentShape> get pgnShapes => IList(
    (currentNode.isRoot ? pgnRootComments : currentNode.comments)
        ?.map((comment) => comment.shapes)
        .flattened,
  );

  /// If it's our turn and we have branched off from the main line, this is the move we would play
  /// if we to save the entire current path as a premove line.
  SanMove? get pendingMove => forecast?.onMyTurn == true && branchedOffFromLiveMove
      ? liveMoveNode!.childById(currentPath.stripPrefix(pathToLiveMove!).head!)?.sanMove
      : null;

  IList<UciPath>? get linesForPendingMove =>
      pendingMove != null ? forecast?.linesStartingWith(pendingMove!.move) : null;

  @override
  bool isEngineAvailable(EngineEvaluationPrefState prefs) => isEngineAllowed && prefs.isEnabled;

  @override
  Position get currentPosition => currentNode.position;

  bool get canGoNext => currentNode.hasChild;
  bool get canGoBack => currentPath.size > UciPath.empty.size;

  EngineGaugeParams engineGaugeParams(EngineEvaluationPrefState prefs) => (
    isLocalEngineAvailable: isEngineAvailable(prefs),
    orientation: pov,
    position: currentPosition,
    savedEval: currentNode.eval,
    serverEval: currentNode.serverEval,
    filters: (context: evaluationContext, path: currentPath),
  );
}

@freezed
sealed class const AnalysisCurrentNode._()
    with _$AnalysisCurrentNode
    implements AnalysisCurrentNodeInterface {
  const factory({
    required Position position,
    required bool hasChild,
    required bool isRoot,
    SanMove? sanMove,
    Opening? opening,
    ClientEval? eval,
    IList<PgnComment>? lichessAnalysisComments,
    IList<PgnComment>? startingComments,
    IList<PgnComment>? comments,
    IList<int>? nags,
  }) = _AnalysisCurrentNode;

  factory fromNode(Node node) {
    if (node is Branch) {
      return AnalysisCurrentNode(
        sanMove: node.sanMove,
        position: node.position,
        isRoot: false,
        hasChild: node.children.isNotEmpty,
        opening: node.opening,
        eval: node.eval,
        lichessAnalysisComments: IList(node.lichessAnalysisComments),
        startingComments: IList(node.startingComments),
        comments: IList(node.comments),
        nags: IList(node.nags),
      );
    } else {
      return AnalysisCurrentNode(
        position: node.position,
        hasChild: node.children.isNotEmpty,
        isRoot: node is Root,
        opening: node.opening,
        eval: node.eval,
      );
    }
  }

  /// The evaluation from the PGN comments.
  ///
  /// For now we only trust the eval coming from lichess analysis.
  ExternalEval? get serverEval {
    final pgnEval = lichessAnalysisComments?.firstWhereOrNull((c) => c.eval != null)?.eval;
    return pgnEval != null
        ? ExternalEval(
            cp: pgnEval.pawns != null ? cpFromPawns(pgnEval.pawns!) : null,
            mate: pgnEval.mate,
            depth: pgnEval.depth,
          )
        : null;
  }
}
