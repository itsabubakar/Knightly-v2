import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/user/user_repository.dart';

/// Whether a player is online on lichess, checked every 30 seconds while it's watched (the
/// opponent of a game on screen); null until known, or when it can't be read.
final userOnlineProvider = NotifierProvider.autoDispose.family<UserOnline, bool?, UserId>(
  UserOnline.new,
  name: 'UserOnlineProvider',
);

class UserOnline(final UserId userId) extends Notifier<bool?> {
  static const _every = Duration(seconds: 30);

  @override
  bool? build() {
    final timer = Timer.periodic(_every, (_) => _check());
    ref.onDispose(timer.cancel);
    Future.microtask(_check);
    return null;
  }

  Future<void> _check() async {
    try {
      final statuses = await ref.read(userRepositoryProvider).getUsersStatuses(ISet({userId}));
      if (!ref.mounted) return;
      state = statuses.firstOrNull?.online ?? false;
    } catch (_) {
      // Kept as it was: checked again in 30 seconds.
    }
  }
}
