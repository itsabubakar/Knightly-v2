import 'dart:async';

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/book/book_converter.dart';
import 'package:lichess_mobile/src/model/book/book_import.dart';
import 'package:lichess_mobile/src/model/book/epub_reader.dart';
import 'package:lichess_mobile/src/model/settings/board_preferences.dart';
import 'package:lichess_mobile/src/model/study/study.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/study/study_screen.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// A book read and converted: its title, author and introduction, and its games.
typedef _Book = ({String title, String author, String intro, IList<BookGame> games});

/// Reads the EPUB [bytes] and finds its games (in a background isolate: a book is big).
_Book _readBook(Uint8List bytes) {
  final book = readEpub(bytes);
  final games = findBookGames(book.blocks);
  // The book's text before its first game's part or title: its introduction.
  final intro = book.blocks.takeWhile((b) => !b.heading).map((b) => b.text).take(20).join('\n\n');
  return (title: book.title, author: book.author, intro: intro, games: games);
}

/// The import of a DRM-free EPUB book as a lichess study: pick the book, Knightly reads the chess
/// out of it, the user checks the games and fixes what it couldn't read, then it uploads a chapter
/// per game.
class const BookImportScreen({
  /// A book already chosen (from the library): its file's name and bytes. The user picks one when
  /// null.
  final ({String name, Uint8List bytes})? book,
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute({({String name, Uint8List bytes})? book}) =>
      buildScreenRoute(screen: BookImportScreen(book: book));

  @override
  ConsumerState<BookImportScreen> createState() => _BookImportScreenState();
}

/// The filters of the games list.
enum _Filter(final String label) {
  all('All'),
  needLook('Need a look'),
  leftOut('Left out'),
}

class _BookImportScreenState() extends ConsumerState<BookImportScreen> {
  bool _reading = false;
  String? _error;
  _Book? _book;
  List<BookGame> _games = [];
  Set<int> _leftOut = {};
  bool _introChapter = true;
  bool _sideLines = true;
  _Filter _filter = _Filter.needLook;

  /// Choosing the study: its name and who sees it.
  bool _naming = false;
  final _name = TextEditingController();
  StudyVisibility _visibility = StudyVisibility.private;

  @override
  void initState() {
    super.initState();
    if (widget.book case final book?) unawaited(_read(book.name, book.bytes));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final file = await FilePicker.pickFile(type: .custom, allowedExtensions: ['epub']);
    if (file == null) return;
    final bytes = Uint8List.fromList(
      await file.readAsByteStream().fold<List<int>>([], (all, chunk) => all..addAll(chunk)),
    );
    await _read(file.name, bytes);
  }

  Future<void> _read(String fileName, Uint8List bytes) async {
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      final book = await compute(_readBook, bytes);
      if (!mounted) return;
      setState(() {
        _book = book;
        _games = book.games.toList();
        _leftOut = {};
        _name.text = book.title.isEmpty ? (fileName.replaceAll('.epub', '')) : book.title;
        _filter = book.games.any((g) => g.problem != null) ? _Filter.needLook : _Filter.all;
      });
    } on EpubException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = "Knightly couldn't read this book.");
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  IList<BookChapter> _chapters() => bookChapters(
    _games.toIList(),
    intro: _book?.intro ?? '',
    introChapter: _introChapter,
    sideLines: _sideLines,
    leftOut: _leftOut.toISet(),
  );

  Future<void> _openGame(int index) async {
    final result = await Navigator.of(context).push<({List<BookGame> games, Set<int> leftOut})>(
      BookPreviewScreen.buildRoute(games: _games, index: index, leftOut: _leftOut),
    );
    if (result != null && mounted) {
      setState(() {
        _games = result.games;
        _leftOut = result.leftOut;
      });
    }
  }

  Future<void> _upload() async {
    final book = _book;
    if (book == null) return;
    await ref
        .read(bookUploadProvider.notifier)
        .upload(
          book: book.title.isEmpty ? _name.text : book.title,
          name: _name.text.trim().isEmpty ? book.title : _name.text.trim(),
          visibility: _visibility,
          chapters: _chapters(),
        );
  }

  @override
  Widget build(BuildContext context) {
    final upload = ref.watch(bookUploadProvider);
    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: Text(
          _book == null
              ? 'Import a book'
              : _naming || upload != null
              ? 'Your study'
              : 'Check the games',
        ),
      ),
      body: switch (_book) {
        null => _pickBody(context),
        final book when upload != null => _uploadBody(context, book, upload),
        final book when _naming => _nameBody(context, book),
        final book => _gamesBody(context, book),
      },
    );
  }

  Widget _pickBody(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(color: scheme.onSurfaceVariant);
    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        Text(
          'A book into a study.',
          style: TextStyle(fontFamily: Mono.serif, fontSize: 30, color: scheme.onSurface),
        ),
        const SizedBox(height: 8.0),
        Text(
          'Pick a DRM-free EPUB chess book. Knightly reads the chess out of it on your phone: '
          "each game becomes a chapter, with the book's comments and its side-lines. You check "
          'the games, then it uploads them to a study on your lichess account, private unless you '
          'choose otherwise.',
          style: muted,
        ),
        const SizedBox(height: 8.0),
        Text(
          "Kindle and other protected books can't be read. A scanned PDF can be turned into an EPUB "
          'on a computer first (text recognition, then Calibre).',
          style: muted.copyWith(fontSize: 12.5),
        ),
        const SizedBox(height: 20.0),
        if (_reading) ...[
          const LinearProgressIndicator(minHeight: 3.0),
          const SizedBox(height: 8.0),
          Text('Reading the book and replaying its games…', style: muted),
        ] else
          FilledButton.icon(
            key: const ValueKey('pick-epub'),
            icon: const Icon(Icons.menu_book_outlined),
            onPressed: _pick,
            label: const Text('Pick an EPUB'),
          ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 12.0),
            child: Text(error, style: TextStyle(color: scheme.error)),
          ),
      ],
    );
  }

  Widget _gamesBody(BuildContext context, _Book book) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(color: scheme.onSurfaceVariant);
    final needLook = [
      for (final (i, g) in _games.indexed)
        if (g.problem != null) i,
    ];
    final sideLines = _games.fold(
      0,
      (sum, g) => sum + g.moves.fold(0, (s, m) => s + m.variations.length),
    );
    final shown = [
      for (final (i, g) in _games.indexed)
        if (switch (_filter) {
          _Filter.all => !_leftOut.contains(i),
          _Filter.needLook => g.problem != null && !_leftOut.contains(i),
          _Filter.leftOut => _leftOut.contains(i),
        })
          i,
    ];
    final chapters = _chapters().length;
    String? lastPart;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 24.0),
            children: [
              Text(
                book.title.isEmpty ? 'Your book' : book.title,
                style: TextStyle(fontFamily: Mono.serif, fontSize: 26, color: scheme.onSurface),
              ),
              if (book.author.isNotEmpty) Text(book.author, style: muted),
              const SizedBox(height: 12.0),
              Row(
                children: [
                  for (final (value, label) in [
                    ('${_games.length - needLook.length}', 'replay fully'),
                    ('${needLook.length}', 'need a look'),
                    ('$sideLines', 'side-lines'),
                  ])
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            value,
                            style: TextStyle(
                              fontFamily: Mono.serif,
                              fontSize: 26,
                              color: scheme.onSurface,
                            ),
                          ),
                          Text(label, style: muted.copyWith(fontSize: 12.0)),
                        ],
                      ),
                    ),
                ],
              ),
              if (_games.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 16.0),
                  child: Text(
                    'No games found: Knightly looks for moves that replay on a board, and found '
                    'none it could follow in this book.',
                    style: muted,
                  ),
                ),
              const SizedBox(height: 16.0),
              ListSectionHeader(
                title: const Text('Chapters'),
                trailing: Text('$chapters of $kStudyMaxChapters'),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Introduction as chapter 1'),
                subtitle: const Text('The text before the first game'),
                value: _introChapter,
                onChanged: (on) => setState(() => _introChapter = on),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Side-lines from the text'),
                subtitle: const Text('Lines in the prose, as real variations'),
                value: _sideLines,
                onChanged: (on) => setState(() => _sideLines = on),
              ),
              if (_games.length + 1 > kStudyMaxChapters)
                Text(
                  'A study holds $kStudyMaxChapters chapters: the games after that are left out. '
                  'Leave some out to choose which.',
                  style: muted.copyWith(fontSize: 12.5),
                ),
              const SizedBox(height: 12.0),
              Wrap(
                spacing: 8.0,
                children: [
                  for (final filter in _Filter.values)
                    ChoiceChip(
                      key: ValueKey('book-filter-${filter.name}'),
                      label: Text(switch (filter) {
                        _Filter.all => 'All ${_games.length - _leftOut.length}',
                        _Filter.needLook =>
                          'Need a look · ${needLook.where((i) => !_leftOut.contains(i)).length}',
                        _Filter.leftOut => 'Left out · ${_leftOut.length}',
                      }),
                      selected: _filter == filter,
                      onSelected: (_) => setState(() => _filter = filter),
                    ),
                ],
              ),
              for (final i in shown) ...[
                if (_games[i].part case final part?
                    when part != lastPart && _filter == _Filter.all) ...[
                  const SizedBox(height: 12.0),
                  ListSectionHeader(title: Text(lastPart = part)),
                ],
                ListTile(
                  key: ValueKey('book-game-$i'),
                  contentPadding: EdgeInsets.zero,
                  leading: _games[i].problem == null
                      ? Icon(Icons.check_circle, color: scheme.primary)
                      : Icon(Icons.error, color: scheme.error),
                  title: Text(_games[i].title),
                  subtitle: Text(switch (_games[i].problem) {
                    final p? when p.ambiguous =>
                      'Stops at move ${p.ply ~/ 2 + 1}: "${p.written}", several pieces can go there',
                    final p? => "Stops at move ${p.ply ~/ 2 + 1}: '${p.written}' isn't legal there",
                    null =>
                      '${(_games[i].moves.length + 1) ~/ 2} moves · '
                          '${_games[i].moves.fold(0, (s, m) => s + m.variations.length)} side-lines',
                  }),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openGame(i),
                ),
              ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 12.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton(
                  key: const ValueKey('book-next'),
                  onPressed: chapters == 0 ? null : () => setState(() => _naming = true),
                  child: Text('Next: your study · $chapters chapters'),
                ),
                if (needLook.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4.0),
                    child: Text(
                      'Games that still need a look go in up to the last move that replayed; the '
                      "book's text after it is their last comment.",
                      textAlign: TextAlign.center,
                      style: muted.copyWith(fontSize: 12.0),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _nameBody(BuildContext context, _Book book) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(color: scheme.onSurfaceVariant);
    final resumed = interruptedBookUpload(book.title.isEmpty ? _name.text : book.title);
    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        TextField(
          key: const ValueKey('book-study-name'),
          controller: _name,
          decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 20.0),
        const ListSectionHeader(title: Text('Visibility')),
        const SizedBox(height: 8.0),
        SegmentedButton<StudyVisibility>(
          key: const ValueKey('book-visibility'),
          segments: [
            for (final v in [
              StudyVisibility.private,
              StudyVisibility.unlisted,
              StudyVisibility.public,
            ])
              ButtonSegment(value: v, label: Text(v.l10(context))),
          ],
          selected: {_visibility},
          onSelectionChanged: (value) => setState(() => _visibility = value.first),
        ),
        const SizedBox(height: 8.0),
        Text(
          'Private: only you. Choose Unlisted or Public only for a book you may share, such as a '
          'free or openly licensed one.',
          style: muted.copyWith(fontSize: 12.5),
        ),
        if (resumed != null) ...[
          const SizedBox(height: 16.0),
          Text(
            'An upload of this book stopped after ${resumed.done} chapters: it goes on from there.',
            style: muted,
          ),
        ],
        const SizedBox(height: 24.0),
        FilledButton(
          key: const ValueKey('book-create'),
          onPressed: _upload,
          child: Text('Create study · ${_chapters().length} chapters'),
        ),
        TextButton(
          onPressed: () => setState(() => _naming = false),
          child: const Text('Back to the games'),
        ),
      ],
    );
  }

  Widget _uploadBody(BuildContext context, _Book book, BookUpload upload) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(color: scheme.onSurfaceVariant);
    final finished = upload.done >= upload.total && upload.studyId != null;
    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        Text(
          finished
              ? 'Study created.'
              : upload.needsPermission
              ? 'One more permission.'
              : 'Uploading.',
          style: TextStyle(fontFamily: Mono.serif, fontSize: 30, color: scheme.onSurface),
        ),
        const SizedBox(height: 12.0),
        if (upload.needsPermission) ...[
          Text(
            'Knightly can read your studies but not create them yet. Sign in to lichess again and '
            'allow it to create studies. You only do this once; then try again, it goes on from '
            'where it stopped.',
            style: muted,
          ),
          const SizedBox(height: 16.0),
          FilledButton(
            key: const ValueKey('book-sign-in'),
            onPressed: () => ref.read(authControllerProvider.notifier).signIn(),
            child: const Text('Sign in to lichess'),
          ),
          TextButton(onPressed: _upload, child: const Text('Try again')),
        ] else ...[
          Text(
            '${upload.done} of ${upload.total} chapters',
            key: const ValueKey('book-upload-progress'),
            style: TextStyle(fontFamily: Mono.serif, fontSize: 22, color: scheme.onSurface),
          ),
          const SizedBox(height: 8.0),
          LinearProgressIndicator(
            value: upload.total == 0 ? 0 : upload.done / upload.total,
            minHeight: 3.0,
          ),
          const SizedBox(height: 8.0),
          if (!finished && upload.error == null)
            Text(
              'Keep Knightly open. If it stops, picking the same book again goes on from here.',
              style: muted.copyWith(fontSize: 12.5),
            ),
          if (upload.error case final error?) ...[
            Text(error, style: TextStyle(color: scheme.error)),
            TextButton(onPressed: _upload, child: const Text('Try again')),
          ],
          if (finished) ...[
            Text('${_visibility.l10(context)} · ${upload.total} chapters', style: muted),
            const SizedBox(height: 20.0),
            FilledButton(
              key: const ValueKey('book-open-study'),
              onPressed: () => Navigator.of(context).pushReplacementHidingTabBar(
                StudyScreen.buildRoute((id: upload.studyId!, initialChapter: null)),
              ),
              child: const Text('Open the study'),
            ),
          ],
        ],
      ],
    );
  }
}

