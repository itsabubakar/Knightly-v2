import 'package:collection/collection.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/account/account_repository.dart';
import 'package:lichess_mobile/src/model/account/home_preferences.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/speed.dart';
import 'package:lichess_mobile/src/model/common/time_increment.dart';
import 'package:lichess_mobile/src/model/lobby/game_seek.dart';
import 'package:lichess_mobile/src/network/connectivity.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/view/game/game_screen.dart';
import 'package:lichess_mobile/src/view/game/game_screen_providers.dart';
import 'package:lichess_mobile/src/view/play/play_bottom_sheet.dart';
import 'package:lichess_mobile/src/view/play/playban.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform_alert_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// The hairline between the tiles.
const _kMatrixSpacing = 1.0;

/// The quick pairing (Minimal Mono): a grid of time controls ruled by hairlines, with a Custom
/// tile and a note on what lichess's Board API can't seek.
class const QuickGameMatrix({super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playban = ref.watch(accountProvider).value?.playban;
    final scheme = ColorScheme.of(context);

    if (playban != null) {
      return PlaybanMessage(playban: playban);
    }

    final homePrefs = ref.watch(homePreferencesProvider);
    final enabledControls = TimeIncrement.matrixPresets
        .where((tc) => !homePrefs.disabledTimeControls.contains(tc))
        .toList();
    final showCustom = homePrefs.customButtonEnabled;

    final rows = <List<TimeIncrement>>[];
    for (var i = 0; i < enabledControls.length; i += 3) {
      rows.add(enabledControls.sublist(i, (i + 3).clamp(0, enabledControls.length)));
    }
    if (rows.isEmpty && showCustom) {
      rows.add([]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListSectionHeader(
          title: Text(context.l10n.quickPairing),
          trailing: const Text('Rapid · Classical'),
        ),
        const SizedBox(height: 6.0),
        // The hairlines are the background showing between the tiles.
        Container(
          color: scheme.outlineVariant,
          padding: const EdgeInsets.all(_kMatrixSpacing),
          child: Column(
            children: [
              for (final (index, row) in rows.indexed) ...[
                if (index > 0) const SizedBox(height: _kMatrixSpacing),
                _SectionChoices(
                  choices: row,
                  showCustom: showCustom && index == rows.length - 1 && row.length < 3,
                ),
              ],
              if (showCustom && rows.every((r) => r.length >= 3)) ...[
                const SizedBox(height: _kMatrixSpacing),
                const _SectionChoices(choices: [], showCustom: true),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10.0),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline, size: 14, color: scheme.onSurfaceVariant),
            const SizedBox(width: 8.0),
            Expanded(
              child: Text(
                "Blitz and Bullet can't be seeked through lichess's Board API. Play Blitz against "
                'a friend or the AI.',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class const _SectionChoices({
  required final List<TimeIncrement> choices,
  final bool showCustom = false,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authUser = ref.watch(authControllerProvider);
    final connectionStatus = ref.watch(lichessConnectionStatusProvider);
    final isOnline = connectionStatus == LichessConnectionStatus.online;
    // Always three columns: a short last row keeps the tiles' width.
    final slots = 3 - choices.length - (showCustom ? 1 : 0);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, choice) in choices.indexed) ...[
            if (index > 0) const SizedBox(width: _kMatrixSpacing),
            Expanded(
              child: _ChoiceChip(
                key: ValueKey(choice),
                title: Text(choice.display),
                subtitle: Text(choice.speed.label(context.l10n)),
                speed: choice.speed,
                onTap: isOnline
                    ? () {
                        Navigator.of(context).pushHidingTabBar(
                          GameScreen.buildRoute(
                            source: LobbySource(GameSeek.fastPairing(choice, authUser)),
                          ),
                        );
                      }
                    : null,
              ),
            ),
          ],
          if (showCustom) ...[
            if (choices.isNotEmpty) const SizedBox(width: _kMatrixSpacing),
            Expanded(
              child: _ChoiceChip(
                title: Row(
                  children: [
                    const Icon(Icons.add, size: 16),
                    const SizedBox(width: 4.0),
                    Text(
                      context.l10n.custom,
                      style: const TextStyle(
                        fontFamily: Mono.sans,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
                subtitle: const Text('Any time'),
                onTap: isOnline
                    ? () {
                        showAdaptiveBottomSheet<void>(
                          context: context,
                          useRootNavigator: true,
                          isScrollControlled: true,
                          builder: (_) => PlayBottomSheet(navigator: Navigator.of(context)),
                        );
                      }
                    : null,
              ),
            ),
          ],
          for (var i = 0; i < slots; i++) ...[
            const SizedBox(width: _kMatrixSpacing),
            Expanded(child: ColoredBox(color: ColorScheme.of(context).surface)),
          ],
        ],
      ),
    );
  }
}

class const _ChoiceChip({
  required final Widget title,
  final Widget? subtitle,
  final Speed? speed,
  required final void Function()? onTap,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Opacity(
      opacity: onTap != null ? 1.0 : 0.5,
      child: Material(
        color: scheme.surface,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12.0, 11.0, 12.0, 10.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The time control in the serif.
                DefaultTextStyle.merge(
                  style: TextStyle(
                    fontFamily: Mono.serif,
                    fontSize: 22,
                    height: 1.1,
                    color: scheme.onSurface,
                  ),
                  child: title,
                ),
                if (subtitle != null)
                  DefaultTextStyle.merge(
                    style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                    child: subtitle!,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showTimeControlPicker(BuildContext context, WidgetRef ref) {
  final homePrefs = ref.read(homePreferencesProvider);
  // Saved time controls may no longer be presets (Bullet and Blitz were removed).
  final disabledControls = Set<TimeIncrement>.from(
    homePrefs.disabledTimeControls.where(TimeIncrement.matrixPresets.contains),
  );
  var customEnabled = homePrefs.customButtonEnabled;

  final grouped = groupBy(TimeIncrement.matrixPresets, (tc) => tc.speed);

  return showAdaptiveDialog<void>(
    context: context,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setState) {
          final enabledCount =
              TimeIncrement.matrixPresets.length -
              disabledControls.length +
              (customEnabled ? 1 : 0);

          return PlatformAlertDialog(
            title: Text(context.l10n.quickPairing),
            contentPadding: const EdgeInsets.only(top: 12),
            scrollable: true,
            content: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final speed in grouped.keys) ...[
                    Padding(
                      padding: const EdgeInsets.only(left: 16.0, top: 8.0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          speed.label(context.l10n),
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.0),
                        ),
                      ),
                    ),
                    for (final tc in grouped[speed]!)
                      CheckboxListTile.adaptive(
                        title: Text(tc.display),
                        value: !disabledControls.contains(tc),
                        onChanged: !disabledControls.contains(tc) && enabledCount <= 1
                            ? null
                            : (value) {
                                setState(() {
                                  if (value!) {
                                    disabledControls.remove(tc);
                                  } else {
                                    disabledControls.add(tc);
                                  }
                                });
                              },
                      ),
                  ],
                  const Divider(),
                  CheckboxListTile.adaptive(
                    title: Text(context.l10n.custom),
                    value: customEnabled,
                    onChanged: customEnabled && enabledCount <= 1
                        ? null
                        : (value) {
                            setState(() {
                              customEnabled = value!;
                            });
                          },
                  ),
                ],
              ),
            ),
            actions: [
              PlatformDialogAction(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(context.l10n.cancel),
              ),
              PlatformDialogAction(
                cupertinoIsDefaultAction: true,
                onPressed: () {
                  ref
                      .read(homePreferencesProvider.notifier)
                      .setTimeControlConfig(
                        disabledTimeControls: IList(disabledControls),
                        customButtonEnabled: customEnabled,
                      );
                  Navigator.of(context).pop();
                },
                child: Text(context.l10n.mobileOkButton),
              ),
            ],
          );
        },
      );
    },
  );
}
