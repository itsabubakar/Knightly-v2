import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/progression/xp_rules.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// What a training card trains.
enum TrainingKind() {
  /// A position of an opening repertoire: the user plays their prepared move.
  opening,

  /// A mistake from one of the user's games: the user finds the move they missed.
  mistake,

  /// A position from one of the user's books: the user finds the book's move (or the engine's, when
  /// the book doesn't go on).
  book,

  /// A position the user added (a screenshot, a position set up): the user finds the move they
  /// gave, or the engine's.
  imported,
}

/// The kinds of the user's puzzles (the training cards other than the openings').
const kPuzzleKinds = [TrainingKind.mistake, TrainingKind.book, TrainingKind.imported];

/// How many cards never reviewed are shown each day, so that a big new repertoire comes in a little
/// at a time.
const kNewCardsPerDay = 15;

/// The XP for a card answered right (the first time it comes up in a session).
const kTrainingCardXp = 1;

/// When a card answered wrong comes back.
const kRelearnDelay = Duration(minutes: 10);

/// A position and the move to find in it, reviewed with spaced repetition: each right answer makes
/// the wait before the next review longer, a wrong one brings it back soon.
typedef TrainingCard = ({
  String id,
  TrainingKind kind,

  /// The repertoire (its id), the game or the book the card comes from.
  String sourceId,

  /// The position to play from.
  String fen,

  /// The move to find (UCI).
  String answer,

  /// The other moves taken as right (UCI): nearly as good as [answer], in a position with several
  /// good moves. Empty for a position with one clear answer.
  IList<String> alsoRight,

  /// The moves (UCI) from the start position to [fen], to show how the position came about.
  IList<String> path,

  /// The opponent's move (UCI) that sets the puzzle up, played first from the position before it
  /// ([PuzzleSetup.fen]) and leading to [fen]; null when the puzzle starts at [fen].
  PuzzleSetup? setup,

  /// The rest of the solution after [answer] (UCI): the opponent's reply, the next move to find, and
  /// so on. Empty for a one-move puzzle.
  IList<String> line,
  Side orientation,

  /// What the card is, e.g. "Sicilian, as Black" or "vs opponent, move 23".
  String title,
  DateTime dueAt,
  double intervalDays,
  double ease,
  int reps,
  int lapses,

  /// When the card was first reviewed; null for a new card.
  DateTime? firstReviewedAt,

  /// A mistake's move played in the game (UCI), and the evaluations (White's) before it, after it,
  /// and after the best move; null for an opening card, or a mistake found before they were kept.
  String? played,
  CardEval? beforeEval,
  CardEval? playedEval,
  CardEval? bestEval,
});

/// The opponent's [move] (UCI) that sets a puzzle up, from the position [fen] before it.
typedef PuzzleSetup = ({String fen, String move});

/// An evaluation of a position, from White's side: centipawns, or a mate in so many moves.
typedef CardEval = ({int? cp, int? mate});

/// [eval] as stored: `cp:35` or `mate:-2`.
String? encodeCardEval(CardEval? eval) => switch (eval) {
  (cp: _, mate: final mate?) => 'mate:$mate',
  (cp: final cp?, mate: null) => 'cp:$cp',
  _ => null,
};

CardEval? decodeCardEval(Object? text) {
  if (text is! String) return null;
  final parts = text.split(':');
  final value = parts.length == 2 ? int.tryParse(parts[1]) : null;
  if (value == null) return null;
  return parts[0] == 'mate' ? (cp: null, mate: value) : (cp: value, mate: null);
}

/// The review schedule of a card.
typedef ReviewSchedule = ({double intervalDays, double ease, int reps, int lapses, DateTime dueAt});

