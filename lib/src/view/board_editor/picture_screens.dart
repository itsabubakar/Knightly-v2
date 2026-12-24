import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/board_editor/board_vision.dart';
import 'package:lichess_mobile/src/model/board_scan/board_scan.dart' show placementToFen;
import 'package:lichess_mobile/src/model/board_scan/board_scanner.dart';
import 'package:lichess_mobile/src/model/board_scan/picture_read.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/eval.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/settings/board_preferences.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/service/shared_pgn_service.dart' show sharedPosition;
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/board_editor/board_editor_screen.dart';
import 'package:lichess_mobile/src/view/book/book_board_panel.dart';
import 'package:lichess_mobile/src/view/offline_computer/offline_computer_game_screen.dart';
import 'package:lichess_mobile/src/view/training/new_puzzle_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/board.dart';
import 'package:lichess_mobile/src/widgets/board_thumbnail.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

final _logger = Logger('PictureScreens');

/// The largest side of a picture handed to the board readers: twice what the photo model reads,
/// without decoding a full camera picture.
const _maxPictureSide = 1288.0;

/// How likely the side to play must be to win after the engine's best move for a position to be a
/// puzzle (about +1.5).
const _clearWin = 0.25;

/// Whether the engine's [line] wins for the side to play in [position].
bool _wins(Position position, PvData line) => line.winningChances(position.turn) >= _clearWin;

/// What to do with [position]: make it a puzzle (from [source], played out as [setup], [answer] and
/// [line] say, see [NewPuzzleScreen]), analyse it, play it out, copy its FEN. With [replacing], the
/// puzzle screen replaces the current one (the picture's).
Future<void> showPositionSheet(
  BuildContext context,
  Position position, {
  PuzzleSource? source,
  PuzzleSetup? setup,
  Move? answer,
  IList<String> line = const IListConst([]),
  bool replacing = false,
}) {
  final navigator = Navigator.of(context);
  final fen = position.fen;
  return showAdaptiveBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                position.turn == Side.white ? 'White to play' : 'Black to play',
                style: const TextStyle(fontFamily: Mono.serif, fontSize: 21),
              ),
            ),
            _SheetRow(
              key: const ValueKey('picture-make-puzzle'),
              icon: Icons.extension_outlined,
              title: 'Make it a puzzle',
              subtitle: const Text('Comes back until you know it'),
              onTap: () {
                final route = NewPuzzleScreen.buildRoute(
                  fen: fen,
                  source: source,
                  setup: setup,
                  answer: answer,
                  line: line,
                );
                replacing ? navigator.pushReplacement(route) : navigator.push(route);
              },
            ),
            _SheetRow(
              key: const ValueKey('picture-analyse'),
              icon: Icons.biotech,
              title: 'Analyse',
              subtitle: const Text('Engine and explorer from here'),
              onTap: () => navigator.push(
                AnalysisScreen.buildRoute(
                  AnalysisOptions.pgn(
                    id: const StringId('picture'),
                    orientation: position.turn,
                    pgn: '[SetUp "1"]\n[FEN "$fen"]\n\n*',
                    variant: Variant.standard,
                    isComputerAnalysisAllowed: true,
                  ),
                ),
              ),
            ),
            _SheetRow(
              key: const ValueKey('picture-play'),
              icon: Icons.memory,
              title: 'Play it out',
              subtitle: const Text('Against the computer, from here'),
              onTap: () => navigator.push(
                OfflineComputerGameScreen.buildRoute(
                  initialVariant: Variant.standard,
                  initialFen: fen,
                ),
              ),
            ),
            _SheetRow(
              key: const ValueKey('picture-copy-fen'),
              icon: Icons.copy,
              title: 'Copy FEN',
              subtitle: Text(
                fen,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontFamily: Mono.mono, fontSize: 11),
              ),
              onTap: () {
                unawaited(Clipboard.setData(ClipboardData(text: fen)));
                showSnackBar(navigator.context, 'FEN copied.');
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}

