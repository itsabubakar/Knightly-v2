import 'dart:async';
import 'dart:convert';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/scouting/scout_controller.dart';
import 'package:lichess_mobile/src/model/scouting/scouting.dart';
import 'package:lichess_mobile/src/network/http.dart';

import '../../mock_server_responses.dart';
import '../../network/fake_http_client_factory.dart';
import '../../test_container.dart';
import '../../test_helpers.dart';
import '../auth/fake_auth_storage.dart';

const _player = UserId('tomasz88');

/// A game of the games export, as lichess sends it.
Map<String, dynamic> _game(
  String id, {
  bool white = true,
  String? winner,
  String status = 'resign',
  String? opening = 'Sicilian Defense: Najdorf Variation',
  int rating = 2000,
  int opponentRating = 2000,
  String variant = 'standard',
  bool againstAi = false,
  String moves = 'e4 c5 Nf3 d6',

  /// The clock after each move (centiseconds), with a 10+0 time control.
  List<int>? clocks,
}) {
  final me = {
    'user': {'id': 'tomasz88', 'name': 'tomasz88'},
    'rating': rating,
  };
  final them = againstAi
      ? {'aiLevel': 3}
      : {
          'user': {'id': 'opp', 'name': 'Opp'},
          'rating': opponentRating,
        };
  return {
    'id': id.padRight(8, '0'),
    'rated': true,
    'variant': variant,
    'speed': 'rapid',
    'perf': 'rapid',
    'createdAt': 1764000000000,
    'lastMoveAt': 1764000600000,
    'status': status,
    'players': {'white': white ? me : them, 'black': white ? them : me},
    'winner': ?winner,
    if (opening != null) 'opening': {'eco': 'B90', 'name': opening, 'ply': 4},
    'moves': moves,
    if (clocks != null) ...{
      'clocks': clocks,
      'clock': {'initial': 600, 'increment': 0},
    },
  };
}

/// [n] moves of knights going back and forth: the queens stay on.
String _shuffle(int plies) =>
    List.generate(plies, (i) => const ['Nf3', 'Nf6', 'Ng1', 'Ng8'][i % 4]).join(' ');

/// The queens traded on moves 4 and 5.
const _queensOff = 'e4 e5 d4 exd4 Qxd4 Qf6 Qxf6 Nxf6';

ScoutGame _parse(Map<String, dynamic> json) => ScoutGame.fromServerJson(json, _player)!;

