import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/binding/binding.dart';

/// Storage key of the game tags, a JSON list of [VerdictTag]s (backed up with Knightly's data).
const kVerdictTagListStorageKey = 'knightly.gameTagList';

/// The id of the starter game tag for a strong game: the user's own verdict, counted in the
/// insights.
const kStrongGameTagId = 'strong_game';

/// How a game tag judges the game.
enum VerdictKind(final String label) {
  good('Good'),
  neutral('Neutral'),
  bad('Bad'),
}

/// A tag on a whole game (a "game tag"): the user's verdict on it, apart from the tags on its moves.
@immutable
class const VerdictTag({
  required final String id,
  required final String label,
  required final VerdictKind kind,
}) {
  factory fromJson(Map<String, dynamic> json) => VerdictTag(
    id: json['id'] as String,
    label: json['label'] as String,
    kind: VerdictKind.values.byName(json['kind'] as String),
  );

  Map<String, dynamic> toJson() => {'id': id, 'label': label, 'kind': kind.name};

  VerdictTag copyWith({String? label}) =>
      VerdictTag(id: id, label: label ?? this.label, kind: kind);

  @override
  bool operator ==(Object other) =>
      other is VerdictTag && other.id == id && other.label == label && other.kind == kind;

  @override
  int get hashCode => Object.hash(id, label, kind);
}

/// The game tags a new list starts with.
const kStarterVerdictTags = [
  VerdictTag(id: kStrongGameTagId, label: 'Strong game', kind: .good),
  VerdictTag(id: 'good_fight', label: 'Good fight', kind: .good),
  VerdictTag(id: 'comeback', label: 'Comeback', kind: .good),
  VerdictTag(id: 'lucky_result', label: 'Lucky result', kind: .neutral),
  VerdictTag(id: 'instructive', label: 'Instructive', kind: .neutral),
  VerdictTag(id: 'collapsed', label: 'Collapsed', kind: .bad),
];

/// The game tags: the starter ones, renamed or removed, and the user's own.
final verdictTagListProvider = NotifierProvider<VerdictTagList, IList<VerdictTag>>(
  VerdictTagList.new,
  name: 'VerdictTagListProvider',
);

class VerdictTagList() extends Notifier<IList<VerdictTag>> {
  @override
  IList<VerdictTag> build() {
    final stored = LichessBinding.instance.sharedPreferences.getString(kVerdictTagListStorageKey);
    if (stored == null) return kStarterVerdictTags.toIList();
    try {
      return (jsonDecode(stored) as List<dynamic>)
          .map((json) => VerdictTag.fromJson(json as Map<String, dynamic>))
          .toIList();
    } catch (e) {
      debugPrint('[VerdictTagList] Error reading the game tags: $e');
      return kStarterVerdictTags.toIList();
    }
  }

  /// The game tag with [id], also once removed from the list (its games keep it).
  VerdictTag? byId(String id) =>
      state.firstWhereOrNull((tag) => tag.id == id) ??
      kStarterVerdictTags.firstWhereOrNull((tag) => tag.id == id);

  Future<void> add(String label, VerdictKind kind) => _save(
    state.add(
      VerdictTag(id: 'custom_${DateTime.now().millisecondsSinceEpoch}', label: label, kind: kind),
    ),
  );

  Future<void> rename(String id, String label) =>
      _save(state.map((tag) => tag.id == id ? tag.copyWith(label: label) : tag).toIList());

  Future<void> remove(String id) => _save(state.removeWhere((tag) => tag.id == id));

  /// Brings back the starter game tags, keeping the user's own.
  Future<void> restoreStarterTags() => _save(
    [
      ...kStarterVerdictTags,
      ...state.where((tag) => !kStarterVerdictTags.any((starter) => starter.id == tag.id)),
    ].toIList(),
  );

  Future<void> _save(IList<VerdictTag> tags) async {
    state = tags;
    await LichessBinding.instance.sharedPreferences.setString(
      kVerdictTagListStorageKey,
      jsonEncode(tags.map((tag) => tag.toJson()).toList()),
    );
  }
}
