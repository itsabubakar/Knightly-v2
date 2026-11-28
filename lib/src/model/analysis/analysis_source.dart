import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis_runner.dart';

/// Whose computer analysis of a game is shown, when it has both: Knightly's (made on the phone)
/// or lichess's.
enum AnalysisSource() {
  knightly,
  lichess,
}

/// The analysis the user chose for a game, while the app runs; null until they choose (then
/// Knightly's shows, if there's one).
final analysisSourceChoiceProvider =
    NotifierProvider.family<AnalysisSourceChoice, AnalysisSource?, GameId>(
      AnalysisSourceChoice.new,
      name: 'AnalysisSourceChoiceProvider',
    );

class AnalysisSourceChoice(final GameId gameId) extends Notifier<AnalysisSource?> {
  @override
  AnalysisSource? build() => null;

  // ignore: use_setters_to_change_properties
  void choose(AnalysisSource source) => state = source;
}

/// Whether Knightly saved an analysis of the game on the phone.
final hasLocalAnalysisProvider = FutureProvider.autoDispose.family<bool, GameId>((
  Ref ref,
  GameId gameId,
) async {
  final db = await ref.watch(knightlyDatabaseProvider.future);
  return await loadLocalAnalysis(db, gameId) != null;
}, name: 'HasLocalAnalysisProvider');
