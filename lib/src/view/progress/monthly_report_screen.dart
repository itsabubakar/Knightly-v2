import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/account/account_preferences.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/progression/monthly_report.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/weekly_review.dart';
import 'package:lichess_mobile/src/service/server_analysis_service.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/progress/maia_section.dart';
import 'package:lichess_mobile/src/view/study_tracker/study_tracker_screen.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/stat_strip.dart';
import 'package:material_ui/material_ui.dart';

String _monthName(Month month) => DateFormat.MMMM().format(month.start);

/// Every finished month since Knightly was first used, newest first, grouped by year: each opens
/// its report.
class const MonthlyReportsScreen({super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const MonthlyReportsScreen());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final months = ref.watch(reportMonthsProvider);
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Monthly reports')),
      body: switch (months) {
        AsyncData(:final value) when value.isEmpty => const Center(
          child: Padding(
            padding: EdgeInsets.all(24.0),
            child: Text(
              'Your first report appears on the 1st of next month, once the month is over.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
        AsyncData(:final value) => ListView(
          children: [
            for (final year in value.map((m) => m.month.year).toSet())
              ListSection(
                header: Text('$year'),
                children: [
                  for (final reportMonth in value.where((m) => m.month.year == year))
                    MonthlyReportTile(
                      reportMonth: reportMonth,
                      isNewest: reportMonth == value.first,
                    ),
                ],
              ),
          ],
        ),
        AsyncError() => const Center(child: Text('Could not read the reports.')),
        _ => const CenterLoadingIndicator(),
      },
    );
  }
}

/// A month of the reports: its name ("New" until opened), its games, active days and study time.
class const MonthlyReportTile({
  required final ReportMonth reportMonth,
  final bool isNewest = false,

  /// The title, "November report" on Progress; the month's name by default.
  final String? title,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final isNew = isNewest && !isMonthlyReportOpened(reportMonth.month);
    return ListTile(
      title: Row(
        children: [
          Flexible(child: Text(title ?? _monthName(reportMonth.month))),
          if (isNew) ...[
            const SizedBox(width: 8.0),
            Text(
              'New',
              style: TextStyle(color: scheme.primary, fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ],
        ],
      ),
      subtitle: Text(
        '${reportMonth.games} games · ${reportMonth.activeDays} active days · '
        '${formatStudyTime(reportMonth.study)} study',
      ),
      trailing: Icon(Icons.chevron_right, color: scheme.outline),
      onTap: () => Navigator.of(context).push(MonthlyReportScreen.buildRoute(reportMonth.month)),
    );
  }
}

/// A month's report (computed when opened): 01 Activity, 02 Quality (analysing the rest on the
/// phone), 03 Improvement against the month before, and the ratings over the month.
class const MonthlyReportScreen(final Month month, {super.key}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute(Month month) =>
      buildScreenRoute(screen: MonthlyReportScreen(month));

  @override
  ConsumerState<MonthlyReportScreen> createState() => _MonthlyReportScreenState();
}

class _MonthlyReportScreenState() extends ConsumerState<MonthlyReportScreen> {
  /// The games being analysed on the phone, and how many are done; null when not analysing.
  ({int done, int total})? _analysing;
  bool _stopped = false;

  @override
  void initState() {
    super.initState();
    unawaited(markMonthlyReportOpened(widget.month));
  }

  /// Analyses [games] one after the other with the quick pass, then reads the report again.
  Future<void> _analyse(IList<GameId> games) async {
    final service = ref.read(serverAnalysisServiceProvider);
    setState(() {
      _stopped = false;
      _analysing = (done: 0, total: games.length);
    });
    for (final gameId in games) {
      if (_stopped || !mounted) break;
      final source = ServerAnalysisSource.game(gameId: gameId);
      final finished = Completer<void>();
      void onDepth() {
        if (service.localAnalysisDepth.value case (final analysed, _) when analysed == source) {
          if (!finished.isCompleted) finished.complete();
        }
      }

      service.localAnalysisDepth.addListener(onDepth);
      try {
        await service.requestAnalysis(source);
        await finished.future.timeout(const Duration(minutes: 3));
      } catch (_) {
        // The next game.
      } finally {
        service.localAnalysisDepth.removeListener(onDepth);
      }
      if (mounted) setState(() => _analysing = (done: _analysing!.done + 1, total: games.length));
    }
    if (mounted) {
      setState(() => _analysing = null);
      ref.invalidate(monthlyReportProvider(widget.month));
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = ref.watch(monthlyReportProvider(widget.month));
    final showRatings = switch (ref.watch(showRatingsPrefProvider)) {
      AsyncData(:final value) => value != ShowRatings.no,
      _ => false,
    };
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final month = widget.month;
    final monthName = _monthName(month);

    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Monthly report')),
      body: switch (report) {
        AsyncData(value: final report) => ListView(
          padding: const EdgeInsets.only(bottom: 32.0),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 0.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '1–${month.daysInMonth} $monthName ${month.year}'.toUpperCase(),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.6,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4.0),
                  Text(
                    'Your $monthName.',
                    style: TextStyle(fontFamily: Mono.serif, fontSize: 32, color: scheme.onSurface),
                  ),
                  const SizedBox(height: 12.0),
                  StatStrip(
                    stats: [
                      (value: '${report.activity.games}', label: 'games'),
                      (value: '${report.activity.activeDays.length}', label: 'active days'),
                      (value: formatStudyTime(report.activity.study), label: 'study'),
                    ],
                  ),
                ],
              ),
            ),
            // 01 Activity.
            ListSection(
              header: const Text('01 · Activity'),
              children: [
                for (final MapEntry(key: speed, value: games)
                    in report.activity.gamesBySpeed.entries.toList()
                      ..sort((a, b) => b.value.compareTo(a.value)))
                  _Line(label: speed.label(context.l10n), value: '$games'),
                _Line(label: 'Puzzles solved', value: '${report.activity.puzzles}'),
                _Line(
                  label: 'Study time',
                  detail: 'Studies and logged sessions',
                  value: formatStudyTime(report.activity.study),
                ),
                _Line(
                  label: 'Analysis time',
                  detail: 'Analysis board',
                  value: formatStudyTime(report.activity.analysis),
                ),
                _Line(
                  label: 'Active days',
                  detail: 'Best streak ${report.activity.bestStreak}',
                  value: '${report.activity.activeDays.length} of ${month.daysInMonth}',
                ),
              ],
            ),
            // The active days, as a calendar.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: _MonthCalendar(month: month, activeDays: report.activity.activeDays),
            ),
            // 02 Quality.
            Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 24.0, 16.0, 0.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ListSectionHeader(title: Text('02 · Quality')),
                  Text(
                    'Accuracy from ${report.quality.analysedGames} of ${report.activity.games} '
                    'games, the ones with a saved analysis.',
                    style: muted,
                  ),
                  const SizedBox(height: 10.0),
                  StatStrip(
                    stats: [
                      (
                        value: report.quality.accuracy != null
                            ? '${report.quality.accuracy} %'
                            : '–',
                        label: 'avg accuracy',
                      ),
                      (
                        value: report.quality.mistakesPerGame?.toStringAsFixed(1) ?? '–',
                        label: 'mistakes / game',
                      ),
                      (
                        value: report.quality.blundersPerGame?.toStringAsFixed(1) ?? '–',
                        label: 'blunders / game',
                      ),
                    ],
                  ),
                  if (_analysing case (:final done, :final total)) ...[
                    const SizedBox(height: 12.0),
                    Row(
                      children: [
                        Expanded(child: Text('Analysing ${done + 1} of $total…', style: muted)),
                        TextButton(
                          onPressed: () => setState(() => _stopped = true),
                          child: const Text('Stop'),
                        ),
                      ],
                    ),
                    LinearProgressIndicator(
                      value: total == 0 ? 0 : done / total,
                      minHeight: 2,
                      borderRadius: BorderRadius.zero,
                    ),
                  ] else if (report.quality.unanalysed.isNotEmpty) ...[
                    const SizedBox(height: 12.0),
                    FilledButton(
                      key: const ValueKey('analyse-remaining'),
                      onPressed: () => _analyse(report.quality.unanalysed),
                      child: Text('Analyse the remaining ${report.quality.unanalysed.length}'),
                    ),
                    const SizedBox(height: 4.0),
                    Text(
                      'Runs on your phone, a quick pass of about 10–20 s a game. Accuracy fills in '
                      'as it goes.',
                      style: muted,
                    ),
                  ],
                ],
              ),
            ),
            if (report.quality.mistakeTags.isNotEmpty)
              ListSection(
                header: const Text('Most common mistake tags'),
                // Where the tags came from, when Knightly put some (auto tagging).
                headerTrailing: Text(
                  report.quality.autoTagged == 0
                      ? 'your tags'
                      : 'by Knightly ${report.quality.autoTagged} · by you '
                            '${report.quality.mistakeTags.fold(0, (n, t) => n + t.count) - report.quality.autoTagged}',
                ),
                children: [
                  for (final tag in report.quality.mistakeTags.take(5))
                    _Line(label: tag.label, value: '${tag.count}'),
                ],
              ),
            // Against players at the user's rating (Maia).
            MaiaReportSection(month: month),
            // 03 Improvement.
            Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ListSectionHeader(title: Text('03 · Improvement')),
                  Text(
                    '$monthName against ${_monthName(month.previous)}. Cobalt marks a change for '
                    'the better.',
                    style: muted,
                  ),
                  const SizedBox(height: 8.0),
                  _Comparison(
                    rows: [
                      ('Games', report.activity.games, report.previousActivity.games, true),
                      ('Puzzles', report.activity.puzzles, report.previousActivity.puzzles, true),
                      (
                        'Study (min)',
                        report.activity.study.inMinutes,
                        report.previousActivity.study.inMinutes,
                        true,
                      ),
                      (
                        'Analysis (min)',
                        report.activity.analysis.inMinutes,
                        report.previousActivity.analysis.inMinutes,
                        true,
                      ),
                      (
                        'Active days',
                        report.activity.activeDays.length,
                        report.previousActivity.activeDays.length,
                        true,
                      ),
                      if (report.quality.accuracy != null &&
                          report.previousQuality.accuracy != null)
                        (
                          'Accuracy (%)',
                          report.quality.accuracy!,
                          report.previousQuality.accuracy!,
                          true,
                        ),
                    ],
                    thisMonth: DateFormat.MMM().format(month.start),
                    previousMonth: DateFormat.MMM().format(month.previous.start),
                  ),
                ],
              ),
            ),
            // 04 Your weeks: the weekly reviews of the month.
            if (ref.watch(monthWeeksProvider(month)).value case final weeks?)
              if (weeks.weeks.isNotEmpty || weeks.tagged > 0)
                ListSection(
                  key: const ValueKey('report-weeks'),
                  header: const Text('04 · Your weeks'),
                  headerTrailing: Text(
                    '${weeks.weeks.length} weekly ${weeks.weeks.length == 1 ? 'review' : 'reviews'}',
                  ),
                  children: [
                    for (final week in weeks.weeks)
                      _Line(
                        label: switch (week.focusTag) {
                          final focus? =>
                            ref.read(tagListProvider.notifier).byId(focus)?.label ?? focus,
                          null => 'No focus',
                        },
                        detail: [
                          'Week of ${DateFormat.MMMd().format(DateTime.parse(week.weekKey))}',
                          if (week.ruleKept case final kept?)
                            'rule kept: ${kept.label.toLowerCase()}',
                        ].join(' · '),
                        value: week.focusTag == null ? '–' : '${week.start} → ${week.end}',
                      ),
                    if (weeks.tagged > 0)
                      _Line(
                        label: 'Your notes',
                        detail: 'Tagged moves with a note',
                        value: '${weeks.noted} of ${weeks.tagged}',
                      ),
                  ],
                ),
            if (showRatings && report.ratings.isNotEmpty)
              ListSection(
                header: const Text('Rating over the month'),
                headerTrailing: Text('1 $monthName → ${month.daysInMonth} $monthName'),
                children: [
                  for (final rating in report.ratings)
                    _Line(
                      label: rating.perf.title,
                      detail: '${rating.start} → ${rating.end}',
                      value: rating.end - rating.start >= 0
                          ? '+${rating.end - rating.start}'
                          : '${rating.end - rating.start}',
                    ),
                ],
              ),
          ],
        ),
        AsyncError() => const Center(child: Text('Could not compute the report.')),
        _ => const CenterLoadingIndicator(),
      },
    );
  }
}