void main() {
  group('ScoutGame.fromServerJson', () {
    test('reads the side, the result and the opening family', () {
      final asBlack = _parse(_game('a', white: false, winner: 'black'));
      expect(asBlack.side, Side.black);
      expect(asBlack.result, 1);
      expect(asBlack.opening, 'Sicilian Defense');
      expect(_parse(_game('b', status: 'draw')).result, 0.5);
      expect(_parse(_game('c', winner: 'black')).result, 0);
    });

    test('leaves out variants, games against the computer and aborted games', () {
      expect(ScoutGame.fromServerJson(_game('a', variant: 'chess960'), _player), isNull);
      expect(ScoutGame.fromServerJson(_game('b', againstAi: true), _player), isNull);
      expect(ScoutGame.fromServerJson(_game('c', status: 'aborted'), _player), isNull);
      expect(ScoutGame.fromServerJson(_game('d', status: 'noStart'), _player), isNull);
    });

    test("lichess's analysis gives the accuracy, the blunders and the phases", () {
      final json = _game('a', moves: 'e4 e5 Nf3 Nc6')
        ..['analysis'] = [
          {'eval': 20},
          {'eval': 25},
          {'eval': 20},
          {'eval': 30},
        ]
        ..['division'] = {'middle': 3};
      ((json['players'] as Map<String, dynamic>)['white'] as Map<String, dynamic>)['analysis'] = {
        'inaccuracy': 0,
        'mistake': 0,
        'blunder': 1,
        'acpl': 10,
        'accuracy': 91,
      };
      final analysis = _parse(json).analysis!;
      expect(analysis.accuracy, 91);
      expect(analysis.blunders, 1);
      expect(analysis.phone, isFalse);
      // White's moves: ply 1 in the opening, ply 3 in the middlegame.
      expect(analysis.phases.keys, containsAll([GamePhase.opening, GamePhase.middlegame]));
      expect(analysis.phases.containsKey(GamePhase.endgame), isFalse);
    });
  });

  group('scoutReport', () {
    test('scores, openings by family and colour, how they lose, the rating gap', () {
      final report = scoutReport([
        _parse(_game('1', winner: 'white')),
        _parse(_game('2', winner: 'black', status: 'outoftime')),
        _parse(_game('3', status: 'draw', opening: 'Sicilian Defense: Dragon Variation')),
        _parse(_game('4', white: false, winner: 'white', status: 'mate', opponentRating: 2100)),
        _parse(_game('5', white: false, winner: 'black', opening: null, opponentRating: 1900)),
      ]);
      expect(report.games, 5);
      expect(report.overall, const ScoutScore(wins: 2, draws: 1, losses: 2));
      expect(report.asWhite, const ScoutScore(wins: 1, draws: 1, losses: 1));
      expect(report.openingsWith(Side.white).single, (
        name: 'Sicilian Defense',
        side: Side.white,
        score: const ScoutScore(wins: 1, draws: 1, losses: 1),
      ));
      expect(report.losses, (resigned: 0, checkmated: 1, onTime: 1, other: 0));
      expect(report.vsStronger, const ScoutScore(losses: 1));
      expect(report.vsWeaker, const ScoutScore(wins: 1));
      // Under 10 games: no plan, no accuracy.
      expect(report.enoughForPlan, isFalse);
      expect(report.plan, isEmpty);
      expect(report.accuracy, isNull);
    });

    test('the plan: openings to aim for and avoid, and the clock', () {
      final games = [
        // As White: 4 losses in the French (2 on time), 4 wins in the Italian.
        for (var i = 0; i < 4; i++)
          _parse(
            _game(
              'f$i',
              winner: 'black',
              status: i < 2 ? 'outoftime' : 'resign',
              opening: 'French Defense: Advance Variation',
            ),
          ),
        for (var i = 0; i < 4; i++)
          _parse(_game('i$i', winner: 'white', opening: 'Italian Game: Two Knights Defense')),
        // As Black: 2 losses and 2 draws in the Caro-Kann (fewer than 3 games of nothing else).
        for (var i = 0; i < 2; i++)
          _parse(_game('c$i', white: false, winner: 'white', opening: 'Caro-Kann Defense')),
        for (var i = 0; i < 3; i++)
          _parse(_game('d$i', white: false, status: 'draw', opening: 'Caro-Kann Defense')),
      ];
      final plan = scoutReport(games).plan.map((p) => p.title).toList();
      expect(plan, contains('With Black, play the French Defense'));
      expect(plan, contains('With Black, keep away from the Italian Game'));
      expect(plan, contains('With White, play the Caro-Kann Defense'));
      expect(plan, contains('Make them use their clock'));
      expect(plan.length, lessThanOrEqualTo(5));
    });
  });

  group('the plan: what kind of game to aim for', () {
    ScoutPoint point(Iterable<ScoutGame> games, String title) =>
        scoutReport(games).plan.firstWhere((p) => p.title == title);

    test('trade queens: they score less once the queens are off', () {
      final games = [
        for (var i = 0; i < 6; i++)
          _parse(_game('q$i', winner: 'black', opening: null, moves: _queensOff)),
        for (var i = 0; i < 6; i++)
          _parse(_game('n$i', winner: 'white', opening: null, moves: _shuffle(52))),
      ];
      expect(
        point(games, 'Trade queens').detail,
        'They score 0% when the queens come off before move 25 (6 games), 100% when they stay '
        'on.',
      );
    });

    test('keep the game long: they score less in long games', () {
      final games = [
        for (var i = 0; i < 6; i++) _parse(_game('s$i', winner: 'white', opening: null)),
        for (var i = 0; i < 6; i++)
          _parse(_game('l$i', winner: 'black', opening: null, moves: _shuffle(104))),
      ];
      expect(
        point(games, 'Keep the game long').detail,
        'They score 100% in games over by move 30, 0% in games that pass move 50 (6 games).',
      );
    });

    test('make them use their clock: half of it gone by move 15', () {
      final games = [
        for (var i = 0; i < 10; i++)
          _parse(
            _game(
              't$i',
              winner: 'white',
              opening: null,
              clocks: [...List.filled(28, 60000), 30000, 60000],
            ),
          ),
      ];
      expect(
        point(games, 'Make them use their clock').detail,
        'By move 15 they have used 50% of it.',
      );
    });

    test("don't expect a resignation: their losses go to mate", () {
      final games = [
        for (var i = 0; i < 10; i++)
          _parse(_game('m$i', winner: 'black', opening: null, status: i < 5 ? 'mate' : 'resign')),
      ];
      expect(
        point(games, "Don't expect a resignation").detail,
        '5 of their 10 losses went to checkmate or the clock: they play on in lost positions.',
      );
    });

    test('no point from accuracy: it describes, it does not decide', () {
      final titles = scoutReport([
        for (var i = 0; i < 12; i++) _parse(_game('a$i', winner: i.isEven ? 'white' : 'black')),
      ]).plan.map((p) => p.title);
      expect(titles, isNot(contains('Keep up the pressure')));
      expect(titles, isNot(contains('Make them defend')));
    });
  });

  test('queensOffPly: the ply once neither side has a queen', () {
    // Black's queen is taken on ply 7, White's on ply 8.
    expect(queensOffPly(positionsOf(_queensOff.split(' '))), 8);
    expect(queensOffPly(positionsOf(['e4', 'e5'])), isNull);
  });

  test('phaseAccuracies: no loss is 100% in each phase reached', () {
    final evals = IList<({int? cp, int? mate, List<String> pv})>([
      for (var i = 0; i < 9; i++) (cp: 20, mate: null, pv: const <String>[]),
    ]);
    final phases = phaseAccuracies(
      evals,
      side: Side.black,
      division: const Division(middlegame: 3, endgame: 7),
    );
    expect(phases.unlock, {
      GamePhase.opening: 100,
      GamePhase.middlegame: 100,
      GamePhase.endgame: 100,
    });
  });

  test('divideGame: a short game stays in the opening', () {
    final division = divideGame(positionsOf(['e4', 'e5', 'Nf3', 'Nc6']));
    expect(division.middlegame, isNull);
    expect(division.endgame, isNull);
  });

  test('ScoutSettings: stored and read back; unknown values fall back', () {
    const settings = ScoutSettings(games: 200, speed: .rapid, phoneAnalysis: false, phoneGames: 50);
    expect(ScoutSettings.fromJson(settings.toJson()), settings);
    expect(ScoutSettings.fromJson(const {'games': 7, 'speed': 'bullet'}), const ScoutSettings());
  });

  group('ScoutController', () {
    Future<ScoutState> scout(UserId player, {required List<String> requested}) async {
      final mockClient = MockClient((request) {
        requested.add(request.url.path);
        return switch (request.url.path) {
          '/api/account/playing' => mockResponse(mockAccountOngoingGamesResponse(), 200),
          '/api/games/user/tomasz88' => mockResponse(
            [
              for (var i = 0; i < 12; i++)
                jsonEncode(_game('g$i', winner: i.isEven ? 'white' : 'black')),
              jsonEncode(_game('ai', againstAi: true)),
            ].join('\n'),
            200,
          ),
          _ => mockResponse('', 404),
        };
      });
      final container = await makeContainer(
        authUser: fakeAuthUser,
        overrides: {
          httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
            (ref) => FakeHttpClientFactory(() => mockClient),
          ),
        },
      );
      await container
          .read(scoutSettingsProvider.notifier)
          .set(const ScoutSettings(phoneAnalysis: false));
      final done = Completer<ScoutState>();
      container.listen(scoutControllerProvider(player), (_, state) {
        if (state.stage != ScoutStage.checking &&
            state.stage != ScoutStage.fetching &&
            !done.isCompleted) {
          done.complete(state);
        }
      }, fireImmediately: true);
      return await done.future;
    }

    test('reads their games and works out the report', () async {
      final requested = <String>[];
      final state = await scout(_player, requested: requested);
      expect(state.stage, ScoutStage.ready);
      expect(state.fetched, 13);
      expect(state.report!.games, 12);
      expect(state.report!.overall, const ScoutScore(wins: 6, losses: 6));
    });

    test('nothing is fetched while the user has a game on against them', () async {
      final requested = <String>[];
      // The ongoing games have one against philippe.
      final state = await scout(const UserId('philippe'), requested: requested);
      expect(state.stage, ScoutStage.playing);
      expect(state.report, isNull);
      expect(requested.where((path) => path.startsWith('/api/games/user')), isEmpty);
    });
  });
}
