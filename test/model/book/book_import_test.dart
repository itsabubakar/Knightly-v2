import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/book/book_converter.dart';
import 'package:lichess_mobile/src/model/book/book_import.dart';
import 'package:lichess_mobile/src/model/study/study.dart';
import 'package:lichess_mobile/src/model/study/study_bookmarks.dart';
import 'package:lichess_mobile/src/network/http.dart';

import '../../network/fake_http_client_factory.dart';
import '../../test_container.dart';
import '../auth/fake_auth_storage.dart';

final _games = findBookGames(const [
  (text: 'Game 1 · A – B, Somewhere 1990', heading: true),
  (text: '1 e4 e5 2 Nf3 Nc6 3 Bb5 a6', heading: false),
  (text: 'Game 2 · C – D, Elsewhere 1991', heading: true),
  (text: '1 d4 d5 2 c4 e6 3 Nc3 Nf6', heading: false),
]);

/// A lichess that creates a study and adds chapters, or refuses with [status].
Future<ProviderContainer> _container(List<String> paths, {int status = 200}) => makeContainer(
  authUser: fakeAuthUser,
  overrides: {
    httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
      (ref) => FakeHttpClientFactory(
        () => MockClient((request) async {
          paths.add(request.url.path);
          if (status != 200) return http.Response('{"error":"Missing scope"}', status);
          if (request.url.path == '/api/study') return http.Response('{"id":"study123"}', 200);
          return http.Response('{"chapters":[{"id":"chap0001"}]}', 200);
        }),
      ),
    ),
  },
);

void main() {
  test('the chapters: the introduction, then a chapter per game but those left out', () {
    final chapters = bookChapters(_games, intro: 'About this book.', leftOut: const ISetConst({1}));
    expect(chapters.map((c) => c.name), ['Introduction', 'Game 1 · A – B, Somewhere 1990']);
    expect(chapters.last.pgn, contains('3. Bb5 a6'));
    expect(bookChapters(_games, intro: 'About this book.', introChapter: false), hasLength(2));
  });

  test(
    'the upload: the study created with the first chapter, then one chapter at a time',
    () async {
      final paths = <String>[];
      final container = await _container(paths);
      container.listen(bookUploadProvider, (_, _) {});
      await container
          .read(bookUploadProvider.notifier)
          .upload(
            book: 'Classic Games',
            name: 'Classic Games',
            visibility: StudyVisibility.private,
            chapters: bookChapters(_games, intro: 'About this book.'),
            pause: Duration.zero,
          );
      final upload = container.read(bookUploadProvider)!;
      expect((upload.done, upload.total, upload.studyId?.value), (3, 3, 'study123'));
      expect(paths, [
        '/api/study',
        '/api/study/study123/import-pgn',
        '/api/study/study123/import-pgn',
        '/api/study/study123/import-pgn',
      ]);
      // Finished: nothing to go on with.
      expect(interruptedBookUpload('Classic Games'), isNull);
      // Bookmarked, so it's on Home and in the studies' Bookmarked tab.
      expect(container.read(studyBookmarksProvider).single.name, 'Classic Games');
    },
  );

  test('without permission to create studies: the user is asked to sign in again', () async {
    final container = await _container([], status: 403);
    container.listen(bookUploadProvider, (_, _) {});
    await container
        .read(bookUploadProvider.notifier)
        .upload(
          book: 'Classic Games',
          name: 'Classic Games',
          visibility: StudyVisibility.private,
          chapters: bookChapters(_games, intro: ''),
          pause: Duration.zero,
        );
    expect(container.read(bookUploadProvider)?.needsPermission, isTrue);
  });
}