/// The chapters of a book's study before they're uploaded, paged through one by one: each game's
/// headers, its final position and its moves with the book's comments. A game that stopped shows
/// where, with the legal moves closest to what the book wrote.
class const BookPreviewScreen({
  required final List<BookGame> games,
  required final int index,
  required final Set<int> leftOut,
  super.key,
}) extends StatefulWidget {
  static Route<({List<BookGame> games, Set<int> leftOut})> buildRoute({
    required List<BookGame> games,
    required int index,
    required Set<int> leftOut,
  }) => buildScreenRoute(
    screen: BookPreviewScreen(games: games, index: index, leftOut: leftOut),
  );

  @override
  State<BookPreviewScreen> createState() => _BookPreviewScreenState();
}

class _BookPreviewScreenState() extends State<BookPreviewScreen> {
  late final List<BookGame> _games = [...widget.games];
  late final Set<int> _leftOut = {...widget.leftOut};
  late int _index = widget.index;
  String? _pick;

  void _close() => Navigator.of(context).pop((games: _games, leftOut: _leftOut));

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(color: scheme.onSurfaceVariant);
    final game = _games[_index];
    final problem = game.problem;
    final shownPly = problem?.ply ?? game.moves.length;
    final (:position, :lastMove) = bookPositionAt(game, shownPly);
    final arrowMove = problem == null || _pick == null ? null : position.parseSan(_pick!);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: PlatformScaffold(
        appBar: PlatformAppBar(title: Text('Chapter ${_index + 1} of ${_games.length}')),
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16.0),
                children: [
                  Text(
                    game.title,
                    style: TextStyle(fontFamily: Mono.serif, fontSize: 20, color: scheme.onSurface),
                  ),
                  Text(
                    [
                      if (game.headers['Event'] case final e? when e != '?') e,
                      if (game.headers['Date'] case final d? when !d.startsWith('?'))
                        d.substring(0, 4),
                      ?game.headers['Opening'],
                    ].join(' · '),
                    style: muted,
                  ),
                  const SizedBox(height: 12.0),
                  LayoutBuilder(
                    builder: (context, constraints) => Consumer(
                      builder: (context, ref, _) {
                        final prefs = ref.watch(boardPreferencesProvider);
                        return StaticChessboard(
                          size: constraints.maxWidth,
                          fen: position.fen,
                          orientation: Side.white,
                          lastMove: lastMove,
                          shapes: {
                            if (arrowMove case NormalMove(:final from, :final to))
                              Arrow(color: scheme.primary, orig: from, dest: to),
                          },
                          settings: StaticChessboardSettings(
                            pieceAssets: prefs.pieceSet.assets,
                            colorScheme: prefs.boardTheme.colors,
                            brightness: prefs.effectiveBrightness(Theme.of(context).brightness),
                            enableCoordinates: true,
                            borderRadius: Styles.boardBorderRadius,
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12.0),
                  if (problem != null) ...[
                    Text(
                      problem.ambiguous ? 'Which piece?' : 'The replay stops here.',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      problem.ambiguous
                          ? 'The book says "${problem.written}": several pieces can go there.'
                          : 'The book says "${problem.written}", which isn\'t legal here.',
                      style: muted,
                    ),
                    const SizedBox(height: 8.0),
                    Wrap(
                      spacing: 8.0,
                      runSpacing: 8.0,
                      children: [
                        for (final san in problem.candidates)
                          ChoiceChip(
                            key: ValueKey('book-candidate-$san'),
                            label: Text(san),
                            selected: _pick == san,
                            onSelected: (_) => setState(() => _pick = san),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8.0),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            key: const ValueKey('book-cut'),
                            onPressed: () => setState(() {
                              _games[_index] = resolveBookProblem(game, cut: true);
                              _pick = null;
                            }),
                            child: const Text('Cut the game here'),
                          ),
                        ),
                        const SizedBox(width: 8.0),
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('book-use'),
                            onPressed: _pick == null
                                ? null
                                : () => setState(() {
                                    _games[_index] = resolveBookProblem(game, san: _pick);
                                    _pick = null;
                                  }),
                            child: Text(_pick == null ? 'Pick a move' : 'Use $_pick'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12.0),
                  ],
                  if (game.intro.isNotEmpty)
                    Text(
                      game.intro,
                      style: TextStyle(
                        fontFamily: Mono.serif,
                        fontSize: 14.5,
                        color: scheme.onSurface,
                      ),
                    ),
                  const SizedBox(height: 8.0),
                  Text(_movesText(game), style: const TextStyle(fontSize: 13.5, height: 1.5)),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12.0, 8.0, 12.0, 12.0),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _index == 0
                            ? null
                            : () => setState(() {
                                _index--;
                                _pick = null;
                              }),
                        child: const Text('‹ Previous'),
                      ),
                    ),
                    const SizedBox(width: 8.0),
                    FilterChip(
                      key: const ValueKey('book-leave-out'),
                      label: const Text('Leave out'),
                      selected: _leftOut.contains(_index),
                      onSelected: (on) =>
                          setState(() => on ? _leftOut.add(_index) : _leftOut.remove(_index)),
                    ),
                    const SizedBox(width: 8.0),
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('book-next-chapter'),
                        onPressed: _index == _games.length - 1
                            ? _close
                            : () => setState(() {
                                _index++;
                                _pick = null;
                              }),
                        child: Text(_index == _games.length - 1 ? 'Done' : 'Next ›'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [game]'s moves as text, with the book's comments and side-lines: what its chapter will hold.
String _movesText(BookGame game) => bookGamePgn(game).split('\n\n').skip(1).join('\n\n');
