import 'dart:convert';
import 'dart:ui';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:lichess_mobile/l10n/l10n.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/account/ongoing_game.dart';
import 'package:lichess_mobile/src/model/auth/auth_storage.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/correspondence/correspondence_premoves.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_goals.dart';
import 'package:lichess_mobile/src/model/game/exported_game.dart';
import 'package:lichess_mobile/src/model/notifications/notifications.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/model/progression/xp_rules.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/service/reminder_service.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workmanager/workmanager.dart';

final _logger = Logger('BackgroundCheck');

/// How often the background check runs, at best: Android may run it later (Doze, battery saver).
const kBackgroundCheckInterval = Duration(minutes: 30);

/// Storage keys of what the background check last saw, so that it tells only what's new. Written
/// only by the background check (the app keeps its preferences in a cache of its own).
const _kSeenTurnsKey = 'knightly.bg.seenTurns';
const _kSeenChallengesKey = 'knightly.bg.seenChallenges';
const _kSeenDailyPuzzleKey = 'knightly.bg.seenDailyPuzzle';

/// The entry point of the background check, run by Android about every
/// [kBackgroundCheckInterval] while the app is closed.
@pragma('vm:entry-point')
void knightlyBackgroundDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      await runBackgroundCheck();
    } catch (e, st) {
      _logger.warning('Background check failed', e, st);
    }
    // Never retried sooner: the next run comes anyway.
    return true;
  });
}

