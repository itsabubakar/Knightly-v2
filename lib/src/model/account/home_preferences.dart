import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:lichess_mobile/src/model/account/home_widgets.dart';
import 'package:lichess_mobile/src/model/common/time_increment.dart';
import 'package:lichess_mobile/src/model/settings/preferences_storage.dart';
import 'package:lichess_mobile/src/model/user/user.dart';

part 'home_preferences.freezed.dart';
part 'home_preferences.g.dart';

final homePreferencesProvider = NotifierProvider<HomePreferences, HomePrefs>(
  HomePreferences.new,
  name: 'HomePreferencesProvider',
);

class HomePreferences() extends Notifier<HomePrefs> with SessionPreferencesStorage<HomePrefs> {
  @override
  @protected
  PrefCategory get prefCategory => PrefCategory.home;

  @override
  @protected
  HomePrefs defaults({LightUser? user}) => HomePrefs.defaults;

  @override
  HomePrefs fromJson(Map<String, dynamic> json) => HomePrefs.fromJson(json);

  @override
  HomePrefs build() {
    return fetch();
  }

  Future<void> toggleWidget(HomeEditableWidget widget) {
    if (widget.alwaysEnabled) {
      return Future.value();
    }
    final newState = state.copyWith(
      disabledWidgets: state.disabledWidgets.contains(widget)
          ? state.disabledWidgets.remove(widget)
          : state.disabledWidgets.add(widget),
    );
    return save(newState);
  }

  /// Moves the widget at [oldIndex] of [visible] (the widgets shown on Home, in order) to
  /// [newIndex] (its index once moved).
  Future<void> reorder(IList<HomeEditableWidget> visible, int oldIndex, int newIndex) {
    final moved = visible[oldIndex];
    final reordered = visible.removeAt(oldIndex).insert(newIndex, moved);
    // The hidden widgets keep their place after the visible ones.
    final hidden = state.orderedWidgets.where((w) => !visible.contains(w));
    return save(state.copyWith(order: reordered.addAll(hidden)));
  }

  /// Back to the default order, and the default widgets shown.
  Future<void> resetOrder() {
    return save(state.copyWith(order: const IListConst([]), disabledWidgets: _defaultList));
  }

  Future<void> setTimeControlConfig({
    required IList<TimeIncrement> disabledTimeControls,
    required bool customButtonEnabled,
  }) {
    final enabledCount =
        TimeIncrement.matrixPresets.length -
        // Saved time controls may no longer be presets (Bullet and Blitz were removed).
        disabledTimeControls.where(TimeIncrement.matrixPresets.contains).length +
        (customButtonEnabled ? 1 : 0);
    if (enabledCount < 1) return Future.value();
    return save(
      state.copyWith(
        disabledTimeControls: disabledTimeControls,
        customButtonEnabled: customButtonEnabled,
      ),
    );
  }
}

@Freezed(fromJson: true, toJson: true)
sealed class HomePrefs with _$HomePrefs implements Serializable {
  const factory({
    required IList<HomeEditableWidget> disabledWidgets,
    @Default(IListConst<TimeIncrement>([]))
    @_TimeIncrementIListConverter()
    IList<TimeIncrement> disabledTimeControls,
    @Default(true) bool customButtonEnabled,

    /// The order of the widgets on Home; empty for the default order
    /// ([HomeEditableWidget.defaultOrder]).
    @Default(IListConst<HomeEditableWidget>([])) IList<HomeEditableWidget> order,
  }) = _HomePrefs;

  static const defaults = HomePrefs(disabledWidgets: _defaultList);

  factory fromJson(Map<String, dynamic> json) {
    try {
      return _$HomePrefsFromJson(json);
    } catch (e) {
      return defaults;
    }
  }
}

const _defaultList = IListConst<HomeEditableWidget>([HomeEditableWidget.blogCarousel]);

extension HomePrefsOrder on HomePrefs {
  /// The widgets of the phone's Home in the user's order, shown or not; the ones added since the
  /// order was saved come last.
  IList<HomeEditableWidget> get orderedWidgets {
    final saved = order.where(HomeEditableWidget.defaultOrder.contains);
    return [...saved, ...HomeEditableWidget.defaultOrder.where((w) => !order.contains(w))].lock;
  }

  /// Whether [widget] is shown on Home.
  bool isShown(HomeEditableWidget widget) =>
      widget.alwaysEnabled || !disabledWidgets.contains(widget);
}

class const _TimeIncrementIListConverter()
    implements JsonConverter<IList<TimeIncrement>, List<dynamic>> {
  @override
  IList<TimeIncrement> fromJson(List<dynamic> json) {
    return IList(json.map((e) => TimeIncrement.fromJson(e as Map<String, dynamic>)));
  }

  @override
  List<dynamic> toJson(IList<TimeIncrement> object) {
    return object.map((e) => e.toJson()).toList();
  }
}
