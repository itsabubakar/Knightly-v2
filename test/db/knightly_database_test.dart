import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('opening adds the columns a database at the latest version lacks', () async {
    final dir = await Directory.systemTemp.createTemp('knightly_db');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/knightly.db';

    // A development build left the weekly review without its plan columns at the latest version.
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: kKnightlyDatabaseVersion,
        onCreate: (db, version) => db.execute(
          'CREATE TABLE weekly_review (weekKey TEXT NOT NULL, userId TEXT NOT NULL, '
          'focusTag TEXT, rule TEXT, ruleKept TEXT, doneAt INTEGER NOT NULL, '
          'PRIMARY KEY (weekKey, userId))',
        ),
      ),
    );
    await old.close();

    final db = await openKnightlyDatabase(databaseFactoryFfi, path, singleInstance: false);
    addTearDown(db.close);
    await db.insert('weekly_review', {
      'weekKey': '2026-W50',
      'userId': 'me',
      'doneAt': 0,
      'plan': '{}',
      'gamesReviewed': 3,
      'cardsDone': 6,
      'cardsRight': 4,
      'tagged': 9,
    });
    expect((await db.query('weekly_review')).single['gamesReviewed'], 3);
  });
}