/// The schedule of a card after a review at [now]: answered right, the next review waits a day,
/// then three, then longer and longer (the interval times the ease, which grows a little with each
/// right answer); answered wrong, it comes back in [kRelearnDelay] and starts over, a little harder.
ReviewSchedule scheduleReview(
  ReviewSchedule current, {
  required bool correct,
  required DateTime now,
}) {
  if (!correct) {
    return (
      intervalDays: 0,
      ease: math.max(1.3, current.ease - 0.2),
      reps: 0,
      lapses: current.lapses + 1,
      dueAt: now.add(kRelearnDelay),
    );
  }
  final interval = switch (current.reps) {
    0 => 1.0,
    1 => 3.0,
    _ => math.max(current.intervalDays * current.ease, current.intervalDays + 1),
  };
  return (
    intervalDays: interval,
    ease: math.min(3.0, current.ease + 0.05),
    reps: current.reps + 1,
    lapses: current.lapses,
    dueAt: now.add(Duration(minutes: (interval * Duration.minutesPerDay).round())),
  );
}

/// The number a `SELECT COUNT(*)` query gave.
int _count(List<Map<String, Object?>> rows) => (rows.first.values.first! as num).toInt();

/// The start of the day of [time], in local time.
DateTime _startOfDay(DateTime time) => DateTime(time.year, time.month, time.day);

TrainingCard _cardFromRow(Map<String, Object?> row) {
  final path = row['path']! as String;
  return (
    id: row['id']! as String,
    kind: TrainingKind.values.byName(row['kind']! as String),
    sourceId: row['sourceId']! as String,
    fen: row['fen']! as String,
    answer: row['answer']! as String,
    alsoRight: switch (row['alsoRight']) {
      final String moves when moves.isNotEmpty => moves.split(' ').toIList(),
      _ => const IListConst([]),
    },
    path: path.isEmpty ? const IListConst([]) : path.split(' ').toIList(),
    setup: switch ((row['setupFen'], row['setupMove'])) {
      (final String fen, final String move) when move.isNotEmpty => (fen: fen, move: move),
      _ => null,
    },
    line: switch (row['line']) {
      final String moves when moves.isNotEmpty => moves.split(' ').toIList(),
      _ => const IListConst([]),
    },
    orientation: Side.values.byName(row['orientation']! as String),
    title: row['title']! as String,
    dueAt: DateTime.fromMillisecondsSinceEpoch(row['dueAt']! as int),
    intervalDays: (row['intervalDays']! as num).toDouble(),
    ease: (row['ease']! as num).toDouble(),
    reps: row['reps']! as int,
    lapses: row['lapses']! as int,
    firstReviewedAt: row['firstReviewedAt'] != null
        ? DateTime.fromMillisecondsSinceEpoch(row['firstReviewedAt']! as int)
        : null,
    played: row['played'] as String?,
    beforeEval: decodeCardEval(row['beforeEval']),
    playedEval: decodeCardEval(row['playedEval']),
    bestEval: decodeCardEval(row['bestEval']),
  );
}

