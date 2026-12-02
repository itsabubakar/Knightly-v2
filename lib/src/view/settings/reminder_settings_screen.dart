import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/settings.dart';
import 'package:material_ui/material_ui.dart';

/// "19:00".
String formatReminderClock(({int hour, int minute}) time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

/// A summary of the reminder settings, for the Settings row.
String reminderPrefsSummary(ReminderPrefs prefs) {
  final hours = prefs.deadlineHours.toList()..sort((a, b) => b.compareTo(a));
  return [
    if (prefs.deadlines) 'Deadlines ${hours.map((h) => '${h}h').join(', ')}' else 'No deadlines',
    if (prefs.training) 'training ${formatReminderClock(prefs.trainingTime)}',
    if (prefs.streak) 'streak ${formatReminderClock(prefs.streakTime)}',
  ].join(' · ');
}

/// Knightly's own notifications, made on the phone: correspondence deadlines, the background
/// check, and the daily training reminders.
class const ReminderSettingsScreen({super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const ReminderSettingsScreen());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(reminderPrefsProvider);
    final notifier = ref.read(reminderPrefsProvider.notifier);
    final scheme = ColorScheme.of(context);

    Future<void> pickTime(
      ({int hour, int minute}) current,
      ReminderPrefs Function(({int hour, int minute}) time) update,
    ) async {
      final picked = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: current.hour, minute: current.minute),
      );
      if (picked != null) await notifier.save(update((hour: picked.hour, minute: picked.minute)));
    }

    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Notifications')),
      body: ListView(
        children: [
          ListSection(
            header: const SettingsSectionTitle('Correspondence'),
            children: [
              SwitchSettingTile(
                title: const Text('Deadline reminders'),
                subtitle: const Text('Before a game is lost on time, while it waits for your move'),
                value: prefs.deadlines,
                onChanged: (value) => notifier.save(prefs.copyWith(deadlines: value)),
              ),
              if (prefs.deadlines)
                ListTile(
                  title: const Text('Remind me'),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 8.0),
                    child: Wrap(
                      spacing: 8.0,
                      runSpacing: 4.0,
                      children: [
                        for (final hour in kDeadlineReminderChoices)
                          FilterChip(
                            key: ValueKey('deadline-$hour'),
                            label: Text('${hour}h before'),
                            selected: prefs.deadlineHours.contains(hour),
                            onSelected: (selected) {
                              final hours = selected
                                  ? prefs.deadlineHours.add(hour)
                                  : prefs.deadlineHours.remove(hour);
                              // At least one.
                              if (hours.isNotEmpty) {
                                notifier.save(prefs.copyWith(deadlineHours: hours));
                              }
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              SwitchSettingTile(
                title: const Text('Check for moves in the background'),
                subtitle: const Text(
                  "About every 30 minutes while Knightly is closed: tells you when it's your "
                  'move, and keeps the deadline reminders right',
                ),
                value: prefs.backgroundCheck,
                onChanged: (value) => notifier.save(prefs.copyWith(backgroundCheck: value)),
              ),
            ],
          ),
          ListSection(
            header: const SettingsSectionTitle('Training'),
            children: [
              SwitchSettingTile(
                title: const Text("Today's training reminder"),
                subtitle: const Text("Only when today's training isn't done"),
                value: prefs.training,
                onChanged: (value) => notifier.save(prefs.copyWith(training: value)),
              ),
              if (prefs.training)
                ListTile(
                  title: const Text('At'),
                  trailing: Text(formatReminderClock(prefs.trainingTime)),
                  onTap: () =>
                      pickTime(prefs.trainingTime, (time) => prefs.copyWith(trainingTime: time)),
                ),
              SwitchSettingTile(
                title: const Text('Streak at risk'),
                subtitle: const Text('When your streak would end tonight'),
                value: prefs.streak,
                onChanged: (value) => notifier.save(prefs.copyWith(streak: value)),
              ),
              if (prefs.streak)
                ListTile(
                  title: const Text('At'),
                  trailing: Text(formatReminderClock(prefs.streakTime)),
                  onTap: () =>
                      pickTime(prefs.streakTime, (time) => prefs.copyWith(streakTime: time)),
                ),
              SwitchSettingTile(
                title: const Text('Weekly review'),
                subtitle: const Text("When the week's review is ready"),
                value: prefs.weeklyReview,
                onChanged: (value) => notifier.save(prefs.copyWith(weeklyReview: value)),
              ),
              if (prefs.weeklyReview) ...[
                ListTile(
                  title: const Text('On'),
                  trailing: DropdownButton<int>(
                    key: const ValueKey('weekly-day'),
                    value: prefs.weeklyDay,
                    underline: const SizedBox.shrink(),
                    items: [
                      for (var day = DateTime.monday; day <= DateTime.sunday; day++)
                        DropdownMenuItem(
                          value: day,
                          // 1 January 2024 was a Monday: the Nth of January 2024 is weekday N.
                          child: Text(DateFormat.EEEE().format(DateTime(2024, 1, day))),
                        ),
                    ],
                    onChanged: (day) =>
                        day != null ? notifier.save(prefs.copyWith(weeklyDay: day)) : null,
                  ),
                ),
                ListTile(
                  title: const Text('At'),
                  trailing: Text(formatReminderClock(prefs.weeklyTime)),
                  onTap: () =>
                      pickTime(prefs.weeklyTime, (time) => prefs.copyWith(weeklyTime: time)),
                ),
              ],
              SwitchSettingTile(
                title: const Text('New puzzle of the day'),
                subtitle: const Text('Found by the background check'),
                value: prefs.dailyPuzzle,
                onChanged: (value) => notifier.save(prefs.copyWith(dailyPuzzle: value)),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 24.0),
            child: Text(
              'These notifications are made on your phone. Android may delay the background '
              "check to save battery: if it seems late, set Knightly's battery use to "
              '"Unrestricted" (Settings → Apps → Knightly → Battery).',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}
