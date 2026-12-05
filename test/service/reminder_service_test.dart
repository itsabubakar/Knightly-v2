import 'dart:convert';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/l10n/l10n.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/notifications/notifications.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/service/reminder_service.dart';
import 'package:material_ui/material_ui.dart';

import '../model/notifications/fake_notification_display.dart';

PlannedReminder _deadline(String game, int hour, DateTime at) => (
  id: reminderId(ReminderKind.deadline, '$game:$hour'),
  kind: ReminderKind.deadline,
  at: at,
  title: '$hour hours left vs MarcoP',
  body: 'Your move · play by 05:00 tomorrow.',
  fullId: GameFullId('${game}wxyz'),
);

void main() {
  late AppLocalizations l10n;
  setUpAll(() async => l10n = await AppLocalizations.delegate.load(const Locale('en')));

  test('scheduling again replaces the reminders of the kinds planned, and only those', () async {
    final display = FakeNotificationDisplay();
    final scheduler = ReminderScheduler(display, l10n);
    final at = DateTime.now().add(const Duration(hours: 3));
    final PlannedReminder training = (
      id: reminderId(ReminderKind.training, 'day'),
      kind: ReminderKind.training,
      at: at,
      title: "Today's training is waiting",
      body: 'A few minutes on your goals keeps the habit going.',
      fullId: null,
    );

    await scheduler.replace({ReminderKind.training}, IList([training]));
    await scheduler.replace({
      ReminderKind.deadline,
    }, IList([_deadline('gameaaaa', 8, at), _deadline('gamebbbb', 8, at)]));
    expect(display.scheduled, hasLength(3));
    expect(display.scheduled[training.id]!.$2.millisecondsSinceEpoch, at.millisecondsSinceEpoch);

    // gamebbbb was played: its reminder goes, the training one stays.
    await scheduler.replace({ReminderKind.deadline}, IList([_deadline('gameaaaa', 8, at)]));
    expect(display.scheduled.keys, unorderedEquals([training.id, _deadline('gameaaaa', 8, at).id]));
    final payload = jsonDecode(
      display.scheduled[_deadline('gameaaaa', 8, at).id]!.$1.payload!,
    ) as Map<String, dynamic>;
    expect(payload['channel'], 'corresDeadline');
    expect(payload['fullId'], 'gameaaaawxyz');
  });

  test('a deadline reminder already shown goes once the move is played', () async {
    final display = FakeNotificationDisplay();
    final scheduler = ReminderScheduler(display, l10n);
    final shown = _deadline('gameaaaa', 2, DateTime.now());
    await display.show(
      id: shown.id,
      title: shown.title,
      payload: jsonEncode({'channel': 'corresDeadline', 'fullId': 'gameaaaawxyz'}),
    );

    await scheduler.clearShownDeadlines({'gameaaaawxyz'});
    expect(await display.getActiveNotifications(), hasLength(1));
    await scheduler.clearShownDeadlines({});
    expect(await display.getActiveNotifications(), isEmpty);
  });

  test("a tapped weekly reminder is recognised from its payload, other notifications aren't", () {
    LocalNotification parsed(LocalNotification n) =>
        LocalNotification.fromJson(jsonDecode(jsonEncode(n.payload)) as Map<String, dynamic>);
    expect(
      ReminderService.tappedKindOf(
        parsed(const KnightlyReminderNotification(7, 'weekly', 'Weekly review', 'Ready')),
      ),
      ReminderKind.weekly,
    );
    expect(
      ReminderService.tappedKindOf(
        parsed(const KnightlyReminderNotification(8, 'training', 'Training', 'Today')),
      ),
      ReminderKind.training,
    );
    expect(ReminderService.tappedKindOf(const AnnounceNotification('Restart')), isNull);
  });
}