/// Asks lichess for the games where it's the user's move, the challenges and the puzzle of the
/// day; tells what's new, and plans the deadline reminders again. Plans the training and streak
/// reminders again too, with what's done today.
Future<void> runBackgroundCheck({http.Client? client}) async {
  DartPluginRegistrant.ensureInitialized();
  final storage = SharedPreferencesAsync();
  final prefs = ReminderPrefs.read(await storage.getString(kReminderPrefsKey));
  final authUser = await const AuthStorage().read();
  if (authUser == null) return;
  final http.Client httpClient = client ?? http.Client();
  final headers = {'Authorization': 'Bearer ${authUser.token}'};
  final l10n = await AppLocalizations.delegate.load(PlatformDispatcher.instance.locale);
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('ic_stat_knightly'),
    ),
  );
  final scheduler = ReminderScheduler(plugin, l10n);

  try {
    if (prefs.deadlines) {
      final response = await httpClient.get(
        lichessUri('/api/account/playing', {'nb': '50'}),
        headers: headers,
      );
      if (response.statusCode == 200) {
        final now = DateTime.now();
        final games = ongoingGamesFromServerJson(
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
        );
        final myTurn = [
          for (final game in games)
            if (game.isMyTurn && game.secondsLeft != null && !game.isRealTime) game,
        ];
        // The premoves saved on the analysis board, played for the games where the opponent
        // moved: those aren't waiting any more.
        final premoves = await _playPremoves(scheduler, httpClient, headers, myTurn);
        final waiting = [
          for (final game in myTurn)
            if (!premoves.played.contains(game.id)) game,
        ];
        // "Your move": the games newly waiting.
        // The first run only notes them: they were known in the app.
        final seenList = await storage.getStringList(_kSeenTurnsKey);
        final seen = seenList?.toSet();
        for (final game in waiting) {
          if (seen == null || seen.contains(game.fullId.value)) continue;
          final deadline = now.add(Duration(seconds: game.secondsLeft!));
          final notPremoved = premoves.notOneOf[game.id];
          await scheduler.show(
            CorresGameUpdateNotification(
              game.fullId,
              'Your move vs ${game.opponent?.name ?? 'your opponent'}',
              [
                if (notPremoved != null) "$notPremoved wasn't one of your premoves.",
                'Play by ${formatReminderTime(deadline, from: now)}.',
              ].join(' '),
            ),
          );
        }
        await storage.setStringList(_kSeenTurnsKey, [
          for (final game in waiting) game.fullId.value,
        ]);
        await scheduler.replace(
          {ReminderKind.deadline},
          planDeadlineReminders(
            games.where((game) => !premoves.played.contains(game.id)),
            prefs,
            now,
          ),
        );
        await scheduler.clearShownDeadlines({for (final game in waiting) game.fullId.value});
      }

      // New challenges.
      final challenges = await httpClient.get(lichessUri('/api/challenge'), headers: headers);
      if (challenges.statusCode == 200) {
        final incoming =
            ((jsonDecode(utf8.decode(challenges.bodyBytes)) as Map<String, dynamic>)['in']
                        as List<dynamic>? ??
                    const [])
                .cast<Map<String, dynamic>>();
        final seen = (await storage.getStringList(_kSeenChallengesKey))?.toSet();
        for (final challenge in incoming) {
          final id = challenge['id'] as String;
          if (seen == null || seen.contains(id)) continue;
          final from = (challenge['challenger'] as Map<String, dynamic>?)?['name'] ?? 'Someone';
          final timeControl = (challenge['timeControl'] as Map<String, dynamic>?)?['show'];
          await scheduler.show(
            KnightlyReminderNotification(
              reminderId(ReminderKind.deadline, 'challenge:$id'),
              'challenge',
              'Challenge from $from',
              [?timeControl, if (challenge['rated'] == true) 'Rated' else 'Casual'].join(' · '),
            ),
          );
        }
        await storage.setStringList(_kSeenChallengesKey, [
          for (final challenge in incoming) challenge['id'] as String,
        ]);
      }
    }

    // A new puzzle of the day.
    String? dailyPuzzleId;
    if (prefs.dailyPuzzle) {
      final response = await httpClient.get(lichessUri('/api/puzzle/daily'), headers: headers);
      if (response.statusCode == 200) {
        final puzzle =
            (jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>)['puzzle']
                as Map<String, dynamic>;
        final id = puzzle['id'] as String;
        dailyPuzzleId = id;
        final last = await storage.getString(_kSeenDailyPuzzleKey);
        if (last != null && last != id) {
          await scheduler.show(
            KnightlyReminderNotification(
              reminderId(ReminderKind.training, 'daily-puzzle:$id'),
              'dailyPuzzle',
              'New puzzle of the day',
              'Rated ${puzzle['rating']} · solve it in Knightly.',
            ),
          );
        }
        await storage.setString(_kSeenDailyPuzzleKey, id);
      }
    }

    if (prefs.training || prefs.streak) {
      try {
        await _planDailyReminders(
          scheduler,
          prefs,
          storage,
          httpClient,
          headers,
          authUser.user.id,
          dailyPuzzleId: dailyPuzzleId,
        );
      } catch (e, st) {
        _logger.warning('Could not plan the daily reminders', e, st);
      }
    }
  } finally {
    if (client == null) httpClient.close();
  }
}

