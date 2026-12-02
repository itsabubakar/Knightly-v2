import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the engine's best move arrow is shown on the analysis, study and broadcast boards.
///
/// Not a saved setting: it's off each time a board opens, and stays as the user sets it until they
/// leave the board (the provider is disposed once no board watches it).
final bestMoveArrowProvider = NotifierProvider.autoDispose<BestMoveArrowNotifier, bool>(
  BestMoveArrowNotifier.new,
  name: 'BestMoveArrowProvider',
);

class BestMoveArrowNotifier([final bool _initial = false]) extends Notifier<bool> {
  @override
  bool build() => _initial;

  void toggle() => state = !state;

  void show() => state = true;
}