/// Adds the card [id], or updates what it asks; its schedule is kept, unless the move to find
/// changed (it is then new again).
Future<void> saveTrainingCard(
  DatabaseExecutor db, {
  required UserId userId,
  required String id,
  required TrainingKind kind,
  required String sourceId,
  required String fen,
  required String answer,
  required Iterable<String> path,
  required Side orientation,
  required String title,
  String? played,
  CardEval? beforeEval,
  CardEval? playedEval,
  CardEval? bestEval,
  Iterable<String> alsoRight = const [],
  PuzzleSetup? setup,
  Iterable<String> line = const [],
}) async {
  final existing = await db.query(
    'training_card',
    columns: ['answer'],
    where: 'id = ? AND userId = ?',
    whereArgs: [id, userId.value],
  );
  final now = DateTime.now().millisecondsSinceEpoch;
  final fields = {
    'kind': kind.name,
    'sourceId': sourceId,
    'fen': fen,
    'answer': answer,
    'path': path.join(' '),
    'orientation': orientation.name,
    'title': title,
    'played': played,
    'beforeEval': encodeCardEval(beforeEval),
    'playedEval': encodeCardEval(playedEval),
    'bestEval': encodeCardEval(bestEval),
    'alsoRight': alsoRight.join(' '),
    'setupFen': setup?.fen,
    'setupMove': setup?.move,
    'line': line.join(' '),
  };
  if (existing.isEmpty || existing.first['answer'] != answer) {
    await db.insert('training_card', {
      'id': id,
      'userId': userId.value,
      ...fields,
      'createdAt': now,
      'dueAt': now,
      'intervalDays': 0.0,
      'ease': 2.5,
      'reps': 0,
      'lapses': 0,
      'firstReviewedAt': null,
      'lastReviewedAt': null,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  } else {
    await db.update(
      'training_card',
      fields,
      where: 'id = ? AND userId = ?',
      whereArgs: [id, userId.value],
    );
  }
}

/// Deletes the cards [ids].
Future<void> deleteTrainingCards(DatabaseExecutor db, UserId userId, Iterable<String> ids) async {
  final list = ids.toList();
  if (list.isEmpty) return;
  await db.delete(
    'training_card',
    where: 'userId = ? AND id IN (${List.filled(list.length, '?').join(',')})',
    whereArgs: [userId.value, ...list],
  );
}

/// What there is to review now: the cards due, and the new cards still allowed today.
typedef TrainingQueue = ({IList<TrainingCard> due, IList<TrainingCard> fresh});

/// The cards to review at [now], of [kind] (all kinds when null) and from [sourceId] (all when
/// null): the due ones first (the most overdue first), then the new ones allowed today.
Future<TrainingQueue> readTrainingQueue(
  Database db,
  UserId userId, {
  required DateTime now,
  TrainingKind? kind,
  String? sourceId,
}) async {
  final filters = [
    'userId = ?',
    if (kind != null) 'kind = ?',
    if (sourceId != null) 'sourceId = ?',
  ].join(' AND ');
  final args = [userId.value, ?kind?.name, ?sourceId];
  final due = await db.query(
    'training_card',
    where: '$filters AND firstReviewedAt IS NOT NULL AND dueAt <= ?',
    whereArgs: [...args, now.millisecondsSinceEpoch],
    orderBy: 'dueAt',
  );
  final introducedToday = _count(
    await db.rawQuery(
      'SELECT COUNT(*) FROM training_card WHERE userId = ? AND firstReviewedAt >= ?',
      [userId.value, _startOfDay(now).millisecondsSinceEpoch],
    ),
  );
  final allowed = math.max(0, kNewCardsPerDay - introducedToday);
  final fresh = allowed == 0
      ? const <Map<String, Object?>>[]
      : await db.query(
          'training_card',
          where: '$filters AND firstReviewedAt IS NULL',
          whereArgs: args,
          // A repertoire's lines in the order they were added, the shortest first.
          orderBy: 'createdAt, length(path)',
          limit: allowed,
        );
  return (due: due.map(_cardFromRow).toIList(), fresh: fresh.map(_cardFromRow).toIList());
}

/// All the cards of [kind] (all kinds when null) in the order they were made, or those with the
/// [ids] given, in that order.
Future<IList<TrainingCard>> readTrainingCards(
  Database db,
  UserId userId, {
  TrainingKind? kind,
  Iterable<String>? ids,
}) async {
  final idList = ids?.toList();
  if (idList != null && idList.isEmpty) return const IListConst([]);
  final rows = await db.query(
    'training_card',
    where: [
      'userId = ?',
      if (kind != null) 'kind = ?',
      if (idList != null) 'id IN (${List.filled(idList.length, '?').join(', ')})',
    ].join(' AND '),
    whereArgs: [userId.value, ?kind?.name, ...?idList],
    orderBy: 'createdAt',
  );
  final cards = rows.map(_cardFromRow);
  if (idList == null) return cards.toIList();
  // In the order asked for, e.g. a review's kinds in turn.
  final order = {for (final (i, id) in idList.indexed) id: i};
  return (cards.toList()..sort((a, b) => order[a.id]!.compareTo(order[b.id]!))).toIList();
}

/// The number of cards of [sourceId] (all when null), and how many of them are due now.
Future<({int total, int due, int fresh})> countTrainingCards(
  Database db,
  UserId userId, {
  String? sourceId,
}) async {
  final queue = await readTrainingQueue(db, userId, now: DateTime.now(), sourceId: sourceId);
  final total = _count(
    await db.rawQuery(
      'SELECT COUNT(*) FROM training_card WHERE userId = ?${sourceId != null ? ' AND sourceId = ?' : ''}',
      [userId.value, ?sourceId],
    ),
  );
  return (total: total, due: queue.due.length, fresh: queue.fresh.length);
}

/// What there is to train today, for the Home card: cards due and new, by kind.
typedef TrainingSummary = ({
  int openings,
  int mistakes,
  int books,
  int openingCards,
  int mistakeCards,
  int bookCards,
});

final trainingSummaryProvider = FutureProvider.autoDispose<TrainingSummary?>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return null;
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final queue = await readTrainingQueue(db, authUser.user.id, now: DateTime.now());
  final cards = [...queue.due, ...queue.fresh];
  final totals = await db.rawQuery(
    'SELECT kind, COUNT(*) AS n FROM training_card WHERE userId = ? GROUP BY kind',
    [authUser.user.id.value],
  );
  int totalOf(TrainingKind kind) =>
      totals.firstWhere((row) => row['kind'] == kind.name, orElse: () => {'n': 0})['n']! as int;
  return (
    openings: cards.where((card) => card.kind == TrainingKind.opening).length,
    mistakes: cards.where((card) => card.kind == TrainingKind.mistake).length,
    books: cards
        .where((card) => card.kind == TrainingKind.book || card.kind == TrainingKind.imported)
        .length,
    openingCards: totalOf(TrainingKind.opening),
    mistakeCards: totalOf(TrainingKind.mistake),
    bookCards: totalOf(TrainingKind.book) + totalOf(TrainingKind.imported),
  );
}, name: 'TrainingSummaryProvider');