/// The "From a picture" sheet: pictures from the gallery (one or several), a photo, or a FEN
/// pasted. Each picture is read on the phone, checked, then made a puzzle (or analysed...).
Future<void> showFromPictureSheet(BuildContext context) {
  final navigator = Navigator.of(context);
  Future<void> fromGallery() async {
    final List<XFile> files;
    try {
      files = await ImagePicker().pickMultiImage(
        maxWidth: _maxPictureSide,
        maxHeight: _maxPictureSide,
        requestFullMetadata: false,
      );
    } catch (e, st) {
      _logger.warning('Could not pick pictures:', e, st);
      return;
    }
    if (files.isEmpty) return;
    final pictures = [for (final file in files) await file.readAsBytes()];
    if (navigator.mounted) await openPictures(navigator, pictures);
  }

  Future<void> fromCamera() async {
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: _maxPictureSide,
        maxHeight: _maxPictureSide,
        requestFullMetadata: false,
      );
    } catch (e, st) {
      _logger.warning('Could not take a photo:', e, st);
      return;
    }
    if (file == null) return;
    final picture = await file.readAsBytes();
    if (navigator.mounted) {
      await navigator.pushHidingTabBar(PictureScreen.buildRoute(picture: picture, photo: true));
    }
  }

  Future<void> paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    // A FEN, or a PGN with one (a Chess Tempo problem copied), read as when shared.
    final shared = sharedPosition(text);
    if (!navigator.mounted) return;
    if (shared == null) {
      showSnackBar(navigator.context, 'Nothing to paste: copy a FEN or a PGN with a FEN first.');
      return;
    }
    await navigator.pushHidingTabBar(
      NewPuzzleScreen.buildRoute(
        fen: shared.position.fen,
        source: shared.source,
        setup: shared.setup,
        answer: shared.answer,
        line: shared.line,
      ),
    );
  }

  return showAdaptiveBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (context) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('From a picture', style: TextStyle(fontFamily: Mono.serif, fontSize: 21)),
            ),
            _SheetRow(
              key: const ValueKey('picture-gallery'),
              icon: Icons.photo_library_outlined,
              title: 'Choose from the gallery',
              subtitle: const Text('One screenshot, or several at once'),
              onTap: () => unawaited(fromGallery()),
            ),
            _SheetRow(
              key: const ValueKey('picture-camera'),
              icon: Icons.photo_camera_outlined,
              title: 'Take a photo',
              subtitle: const Text('Of a book, a screen or a real board'),
              onTap: () => unawaited(fromCamera()),
            ),
            _SheetRow(
              key: const ValueKey('picture-paste'),
              icon: Icons.content_paste,
              title: 'Paste',
              subtitle: const Text('A FEN copied from another app'),
              onTap: () => unawaited(paste()),
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}

/// Opens [pictures] (shared into the app, or picked): one is read and checked on its own screen,
/// several in a list.
Future<void> openPictures(NavigatorState navigator, List<Uint8List> pictures) async {
  if (pictures.isEmpty) return;
  await navigator.pushHidingTabBar(
    pictures.length == 1
        ? PictureScreen.buildRoute(picture: pictures.first)
        : PicturesScreen.buildRoute(pictures: pictures),
  );
}

/// The position of a board read, with [toPlay] to play, or null if it isn't a legal one.
Position? _positionOf(String placement, Side toPlay) {
  try {
    return Chess.fromSetup(
      Setup.parseFen(placementToFen(placement, toPlay == Side.white ? 'w' : 'b')),
    );
  } catch (_) {
    return null;
  }
}

String _pieceName(Piece piece) => '${piece.color.name} ${piece.role.name}';

/// "a6", "a6 and h1", "a6, c3 and h1".
String _squaresList(Iterable<String> squares) {
  final list = squares.toList();
  if (list.length < 2) return list.join();
  return '${list.sublist(0, list.length - 1).join(', ')} and ${list.last}';
}

enum _Step() {
  reading,

  /// No board found by the screenshot reader, and the photo reader's model not on the phone.
  notFound,
  downloading,
  check,
  fix,
}