/// Plans today's and tomorrow's training and streak reminders again, with what's done today: in
/// Knightly (its database) and on lichess (the games and puzzles not synced yet, played on
/// lichess.org or in another app). Today's don't come for a training done, or a day that counts.
Future<void> _planDailyReminders(
  ReminderScheduler scheduler,
  ReminderPrefs prefs,
  SharedPreferencesAsync storage,
  http.Client httpClient,
  Map<String, String> headers,
  UserId userId, {
  required String? dailyPuzzleId,
}) async {
  final now = DateTime.now();
  final since = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch.toString();
  final goals = parseStoredDailyGoals(await storage.getString(dailyGoalsStorageKey(userId)));
  Iterable<Map<String, dynamic>> ndjson(http.Response response) => const LineSplitter()
      .convert(utf8.decode(response.bodyBytes))
      .where((line) => line.trim().isNotEmpty)
      .map((line) => jsonDecode(line) as Map<String, dynamic>);
  final ndjsonHeaders = {...headers, 'Accept': 'application/x-ndjson'};

  final gameIds = <String>{};
  if (goals.play) {
    final response = await httpClient.get(
      lichessUri('/api/games/user/${userId.value}', {'since': since, 'max': '50'}),
      headers: ndjsonHeaders,
    );
    if (response.statusCode == 200) {
      for (final json in ndjson(response)) {
        final game = LightExportedGame.fromServerJson(json);
        if (isPlayedGame(game.status)) gameIds.add(game.id.value);
      }
    }
  }

  final solved = <String>{};
  var puzzleId = dailyPuzzleId;
  if (goals.puzzle) {
    if (puzzleId == null) {
      final response = await httpClient.get(lichessUri('/api/puzzle/daily'), headers: headers);
      if (response.statusCode == 200) {
        puzzleId =
            ((jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>)['puzzle']
                    as Map<String, dynamic>)['id']
                as String;
      }
    }
    final response = await httpClient.get(
      lichessUri('/api/puzzle/activity', {'since': since, 'max': '50'}),
      headers: ndjsonHeaders,
    );
    if (response.statusCode == 200) {
      for (final json in ndjson(response)) {
        if (json['win'] == true) {
          if ((json['puzzle'] as Map<String, dynamic>?)?['id'] case final String id) solved.add(id);
        }
      }
    }
  }

  final db = await _openDatabase();
  try {
    final today = await readTodayTraining(
      db,
      userId,
      goals,
      now: now,
      lichessGameIds: gameIds,
      lichessSolvedPuzzles: solved,
      dailyPuzzleId: puzzleId,
    );
    await scheduler.replace(
      {ReminderKind.training, ReminderKind.streak},
      planDailyReminders(
        prefs,
        now,
        trainingDone: today.trainingDone,
        currentStreak: streakFromSnapshot(await storage.getString(kStreakSnapshotKey), now),
        todayCounts: today.todayCounts,
        days: kDailyRemindersDaysChecked,
      ),
    );
  } finally {
    await db.close();
  }
}

/// Knightly's database, a connection of its own: the app may have it open, and closing a shared
/// one here would close it there.
Future<Database> _openDatabase() async => await openKnightlyDatabase(
  databaseFactory,
  join(await getDatabasesPath(), kKnightlyDatabaseName),
  singleInstance: false,
);

/// Plays the premoves saved for the correspondence games where it's the user's move ([myTurn]):
/// the line starting with the opponent's move, through the Board API, with a notification. Their
/// move not being one, the premoves are dropped. Returns the games played in, and the opponent's
/// move in words for those whose premoves were dropped.
Future<({Set<GameId> played, Map<GameId, String> notOneOf})> _playPremoves(
  ReminderScheduler scheduler,
  http.Client httpClient,
  Map<String, String> headers,
  List<OngoingGame> myTurn,
) async {
  final played = <GameId>{};
  final notOneOf = <GameId, String>{};
  if (myTurn.isEmpty) return (played: played, notOneOf: notOneOf);
  final db = await _openDatabase();
  try {
    for (final game in myTurn) {
      final saved = await readPremoves(db, game.id);
      if (saved == null) continue;
      final premove = premoveFor(saved, board: game.fen.split(' ').first, turn: game.orientation);
      // Taken before it's sent, so that the app doesn't play it too.
      await savePremoves(db, game.id, premove?.rest);
      if (premove == null) {
        if (game.lastMove case final move?) {
          if (opponentMoveFrom(saved, move) case final theirs?) notOneOf[game.id] = theirs;
        }
        continue;
      }
      final response = await httpClient.post(
        lichessUri('/api/board/game/${game.id.value}/move/${premove.reply.uci}'),
        headers: headers,
      );
      if (response.statusCode != 200) {
        _logger.warning('Premove not accepted (${response.statusCode}): ${response.body}');
        await savePremoves(db, game.id, saved);
        continue;
      }
      played.add(game.id);
      final opponent = game.opponent?.name ?? 'your opponent';
      await scheduler.show(
        KnightlyReminderNotification(
          reminderId(ReminderKind.deadline, 'premove:${game.id.value}:${premove.reply.uci}'),
          'premove',
          'Premove played vs $opponent',
          '${premove.theirMove}, so you played ${premove.replyMove}. $opponent to move.',
        ),
      );
    }
  } finally {
    await db.close();
  }
  return (played: played, notOneOf: notOneOf);
}