/// Records the review of [card] at [now], [correct] or not, and gives its XP the first time it is
/// answered right in a day (Openings for an opening card, Tactics for the others). Returns the new
/// schedule.
final trainingReviewsProvider = Provider<TrainingReviews>(
  TrainingReviews.new,
  name: 'TrainingReviewsProvider',
);

/// Records the reviews of training cards.
class TrainingReviews(final Ref ref) {
  /// See [recordReview].
  Future<ReviewSchedule> record(TrainingCard card, {required bool correct, DateTime? now}) =>
      recordReview(ref, card, correct: correct, now: now);
}

Future<ReviewSchedule> recordReview(
  Ref ref,
  TrainingCard card, {
  required bool correct,
  DateTime? now,
}) async {
  final authUser = ref.read(authControllerProvider);
  final at = now ?? DateTime.now();
  final schedule = scheduleReview(
    (
      intervalDays: card.intervalDays,
      ease: card.ease,
      reps: card.reps,
      lapses: card.lapses,
      dueAt: card.dueAt,
    ),
    correct: correct,
    now: at,
  );
  if (authUser == null) return schedule;
  final userId = authUser.user.id;
  final db = await ref.read(knightlyDatabaseProvider.future);
  await db.transaction((txn) async {
    await txn.update(
      'training_card',
      {
        'dueAt': schedule.dueAt.millisecondsSinceEpoch,
        'intervalDays': schedule.intervalDays,
        'ease': schedule.ease,
        'reps': schedule.reps,
        'lapses': schedule.lapses,
        'firstReviewedAt': (card.firstReviewedAt ?? at).millisecondsSinceEpoch,
        'lastReviewedAt': at.millisecondsSinceEpoch,
      },
      where: 'id = ? AND userId = ?',
      whereArgs: [card.id, userId.value],
    );
    if (correct) {
      final day = _startOfDay(at);
      await txn.insert('xp_event', {
        'id': 'training:${card.id}:${day.year}-${day.month}-${day.day}',
        'userId': userId.value,
        'source': 'training',
        'xp': kTrainingCardXp,
        'discipline': card.kind == TrainingKind.opening
            ? Discipline.openings.name
            : Discipline.tactics.name,
        'createdAt': at.millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  });
  await ref.read(progressionProvider.notifier).recalculate();
  return schedule;
}

/// The games the user's mistake puzzles come from, the latest first: the opponent ("vs …"), the
/// number of puzzles and how many are due.
typedef MistakeGame = ({String gameId, String title, int puzzles, int due});

final mistakeGamesProvider = FutureProvider.autoDispose<IList<MistakeGame>>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return const IListConst([]);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final now = DateTime.now().millisecondsSinceEpoch;
  final rows = await db.rawQuery(
    '''
    SELECT sourceId, MIN(title) AS title, COUNT(*) AS puzzles,
      SUM(CASE WHEN firstReviewedAt IS NULL OR dueAt <= ? THEN 1 ELSE 0 END) AS due,
      MAX(createdAt) AS createdAt
    FROM training_card WHERE userId = ? AND kind = ?
    GROUP BY sourceId ORDER BY createdAt DESC
    ''',
    [now, authUser.user.id.value, TrainingKind.mistake.name],
  );
  return [
    for (final row in rows)
      (
        gameId: row['sourceId']! as String,
        // "vs opponent, move 12": the game's part.
        title: (row['title']! as String).split(',').first,
        puzzles: (row['puzzles']! as num).toInt(),
        due: (row['due']! as num?)?.toInt() ?? 0,
      ),
  ].toIList();
}, name: 'MistakeGamesProvider');

/// The books the user's book puzzles come from, the latest first: the book's title, the number of
/// puzzles and how many are due.
typedef BookPuzzleSource = ({String bookId, String title, int puzzles, int due});

final bookPuzzleSourcesProvider = FutureProvider.autoDispose<IList<BookPuzzleSource>>((
  Ref ref,
) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return const IListConst([]);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final now = DateTime.now().millisecondsSinceEpoch;
  final rows = await db.rawQuery(
    '''
    SELECT sourceId, MIN(title) AS title, COUNT(*) AS puzzles,
      SUM(CASE WHEN firstReviewedAt IS NULL OR dueAt <= ? THEN 1 ELSE 0 END) AS due,
      MAX(createdAt) AS createdAt
    FROM training_card WHERE userId = ? AND kind = ?
    GROUP BY sourceId ORDER BY createdAt DESC
    ''',
    [now, authUser.user.id.value, TrainingKind.book.name],
  );
  return [
    for (final row in rows)
      (
        bookId: row['sourceId']! as String,
        // "Book title · p. 12": the book's part.
        title: (row['title']! as String).split(kBookPuzzleTitleSeparator).first,
        puzzles: (row['puzzles']! as num).toInt(),
        due: (row['due']! as num?)?.toInt() ?? 0,
      ),
  ].toIList();
}, name: 'BookPuzzleSourcesProvider');