/// A picture's board: read on the phone (the picture shown meanwhile), then checked: the squares
/// the reader isn't sure of are circled, the side to play is set, a square can be fixed. Then
/// what to do with the position: make it a puzzle, analyse it, play it out, copy its FEN.
///
/// With [read], the picture was read already (in the list of several pictures). With [pick], the
/// checked position's FEN is popped instead.
class const PictureScreen({
  required final Uint8List picture,
  final PictureRead? read,
  final bool pick = false,

  /// A photo taken with the camera rather than a screenshot.
  final bool photo = false,
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<void> buildRoute({required Uint8List picture, bool photo = false}) =>
      buildScreenRoute(
        screen: PictureScreen(picture: picture, photo: photo),
      );

  /// The route of a picture already [read], to check it: pops its FEN.
  static Route<String?> buildCheckRoute({required Uint8List picture, required PictureRead read}) =>
      buildScreenRoute(
        screen: PictureScreen(picture: picture, read: read, pick: true),
      );

  @override
  ConsumerState<PictureScreen> createState() => _PictureScreenState();
}

class _PictureScreenState()
    extends ConsumerState<PictureScreen>
    with SingleTickerProviderStateMixin {
  _Step _step = _Step.reading;

  /// The line sweeping over the picture while it's read.
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  /// Where the board was found in the picture, outlined for a moment before it's checked.
  PictureBox? _box;
  late final ChessboardController _board;

  /// The board as read (and fixed): the placement, the squares still to check, the side at the
  /// bottom.
  PictureRead? _read;
  Side _toPlay = Side.white;

  /// The square being fixed.
  String? _fixing;

  @override
  void initState() {
    super.initState();
    _board = ChessboardController(game: _gameData());
    if (widget.read case final read?) {
      _setRead(read);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_readPicture());
      });
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    _board.dispose();
    super.dispose();
  }

  GameData _gameData() {
    final prefs = ref.read(boardPreferencesProvider);
    final placement = _read?.placement ?? kEmptyBoardFEN;
    return buildGameData(
      fen: '$placement w - - 0 1',
      variant: Variant.standard,
      position: Chess.initial,
      playerSide: PlayerSide.none,
      castlingMethod: prefs.castlingMethod,
      boardHighlights: false,
    );
  }

  void _setRead(PictureRead read) {
    _read = read;
    _toPlay = read.bottom;
    _step = _Step.check;
    _board.updatePosition(_gameData(), animate: false, resetPremove: true);
  }

  Future<void> _readPicture() async {
    setState(() {
      _step = _Step.reading;
      _box = null;
    });
    _sweep.repeat();
    final service = ref.read(boardVisionServiceProvider);
    final photoReady = await service.isModelReady();
    if (!mounted) return;
    final found = await readPicture(
      widget.picture,
      scanner: ref.read(boardScannerProvider),
      photoReader: photoReady ? ref.read(boardReaderProvider) : null,
    );
    if (!mounted) return;
    if (found?.box case final box?) {
      // The board found, outlined a moment: the right one, not an ad or a thumbnail.
      setState(() => _box = box);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (!mounted) return;
    }
    _sweep.stop();
    setState(() => found == null ? _step = _Step.notFound : _setRead(found.read));
  }

  Future<void> _downloadPhotoReader() async {
    setState(() => _step = _Step.downloading);
    final ready = await ref.read(boardVisionServiceProvider).downloadModel();
    if (!mounted) return;
    if (ready) {
      await _readPicture();
    } else {
      setState(() => _step = _Step.notFound);
      showSnackBar(context, 'Could not download the photo reader.', type: SnackBarType.error);
    }
  }

  /// The position set up by hand in the board editor, from [fen] (the board read, if any).
  Future<void> _byHand(String? fen) async {
    final picked = await Navigator.of(context).push(
      BoardEditorScreen.buildPickRoute((
        initialVariant: Variant.standard,
        initialFen: fen,
        initialOrientation: _read?.bottom,
      )),
    );
    if (picked == null || !mounted) return;
    final parts = picked.split(' ');
    setState(() {
      _setRead((
        placement: parts.first,
        bottom: _read?.bottom ?? Side.white,
        unsure: const IMapConst<String, double>({}),
        byPhotoReader: false,
      ));
      if (parts.length > 1) _toPlay = parts[1] == 'b' ? Side.black : Side.white;
    });
  }

  void _turnRound() {
    final read = _read;
    if (read == null) return;
    setState(() {
      _setRead(turnedRound(read));
      _fixing = null;
    });
  }

  /// Starts fixing [square], or the first square to check.
  void _fix([String? square]) {
    final read = _read;
    if (read == null) return;
    setState(() {
      _step = _Step.fix;
      _fixing = square ?? read.unsure.keys.firstOrNull;
    });
  }

  /// Puts [piece] (null: nothing) on the square being fixed, then goes to the next one to check.
  void _place(Piece? piece) {
    final read = _read;
    final square = _fixing;
    if (read == null || square == null) return;
    final board = Board.parseFen(read.placement);
    final at = Square.fromName(square);
    final placed = piece == null ? board.removePieceAt(at) : board.setPieceAt(at, piece);
    final unsure = read.unsure.remove(square);
    setState(() {
      _read = (
        placement: placed.fen,
        bottom: read.bottom,
        unsure: unsure,
        byPhotoReader: read.byPhotoReader,
      );
      _fixing = unsure.keys.firstOrNull ?? square;
    });
    _board.updatePosition(_gameData(), animate: false, resetPremove: true);
  }

  void _tapSquare(Offset at, double size) {
    final read = _read;
    if (read == null || (_step != _Step.check && _step != _Step.fix)) return;
    var file = (at.dx / size * 8).floor().clamp(0, 7);
    var rank = 7 - (at.dy / size * 8).floor().clamp(0, 7);
    if (read.bottom == Side.black) {
      file = 7 - file;
      rank = 7 - rank;
    }
    _fix('${'abcdefgh'[file]}${rank + 1}');
  }

  Future<void> _right() async {
    final read = _read;
    if (read == null) return;
    final position = _positionOf(read.placement, _toPlay);
    if (position == null) {
      showSnackBar(
        context,
        "This isn't a legal position: fix it first (a king missing, or the side not to play in "
        'check).',
        type: SnackBarType.error,
      );
      return;
    }
    if (widget.pick) {
      Navigator.of(context).pop(position.fen);
      return;
    }
    await _whatNext(position);
  }

  /// What to do with the position: make it a puzzle, analyse it, play it out, copy its FEN.
  Future<void> _whatNext(Position position) =>
      showPositionSheet(context, position, replacing: true);

  @override
  Widget build(BuildContext context) {
    // Keeps the readers' models while the screen is open.
    ref.watch(boardScannerProvider);
    ref.watch(boardReaderProvider);
    final scheme = ColorScheme.of(context);
    final read = _read;
    final settings = ref
        .watch(boardPreferencesProvider)
        .toBoardSettings(Variant.standard, appBrightness: Theme.of(context).brightness)
        .copyWith(enablePremoves: false);
    final screen = MediaQuery.sizeOf(context);
    final size = math.min(screen.width - 32, screen.height * 0.45);
    final fixing = _step == _Step.fix ? _fixing : null;
    final fixingPiece = fixing != null && read != null
        ? Board.parseFen(read.placement).pieceAt(Square.fromName(fixing))
        : null;
    final source = widget.photo ? 'From a photo' : 'From a screenshot';

    final (String title, String subtitle) = switch (_step) {
      _Step.reading when _box != null => (
        'Reading the board…',
        'Found a board · reading its 64 squares',
      ),
      _Step.reading => ('Reading the board…', 'Looking for the board in the picture'),
      _Step.notFound => (
        "Couldn't find a board in this picture",
        'Set it up by hand, or try the photo reader, made for photos of real boards',
      ),
      _Step.downloading => (
        'Getting the photo reader…',
        'A $boardVisionModelSizeMB download, once',
      ),
      _Step.check when read != null && read.byPhotoReader => (
        'Is this the position?',
        'Read by the photo reader · check every square',
      ),
      _Step.check when read != null && read.unsure.isNotEmpty => (
        'Is this the position?',
        '${read.unsure.length} ${read.unsure.length == 1 ? 'square' : 'squares'} to check: '
            '${_squaresList(read.unsure.keys)}, circled',
      ),
      _Step.check => ('Is this the position?', 'Read with confidence'),
      _Step.fix when fixing == null => ('Fix a square', 'Tap the square to change'),
      _Step.fix => (
        "What's on $fixing?",
        [
          if (fixingPiece != null) 'Read as a ${_pieceName(fixingPiece)}' else 'Read as empty',
          if (read?.unsure[fixing!] case final sure?) '${(sure * 100).round()} % sure',
        ].join(' · '),
      ),
    };

    final status = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            key: const ValueKey('picture-title'),
            style: const TextStyle(fontFamily: Mono.serif, fontSize: 21),
          ),
          Text(
            subtitle,
            key: const ValueKey('picture-status'),
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );

    final Widget body;
    if (_step case _Step.reading || _Step.notFound || _Step.downloading) {
      final service = ref.watch(boardVisionServiceProvider);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          status,
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              // The picture at its own size, scaled to fit: the overlay's fractions match it.
              child: FittedBox(
                child: Stack(
                  children: [
                    Image.memory(
                      widget.picture,
                      errorBuilder: (_, _, _) => const SizedBox(width: 300, height: 300),
                    ),
                    if (_step == _Step.reading)
                      Positioned.fill(
                        child: CustomPaint(
                          key: const ValueKey('picture-sweep'),
                          painter: _SweepPainter(
                            progress: _sweep,
                            box: _box,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (_step == _Step.reading)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_step == _Step.downloading)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: ValueListenableBuilder<double>(
                valueListenable: service.downloadProgress,
                builder: (context, progress, _) => LinearProgressIndicator(value: progress),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              'On the phone · nothing is uploaded',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
          SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: switch (_step) {
              _Step.notFound => Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('picture-by-hand'),
                      onPressed: () => unawaited(_byHand(null)),
                      child: const Text('Set it up by hand'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('picture-photo-reader'),
                      onPressed: () => unawaited(_downloadPhotoReader()),
                      child: const Text('Try the photo reader'),
                    ),
                  ),
                ],
              ),
              _ => OutlinedButton(
                key: const ValueKey('picture-cancel'),
                onPressed: () => Navigator.of(context).pop(),
                child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
              ),
            },
          ),
        ],
      );
    } else {
      body = ListView(
        children: [
          status,
          Center(
            child: GestureDetector(
              key: const ValueKey('picture-board'),
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) => _tapSquare(details.localPosition, size),
              child: AbsorbPointer(
                child: BoardWidget(
                  size: size,
                  orientation: read?.bottom ?? Side.white,
                  settings: settings,
                  controller: _board,
                  shapes: {
                    if (read != null)
                      for (final square in read.unsure.keys)
                        if (square != fixing)
                          Circle(
                            color: scheme.error.withValues(alpha: 0.8),
                            orig: Square.fromName(square),
                          ),
                    if (fixing != null)
                      Circle(color: scheme.primary, orig: Square.fromName(fixing)),
                  },
                ),
              ),
            ),
          ),
          if (_step == _Step.fix) ...[
            const SizedBox(height: 16),
            _Palette(
              side: Side.black,
              pieceAssets: settings.pieceAssets,
              selected: fixingPiece,
              emptySelected: fixing != null && fixingPiece == null,
              onPick: _place,
            ),
            const SizedBox(height: 4),
            _Palette(
              side: Side.white,
              pieceAssets: settings.pieceAssets,
              selected: fixingPiece,
              emptySelected: false,
              onPick: _place,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('picture-editor'),
                      onPressed: read == null
                          ? null
                          : () => unawaited(
                              _byHand(
                                placementToFen(read.placement, _toPlay == Side.white ? 'w' : 'b'),
                              ),
                            ),
                      child: const Text('Board editor'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('picture-fix-done'),
                      onPressed: () => setState(() {
                        _step = _Step.check;
                        _fixing = null;
                      }),
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (read != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
              child: Text(
                'TO PLAY',
                style: TextStyle(
                  fontSize: 12,
                  letterSpacing: 1,
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<Side>(
                key: const ValueKey('picture-to-play'),
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: Side.white,
                    label: Text('White', key: ValueKey('picture-to-play-white')),
                  ),
                  ButtonSegment(
                    value: Side.black,
                    label: Text('Black', key: ValueKey('picture-to-play-black')),
                  ),
                ],
                selected: {_toPlay},
                onSelectionChanged: (values) => setState(() => _toPlay = values.first),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                '${read.bottom == Side.white ? "Seen from White's side" : "Seen from Black's side"}'
                ' · castling: ${castlingLine(read.placement)}',
                key: const ValueKey('picture-seen-from'),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('picture-fix'),
                      onPressed: () => _fix(),
                      child: const Text('Fix a square'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('picture-right'),
                      onPressed: () => unawaited(_right()),
                      child: const Text("It's right"),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      );
    }

    return PlatformScaffold(
      appBar: PlatformAppBar(
        leading: _step == _Step.fix
            ? IconButton(
                key: const ValueKey('picture-fix-back'),
                icon: const Icon(Icons.arrow_back),
                onPressed: () => setState(() {
                  _step = _Step.check;
                  _fixing = null;
                }),
              )
            : IconButton(
                key: const ValueKey('picture-close'),
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
        title: Text(fixing != null ? 'Fix $fixing' : source),
        actions: [
          if (_step == _Step.check)
            IconButton(
              key: const ValueKey('picture-flip'),
              tooltip: 'Turn the board round',
              icon: const Icon(Icons.swap_vert),
              onPressed: _turnRound,
            ),
        ],
      ),
      body: body,
    );
  }
}

/// Over the picture being read: the board found outlined ([box], once found), and a line sweeping
/// down over it (over the whole picture before).
class _SweepPainter({
  required final Animation<double> progress,
  required final PictureBox? box,
  required final Color color,
}) extends CustomPainter {
  this : super(repaint: progress);

  @override
  void paint(Canvas canvas, Size size) {
    final box = this.box;
    final area = box == null
        ? Offset.zero & size
        : Rect.fromLTRB(
            box.left * size.width,
            box.top * size.height,
            box.right * size.width,
            box.bottom * size.height,
          );
    final line = math.max(2.0, size.shortestSide / 150);
    if (box != null) {
      canvas.drawRect(
        area,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = line * 1.5
          ..color = color,
      );
    }
    final y = area.top + area.height * progress.value;
    canvas.drawRect(
      Rect.fromLTRB(area.left, y - area.height * 0.08, area.right, y),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0), color.withValues(alpha: 0.35)],
        ).createShader(Rect.fromLTRB(area.left, y - area.height * 0.08, area.right, y)),
    );
    canvas.drawLine(
      Offset(area.left, y),
      Offset(area.right, y),
      Paint()
        ..color = color
        ..strokeWidth = line,
    );
  }

  @override
  bool shouldRepaint(_SweepPainter old) => old.box != box || old.color != color;
}

/// A row of the sheets: an icon, a title, a line under it, and a chevron. The sheet is closed
/// before [onTap].
class const _SheetRow({
  required final IconData icon,
  required final String title,
  required final Widget subtitle,
  required final VoidCallback onTap,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title, style: Styles.bold),
    subtitle: subtitle,
    trailing: const Icon(Icons.chevron_right),
    onTap: () {
      Navigator.of(context).pop();
      onTap();
    },
  );
}

/// The pieces of one [side] to put on the square being fixed; Black's row ends with ✕ (empty).
class const _Palette({
  required final Side side,
  required final PieceAssets pieceAssets,
  required final Piece? selected,
  required final bool emptySelected,
  required final void Function(Piece?) onPick,
}) extends StatelessWidget {
  static const _roles = [Role.king, Role.queen, Role.rook, Role.bishop, Role.knight, Role.pawn];

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    BoxDecoration frame(bool on) => BoxDecoration(
      border: Border.all(color: on ? scheme.primary : Colors.transparent, width: 2),
      borderRadius: Mono.radius,
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final role in _roles)
          if (Piece(color: side, role: role) case final piece)
            InkWell(
              key: ValueKey('picture-piece-${piece.fenChar}'),
              onTap: () => onPick(piece),
              child: Container(
                width: 44,
                height: 44,
                padding: const EdgeInsets.all(4),
                decoration: frame(selected == piece),
                child: Image(image: pieceAssets[piece.kind]!),
              ),
            ),
        if (side == Side.black)
          InkWell(
            key: const ValueKey('picture-piece-empty'),
            onTap: () => onPick(null),
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: frame(emptySelected),
              child: const Icon(Icons.close),
            ),
          )
        else
          const SizedBox(width: 44),
      ],
    );
  }
}

