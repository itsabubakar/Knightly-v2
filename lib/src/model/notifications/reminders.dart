import 'dart:convert';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/model/account/ongoing_game.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/speed.dart';

/// Storage key of the reminder settings ([ReminderPrefs]), as JSON.
const kReminderPrefsKey = 'knightly.reminders';

/// The hours before a correspondence deadline a reminder can be set at.
const kDeadlineReminderChoices = [24, 14, 8, 4, 2, 1];

/// Knightly's own notifications, made on the phone (lichess only sends its push notifications to
/// the official app): correspondence deadlines, and the daily training.
@immutable
class const ReminderPrefs({
  /// Reminders before a correspondence game is lost on time.
  final bool deadlines = true,

  /// How many hours before the deadline, from [kDeadlineReminderChoices].
  final ISet<int> deadlineHours = const ISetConst({14, 8, 2}),

  /// Whether Knightly checks lichess in the background (about every 30 minutes) for opponents'
  /// moves and challenges, so that the deadlines are known when the app is closed.
  final bool backgroundCheck = true,

  /// A reminder when today's training isn't done, at [trainingTime].
  final bool training = true,
  final ({int hour, int minute}) trainingTime = (hour: 19, minute: 0),

  /// A reminder when the streak would end tonight, at [streakTime].
  final bool streak = true,
  final ({int hour, int minute}) streakTime = (hour: 21, minute: 0),

  /// A notification when lichess has a new puzzle of the day (found by the background check).
  final bool dailyPuzzle = false,

  /// The weekly review, ready each week on [weeklyDay] (1 Monday … 7 Sunday) at [weeklyTime], with
  /// a notification when [weeklyReview] is on.
  final bool weeklyReview = true,
  final int weeklyDay = DateTime.saturday,
  final ({int hour, int minute}) weeklyTime = (hour: 11, minute: 0),
}) {
  ReminderPrefs copyWith({
    bool? deadlines,
    ISet<int>? deadlineHours,
    bool? backgroundCheck,
    bool? training,
    ({int hour, int minute})? trainingTime,
    bool? streak,
    ({int hour, int minute})? streakTime,
    bool? dailyPuzzle,
    bool? weeklyReview,
    int? weeklyDay,
    ({int hour, int minute})? weeklyTime,
  }) => ReminderPrefs(
    deadlines: deadlines ?? this.deadlines,
    deadlineHours: deadlineHours ?? this.deadlineHours,
    backgroundCheck: backgroundCheck ?? this.backgroundCheck,
    training: training ?? this.training,
    trainingTime: trainingTime ?? this.trainingTime,
    streak: streak ?? this.streak,
    streakTime: streakTime ?? this.streakTime,
    dailyPuzzle: dailyPuzzle ?? this.dailyPuzzle,
    weeklyReview: weeklyReview ?? this.weeklyReview,
    weeklyDay: weeklyDay ?? this.weeklyDay,
    weeklyTime: weeklyTime ?? this.weeklyTime,
  );

  factory fromJson(Map<String, dynamic> json) {
    ({int hour, int minute})? time(Object? value) =>
        value is Map<String, dynamic> ? (hour: value['h'] as int, minute: value['m'] as int) : null;
    const defaults = ReminderPrefs();
    return ReminderPrefs(
      deadlines: json['deadlines'] as bool? ?? defaults.deadlines,
      deadlineHours:
          (json['deadlineHours'] as List<dynamic>?)?.cast<int>().toISet() ?? defaults.deadlineHours,
      backgroundCheck: json['backgroundCheck'] as bool? ?? defaults.backgroundCheck,
      training: json['training'] as bool? ?? defaults.training,
      trainingTime: time(json['trainingTime']) ?? defaults.trainingTime,
      streak: json['streak'] as bool? ?? defaults.streak,
      streakTime: time(json['streakTime']) ?? defaults.streakTime,
      dailyPuzzle: json['dailyPuzzle'] as bool? ?? defaults.dailyPuzzle,
      weeklyReview: json['weeklyReview'] as bool? ?? defaults.weeklyReview,
      weeklyDay: json['weeklyDay'] as int? ?? defaults.weeklyDay,
      weeklyTime: time(json['weeklyTime']) ?? defaults.weeklyTime,
    );
  }

  Map<String, dynamic> toJson() => {
    'deadlines': deadlines,
    'deadlineHours': deadlineHours.toList()..sort(),
    'backgroundCheck': backgroundCheck,
    'training': training,
    'trainingTime': {'h': trainingTime.hour, 'm': trainingTime.minute},
    'streak': streak,
    'streakTime': {'h': streakTime.hour, 'm': streakTime.minute},
    'dailyPuzzle': dailyPuzzle,
    'weeklyReview': weeklyReview,
    'weeklyDay': weeklyDay,
    'weeklyTime': {'h': weeklyTime.hour, 'm': weeklyTime.minute},
  };

  /// The settings saved in [json] (null: the defaults).
  factory read(String? json) {
    if (json == null) return const ReminderPrefs();
    try {
      return ReminderPrefs.fromJson(jsonDecode(json) as Map<String, dynamic>);
    } catch (_) {
      return const ReminderPrefs();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ReminderPrefs && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

final reminderPrefsProvider = NotifierProvider<ReminderPrefsNotifier, ReminderPrefs>(
  ReminderPrefsNotifier.new,
  name: 'ReminderPrefsProvider',
);

class ReminderPrefsNotifier() extends Notifier<ReminderPrefs> {
  @override
  ReminderPrefs build() =>
      ReminderPrefs.read(LichessBinding.instance.sharedPreferences.getString(kReminderPrefsKey));

  Future<void> save(ReminderPrefs prefs) async {
    state = prefs;
    await LichessBinding.instance.sharedPreferences.setString(
      kReminderPrefsKey,
      jsonEncode(prefs.toJson()),
    );
  }
}

/// What a reminder is about.
enum ReminderKind() {
  deadline,
  training,
  streak,
  weekly,

  /// The midweek check-in of the weekly review's plan.
  checkIn,
}

/// A notification to show at [at].
typedef PlannedReminder = ({
  int id,
  ReminderKind kind,
  DateTime at,
  String title,
  String body,

  /// The game, for a deadline.
  GameFullId? fullId,
});

/// The id of a reminder: stable, so that planning again replaces it.
int reminderId(ReminderKind kind, String key) =>
    Object.hash('knightly-reminder', kind.name, key) & 0x7fffffff;

/// The reminders before the deadlines of the correspondence [games] where it's the user's move, at
/// the [prefs]' hours, as known at [now] (the games' clocks were read then).
IList<PlannedReminder> planDeadlineReminders(
  Iterable<OngoingGame> games,
  ReminderPrefs prefs,
  DateTime now,
) {
  if (!prefs.deadlines) return const IListConst([]);
  final hours = prefs.deadlineHours.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final game in games)
      if (game.speed == Speed.correspondence && game.isMyTurn && game.secondsLeft != null)
        for (final hour in hours)
          ?_deadlineReminder(game, hour, isLast: hour == hours.last, now: now),
  ].toIList();
}

PlannedReminder? _deadlineReminder(
  OngoingGame game,
  int hour, {
  required bool isLast,
  required DateTime now,
}) {
  final deadline = now.add(Duration(seconds: game.secondsLeft!));
  final at = deadline.subtract(Duration(hours: hour));
  // Already past (or just about): the next ones say it.
  if (!at.isAfter(now.add(const Duration(minutes: 1)))) return null;
  final opponent = game.opponent?.name ?? 'your opponent';
  final left = hour == 1 ? '1 hour' : '$hour hours';
  final by = 'play by ${formatReminderTime(deadline, from: at)}';
  return (
    id: reminderId(ReminderKind.deadline, '${game.id.value}:$hour'),
    kind: ReminderKind.deadline,
    at: at,
    title: '$left left vs $opponent',
    body: isLast ? 'Your move · $by or you lose on time.' : 'Your move · $by.',
    fullId: game.fullId,
  );
}

/// [time] as read at [from]: "13:45 today", "09:00 tomorrow", "Thursday 09:00".
String formatReminderTime(DateTime time, {required DateTime from}) {
  final clock = DateFormat.Hm().format(time);
  final days = DateTime(
    time.year,
    time.month,
    time.day,
  ).difference(DateTime(from.year, from.month, from.day)).inDays;
  return switch (days) {
    0 => '$clock today',
    1 => '$clock tomorrow',
    _ => '${DateFormat.EEEE().format(time)} $clock',
  };
}

/// How many days ahead the daily reminders are planned without the background check: they're
/// planned again each time the app runs, and must still come when it isn't opened for a few days.
const kDailyRemindersDays = 7;

/// How many days ahead with the background check, which plans them again about every 30 minutes
/// with what's done today: a reminder planned days ago never comes for a training since done.
const kDailyRemindersDaysChecked = 2;

/// Storage key of the streak as the app last knew it ([streakSnapshot]), for the background check.
const kStreakSnapshotKey = 'knightly.bg.streak';

/// The streak at [now], as the app saves it for the background check: [current] days, whether
/// today counts already ([todayCounts]), the [freezes] held.
String streakSnapshot({
  required int current,
  required bool todayCounts,
  required int freezes,
  required DateTime now,
}) => jsonEncode({
  'day': DateFormat('yyyy-MM-dd').format(now),
  'current': current,
  'counts': todayCounts,
  'freezes': freezes,
});

/// The streak at [now] from a [snapshot] the app saved: as it was that same day; the day after,
/// still going if that day counted or a freeze covers it; later, not known (0, and no reminder
/// says a number of days that may be wrong).
int streakFromSnapshot(String? snapshot, DateTime now) {
  if (snapshot == null) return 0;
  try {
    final json = jsonDecode(snapshot) as Map<String, dynamic>;
    String dayKey(int daysAgo) =>
        DateFormat('yyyy-MM-dd').format(DateTime(now.year, now.month, now.day - daysAgo));
    final current = json['current'] as int;
    if (json['day'] == dayKey(0)) return current;
    if (json['day'] == dayKey(1) && (json['counts'] == true || (json['freezes'] as int) > 0)) {
      return current;
    }
    return 0;
  } catch (_) {
    return 0;
  }
}

/// The daily training and streak reminders of the next [days] days, from [now].
///
/// Today's only if they're still needed: the training isn't done ([trainingDone]), and the streak
/// ([currentStreak] days) doesn't count today yet ([todayCounts]).
IList<PlannedReminder> planDailyReminders(
  ReminderPrefs prefs,
  DateTime now, {
  required bool trainingDone,
  required int currentStreak,
  required bool todayCounts,
  int days = kDailyRemindersDays,
}) {
  DateTime atDay(int day, ({int hour, int minute}) time) =>
      DateTime(now.year, now.month, now.day + day, time.hour, time.minute);
  String dayKey(DateTime at) => DateFormat('yyyy-MM-dd').format(at);
  return [
    if (prefs.training)
      for (var day = 0; day < days; day++)
        if (atDay(day, prefs.trainingTime) case final at
            when at.isAfter(now) && (day > 0 || !trainingDone))
          (
            id: reminderId(ReminderKind.training, dayKey(at)),
            kind: ReminderKind.training,
            at: at,
            title: "Today's training is waiting",
            body: 'A few minutes on your goals keeps the habit going.',
            fullId: null,
          ),
    if (prefs.streak)
      for (var day = 0; day < days; day++)
        if (atDay(day, prefs.streakTime) case final at
            when at.isAfter(now) &&
                (day > 0
                    // Later days: only with a streak to keep.
                    ? currentStreak > 0 || todayCounts
                    : currentStreak > 0 && !todayCounts))
          (
            id: reminderId(ReminderKind.streak, dayKey(at)),
            kind: ReminderKind.streak,
            at: at,
            title: day == 0
                ? 'Your $currentStreak-day streak ends at midnight'
                : 'Keep your streak',
            body: day == 0
                ? "Today doesn't count yet: finish today's training to keep it."
                : "If today doesn't count yet, finish today's training before midnight.",
            fullId: null,
          ),
  ].toIList();
}

/// When the weekly review of the week ending at or before [now] was ready: the last [weekday] at
/// [time] up to [now].
DateTime lastWeeklyReviewTime(int weekday, ({int hour, int minute}) time, DateTime now) {
  var day = DateTime(now.year, now.month, now.day, time.hour, time.minute);
  while (day.weekday != weekday || day.isAfter(now)) {
    day = DateTime(day.year, day.month, day.day - 1, time.hour, time.minute);
  }
  return day;
}

/// The notifications of the next two weekly reviews, from [now].
IList<PlannedReminder> planWeeklyReminders(ReminderPrefs prefs, DateTime now) {
  if (!prefs.weeklyReview) return const IListConst([]);
  final last = lastWeeklyReviewTime(prefs.weeklyDay, prefs.weeklyTime, now);
  return [
    for (var week = 1; week <= 2; week++)
      if (DateTime(last.year, last.month, last.day + 7 * week, last.hour, last.minute)
          case final at)
        (
          id: reminderId(ReminderKind.weekly, DateFormat('yyyy-MM-dd').format(at)),
          kind: ReminderKind.weekly,
          at: at,
          title: 'Your weekly review is ready',
          body: "The week's games and mistakes, in four short steps.",
          fullId: null,
        ),
  ].toIList();
}

/// The midweek check-in, when the plan of the review done on [since] asks for it: the Wednesday
/// after it, at 19:00, if it's still to come at [now].
IList<PlannedReminder> planCheckInReminders({
  required bool checkIn,
  required DateTime? since,
  required DateTime now,
}) {
  if (!checkIn || since == null) return const IListConst([]);
  var day = DateTime(since.year, since.month, since.day + 1, 19);
  while (day.weekday != DateTime.wednesday) {
    day = DateTime(day.year, day.month, day.day + 1, 19);
  }
  if (!day.isAfter(now) || day.difference(since).inDays >= 7) return const IListConst([]);
  return [
    (
      id: reminderId(ReminderKind.checkIn, DateFormat('yyyy-MM-dd').format(day)),
      kind: ReminderKind.checkIn,
      at: day,
      title: 'Midweek check-in',
      body: 'Your focus so far this week, and your plan.',
      fullId: null,
    ),
  ].toIList();
}
