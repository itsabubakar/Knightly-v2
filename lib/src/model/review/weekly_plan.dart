import 'dart:convert';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:lichess_mobile/src/model/review/game_insights.dart';

/// The practice the user plans for the week of their focus, chosen at the end of a weekly review
/// and tracked by Knightly: the next review says how it went.
typedef WeeklyPlan = ({
  /// The puzzles a day on the focus's themes, shown in Today; null for none.
  int? puzzlesPerDay,

  /// The days (1 for Monday to 7 for Sunday) of a session redoing the focus's positions.
  ISet<int> redoDays,

  /// A notification on Wednesday evening: the focus so far.
  bool checkIn,

  /// The rule shown when a game starts.
  bool ruleAtStart,
});

/// The plan offered by default.
const WeeklyPlan kDefaultWeeklyPlan = (
  puzzlesPerDay: 10,
  redoDays: ISetConst({1, 3, 5}),
  checkIn: true,
  ruleAtStart: true,
);

/// The choices of puzzles a day.
const kPlanPuzzleChoices = [5, 10, 20];

String encodeWeeklyPlan(WeeklyPlan plan) => jsonEncode({
  'puzzlesPerDay': plan.puzzlesPerDay,
  'redoDays': (plan.redoDays.toList()..sort()),
  'checkIn': plan.checkIn,
  'ruleAtStart': plan.ruleAtStart,
});

/// [text] as saved; null when there is no plan (or it can't be read).
WeeklyPlan? decodeWeeklyPlan(Object? text) {
  if (text is! String || text.isEmpty) return null;
  try {
    final json = jsonDecode(text) as Map<String, dynamic>;
    return (
      puzzlesPerDay: json['puzzlesPerDay'] as int?,
      redoDays: ((json['redoDays'] as List<dynamic>?) ?? const []).cast<int>().toISet(),
      checkIn: json['checkIn'] as bool? ?? false,
      ruleAtStart: json['ruleAtStart'] as bool? ?? true,
    );
  } catch (_) {
    return null;
  }
}

/// How the plan of the week went: the puzzles solved against the target, and the redo sessions
/// (days with positions redone) against those planned.
typedef PlanProgress = ({int puzzles, int? puzzleTarget, int redoDone, int redoPlanned});

/// One habit per mistake tag, offered as the week's rule when the tag is the focus. A fixed list,
/// written once: the user can always write their own.
const kRuleSuggestions = {
  'hanging_piece': "Before each move, check what's left undefended",
  'missed_tactic': 'Checks, captures, threats: every move',
  'calculation_error': 'Before a capture sequence, count it to the end',
  kTimeTroubleTagId: 'Below a minute, play the safe move',
  'opening_mistake': 'Develop, castle, then attack',
  'endgame_technique': 'In the endgame, activate the king first',
  'positional_error': 'Before a pawn move, ask what it gives away',
};

/// The days of the week as their initial, Monday first.
const kWeekdayInitials = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

/// [plan] in one line: "10 puzzles a day · redo Mon, Wed, Fri · check-in Wed".
String planSummary(WeeklyPlan plan) {
  const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  final days = plan.redoDays.toList()..sort();
  final parts = [
    if (plan.puzzlesPerDay case final n?) '$n puzzles a day',
    if (days.isNotEmpty) 'redo ${days.map((d) => names[d - 1]).join(', ')}',
    if (plan.checkIn) 'check-in Wed',
  ];
  return parts.isEmpty ? 'No practice planned' : parts.join(' · ');
}
