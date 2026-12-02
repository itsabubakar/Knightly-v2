import 'dart:async';
import 'dart:convert';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/l10n/l10n.dart';
import 'package:lichess_mobile/src/localizations.dart';
import 'package:lichess_mobile/src/model/account/ongoing_game.dart';
import 'package:lichess_mobile/src/model/account/ongoing_games_notifier.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_training.dart';
import 'package:lichess_mobile/src/model/notifications/notifications.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/service/background_check.dart';
import 'package:lichess_mobile/src/service/notification_service.dart';
import 'package:logging/logging.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:workmanager/workmanager.dart';

final _logger = Logger('ReminderService');

/// The background check's unique name (see [knightlyBackgroundDispatcher]).
const _kBackgroundCheckName = 'knightly-background-check';

/// Sets and clears Knightly's scheduled notifications. Works in the app and in the background
/// check: it finds its notifications by their payload, so the two never keep lists apart.
class ReminderScheduler(
  final FlutterLocalNotificationsPlugin _plugin,
  final AppLocalizations _l10n,
) {
  /// Replaces the scheduled reminders of [kinds] with [planned].
  Future<void> replace(Set<ReminderKind> kinds, IList<PlannedReminder> planned) async {
    final keep = {for (final reminder in planned) reminder.id};
    for (final pending in await _plugin.pendingNotificationRequests()) {
      final kind = _kindOf(pending.payload);
      if (kind != null && kinds.contains(kind) && !keep.contains(pending.id)) {
        await _plugin.cancel(id: pending.id);
      }
    }
    for (final reminder in planned) {
      final notification = _notificationOf(reminder);
      await _plugin.zonedSchedule(
        id: reminder.id,
        scheduledDate: tz.TZDateTime.from(reminder.at.toUtc(), tz.UTC),
        notificationDetails: notification.details(_l10n),
        // A few minutes late is fine, and needs no "exact alarms" permission.
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: notification.title(_l10n),
        body: notification.body(_l10n),
        payload: jsonEncode(notification.payload),
      );
    }
  }

  /// Removes the deadline reminders already shown for the games no longer waiting for a move:
  /// the user moved, or the game is over.
  Future<void> clearShownDeadlines(Set<String> gamesWaiting) async {
    try {
      for (final active in await _plugin.getActiveNotifications()) {
        final payload = active.payload;
        if (active.id == null || payload == null || _kindOf(payload) != ReminderKind.deadline) {
          continue;
        }
        final fullId = (jsonDecode(payload) as Map<String, dynamic>)['fullId'] as String?;
        if (fullId != null && !gamesWaiting.contains(fullId)) {
          await _plugin.cancel(id: active.id!);
        }
      }
    } catch (e) {
      // Not supported on this platform.
    }
  }

  /// Shows [notification] now.
  Future<void> show(LocalNotification notification) => _plugin.show(
    id: notification.id,
    title: notification.title(_l10n),
    body: notification.body(_l10n),
    notificationDetails: notification.details(_l10n),
    payload: jsonEncode(notification.payload),
  );

  static LocalNotification _notificationOf(PlannedReminder reminder) => reminder.fullId != null
      ? CorresDeadlineNotification(reminder.id, reminder.fullId!, reminder.title, reminder.body)
      : KnightlyReminderNotification(
          reminder.id,
          reminder.kind.name,
          reminder.title,
          reminder.body,
        );

  static ReminderKind? _kindOf(String? payload) {
    if (payload == null) return null;
    try {
      final json = jsonDecode(payload) as Map<String, dynamic>;
      return switch (json['channel']) {
        'corresDeadline' => ReminderKind.deadline,
        'knightlyReminder' => ReminderKind.values.asNameMap()[json['kind']],
        _ => null,
      };
    } catch (_) {
      return null;
    }
  }
}

final reminderServiceProvider = Provider<ReminderService>((Ref ref) {
  final service = ReminderService(ref);
  ref.onDispose(service.dispose);
  return service;
}, name: 'ReminderServiceProvider');

/// Plans Knightly's reminders while the app runs: the correspondence deadlines each time the
/// ongoing games are known (when the app opens, and as games are played), the daily training and
/// streak reminders each time today's training changes. Also starts or stops the background check.
class ReminderService(final Ref _ref) {
  final List<ProviderSubscription<Object?>> _subscriptions = [];

  ReminderScheduler get _scheduler => ReminderScheduler(
    _ref.read(notificationDisplayProvider),
    _ref.read(localizationsProvider).strings,
  );

  void start() {
    _subscriptions.addAll([
      _ref.listen(ongoingGamesProvider, (_, _) {
        final value = _ref.read(ongoingGamesProvider).value;
        if (value != null) unawaited(_planDeadlines(value));
      }, fireImmediately: true),
      _ref.listen(dailyTrainingProvider, (_, _) => unawaited(_planDaily())),
      _ref.listen(progressionProvider, (_, _) => unawaited(_planDaily())),
      _ref.listen(reminderPrefsProvider, (_, _) {
        final games = _ref.read(ongoingGamesProvider).value;
        if (games != null) unawaited(_planDeadlines(games));
        unawaited(_planDaily());
        unawaited(_updateBackgroundCheck());
      }),
      _ref.listen(authControllerProvider, (_, _) => unawaited(_updateBackgroundCheck())),
    ]);
    unawaited(_planDaily());
    unawaited(_updateBackgroundCheck());
  }

  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.close();
    }
  }

  Future<void> _planDeadlines(IList<OngoingGame> games) async {
    try {
      final prefs = _ref.read(reminderPrefsProvider);
      final now = DateTime.now();
      await _scheduler.replace({ReminderKind.deadline}, planDeadlineReminders(games, prefs, now));
      await _scheduler.clearShownDeadlines({
        for (final game in games)
          if (game.isMyTurn) game.fullId.value,
      });
    } catch (e, st) {
      _logger.warning('Could not plan the deadline reminders', e, st);
    }
  }

  Future<void> _planDaily() async {
    try {
      final prefs = _ref.read(reminderPrefsProvider);
      final tasks = _ref.read(dailyTrainingProvider).value;
      final progression = _ref.read(progressionProvider).value;
      // Signed out: no training to remind of.
      final now = DateTime.now();
      final planned = _ref.read(authControllerProvider) == null
          ? const IListConst<PlannedReminder>([])
          : [
              ...planDailyReminders(
                prefs,
                now,
                trainingDone: tasks != null && tasks.every((task) => task.isDone),
                currentStreak: progression?.currentStreak ?? 0,
                todayCounts: progression?.playedToday ?? false,
              ),
              ...planWeeklyReminders(prefs, now),
            ].toIList();
      await _scheduler.replace({
        ReminderKind.training,
        ReminderKind.streak,
        ReminderKind.weekly,
      }, planned);
    } catch (e, st) {
      _logger.warning('Could not plan the daily reminders', e, st);
    }
  }

  Future<void> _updateBackgroundCheck() async {
    try {
      final prefs = _ref.read(reminderPrefsProvider);
      final on =
          _ref.read(authControllerProvider) != null &&
          prefs.backgroundCheck &&
          (prefs.deadlines || prefs.dailyPuzzle);
      await Workmanager().initialize(knightlyBackgroundDispatcher);
      if (on) {
        await Workmanager().registerPeriodicTask(
          _kBackgroundCheckName,
          _kBackgroundCheckName,
          frequency: kBackgroundCheckInterval,
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
        );
      } else {
        await Workmanager().cancelByUniqueName(_kBackgroundCheckName);
      }
    } catch (e) {
      // No background work on this platform (or in tests).
      _logger.fine('Background check not available: $e');
    }
  }
}
