import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/model/review/auto_tagger.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/review/tag_list_screen.dart';
import 'package:lichess_mobile/src/view/settings/reminder_settings_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/settings.dart';
import 'package:material_ui/material_ui.dart';

/// Tagging and insights: who tags the user's games, their tags, and the reviews built from them.
class const TaggingSettingsScreen({super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const TaggingSettingsScreen());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(autoTagSettingsProvider);
    final auto = settings.mode == TagMode.automatically;
    final onCount = kAutoTagIds.where((id) => !settings.off.contains(id)).length;
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Tagging and insights')),
      body: ListView(
        children: [
          ListSection(
            header: const Text('Tagging'),
            hasLeading: true,
            children: [
              ListTile(
                key: const ValueKey('tag-my-games'),
                leading: const Icon(Icons.sell_outlined),
                title: const Text('Tag my games'),
                subtitle: Text(auto ? 'Automatically' : 'Myself'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(TagModeScreen.buildRoute()),
              ),
              if (auto) ...[
                ListTile(
                  leading: const Icon(Icons.tune),
                  title: const Text('Which tags'),
                  subtitle: Text('$onCount of ${kAutoTagIds.length} · your own tags stay yours'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(AutoTagTagsScreen.buildRoute()),
                ),
                SwitchSettingTile(
                  leading: const Icon(Icons.extension_outlined),
                  title: const Text('Name the tactic'),
                  subtitle: const Text('"Missed tactic · fork", not just "Missed tactic"'),
                  value: settings.nameTactic,
                  onChanged: ref.read(autoTagSettingsProvider.notifier).setNameTactic,
                ),
              ],
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Your tags'),
                subtitle: const Text('Rename, remove or add your own'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(TagListScreen.buildRoute()),
              ),
            ],
          ),
          ListSection(
            header: const Text('Insights'),
            hasLeading: true,
            children: [
              ListTile(
                leading: const Icon(Icons.date_range),
                title: const Text('Weekly review'),
                subtitle: Text(reminderPrefsSummary(ref.watch(reminderPrefsProvider))),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(ReminderSettingsScreen.buildRoute()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Who tags the user's games: Myself or Automatically. Switching to Automatically offers to tag the
/// games of the last month.
class const TagModeScreen({super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const TagModeScreen());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(autoTagSettingsProvider).mode;
    final notifier = ref.read(autoTagSettingsProvider.notifier);
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Tag my games')),
      body: ListView(
        children: [
          RadioGroup<TagMode>(
            groupValue: mode,
            onChanged: (value) async {
              if (value == null || value == mode) return;
              await notifier.setMode(value);
              if (value == TagMode.automatically && context.mounted) {
                await _offerGamesSoFar(context, ref);
              }
            },
            child: const ListSection(
              children: [
                RadioListTile<TagMode>(
                  key: ValueKey('tag-mode-myself'),
                  value: TagMode.myself,
                  title: Text('Myself'),
                  subtitle: Text(
                    'You tag each flagged move, in your reviews and Tag the rest. You remember better '
                    'what you worked out yourself. +5 XP a tag.',
                  ),
                ),
                RadioListTile<TagMode>(
                  key: ValueKey('tag-mode-auto'),
                  value: TagMode.automatically,
                  title: Text('Automatically'),
                  subtitle: Text(
                    'Knightly tags each mistake once the game is analysed, and says why. You read '
                    'your insights; change any tag you disagree with.',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _offerGamesSoFar(BuildContext context, WidgetRef ref) async {
    final tagAll = await showAdaptiveBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => const _GamesSoFarSheet(),
    );
    if (tagAll == true && context.mounted) {
      await Navigator.of(context).push(AutoTagProgressScreen.buildRoute());
    }
  }
}

/// Asks whether to tag the games of the last month too, with how many there are.
class const _GamesSoFarSheet() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16.0, 0.0, 16.0, 16.0),
        child: FutureBuilder<List<GameId>>(
          future: ref.read(autoTaggingProvider).gamesToTag(),
          builder: (context, snapshot) {
            final count = snapshot.data?.length;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Tag your games so far?',
                  style: TextStyle(fontFamily: Mono.serif, fontSize: 22, color: scheme.onSurface),
                ),
                const SizedBox(height: 8.0),
                Text(
                  'From now on, each new game is tagged once it’s analysed. Your games of the last '
                  '30 days can be done too${count == null ? '.' : ': $count to tag.'} Moves you '
                  'already tagged keep your tags.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16.0),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: const Text('New games only'),
                      ),
                    ),
                    const SizedBox(width: 8.0),
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('tag-games-so-far'),
                        onPressed: count == 0 ? null : () => Navigator.of(context).pop(true),
                        child: Text(count == null ? 'Tag them' : 'Tag $count games'),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The starter tags Knightly puts, each on or off: grouped by how reliable its rule is.
class const AutoTagTagsScreen({super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const AutoTagTagsScreen());

  static const _groups = [
    (
      'Sure',
      [
        (kTimeTroubleTag, 'Under 10 seconds, or a tenth of your time'),
        ('opening_mistake', 'By move 12'),
        ('endgame_technique', 'From move 36, or little material left'),
      ],
    ),
    (
      'Usually right',
      [
        ('hanging_piece', 'Their best answer takes a piece you left undefended'),
        ('missed_tactic', 'You missed a win: a fork, a pin, a mate…'),
      ],
    ),
    (
      'Best guess',
      [
        ('calculation_error', 'Your capture or check fails a few moves on'),
        ('positional_error', 'Everything else: no material lost soon after'),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final off = ref.watch(autoTagSettingsProvider).off;
    final notifier = ref.read(autoTagSettingsProvider.notifier);
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Which tags')),
      body: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0.0),
            child: Text('The ones turned off are left for you to tag.'),
          ),
          for (final (title, tags) in _groups)
            ListSection(
              header: Text(title),
              children: [
                for (final (id, rule) in tags)
                  SwitchSettingTile(
                    title: Text(tagList.byId(id)?.label ?? id),
                    subtitle: Text(rule),
                    value: !off.contains(id),
                    onChanged: (on) => notifier.setTagOn(id, on),
                  ),
              ],
            ),
          const Padding(
            padding: EdgeInsets.all(16.0),
            child: Text(
              "Good moves, Good plan and your own tags can't be seen in the moves: they're always "
              'yours.',
            ),
          ),
        ],
      ),
    );
  }
}

/// Tags the games of the last month, showing how far it got and the tags found so far. Closing
/// it lets the tagging carry on.
class const AutoTagProgressScreen({super.key}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const AutoTagProgressScreen());

  @override
  ConsumerState<AutoTagProgressScreen> createState() => _AutoTagProgressScreenState();
}

class _AutoTagProgressScreenState() extends ConsumerState<AutoTagProgressScreen> {
  AutoTagProgress? _progress;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    final tagging = ref.read(autoTaggingProvider);
    tagging
        .tagRecentGames(
          max: 1000,
          onProgress: (progress) {
            if (mounted) setState(() => _progress = progress);
          },
        )
        .whenComplete(() {
          if (mounted) setState(() => _done = true);
        });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final progress = _progress;
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    final found = progress?.found ?? const IMapConst<String, int>({});
    final sorted = found.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Tagging your games')),
      body: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          Text(
            _done
                ? 'Done.'
                : progress == null
                ? 'Getting your games…'
                : '${progress.done} of ${progress.total}.',
            key: const ValueKey('auto-tag-progress'),
            style: TextStyle(fontFamily: Mono.serif, fontSize: 28, color: scheme.onSurface),
          ),
          const SizedBox(height: 8.0),
          if (!_done)
            LinearProgressIndicator(
              value: progress == null || progress.total == 0
                  ? null
                  : progress.done / progress.total,
            ),
          const SizedBox(height: 8.0),
          Text(
            _done
                ? 'Your insights and reviews now use these tags.'
                : 'Each game is analysed on the phone, then tagged.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          if (sorted.isNotEmpty) ...[
            const SizedBox(height: 20.0),
            const Text('Found so far'),
            for (final MapEntry(key: id, value: count) in sorted)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tagList.byId(id)?.label ?? id),
                trailing: Text('$count'),
              ),
          ],
          const SizedBox(height: 20.0),
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_done ? 'Close' : 'Carry on in the background'),
          ),
        ],
      ),
    );
  }
}
