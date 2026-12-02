import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/blog/blog_browse.dart';

import '../../test_container.dart';

/// A card as lichess's list pages write it.
String _card(String id, {String by = 'lichess', String? date = '2026-11-27T04:50:37.888Z'}) =>
    '<a class="ublog-post-card ublog-post-card--link ublog-post-card--by-$by" '
    'href="/@/Lichess/blog/post-$id/$id"><span class="ublog-post-card__top"> '
    '<img class="ublog-post-image ublog-post-card__image" src="https://image.lichess.org/$id.webp"> '
    '${date != null ? '<time class="timeago ublog-post-card__over-image" datetime="$date">1 day ago</time>' : '<span class="ublog-post-card__over-image">Timeless</span>'} '
    '</span><span class="ublog-post-card__content"><h2 class="ublog-post-card__title">Post $id</h2> '
    '<span class="ublog-post-card__intro">The intro of $id</span></span></a>';

String _page(List<String> cards) =>
    '<html><body><div class="ublog-index__posts ublog-post-cards">${cards.join()}</div></body></html>';

const _feed = '''
<?xml version="1.0" encoding="utf-8"?>
<feed xml:lang="en" xmlns="http://www.w3.org/2005/Atom" xmlns:media="http://search.yahoo.com/mrss/">
<entry xml:lang="en"><id>https://lichess.org/@/Lichess/blog/from-feed/Feed1234</id>
<published>2026-11-20T10:00:00.000Z</published>
<link rel="alternate" type="text/html" href="https://lichess.org/@/Lichess/blog/from-feed/Feed1234" />
<title>From the feed</title><content type="html">&lt;p&gt;Text&lt;/p&gt;</content>
<media:thumbnail url="https://image.lichess.org/feed.webp"></media:thumbnail>
<author><name>Lichess</name></author></entry>
</feed>''';

void main() {
  test('reads the posts of a list page', () {
    final cards = blogCardsFromPage(_page([_card('Abcd1234'), _card('Timeless', date: null)]));
    expect(cards, hasLength(2));
    final (:post, :intro) = cards.first;
    expect(post.id.value, 'Abcd1234');
    expect(post.title, 'Post Abcd1234');
    expect(post.url.path, '/@/Lichess/blog/post-Abcd1234/Abcd1234');
    expect(post.author?.id.value, 'lichess');
    expect(post.imageUrl.toString(), 'https://image.lichess.org/Abcd1234.webp');
    expect(post.createdAt, DateTime.utc(2026, 11, 27, 4, 50, 37, 888).toLocal());
    expect(intro, 'The intro of Abcd1234');
    expect(cards.last.post.createdAt, kNoBlogDate);
  });

  test('loads the next pages, until there are no more', () async {
    final container = await lichessClientContainer(
      MockClient((request) async {
        if (request.url.path != '/@/Lichess/blog') return http.Response('', 404);
        return http.Response(switch (request.url.queryParameters['page']) {
          '1' => _page([_card('Page1aaa'), _card('Page1bbb')]),
          // A new post moved one of the first page to this one.
          '2' => _page([_card('Page1bbb'), _card('Page2aaa')]),
          _ => _page([]),
        }, 200);
      }),
    );
    const source = UserBlogSource('Lichess');
    final subscription = container.listen(blogPostsProvider(source), (_, _) {});
    addTearDown(subscription.close);

    var page = await container.read(blogPostsProvider(source).future);
    expect(page.cards.map((c) => c.post.id.value), ['Page1aaa', 'Page1bbb']);
    expect(page.hasMore, isTrue);

    await container.read(blogPostsProvider(source).notifier).loadMore();
    page = container.read(blogPostsProvider(source)).requireValue;
    expect(page.cards.map((c) => c.post.id.value), ['Page1aaa', 'Page1bbb', 'Page2aaa']);

    await container.read(blogPostsProvider(source).notifier).loadMore();
    page = container.read(blogPostsProvider(source)).requireValue;
    expect(page.cards, hasLength(3));
    expect(page.hasMore, isFalse);
  });

  test('when the page cannot be read, the latest posts come from the feed', () async {
    final container = await lichessClientContainer(
      MockClient((request) async {
        if (request.url.path == '/@/Lichess/blog.atom') return http.Response(_feed, 200);
        return http.Response('<html><body>Just a moment...</body></html>', 200);
      }),
    );
    const source = UserBlogSource('Lichess');
    final subscription = container.listen(blogPostsProvider(source), (_, _) {});
    addTearDown(subscription.close);

    final page = await container.read(blogPostsProvider(source).future);
    expect(page.cards.single.post.title, 'From the feed');
    expect(page.cards.single.post.imageUrl.toString(), 'https://image.lichess.org/feed.webp');
    expect(page.hasMore, isFalse);
  });
}
