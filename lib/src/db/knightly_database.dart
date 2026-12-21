import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The file name of Knightly's own database, separate from the lichess one (`lichess_mobile.db`) so
/// that Knightly's tables never mix with the upstream schema and its migrations.
const kKnightlyDatabaseName = 'knightly.db';

/// The current version of [kKnightlyDatabaseName]'s schema.
const kKnightlyDatabaseVersion = 18;

/// A provider for Knightly's own [Database]: the data that only Knightly has (XP, achievements,
/// streak, tags, study sessions, goals), backed up by `KnightlyBackup`.
final knightlyDatabaseProvider = FutureProvider<Database>((Ref ref) async {
  if (Platform.isLinux) {
    databaseFactory = databaseFactoryFfi;
  }
  final directory = Platform.isLinux
      ? (await getApplicationSupportDirectory()).path
      : await getDatabasesPath();
  final db = await openKnightlyDatabase(databaseFactory, join(directory, kKnightlyDatabaseName));
  ref.onDispose(db.close);
  return db;
}, name: 'KnightlyDatabaseProvider');

/// Opens Knightly's database at [path].
///
/// Each schema version adds its tables in [_migrations]: version `n` is reached by running the
/// migrations `1` to `n`, for a new database and for an upgrade alike.
///
/// [singleInstance] is false in tests, so that an in-memory Knightly database is not the in-memory
/// app database, which has the same path.
Future<Database> openKnightlyDatabase(
  DatabaseFactory dbFactory,
  String path, {
  bool singleInstance = true,
}) {
  return dbFactory.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: kKnightlyDatabaseVersion,
      singleInstance: singleInstance,
      onCreate: (db, version) => _migrate(db, from: 0, to: version),
      onUpgrade: (db, oldVersion, newVersion) => _migrate(db, from: oldVersion, to: newVersion),
      onOpen: _addMissingColumns,
    ),
  );
}

/// The columns added to existing tables, which a database may lack although at the latest
/// version: development builds changed a version's migration after it had run on a phone.
const _addedColumns = {
  'training_card': {'alsoRight': 'TEXT'},
  'weekly_review': {
    'plan': 'TEXT',
    'gamesReviewed': 'INTEGER',
    'cardsDone': 'INTEGER',
    'cardsRight': 'INTEGER',
    'tagged': 'INTEGER',
  },
  'maia_move': {'ladder': 'TEXT'},
  'maia_game': {'version': 'INTEGER'},
  'move_tag': {'auto': 'INTEGER NOT NULL DEFAULT 0', 'theme': 'TEXT', 'reason': 'TEXT'},
};

/// Adds the [_addedColumns] a table lacks.
Future<void> _addMissingColumns(Database db) async {
  for (final MapEntry(key: table, value: columns) in _addedColumns.entries) {
    final existing = {
      for (final row in await db.rawQuery('PRAGMA table_info($table)')) row['name'] as String?,
    };
    if (existing.isEmpty) continue;
    for (final MapEntry(key: column, value: type) in columns.entries) {
      if (!existing.contains(column)) {
        await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
      }
    }
  }
}

Future<void> _migrate(Database db, {required int from, required int to}) async {
  final batch = db.batch();
  for (var version = from + 1; version <= to; version++) {
    _migrations[version]!(batch);
  }
  await batch.commit(noResult: true);
}