/// A picture in the list of several, as far as it's got.
sealed class const _Item();

class const _Reading() extends _Item;

class const _NoBoard() extends _Item;

/// Read, with squares to check (or read by the photo reader): waits for the user.
class const _ToCheck(final PictureRead read) extends _Item;

class const _Solving(final Position position) extends _Item;

/// Solved: the engine's [move] and its [line], winning or not.
class const _Solved(final Position position, final Move move, final PvData line) extends _Item;

/// The engine found no move (a misread position, or the game is over).
class const _NoMove(final Position position) extends _Item;

/// Several pictures shared or picked at once: each is read and solved in turn, and the list shows
/// what needs the user: a square to check, a position without a clear win. Then the ticked ones
/// are saved as puzzles together.
class const PicturesScreen({required final List<Uint8List> pictures, super.key})
    extends ConsumerStatefulWidget {
  static Route<void> buildRoute({required List<Uint8List> pictures}) =>
      buildScreenRoute(screen: PicturesScreen(pictures: pictures));

  @override
  ConsumerState<PicturesScreen> createState() => _PicturesScreenState();
}

class _PicturesScreenState() extends ConsumerState<PicturesScreen> {
  late final List<Uint8List> _pictures = [...widget.pictures];
  late final List<_Item> _items = [for (final _ in widget.pictures) const _Reading()];
  final Set<int> _ticked = {};
  PuzzleSource _source = PuzzleSource.chessTempo;
  bool _working = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // After the first frame: the engine's provider can't change while building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_work());
    });
  }

  /// Reads, then solves, the pictures waiting, one at a time.
  Future<void> _work() async {
    if (_working) return;
    _working = true;
    try {
      while (mounted) {
        final i = _items.indexWhere((item) => item is _Reading || item is _Solving);
        if (i < 0) break;
        switch (_items[i]) {
          case _Reading():
            final photoReady = await ref.read(boardVisionServiceProvider).isModelReady();
            if (!mounted) return;
            final read = (await readPicture(
              _pictures[i],
              scanner: ref.read(boardScannerProvider),
              photoReader: photoReady ? ref.read(boardReaderProvider) : null,
            ))?.read;
            if (!mounted) return;
            final position = read == null ? null : _positionOf(read.placement, read.bottom);
            setState(() {
              _items[i] = switch (read) {
                null => const _NoBoard(),
                // From a screenshot of a puzzle, the side to play is the side at the bottom.
                _ when read.unsure.isEmpty && !read.byPhotoReader && position != null => _Solving(
                  position,
                ),
                _ => _ToCheck(read),
              };
            });
          case _Solving(:final position):
            final best = position.isGameOver
                ? null
                : await findBest(
                    ref,
                    position,
                    id: 'pictures-$i',
                    searchTime: const Duration(seconds: 4),
                  );
            if (!mounted) return;
            setState(() {
              if (best == null) {
                _items[i] = _NoMove(position);
              } else {
                _items[i] = _Solved(position, best.move, best.line);
                // Kept even when it only holds the balance: defending is a puzzle too.
                _ticked.add(i);
              }
            });
          default:
        }
      }
    } finally {
      _working = false;
    }
  }

  Future<void> _check(int i, PictureRead read) async {
    final fen = await Navigator.of(context)
        .push(PictureScreen.buildCheckRoute(picture: _pictures[i], read: read));
    if (fen == null || !mounted) return;
    setState(() => _items[i] = _Solving(Chess.fromSetup(Setup.parseFen(fen))));
    unawaited(_work());
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final puzzles = ref.read(importedPuzzlesProvider);
    var saved = 0;
    for (final i in _ticked.toList()..sort()) {
      if (_items[i] case _Solved(:final position, :final move)) {
        if (await puzzles.save(position: position, answer: move, source: _source)) saved++;
      }
    }
    if (!mounted) return;
    if (saved == 0) {
      setState(() => _saving = false);
      showSnackBar(context, 'Sign in to keep puzzles.');
      return;
    }
    await Navigator.of(context)
        .pushReplacement(PuzzleSavedScreen.buildRoute(count: saved, source: _source));
  }

  String _label(Position position, Move move) {
    final san = position.makeSan(move).$2;
    return position.turn == Side.white
        ? '${position.fullmoves}. $san'
        : '${position.fullmoves}… $san';
  }

  @override
  Widget build(BuildContext context) {
    // Keeps the readers' models while the list is open.
    ref.watch(boardScannerProvider);
    ref.watch(boardReaderProvider);
    final scheme = ColorScheme.of(context);
    final positions = _items.where((item) => item is! _NoBoard && item is! _Reading).length;
    final waiting = _items.where((item) => item is _Reading || item is _Solving).length;
    final ticked = _ticked.where((i) => _items[i] is _Solved).length;
    String toPlay(Side side) => side == Side.white ? 'White to play' : 'Black to play';

    return PlatformScaffold(
      appBar: PlatformAppBar(
        leading: IconButton(
          key: const ValueKey('pictures-close'),
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text('${_pictures.length} pictures'),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    '$positions ${positions == 1 ? 'position' : 'positions'}.',
                    key: const ValueKey('pictures-title'),
                    style: const TextStyle(fontFamily: Mono.serif, fontSize: 26),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                  child: Text(
                    waiting > 0
                        ? 'Reading and solving on the phone · $waiting to go'
                        : 'Solutions by Stockfish · from ${_source.label}',
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final source in PuzzleSource.values)
                        ChoiceChip(
                          key: ValueKey('pictures-from-${source.name}'),
                          label: Text(source.label),
                          selected: _source == source,
                          onSelected: (_) => setState(() => _source = source),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                for (final (i, item) in _items.indexed)
                  switch (item) {
                    _Reading() => ListTile(
                      key: ValueKey('pictures-$i'),
                      leading: const BoardThumbnail.loading(size: 48),
                      title: const Text('Reading…'),
                      subtitle: Text('Picture ${i + 1}'),
                    ),
                    _NoBoard() => ListTile(
                      key: ValueKey('pictures-$i'),
                      leading: Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        color: scheme.surfaceContainerHighest,
                        child: const Text('?'),
                      ),
                      title: const Text('No board found', style: Styles.bold),
                      subtitle: Text('Picture ${i + 1}'),
                      trailing: IconButton(
                        key: ValueKey('pictures-$i-remove'),
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => setState(() {
                          _pictures.removeAt(i);
                          _items.removeAt(i);
                          final shifted = {
                            for (final t in _ticked)
                              if (t > i) t - 1 else if (t < i) t,
                          };
                          _ticked
                            ..clear()
                            ..addAll(shifted);
                        }),
                      ),
                    ),
                    _ToCheck(:final read) => ListTile(
                      key: ValueKey('pictures-$i'),
                      leading: BoardThumbnail(
                        size: 48,
                        orientation: read.bottom,
                        fen: placementToFen(read.placement, 'w'),
                      ),
                      title: Text(
                        read.byPhotoReader
                            ? 'Check the position'
                            : read.unsure.length == 1
                            ? 'Check 1 square'
                            : 'Check ${read.unsure.length} squares',
                        style: Styles.bold.copyWith(color: scheme.error),
                      ),
                      subtitle: const Text('Tap to check'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => unawaited(_check(i, read)),
                    ),
                    _Solving(:final position) => ListTile(
                      key: ValueKey('pictures-$i'),
                      leading: BoardThumbnail(
                        size: 48,
                        orientation: position.turn,
                        fen: position.fen,
                      ),
                      title: Text(toPlay(position.turn), style: Styles.bold),
                      subtitle: const Text('Finding the solution…'),
                    ),
                    _NoMove(:final position) => ListTile(
                      key: ValueKey('pictures-$i'),
                      leading: BoardThumbnail(
                        size: 48,
                        orientation: position.turn,
                        fen: position.fen,
                      ),
                      title: Text(toPlay(position.turn), style: Styles.bold),
                      subtitle: const Text('No move to find here'),
                    ),
                    _Solved(:final position, :final move, :final line) => CheckboxListTile.adaptive(
                      key: ValueKey('pictures-$i'),
                      value: _ticked.contains(i),
                      onChanged: _saving
                          ? null
                          : (on) => setState(() => on == true ? _ticked.add(i) : _ticked.remove(i)),
                      secondary: BoardThumbnail(
                        size: 48,
                        orientation: position.turn,
                        fen: position.fen,
                      ),
                      title: Text(toPlay(position.turn), style: Styles.bold),
                      subtitle: Text(
                        _wins(position, line)
                            ? '${_label(position, move)} · ready'
                            : '${_label(position, move)} · holds the balance (${line.evalString})',
                      ),
                    ),
                  },
              ],
            ),
          ),
          SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: FilledButton(
              key: const ValueKey('pictures-save'),
              onPressed: ticked == 0 || _saving ? null : () => unawaited(_save()),
              child: Text(ticked == 1 ? 'Save 1 puzzle' : 'Save $ticked puzzles'),
            ),
          ),
        ],
      ),
    );
  }
}