/// Between a book puzzle's book title and where in the book it is: "Book title · p. 12".
const kBookPuzzleTitleSeparator = ' · ';

final bookPuzzlesProvider = Provider<BookPuzzles>(
  (Ref ref) => BookPuzzles(ref),
  name: 'BookPuzzlesProvider',
);

/// Makes puzzles of the positions of the user's books.
class BookPuzzles(final Ref ref) {
  /// Saves a puzzle of [position] from the book [bookId]: [answer] is the move to find; [path] the
  /// moves (UCI) to it from the start position, when the book gives them. [title] is the book's
  /// title and [where] where the position is in it ("p. 12", "17. Nxd5"). The same position of the
  /// same book is the same puzzle. Returns false when no one is signed in (cards are the user's).
  Future<bool> save({
    required String bookId,
    required Position position,
    required Move answer,
    required String title,
    required String where,
    Iterable<String> path = const [],
  }) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return false;
    final db = await ref.read(knightlyDatabaseProvider.future);
    final fen = position.fen;
    await saveTrainingCard(
      db,
      userId: authUser.user.id,
      id: bookPuzzleId(bookId, fen),
      kind: TrainingKind.book,
      sourceId: bookId,
      fen: fen,
      answer: answer.uci,
      path: path,
      orientation: position.turn,
      title: '${title.trim()}$kBookPuzzleTitleSeparator$where',
    );
    _changed(bookId);
    return true;
  }

  /// Deletes the puzzle of [position] from the book [bookId], if there is one.
  Future<void> delete({required String bookId, required Position position}) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return;
    final db = await ref.read(knightlyDatabaseProvider.future);
    await deleteTrainingCards(db, authUser.user.id, [bookPuzzleId(bookId, position.fen)]);
    _changed(bookId);
  }

  void _changed(String bookId) {
    ref.invalidate(trainingSummaryProvider);
    ref.invalidate(yourPuzzlesProvider);
    ref.invalidate(bookPuzzleSourcesProvider);
    ref.invalidate(bookPuzzleIdsProvider(bookId));
  }
}