final Map<int, void Function(Batch batch)> _migrations = {
  // A key-value store for small JSON values.
  1: (batch) {
    batch.execute('''
      CREATE TABLE kv (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
  },
  // The XP history: one row per XP award, its id naming the rewarded activity (e.g. `game:<id>`) so
  // that an activity is never rewarded twice.
  2: (batch) {
    batch.execute('''
      CREATE TABLE xp_event (
        id TEXT NOT NULL,
        userId TEXT NOT NULL,
        source TEXT NOT NULL,
        xp INTEGER NOT NULL,
        discipline TEXT,
        createdAt INTEGER NOT NULL,
        PRIMARY KEY (id, userId)
      )
    ''');
    batch.execute('CREATE INDEX xp_event_user_date ON xp_event (userId, createdAt)');
  },
  // The counted games, with their speed and result, and the earned achievements.
  3: (batch) {
    batch.execute('''
      CREATE TABLE game_record (
        id TEXT NOT NULL,
        userId TEXT NOT NULL,
        speed TEXT NOT NULL,
        result TEXT NOT NULL,
        finishedAt INTEGER NOT NULL,
        PRIMARY KEY (id, userId)
      )
    ''');
    batch.execute('''
      CREATE TABLE achievement (
        id TEXT NOT NULL,
        userId TEXT NOT NULL,
        earnedAt INTEGER NOT NULL,
        seen INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (id, userId)
      )
    ''');
  },
  // The reviewed games and their tagged moves (the note column is no longer used).
  4: (batch) {
    batch.execute('''
      CREATE TABLE game_review (
        gameId TEXT NOT NULL,
        userId TEXT NOT NULL,
        opponent TEXT NOT NULL,
        playedAt INTEGER NOT NULL,
        orientation TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        updatedAt INTEGER NOT NULL,
        PRIMARY KEY (gameId, userId)
      )
    ''');
    batch.execute('''
      CREATE TABLE move_tag (
        gameId TEXT NOT NULL,
        userId TEXT NOT NULL,
        ply INTEGER NOT NULL,
        san TEXT NOT NULL,
        tag TEXT NOT NULL,
        createdAt INTEGER NOT NULL,
        PRIMARY KEY (gameId, userId, ply, tag)
      )
    ''');
  },
  // The study sessions: timed (stopwatch or countdown) or logged afterwards.
  5: (batch) {
    batch.execute('''
      CREATE TABLE study_session (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        userId TEXT NOT NULL,
        category TEXT NOT NULL,
        mode TEXT NOT NULL,
        startedAt INTEGER NOT NULL,
        durationSeconds INTEGER NOT NULL
      )
    ''');
    batch.execute('CREATE INDEX study_session_user_date ON study_session (userId, startedAt)');
  },
  // The lichess study a session was about, when it was started from one.
  6: (batch) {
    batch.execute('ALTER TABLE study_session ADD COLUMN studyId TEXT');
    batch.execute('ALTER TABLE study_session ADD COLUMN studyName TEXT');
  },
  // Knightly's computer analysis of games (made on the phone), and the user's comments on moves.
  7: (batch) {
    batch.execute('''
      CREATE TABLE game_analysis (
        gameId TEXT PRIMARY KEY,
        evals TEXT NOT NULL,
        deep INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL
      )
    ''');
    batch.execute('''
      CREATE TABLE move_comment (
        gameId TEXT NOT NULL,
        moves TEXT NOT NULL,
        text TEXT NOT NULL,
        updatedAt INTEGER NOT NULL,
        PRIMARY KEY (gameId, moves)
      )
    ''');
  },
  // Training with spaced repetition: the cards (a position and the move to find, from an opening
  // repertoire or a mistake in a game), the repertoires and their moves, and the games looked
  // through for mistakes.
  8: (batch) {
    batch.execute('''
      CREATE TABLE training_card (
        id TEXT NOT NULL,
        userId TEXT NOT NULL,
        kind TEXT NOT NULL,
        sourceId TEXT NOT NULL,
        fen TEXT NOT NULL,
        answer TEXT NOT NULL,
        path TEXT NOT NULL,
        orientation TEXT NOT NULL,
        title TEXT NOT NULL,
        createdAt INTEGER NOT NULL,
        dueAt INTEGER NOT NULL,
        intervalDays REAL NOT NULL,
        ease REAL NOT NULL,
        reps INTEGER NOT NULL,
        lapses INTEGER NOT NULL,
        firstReviewedAt INTEGER,
        lastReviewedAt INTEGER,
        PRIMARY KEY (id, userId)
      )
    ''');
    batch.execute('CREATE INDEX training_card_due ON training_card (userId, dueAt)');
    batch.execute('''
      CREATE TABLE repertoire (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        userId TEXT NOT NULL,
        name TEXT NOT NULL,
        side TEXT NOT NULL,
        createdAt INTEGER NOT NULL
      )
    ''');
    batch.execute('''
      CREATE TABLE repertoire_move (
        repertoireId INTEGER NOT NULL,
        fen TEXT NOT NULL,
        uci TEXT NOT NULL,
        san TEXT NOT NULL,
        PRIMARY KEY (repertoireId, fen, uci)
      )
    ''');
    batch.execute('''
      CREATE TABLE mistake_scan (
        gameId TEXT NOT NULL,
        userId TEXT NOT NULL,
        scannedAt INTEGER NOT NULL,
        found INTEGER NOT NULL,
        PRIMARY KEY (gameId, userId)
      )
    ''');
  },
  // A mistake card's move played in the game, and the evaluations before it, after it and after
  // the best move. The games are looked through again to fill them in (the cards keep their
  // schedule).
  9: (batch) {
    batch.execute('ALTER TABLE training_card ADD COLUMN played TEXT');
    batch.execute('ALTER TABLE training_card ADD COLUMN beforeEval TEXT');
    batch.execute('ALTER TABLE training_card ADD COLUMN playedEval TEXT');
    batch.execute('ALTER TABLE training_card ADD COLUMN bestEval TEXT');
    batch.execute('DELETE FROM mistake_scan');
  },
  // How far the user went through each of their games in the analysis board (the best move arrow
  // unlocks at the end), and when correspondence games started (lichess's list of ongoing games
  // doesn't say).
  10: (batch) {
    batch.execute('''
      CREATE TABLE review_progress (
        gameId TEXT NOT NULL,
        userId TEXT NOT NULL,
        furthestPly INTEGER NOT NULL,
        unlocked INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        PRIMARY KEY (gameId, userId)
      )
    ''');
    batch.execute('''
      CREATE TABLE game_start (
        gameId TEXT PRIMARY KEY,
        startedAt INTEGER NOT NULL
      )
    ''');
  },
  // The tags on whole games (the user's verdict: Strong game, Good fight...), apart from the tags
  // on their moves, and the user's descriptions of their patterns.
  11: (batch) {
    batch.execute('''
      CREATE TABLE game_verdict (
        gameId TEXT NOT NULL,
        userId TEXT NOT NULL,
        tag TEXT NOT NULL,
        createdAt INTEGER NOT NULL,
        PRIMARY KEY (gameId, userId, tag)
      )
    ''');
    // A reviewed game's length, for its timeline in the insights.
    batch.execute('ALTER TABLE game_review ADD COLUMN plies INTEGER');
    // The weekly reviews finished: the focus and the rule chosen for the next week.
    batch.execute('''
      CREATE TABLE weekly_review (
        weekKey TEXT NOT NULL,
        userId TEXT NOT NULL,
        focusTag TEXT,
        rule TEXT,
        ruleKept TEXT,
        doneAt INTEGER NOT NULL,
        PRIMARY KEY (weekKey, userId)
      )
    ''');
    // The user's description of each pattern (a tag), in their own words.
    batch.execute('''
      CREATE TABLE pattern_note (
        tagId TEXT NOT NULL,
        userId TEXT NOT NULL,
        text TEXT NOT NULL,
        updatedAt INTEGER NOT NULL,
        PRIMARY KEY (tagId, userId)
      )
    ''');
  },
  // The user's moves compared with players at their rating (Maia): whether they played the best
  // move, and how likely a player at their rating was to; and the games compared.
  12: (batch) {
    batch.execute('''
      CREATE TABLE maia_move (
        gameId TEXT NOT NULL,
        userId TEXT NOT NULL,
        ply INTEGER NOT NULL,
        found INTEGER NOT NULL,
        expected REAL NOT NULL,
        rating INTEGER NOT NULL,
        san TEXT NOT NULL,
        opponent TEXT NOT NULL,
        playedAt INTEGER NOT NULL,
        PRIMARY KEY (gameId, userId, ply)
      )
    ''');
    batch.execute('''
      CREATE TABLE maia_game (
        gameId TEXT NOT NULL,
        userId TEXT NOT NULL,
        comparedAt INTEGER NOT NULL,
        PRIMARY KEY (gameId, userId)
      )
    ''');
  },
  // The move level: each compared move keeps the chance of its best move at a fixed ladder of
  // ratings, and each compared game the version of the comparison (older ones are redone).
  13: (batch) {
    batch.execute('ALTER TABLE maia_move ADD COLUMN ladder TEXT');
    batch.execute('ALTER TABLE maia_game ADD COLUMN version INTEGER');
  },
  // The other moves a card takes as right: nearly as good as the best (a tagged move's position
  // with several good moves).
  14: (batch) {
    batch.execute('ALTER TABLE training_card ADD COLUMN alsoRight TEXT');
    // A weekly review keeps the plan chosen for the next week, and what was done in it.
    batch.execute('ALTER TABLE weekly_review ADD COLUMN plan TEXT');
    batch.execute('ALTER TABLE weekly_review ADD COLUMN gamesReviewed INTEGER');
    batch.execute('ALTER TABLE weekly_review ADD COLUMN cardsDone INTEGER');
    batch.execute('ALTER TABLE weekly_review ADD COLUMN cardsRight INTEGER');
    batch.execute('ALTER TABLE weekly_review ADD COLUMN tagged INTEGER');
  },
  // The books read in Knightly: each book's file (kept in the app's files), where the reader is in
  // it (a block of its text) and its bookmarks.
  15: (batch) {
    batch.execute('''
      CREATE TABLE book (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        author TEXT NOT NULL,
        format TEXT NOT NULL,
        addedAt INTEGER NOT NULL,
        openedAt INTEGER,
        position INTEGER NOT NULL,
        blocks INTEGER NOT NULL,
        diagrams INTEGER NOT NULL
      )
    ''');
    batch.execute('''
      CREATE TABLE book_bookmark (
        bookId TEXT NOT NULL,
        block INTEGER NOT NULL,
        createdAt INTEGER NOT NULL,
        PRIMARY KEY (bookId, block)
      )
    ''');
  },
  // The diagrams found on the pages of PDF books (their box as fractions of the page, the position
  // read, the side to play when known), the pages already searched for them, and notes on moves.
  16: (batch) {
    batch.execute('''
      CREATE TABLE book_diagram (
        bookId TEXT NOT NULL,
        page INTEGER NOT NULL,
        idx INTEGER NOT NULL,
        x0 REAL NOT NULL,
        y0 REAL NOT NULL,
        x1 REAL NOT NULL,
        y1 REAL NOT NULL,
        placement TEXT NOT NULL,
        orientation TEXT NOT NULL,
        toPlay TEXT,
        sure INTEGER NOT NULL,
        unsure TEXT NOT NULL,
        PRIMARY KEY (bookId, page, idx)
      )
    ''');
    // Notes written on moves of a book's text (by the move's index in the text), with the move's
    // label and where it is (an EPUB's block, a PDF's page) to list them.
    batch.execute('''
      CREATE TABLE book_note (
        bookId TEXT NOT NULL,
        move INTEGER NOT NULL,
        label TEXT NOT NULL,
        place INTEGER NOT NULL,
        note TEXT NOT NULL,
        createdAt INTEGER NOT NULL,
        PRIMARY KEY (bookId, move)
      )
    ''');
    batch.execute('''
      CREATE TABLE book_scanned_page (
        bookId TEXT NOT NULL,
        page INTEGER NOT NULL,
        PRIMARY KEY (bookId, page)
      )
    ''');
  },
  // Tags Knightly puts on the user's mistakes (auto tagging): marked [auto], with the tactic's
  // theme and why; and the games it tagged.
  17: (batch) {
    batch.execute('ALTER TABLE move_tag ADD COLUMN auto INTEGER NOT NULL DEFAULT 0');
    batch.execute('ALTER TABLE move_tag ADD COLUMN theme TEXT');
    batch.execute('ALTER TABLE move_tag ADD COLUMN reason TEXT');
    batch.execute('''
      CREATE TABLE auto_tag_scan (
        gameId TEXT NOT NULL,
        userId TEXT NOT NULL,
        taggedAt INTEGER NOT NULL,
        found INTEGER NOT NULL,
        PRIMARY KEY (gameId, userId)
      )
    ''');
  },
  // A puzzle played out as structured (e.g. a Chess Tempo problem): the opponent's move that sets
  // it up, played first from the position before it, and the rest of its solution after the move to
  // find.
  18: (batch) {
    batch.execute('ALTER TABLE training_card ADD COLUMN setupFen TEXT');
    batch.execute('ALTER TABLE training_card ADD COLUMN setupMove TEXT');
    batch.execute('ALTER TABLE training_card ADD COLUMN line TEXT');
  },
};
