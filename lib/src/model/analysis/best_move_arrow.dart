import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/settings/board_preferences.dart';

/// Whether the engine's best move arrow is shown on the analysis, study and broadcast boards.
///
/// It starts as the "Show it when a board opens" board setting says, and stays as the user sets it
/// until they leave the board (the provider is disposed once no board watches it).
final bestMoveArrowProvider = NotifierProvider.autoDispose<BestMoveArrowNotifier, bool>(
  BestMoveArrowNotifier.new,
  name: 'BestMoveArrowProvider',
);

class BestMoveArrowNotifier([final bool? _initial]) extends Notifier<bool> {
  @override
  bool build() =>
      // Read, not watched: changing the setting doesn't turn the arrow of an open board on or off.
      _initial ??
      ref.read(boardPreferencesProvider.select((prefs) => prefs.bestMoveArrowByDefault));

  void toggle() => state = !state;

  void show() => state = true;
}