/// The id of the puzzle of the position [fen] of the book [bookId]: its pieces and side to play.
String bookPuzzleId(String bookId, String fen) =>
    'book:$bookId:${fen.split(' ').take(2).join(' ')}';

/// The puzzles made from the book [bookId]: their ids (see [bookPuzzleId]).
final bookPuzzleIdsProvider = FutureProvider.autoDispose.family<ISet<String>, String>((
  Ref ref,
  String bookId,
) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return const ISetConst({});
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final rows = await db.query(
    'training_card',
    columns: ['id'],
    where: 'userId = ? AND kind = ? AND sourceId = ?',
    whereArgs: [authUser.user.id.value, TrainingKind.book.name, bookId],
  );
  return {for (final row in rows) row['id']! as String}.lock;
}, name: 'BookPuzzleIdsProvider');

/// Where a position added as a puzzle comes from ("From" when adding it).
enum PuzzleSource(final String label) {
  chessTempo('Chess Tempo'),
  chessCom('chess.com'),
  book('A book'),
  other('Other'),
}

/// How the user's puzzles of some kinds stand: how many there are, are due now (and new ones
/// allowed today), are being learnt and are learnt (right 3 times in a row, the last after a gap of
/// 3 weeks or more).
typedef PuzzleCounts = ({int total, int due, int learning, int learnt});

/// Whether [card] is learnt: right 3 times in a row, the last after a gap of 3 weeks or more.
bool isLearnt(TrainingCard card) => card.reps >= 3 && card.intervalDays >= 21;

/// The user's puzzles: the cards of each of [kPuzzleKinds], and the ones to review now.
typedef YourPuzzles = ({
  IMap<TrainingKind, PuzzleCounts> byKind,
  IList<TrainingCard> toReview,
  IList<TrainingCard> imported,
});

final yourPuzzlesProvider = FutureProvider.autoDispose<YourPuzzles?>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return null;
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final now = DateTime.now();
  final byKind = <TrainingKind, PuzzleCounts>{};
  final toReview = <TrainingCard>[];
  IList<TrainingCard> imported = const IListConst([]);
  for (final kind in kPuzzleKinds) {
    final cards = await readTrainingCards(db, authUser.user.id, kind: kind);
    final queue = await readTrainingQueue(db, authUser.user.id, now: now, kind: kind);
    toReview.addAll([...queue.due, ...queue.fresh]);
    final learnt = cards.where(isLearnt).length;
    byKind[kind] = (
      total: cards.length,
      due: queue.due.length + queue.fresh.length,
      learning: cards.length - learnt,
      learnt: learnt,
    );
    if (kind == TrainingKind.imported) imported = cards.reversed.toIList();
  }
  return (byKind: byKind.lock, toReview: toReview.toIList(), imported: imported);
}, name: 'YourPuzzlesProvider');

