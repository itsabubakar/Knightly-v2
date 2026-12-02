import 'dart:convert';
import 'dart:ui';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:lichess_mobile/l10n/l10n.dart';
import 'package:lichess_mobile/src/model/account/ongoing_game.dart';
import 'package:lichess_mobile/src/model/auth/auth_storage.dart';
import 'package:lichess_mobile/src/model/notifications/notifications.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/service/reminder_service.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
/// day; tells what's new, and plans the deadline reminders again.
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
        final waiting = [
          for (final game in games)
            if (game.isMyTurn && game.secondsLeft != null && !game.isRealTime) game,
        ];
        // "Your move": the games newly waiting.
        // The first run only notes them: they were known in the app.
        final seenList = await storage.getStringList(_kSeenTurnsKey);
        final seen = seenList?.toSet();
        for (final game in waiting) {
          if (seen == null || seen.contains(game.fullId.value)) continue;
          final deadline = now.add(Duration(seconds: game.secondsLeft!));
          await scheduler.show(
            CorresGameUpdateNotification(
              game.fullId,
              'Your move vs ${game.opponent?.name ?? 'your opponent'}',
              'Play by ${formatReminderTime(deadline, from: now)}.',
            ),
          );
        }
        await storage.setStringList(_kSeenTurnsKey, [
          for (final game in waiting) game.fullId.value,
        ]);
        await scheduler.replace({ReminderKind.deadline}, planDeadlineReminders(games, prefs, now));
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
    if (prefs.dailyPuzzle) {
      final response = await httpClient.get(lichessUri('/api/puzzle/daily'), headers: headers);
      if (response.statusCode == 200) {
        final puzzle =
            (jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>)['puzzle']
                as Map<String, dynamic>;
        final id = puzzle['id'] as String;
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
  } finally {
    if (client == null) httpClient.close();
  }
}
