import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:lichess_mobile/src/model/analysis/common_analysis_prefs.dart';
import 'package:lichess_mobile/src/model/settings/preferences_storage.dart';

part 'analysis_preferences.freezed.dart';
part 'analysis_preferences.g.dart';

final analysisPreferencesProvider = NotifierProvider<AnalysisPreferences, AnalysisPrefs>(
  AnalysisPreferences.new,
  name: 'AnalysisPreferencesProvider',
);

class AnalysisPreferences() extends Notifier<AnalysisPrefs> with PreferencesStorage<AnalysisPrefs> {
  @override
  @protected
  final prefCategory = PrefCategory.analysis;

  @override
  @protected
  AnalysisPrefs get defaults => AnalysisPrefs.defaults;

  @override
  AnalysisPrefs fromJson(Map<String, dynamic> json) => AnalysisPrefs.fromJson(json);

  @override
  AnalysisPrefs build() {
    return fetch();
  }

  Future<void> toggleServerAnalysis() {
    return save(state.copyWith(enableServerAnalysis: !state.enableServerAnalysis));
  }

  Future<void> toggleShowEvaluationGauge() {
    return save(state.copyWith(showEvaluationGauge: !state.showEvaluationGauge));
  }

  Future<void> toggleShowEngineLines() {
    return save(state.copyWith(showEngineLines: !state.showEngineLines));
  }

  /// Hides the eval bar, the engine lines and the computer's "X was best" in the user's own games
  /// until they have reviewed them to the last move.
  Future<void> toggleHideEngineUntilReviewed() {
    return save(state.copyWith(hideEngineUntilReviewed: !state.hideEngineUntilReviewed));
  }

  Future<void> toggleAnnotations() {
    return save(state.copyWith(showAnnotations: !state.showAnnotations));
  }

  Future<void> togglePgnComments() {
    return save(state.copyWith(showPgnComments: !state.showPgnComments));
  }

  /// Shows or hides the user's own comments on moves, apart from the computer's.
  Future<void> toggleUserComments() {
    return save(state.copyWith(showUserComments: !state.showUserComments));
  }

  Future<void> toggleInlineNotation() {
    return save(state.copyWith(inlineNotation: !state.inlineNotation));
  }
}

@Freezed(fromJson: true, toJson: true)
sealed class const AnalysisPrefs._()
    with _$AnalysisPrefs
    implements Serializable, CommonAnalysisPrefs {
  const factory({
    @JsonKey(defaultValue: true) required bool enableServerAnalysis,
    required bool showEvaluationGauge,
    @JsonKey(defaultValue: false) required bool showEngineLines,
    required bool showAnnotations,
    required bool showPgnComments,

    /// Whether to show the user's own comments on moves (Knightly's), apart from the computer's.
    @JsonKey(defaultValue: true) required bool showUserComments,
    @JsonKey(defaultValue: false) required bool inlineNotation,

    /// Whether to hide the eval bar, the engine lines and the computer's "X was best" in the user's
    /// own games until they have reviewed them to the last move. The mistake glyphs stay.
    @JsonKey(defaultValue: true) required bool hideEngineUntilReviewed,
  }) = _AnalysisPrefs;

  static const defaults = AnalysisPrefs(
    enableServerAnalysis: true,
    showEvaluationGauge: true,
    showEngineLines: false,
    showAnnotations: true,
    showPgnComments: true,
    showUserComments: true,
    inlineNotation: false,
    hideEngineUntilReviewed: true,
  );

  factory fromJson(Map<String, dynamic> json) {
    return _$AnalysisPrefsFromJson(json);
  }
}