/// All the user's puzzles (the cards of [kPuzzleKinds]), the latest first. Reloaded with
/// [yourPuzzlesProvider], so invalidating that one refreshes this list too.
final allPuzzleCardsProvider = FutureProvider.autoDispose<IList<TrainingCard>>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return const IListConst([]);
  await ref.watch(yourPuzzlesProvider.future);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final cards = await readTrainingCards(db, authUser.user.id);
  return cards.reversed.where((card) => kPuzzleKinds.contains(card.kind)).toIList();
}, name: 'AllPuzzleCardsProvider');

/// The puzzles the user made (imported and from books), the latest first.
final myPuzzleCardsProvider = FutureProvider.autoDispose<IList<TrainingCard>>((Ref ref) async {
  final cards = await ref.watch(allPuzzleCardsProvider.future);
  return cards
      .where((card) => card.kind == TrainingKind.imported || card.kind == TrainingKind.book)
      .toIList();
}, name: 'MyPuzzleCardsProvider');

/// The user's puzzles missed at least once, the most missed first.
IList<TrainingCard> missedMost(Iterable<TrainingCard> cards) =>
    (cards.where((card) => card.lapses > 0).toList()..sort((a, b) => b.lapses.compareTo(a.lapses)))
        .toIList();

/// Where the puzzle [card] comes from: its source's label ("Chess Tempo"), or its book's title.
String puzzleSourceLabel(TrainingCard card) => switch (card.kind) {
  TrainingKind.book => card.title.split(kBookPuzzleTitleSeparator).first,
  TrainingKind.mistake => 'From your game',
  _ => PuzzleSource.values.asNameMap()[card.sourceId]?.label ?? card.sourceId,
};

/// Saves a puzzle of [position] that the user added: [answer] the move to find, [source] where it
/// comes from. Returns false when no one is signed in.
Future<bool> saveImportedPuzzle(
  Ref ref, {
  required Position position,
  required Move answer,
  required PuzzleSource source,
  Iterable<String> alsoRight = const [],
  PuzzleSetup? setup,
  Iterable<String> line = const [],
}) async {
  final authUser = ref.read(authControllerProvider);
  if (authUser == null) return false;
  final db = await ref.read(knightlyDatabaseProvider.future);
  final fen = position.fen;
  final now = DateTime.now();
  await saveTrainingCard(
    db,
    userId: authUser.user.id,
    id: 'imported:${fen.split(' ').take(2).join(' ')}',
    kind: TrainingKind.imported,
    sourceId: source.name,
    fen: fen,
    answer: answer.uci,
    path: const [],
    orientation: position.turn,
    title: '${source.label} · ${now.day} ${_months[now.month - 1]}',
    alsoRight: alsoRight,
    setup: setup,
    line: line,
  );
  ref.invalidate(yourPuzzlesProvider);
  ref.invalidate(trainingSummaryProvider);
  return true;
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// A provider to save the puzzles the user adds.
final importedPuzzlesProvider = Provider<ImportedPuzzles>(
  (Ref ref) => ImportedPuzzles(ref),
  name: 'ImportedPuzzlesProvider',
);

/// Saves the puzzles the user adds.
class ImportedPuzzles(final Ref ref) {
  Future<bool> save({
    required Position position,
    required Move answer,
    required PuzzleSource source,
    Iterable<String> alsoRight = const [],
    PuzzleSetup? setup,
    Iterable<String> line = const [],
  }) => saveImportedPuzzle(
    ref,
    position: position,
    answer: answer,
    source: source,
    alsoRight: alsoRight,
    setup: setup,
    line: line,
  );
}
