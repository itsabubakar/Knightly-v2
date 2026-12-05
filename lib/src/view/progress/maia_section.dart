import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/maia/maia.dart';
import 'package:lichess_mobile/src/model/maia/maia_comparison.dart';
import 'package:lichess_mobile/src/model/progression/monthly_report.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform_alert_dialog.dart';
import 'package:lichess_mobile/src/widgets/stat_strip.dart';
import 'package:material_ui/material_ui.dart';

/// The monthly report's comparison with players at the user's rating (Maia): how much more often
/// than them they found the best move, in the same positions, and the hardest positions they solved.
class const MaiaReportSection({required final Month month, super.key})
    extends ConsumerStatefulWidget {
  @override
  ConsumerState<MaiaReportSection> createState() => _MaiaReportSectionState();
}

class _MaiaReportSectionState() extends ConsumerState<MaiaReportSection> {
  bool? _modelReady;
  bool _downloading = false;
  String? _error;

  ({DateTime start, DateTime end}) _range(Month month) => (start: month.start, end: month.end);

  @override
  void initState() {
    super.initState();
    unawaited(
      ref.read(maiaServiceProvider).isModelReady().then((ready) {
        if (mounted) setState(() => _modelReady = ready);
      }),
    );
  }

  Future<void> _compare() async {
    setState(() => _error = null);
    final service = ref.read(maiaServiceProvider);
    if (_modelReady != true) {
      final download = await showAdaptiveDialog<bool>(
        context: context,
        builder: (context) => PlatformAlertDialog(
          title: const Text('Download Maia?'),
          content: const Text(
            'Maia is a model of the moves players of each rating make (Maia 3, University of '
            'Toronto). It runs on your phone: $maiaModelSizeMB, downloaded once.',
          ),
          actions: [
            PlatformDialogAction(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            PlatformDialogAction(
              cupertinoIsDefaultAction: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Download'),
            ),
          ],
        ),
      );
      if (download != true || !mounted) return;
      setState(() => _downloading = true);
      final ready = await service.downloadModel();
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _modelReady = ready;
        if (!ready) _error = 'Could not download Maia. Check your connection and try again.';
      });
      if (!ready) return;
    }
    final month = widget.month;
    try {
      await ref.read(maiaComparisonProvider.notifier).compareMonth(month.start, month.end);
    } catch (_) {
      if (mounted) setState(() => _error = "Maia couldn't run on this phone.");
    }
    ref.invalidate(maiaMonthProvider(_range(month)));
  }

  /// "Sep 1480", "Oct 1550", "Nov 1620": the move levels of the last 6 months, oldest first.
  List<String> _levels(Month month) {
    final months = <Month>[month];
    for (var i = 0; i < 5; i++) {
      months.insert(0, months.first.previous);
    }
    return [
      for (final m in months)
        if (ref.watch(maiaMonthProvider(_range(m))).value?.moveLevel case final level?)
          '${DateFormat.MMM().format(m.start)} ${moveLevelLabel(level)}',
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final month = widget.month;
    final data = ref.watch(maiaMonthProvider(_range(month))).value;
    final previous = ref.watch(maiaMonthProvider(_range(month.previous))).value;
    final progress = ref.watch(maiaComparisonProvider);
    if (data == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 24.0, 16.0, 0.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ListSectionHeader(title: Text('Your move level')),
          // The move level: the rating whose players find the best move as often as the user.
          if (data.moveLevel case final level?) ...[
            Text(
              moveLevelLabel(level),
              key: const ValueKey('maia-move-level'),
              style: TextStyle(fontFamily: Mono.serif, fontSize: 36, color: scheme.onSurface),
            ),
            Text(
              moveLevelSentence(
                level,
                previous: previous?.moveLevel,
                previousName: DateFormat.MMMM().format(month.previous.start),
              ),
              style: TextStyle(fontSize: 14, color: scheme.onSurface),
            ),
            if (_levels(month) case final levels when levels.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 6.0),
                child: Text(levels.join(' · '), style: muted),
              ),
            const SizedBox(height: 4.0),
            Text(
              'Measured on a fixed ladder of ratings, so it shows your progress whatever your '
              'rating does. Not a lichess rating.',
              style: muted,
            ),
          ] else if (data.moves.isNotEmpty)
            Text(
              '${data.moves.where((m) => m.ladder != null).length} of $kMaiaLevelMinMoves moves '
              'compared for a move level.',
              style: muted,
            ),
          const SizedBox(height: 16.0),
          const Text(
            'Versus players at your rating',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4.0),
          if (data.enough) ...[
            Text(
              key: const ValueKey('maia-headline'),
              maiaHeadline(
                data,
                previous: previous,
                previousName: DateFormat.MMMM().format(month.previous.start),
              ),
              style: TextStyle(fontFamily: Mono.serif, fontSize: 17, color: scheme.onSurface),
            ),
            const SizedBox(height: 10.0),
            StatStrip(
              stats: [
                (value: '${(data.foundRate * 100).round()} %', label: 'you found the best move'),
                (value: '${(data.expectedRate * 100).round()} %', label: 'players at your rating'),
                (value: '${data.moves.length}', label: 'moves compared'),
              ],
            ),
            if (data.hardestSolved.isNotEmpty) ...[
              const SizedBox(height: 12.0),
              const Text(
                'Hardest positions you solved',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              for (final move in data.hardestSolved)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('vs ${move.opponent} · move ${(move.ply + 1) ~/ 2} · ${move.san}'),
                  subtitle: Text(
                    'Maia gives it ${(move.expected * 100).round()} % at ${move.rating}',
                  ),
                ),
            ],
          ] else if (data.moves.isNotEmpty)
            Text(
              'Only ${data.moves.length} moves compared so far: '
              '${kMaiaMinMoves - data.moves.length} more for a comparison.',
              style: muted,
            ),
          if (progress case (:final done, :final total)) ...[
            const SizedBox(height: 12.0),
            Row(
              children: [
                Expanded(child: Text('Comparing ${done + 1} of $total…', style: muted)),
                TextButton(
                  onPressed: () => ref.read(maiaComparisonProvider.notifier).stop(),
                  child: const Text('Stop'),
                ),
              ],
            ),
            LinearProgressIndicator(value: total == 0 ? 0 : done / total, minHeight: 2),
          ] else if (_downloading)
            ValueListenableBuilder(
              valueListenable: ref.read(maiaServiceProvider).downloadProgress,
              builder: (context, value, _) => Padding(
                padding: const EdgeInsets.only(top: 12.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Downloading Maia… ${(value * 100).round()} %', style: muted),
                    const SizedBox(height: 4.0),
                    LinearProgressIndicator(value: value, minHeight: 2),
                  ],
                ),
              ),
            )
          else if (data.gamesToCompare > 0) ...[
            const SizedBox(height: 12.0),
            OutlinedButton(
              key: const ValueKey('maia-compare'),
              onPressed: _compare,
              child: Text(
                'Compare ${data.gamesToCompare} analysed '
                '${data.gamesToCompare == 1 ? 'game' : 'games'} with players at your rating',
              ),
            ),
            if (_modelReady == false)
              Padding(
                padding: const EdgeInsets.only(top: 4.0),
                child: Text(
                  'Downloads Maia ($maiaModelSizeMB) once, then runs on your phone.',
                  style: muted,
                ),
              ),
          ] else if (data.analysedGames == 0)
            Text(
              'Analyse your games first (above): the comparison uses their analysis.',
              style: muted,
            ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: Text(error, style: TextStyle(color: scheme.error, fontSize: 12.5)),
            ),
          if (data.enough)
            Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: Text(
                'Maia 3 (University of Toronto) predicts what players of each rating play; '
                'ratings above $kMaiaMaxRating are compared with $kMaiaMaxRating.',
                style: muted,
              ),
            ),
        ],
      ),
    );
  }
}
