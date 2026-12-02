import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/blog/blog.dart';
import 'package:lichess_mobile/src/model/blog/blog_article.dart';
import 'package:lichess_mobile/src/model/common/id.dart';

import '../../test_container.dart';

const _feed = '''
<?xml version="1.0" encoding="utf-8"?>
<feed xml:lang="en" xmlns="http://www.w3.org/2005/Atom">
<entry xml:lang="en"><id>https://lichess.org/@/Lichess/blog/other/Other123</id>
<content type="html">&lt;p&gt;Not this one&lt;/p&gt;</content></entry>
<entry xml:lang="en"><id>https://lichess.org/@/Lichess/blog/wcc-round-3/AilRgfs7</id>
<content type="html">&lt;h2&gt;&lt;a href=&quot;#round&quot; id=&quot;round&quot;&gt;&lt;/a&gt;The round&lt;/h2&gt;
&lt;p&gt;A &lt;strong&gt;hard-fought&lt;/strong&gt; game, see &lt;a href=&quot;/broadcast/x&quot;&gt;the broadcast&lt;/a&gt;.&lt;/p&gt;
&lt;p&gt;&lt;img src=&quot;https://image.lichess.org/display?path=a.png&amp;amp;w=800&quot; alt=&quot;board&quot; /&gt;&lt;/p&gt;
&lt;ol&gt;&lt;li&gt;First&lt;/li&gt;&lt;li&gt;Second&lt;/li&gt;&lt;/ol&gt;</content></entry>
</feed>''';

final _post = BlogPost(
  id: const StringId('AilRgfs7'),
  title: 'WCC Round 3',
  slug: 'wcc-round-3',
  createdAt: DateTime(2026, 11, 27),
  url: Uri.parse('/@/lichess/blog/wcc-round-3/AilRgfs7'),
);

void main() {
  test('reads the post from its author feed, as markdown', () async {
    final container = await lichessClientContainer(
      MockClient((request) async {
        if (request.url.path == '/@/lichess/blog.atom') return http.Response(_feed, 200);
        return http.Response('', 404);
      }),
    );
    final subscription = container.listen(blogArticleProvider(_post), (_, _) {});
    addTearDown(subscription.close);
    final article = await container.read(blogArticleProvider(_post).future);
    expect(
      article.markdown,
      '## The round\n\n'
      'A **hard-fought** game, see [the broadcast](<https://lichess.org/broadcast/x>).\n\n'
      '![board](<https://image.lichess.org/display?path=a.png&w=800>)\n\n'
      '1. First\n2. Second',
    );
    expect(article.readingTime, const Duration(minutes: 1));
  });

  test('an older post, missing from the feed, is read from its page', () async {
    final container = await lichessClientContainer(
      MockClient((request) async {
        if (request.url.path == '/@/lichess/blog.atom') return http.Response(_feed, 200);
        if (request.url.path == '/@/lichess/blog/old-post/Old12345') {
          return http.Response(
            '<html><body><img class="ublog-post__image" src="https://image.lichess.org/a.webp" /> '
            '<strong class="ublog-post__intro">The intro</strong> '
            '<div class="ublog-post__markup expand-text"><p>The old text.</p></div></body></html>',
            200,
          );
        }
        return http.Response('', 404);
      }),
    );
    final post = _post.copyWith(
      id: const StringId('Old12345'),
      url: Uri.parse('/@/lichess/blog/old-post/Old12345'),
    );
    final subscription = container.listen(blogArticleProvider(post), (_, _) {});
    addTearDown(subscription.close);
    final article = await container.read(blogArticleProvider(post).future);
    expect(
      article.markdown,
      '![](<https://image.lichess.org/a.webp>)\n\n**The intro**\n\nThe old text.',
    );
  });

  test('a post neither in the feed nor on a page can only be read on lichess.org', () async {
    final container = await lichessClientContainer(
      MockClient((request) async {
        if (request.url.path == '/@/lichess/blog.atom') return http.Response(_feed, 200);
        return http.Response('<html><body>Just a moment...</body></html>', 200);
      }),
    );
    final post = _post.copyWith(id: const StringId('Missing1'));
    // Listened to, as the reader does (it's autoDispose).
    final subscription = container.listen(blogArticleProvider(post), (_, _) {});
    addTearDown(subscription.close);
    await expectLater(
      container.read(blogArticleProvider(post).future),
      throwsA(isA<BlogArticleNotFoundException>()),
    );
  });

  test('saved articles: newest first, removed, put back, read offline', () async {
    final container = await makeContainer();
    final saved = container.read(savedArticlesProvider.notifier);
    final first = BlogArticle(post: _post, markdown: 'First');
    final second = BlogArticle(
      post: _post.copyWith(id: const StringId('Second12')),
      markdown: 'Second',
    );
    await saved.save(first);
    await saved.save(second);
    expect(container.read(savedArticlesProvider).map((a) => a.markdown), ['Second', 'First']);

    final removed = saved.find(_post.id)!;
    await saved.remove(_post.id);
    expect(saved.isSaved(_post.id), isFalse);
    await saved.save(removed);
    expect(container.read(savedArticlesProvider).map((a) => a.markdown), ['Second', 'First']);

    // Kept on the phone: a new container reads them back, and the reader uses the saved copy.
    final again = await makeContainer();
    expect(again.read(savedArticlesProvider).length, 2);
    expect((await again.read(blogArticleProvider(_post).future)).markdown, 'First');
  });
}
