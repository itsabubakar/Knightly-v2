import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/study_tracker/study_tracker.dart';

import '../../test_container.dart';
import '../auth/fake_auth_storage.dart';

void main() {
  test("this week's study and analysis time, apart; last week's doesn't count", () async {
    final container = await makeContainer(authUser: fakeAuthUser);
    container.listen(weeklyStudyProvider, (_, _) {});
    final db = await container.read(knightlyDatabaseProvider.future);
    final now = DateTime.now();
    Future<void> add(String category, DateTime at, int minutes) => db.insert('study_session', {
      'userId': fakeAuthUser.user.id.value,
      'category': category,
      'mode': 'stopwatch',
      'startedAt': at.millisecondsSinceEpoch,
      'durationSeconds': minutes * 60,
    });
    await add('openings', now, 25);
    await add('endgames', now, 5);
    await add('analysis', now, 40);
    await add('openings', now.subtract(const Duration(days: 8)), 60);
    container.invalidate(studySessionsProvider);

    final week = await container.read(weeklyStudyProvider.future);
    expect(week.study, const Duration(minutes: 30));
    expect(week.analysis, const Duration(minutes: 40));
  });
}
