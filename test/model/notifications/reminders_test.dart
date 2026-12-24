import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/account/ongoing_game.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/common/speed.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/model/user/user.dart';

OngoingGame _game({
  String id = 'abcdefgh',
  bool isMyTurn = true,
  Duration left = const Duration(hours: 20),
  Speed speed = Speed.correspondence,
}) => OngoingGame(
  id: GameId(id),
  fullId: GameFullId('${id}wxyz'),
  orientation: Side.white,
  fen: kInitialFEN,
  perf: Perf.correspondence,
  speed: speed,
  variant: Variant.standard,
  opponent: const LightUser(id: UserId('marcop'), name: 'MarcoP'),
  isMyTurn: isMyTurn,
  secondsLeft: left.inSeconds,
);

void main() {
  // A Thursday, 09:00.
  final now = DateTime(2026, 11, 26, 9);

  group('deadline reminders', () {
    test('at the hours chosen, in words, the last one saying what happens', () {
      final reminders = planDeadlineReminders([_game()], const ReminderPrefs(), now);
      // The deadline: Friday 05:00. 14h, 8h and 2h before.
      expect(reminders.map((r) => r.at), [
        DateTime(2026, 11, 26, 15),
        DateTime(2026, 11, 26, 21),
        DateTime(2026, 11, 27, 3),
      ]);
      expect(reminders.map((r) => r.title), [
        '14 hours left vs MarcoP',
        '8 hours left vs MarcoP',
        '2 hours left vs MarcoP',
      ]);
      expect(reminders[0].body, 'Your move · play by 05:00 tomorrow.');
      expect(reminders[2].body, 'Your move · play by 05:00 today or you lose on time.');
      expect(reminders.every((r) => r.fullId == const GameFullId('abcdefghwxyz')), isTrue);
    });

    test('only those still ahead, and only for correspondence games waiting for a move', () {
      final reminders = planDeadlineReminders(
        [
          _game(left: const Duration(hours: 5)),
          _game(id: 'theirtur', isMyTurn: false),
          _game(id: 'blitz000', speed: Speed.blitz),
        ],
        const ReminderPrefs(),
        now,
      );
      expect(reminders.map((r) => r.title), ['2 hours left vs MarcoP']);
    });

    test('off, or other hours, as set', () {
      expect(planDeadlineReminders([_game()], const ReminderPrefs(deadlines: false), now), isEmpty);
      final reminders = planDeadlineReminders(
        [_game()],
        ReminderPrefs(deadlineHours: ISet(const {1, 4})),
        now,
      );
      expect(reminders.map((r) => r.title), ['4 hours left vs MarcoP', '1 hour left vs MarcoP']);
    });

    test('the time as read when the reminder comes', () {
      expect(formatReminderTime(DateTime(2026, 11, 26, 13, 45), from: now), '13:45 today');
      expect(formatReminderTime(DateTime(2026, 11, 27, 9), from: now), '09:00 tomorrow');
      expect(formatReminderTime(DateTime(2026, 11, 30, 9), from: now), 'Monday 09:00');
    });
  });

  group('daily reminders', () {
    test("today's training reminder only while the training isn't done", () {
      List<DateTime> trainingAt({required bool done}) => planDailyReminders(
        const ReminderPrefs(streak: false),
        now,
        trainingDone: done,
        currentStreak: 0,
        todayCounts: false,
      ).map((r) => r.at).toList();

      expect(trainingAt(done: false).first, DateTime(2026, 11, 26, 19));
      expect(trainingAt(done: false), hasLength(kDailyRemindersDays));
      expect(trainingAt(done: true).first, DateTime(2026, 11, 27, 19));
    });

    test('the streak reminder only with a streak to keep', () {
      IList<PlannedReminder> streak({required int days, required bool counts}) =>
          planDailyReminders(
            const ReminderPrefs(training: false),
            now,
            trainingDone: false,
            currentStreak: days,
            todayCounts: counts,
          );

      final atRisk = streak(days: 12, counts: false);
      expect(atRisk.first.at, DateTime(2026, 11, 26, 21));
      expect(atRisk.first.title, 'Your 12-day streak ends at midnight');
      // Today counts already: from tomorrow.
      expect(streak(days: 12, counts: true).first.at, DateTime(2026, 11, 27, 21));
      // No streak: nothing.
      expect(streak(days: 0, counts: false), isEmpty);
    });

    test('with the background check, only today and tomorrow', () {
      final planned = planDailyReminders(
        const ReminderPrefs(streak: false),
        now,
        trainingDone: false,
        currentStreak: 0,
        todayCounts: false,
        days: kDailyRemindersDaysChecked,
      );
      expect(planned.map((r) => r.at), [DateTime(2026, 11, 26, 19), DateTime(2026, 11, 27, 19)]);
    });

    test('the streak the app saved, as the background check reads it later', () {
      String saved(DateTime day, {required bool counts, int freezes = 0}) =>
          streakSnapshot(current: 12, todayCounts: counts, freezes: freezes, now: day);
      final yesterday = DateTime(2026, 11, 25, 22);

      expect(streakFromSnapshot(saved(now, counts: false), now), 12);
      // Yesterday counted: still going.
      expect(streakFromSnapshot(saved(yesterday, counts: true), now), 12);
      // Yesterday didn't count: gone, unless a freeze covers it.
      expect(streakFromSnapshot(saved(yesterday, counts: false), now), 0);
      expect(streakFromSnapshot(saved(yesterday, counts: false, freezes: 1), now), 12);
      // Older: not known.
      expect(streakFromSnapshot(saved(DateTime(2026, 11, 20), counts: true), now), 0);
      expect(streakFromSnapshot(null, now), 0);
    });
  });

  test('the settings are saved and read back', () {
    final prefs = const ReminderPrefs().copyWith(
      deadlineHours: ISet(const {24, 1}),
      trainingTime: (hour: 18, minute: 30),
      dailyPuzzle: true,
      weeklyDay: DateTime.sunday,
      weeklyTime: (hour: 9, minute: 30),
    );
    expect(ReminderPrefs.fromJson(prefs.toJson()), prefs);
    expect(ReminderPrefs.read(null), const ReminderPrefs());
    expect(ReminderPrefs.read('not json'), const ReminderPrefs());
  });
}
