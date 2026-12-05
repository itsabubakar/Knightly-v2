import 'package:dartchess/dartchess.dart' show Side;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/review/verdict_tags.dart';

ReviewedGame _game(
  String id,
  DateTime playedAt,
  Map<int, String> tags, {
  Set<String> verdicts = const {},
}) => (
  info: (
    gameId: GameId(id),
    opponent: 'Bob',
    playedAt: playedAt,
    orientation: Side.white,
    plies: 80,
  ),
  tags: [for (final MapEntry(:key, :value) in tags.entries) (ply: key, san: 'e4', tagId: value)]
      .toIList(),
  verdicts: verdicts.toISet(),
);

TagKind? _kindOf(String id) => kStarterTags.where((tag) => tag.id == id).firstOrNull?.kind;
String _labelOf(String id) => kStarterTags.where((tag) => tag.id == id).firstOrNull?.label ?? id;

void main() {
  // The 30 days to 30 November included; the 30 days before.
  final range = lastDays(30, DateTime(2026, 11, 30, 12));

  test('the patterns of the period, compared with the period before', () {
    final games = [
      _game('game0001', DateTime(2026, 11, 28), {31: 'missed_tactic', 45: 'missed_tactic'}),
      _game('game0002', DateTime(2026, 11, 20), {
        5: 'opening_mistake',
        33: 'missed_tactic',
        60: 'good_plan',
      }),
      // The period before.
      _game('game0003', DateTime(2026, 10, 20), {29: 'missed_tactic'}),
    ];
    final data = computeInsights(
      range: range,
      games: games,
      results: {
        'game0001': (result: GameResult.loss, finishedAt: DateTime(2026, 11, 28)),
        'game0002': (result: GameResult.win, finishedAt: DateTime(2026, 11, 20)),
        'game9999': (result: GameResult.win, finishedAt: DateTime(2026, 11, 2)),
      },
      notedPlies: {
        'game0001': {31},
      },
      kindOf: _kindOf,
      labelOf: _labelOf,
    );

    // 3 games played in the period, 2 of them reviewed.
    expect(data.gamesPlayed, 3);
    expect(data.games, hasLength(2));
    final top = data.headline!;
    expect(top.tagId, 'missed_tactic');
    expect(top.moves, 3);
    expect(top.games, 2);
    expect(top.previousMoves, 1);
    expect(top.notes, 1);
    expect(top.lostGames, 1);
    expect(top.mainPhase, GamePhase.middlegame);
    expect(top.weekly, hasLength(8));
    expect(top.weekly.last, 2);
    expect(data.mistakes.map((p) => p.tagId), ['missed_tactic', 'opening_mistake']);
    expect(data.good.single.tagId, 'good_plan');
    expect(data.phases[GamePhase.opening], 1);
    expect(data.phases[GamePhase.middlegame], 3);
  });

  test('the facts: time trouble against the rest, and the games judged strong', () {
    final games = [
      for (var i = 0; i < 3; i++)
        _game('time000$i', DateTime(2026, 11, 10 + i), {50: 'time_trouble'}),
      _game(
        'strong01',
        DateTime(2026, 11, 15),
        {20: 'hanging_piece'},
        verdicts: {kStrongGameTagId},
      ),
    ];
    final data = computeInsights(
      range: range,
      games: games,
      results: {
        'time0000': (result: GameResult.loss, finishedAt: DateTime(2026, 11, 10)),
        'time0001': (result: GameResult.loss, finishedAt: DateTime(2026, 11, 11)),
        'time0002': (result: GameResult.win, finishedAt: DateTime(2026, 11, 12)),
        'strong01': (result: GameResult.win, finishedAt: DateTime(2026, 11, 15)),
      },
      notedPlies: const {},
      kindOf: _kindOf,
      labelOf: _labelOf,
    );

    expect(data.facts.map((f) => f.title), [
      'Time trouble: you won 1 of 3.',
      'Time trouble was in 2 of your losses.',
      'Strong games: 1, all won.',
    ]);
    expect(data.facts.first.detail, '100 % of the games without it.');
  });

  test('the phase of a move, by its number', () {
    expect(phaseOfPly(24), GamePhase.opening);
    expect(phaseOfPly(25), GamePhase.middlegame);
    expect(phaseOfPly(71), GamePhase.endgame);
  });

  test('the headline follows the pattern: growing, fading, or steady', () {
    PatternStat stat(int moves, int before) => PatternStat(
      tagId: 'missed_tactic',
      moves: moves,
      games: 1,
      previousMoves: before,
      weekly: const IListConst([]),
      notes: 0,
      last: null,
      lostGames: 0,
      mainPhase: null,
    );
    expect(patternHeadline('Missed tactic', stat(5, 2)), 'Missed tactic keeps coming back.');
    expect(patternHeadline('Missed tactic', stat(2, 5)), 'Missed tactic is fading.');
    expect(
      patternHeadline('Missed tactic', stat(3, 3)),
      'Missed tactic is your most frequent pattern.',
    );
  });

  test('the filters of the games', () {
    final game = _game(
      'game0001',
      DateTime(2026, 11, 20),
      {31: 'missed_tactic'},
      verdicts: {kStrongGameTagId},
    );
    expect(gamePasses(const AllGames(), game, toTag: 0), isTrue);
    expect(gamePasses(const GamesToTag(), game, toTag: 0), isFalse);
    expect(gamePasses(const GamesToTag(), game, toTag: 2), isTrue);
    expect(gamePasses(const GamesWithVerdict(kStrongGameTagId), game, toTag: 0), isTrue);
    expect(gamePasses(const GamesWithVerdict('collapsed'), game, toTag: 0), isFalse);
  });
}
