import 'package:dartchess/dartchess.dart' show Side;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/model/book/book_converter.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/study/study.dart';
import 'package:lichess_mobile/src/model/study/study_bookmarks.dart';
import 'package:lichess_mobile/src/model/study/study_repository.dart';
import 'package:lichess_mobile/src/network/http.dart';

/// The most chapters a lichess study holds.
const kStudyMaxChapters = 64;

/// A chapter of the study made from a book: its name and its PGN.
typedef BookChapter = ({String name, String pgn});

/// The chapters of the study made from [games]: the introduction first when asked for and given,
/// then a chapter per game. Games left out ([leftOut], by index) are not in it.
IList<BookChapter> bookChapters(
  IList<BookGame> games, {
  required String intro,
  bool introChapter = true,
  bool sideLines = true,
  ISet<int> leftOut = const ISetConst({}),
}) => [
  if (introChapter && intro.trim().isNotEmpty)
    (
      name: 'Introduction',
      pgn:
          '[Event "Introduction"]\n[Result "*"]\n\n{ ${intro.replaceAll('{', '(').replaceAll('}', ')')} } *',
    ),
  for (final (i, game) in games.indexed)
    if (!leftOut.contains(i)) (name: game.title, pgn: bookGamePgn(game, sideLines: sideLines)),
].take(kStudyMaxChapters).toIList();

/// Where the upload of a book's study is: the chapters added out of all of them, the study once
/// created, and what went wrong.
typedef BookUpload = ({
  int done,
  int total,
  StudyId? studyId,

  /// Knightly may not create studies yet: the user signs in again to allow it.
  bool needsPermission,
  String? error,
});

/// Where the upload of each book's study is kept, to go on with it after an interruption: the
/// study and the chapters added.
String _uploadKey(String book) => 'knightly.bookUpload.$book';

/// The study of the book [book] being uploaded, and its chapters added, if it was interrupted.
({StudyId studyId, int done})? interruptedBookUpload(String book) {
  final value = LichessBinding.instance.sharedPreferences.getString(_uploadKey(book));
  final parts = value?.split('|');
  if (parts == null || parts.length != 2) return null;
  final done = int.tryParse(parts[1]);
  return done == null ? null : (studyId: StudyId(parts[0]), done: done);
}

/// Uploads a book's study: creates it with the first chapter, then adds the others one at a time,
/// a moment apart (lichess's limits). Picks up where it stopped when the same book is uploaded
/// again after an interruption.
final bookUploadProvider = NotifierProvider.autoDispose<BookUploadNotifier, BookUpload?>(
  BookUploadNotifier.new,
  name: 'BookUploadProvider',
);

class BookUploadNotifier() extends Notifier<BookUpload?> {
  bool _stopped = false;

  @override
  BookUpload? build() {
    ref.onDispose(() => _stopped = true);
    return null;
  }

  /// Uploads [chapters] of the book [book] as a study named [name], with [visibility].
  ///
  /// [pause] is the time between two chapters.
  Future<void> upload({
    required String book,
    required String name,
    required StudyVisibility visibility,
    required IList<BookChapter> chapters,
    Duration pause = const Duration(seconds: 1),
  }) async {
    if (chapters.isEmpty) return;
    final prefs = LichessBinding.instance.sharedPreferences;
    final repository = ref.read(studyRepositoryProvider);
    final resumed = interruptedBookUpload(book);
    var studyId = resumed?.studyId;
    var done = resumed?.done ?? 0;
    state = (
      done: done,
      total: chapters.length,
      studyId: studyId,
      needsPermission: false,
      error: null,
    );
    CreateStudyChapterPayload payload(BookChapter c) =>
        CreateStudyChapterPayload(pgn: c.pgn, name: c.name, orientation: Side.white);
    try {
      if (studyId == null) {
        final (id, _) = await repository.createStudy(
          CreateStudyPayload(
            name: name,
            chat: StudyFeatureAccess.member,
            cloneable: StudyFeatureAccess.owner,
            computer: StudyFeatureAccess.everyone,
            explorer: StudyFeatureAccess.everyone,
            shareable: StudyFeatureAccess.owner,
            visibility: visibility,
            sticky: false,
          ),
          payload(chapters.first),
        );
        studyId = id;
        done = 1;
        await prefs.setString(_uploadKey(book), '${id.value}|$done');
        _set(done, chapters.length, studyId);
      }
      while (done < chapters.length) {
        if (_stopped) return;
        await Future<void>.delayed(pause);
        await repository.createChapter(studyId, payload(chapters[done]));
        done++;
        await prefs.setString(_uploadKey(book), '${studyId.value}|$done');
        _set(done, chapters.length, studyId);
      }
      await prefs.remove(_uploadKey(book));
      // Bookmarked: on Home, and in the studies' Bookmarked tab.
      await ref
          .read(studyBookmarksProvider.notifier)
          .add(
            StudyBookmark(
              id: studyId,
              name: name,
              ownerName: null,
              nbChapters: chapters.length,
              bookmarkedAt: DateTime.now(),
            ),
          );
    } on ServerException catch (e) {
      if (_stopped) return;
      state = (
        done: done,
        total: chapters.length,
        studyId: studyId,
        needsPermission: e.statusCode == 401 || e.statusCode == 403,
        error: e.statusCode == 401 || e.statusCode == 403
            ? null
            : 'Lichess refused a chapter (${e.statusCode}). Try again later: it goes on from here.',
      );
    } catch (e) {
      if (_stopped) return;
      state = (
        done: done,
        total: chapters.length,
        studyId: studyId,
        needsPermission: false,
        error: 'The upload stopped (no connection?). Try again: it goes on from here.',
      );
    }
  }

  void _set(int done, int total, StudyId? studyId) {
    if (_stopped) return;
    state = (done: done, total: total, studyId: studyId, needsPermission: false, error: null);
  }
}