/// A line of the report: a label (and a detail under it), and its value in the serif.
class const _Line({required final String label, required final String value, final String? detail})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return ListTile(
      title: Text(label),
      subtitle: detail != null ? Text(detail!) : null,
      trailing: Text(
        value,
        style: TextStyle(fontFamily: Mono.serif, fontSize: 18, color: scheme.onSurface),
      ),
    );
  }
}

/// The days of a month in weeks (Monday first): the active ones filled with ink.
class const _MonthCalendar({required final Month month, required final ISet<int> activeDays})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final offset = month.start.weekday - 1;
    final cells = offset + month.daysInMonth;
    return Column(
      children: [
        for (var week = 0; week * 7 < cells; week++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4.0),
            child: Row(
              children: [
                for (var column = 0; column < 7; column++) ...[
                  if (column > 0) const SizedBox(width: 4.0),
                  Expanded(
                    child: switch (week * 7 + column - offset + 1) {
                      final day when day >= 1 && day <= month.daysInMonth => AspectRatio(
                        aspectRatio: 1.6,
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: activeDays.contains(day) ? scheme.onSurface : null,
                            border: Border.all(color: scheme.outlineVariant),
                            borderRadius: const BorderRadius.all(Radius.circular(2.0)),
                          ),
                          child: Text(
                            '$day',
                            style: TextStyle(
                              fontSize: 11,
                              color: activeDays.contains(day)
                                  ? scheme.surface
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      _ => const SizedBox.shrink(),
                    },
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// This month against the month before: each metric, both values and the change, in cobalt when
/// it's better.
class const _Comparison({
  required final List<(String, int, int, bool)> rows,
  required final String thisMonth,
  required final String previousMonth,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    Widget cell(String text, {TextStyle? style, bool alignEnd = true}) => Expanded(
      child: Text(text, textAlign: alignEnd ? TextAlign.end : TextAlign.start, style: style),
    );
    return Column(
      children: [
        Row(
          children: [
            cell('', alignEnd: false),
            cell(thisMonth, style: muted),
            cell(previousMonth, style: muted),
            cell('Change', style: muted),
          ],
        ),
        for (final (label, now, before, higherIsBetter) in rows)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8.0),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Row(
              children: [
                cell(label, alignEnd: false),
                cell('$now', style: const TextStyle(fontFamily: Mono.serif, fontSize: 16)),
                cell('$before', style: muted),
                cell(
                  now == before ? '=' : '${now > before ? '▲' : '▼'} ${(now - before).abs()}',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: (now > before) == higherIsBetter && now != before
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The reports on Progress: the newest month ("New" until opened), the link to all.
class const MonthlyReportsSection({super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final months = ref.watch(reportMonthsProvider).value;
    if (months == null || months.isEmpty) return const SizedBox.shrink();
    return ListSection(
      header: const Text('Monthly reports'),
      onHeaderTap: () => Navigator.of(context).push(MonthlyReportsScreen.buildRoute()),
      children: [
        MonthlyReportTile(
          reportMonth: months.first,
          isNewest: true,
          title: '${_monthName(months.first.month)} report',
        ),
      ],
    );
  }
}

/// The notice at the top of Home when a month's report is ready: until it's opened or dismissed.
class const MonthlyReportNotice({super.key}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<MonthlyReportNotice> createState() => _MonthlyReportNoticeState();
}

class _MonthlyReportNoticeState() extends ConsumerState<MonthlyReportNotice> {
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) {
    final months = ref.watch(reportMonthsProvider).value;
    final newest = months?.firstOrNull;
    if (_dismissed ||
        newest == null ||
        newest.month != lastFinishedMonth() ||
        isMonthlyReportOpened(newest.month) ||
        isMonthlyReportNoticeDismissed(newest.month)) {
      return const SizedBox.shrink();
    }
    final scheme = ColorScheme.of(context);
    final name = _monthName(newest.month);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 0.0),
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: scheme.primary, width: 2)),
        ),
        padding: const EdgeInsets.only(left: 12.0),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Your $name report is ready',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '${newest.games} games, ${newest.activeDays} active days. '
                    'See how your month went.',
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(context).push(MonthlyReportScreen.buildRoute(newest.month));
                setState(() => _dismissed = true);
              },
              child: const Text('Open'),
            ),
            IconButton(
              tooltip: 'Dismiss',
              icon: const Icon(Icons.close, size: 18),
              onPressed: () {
                unawaited(dismissMonthlyReportNotice(newest.month));
                setState(() => _dismissed = true);
              },
            ),
          ],
        ),
      ),
    );
  }
}
