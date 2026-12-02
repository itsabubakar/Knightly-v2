import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:lichess_mobile/src/model/blog/blog.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/user/user.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:xml/xml.dart';

/// The topics of lichess's blogs.
const kBlogTopics = [
  'Chess',
  'Analysis',
  'Puzzle',
  'Opening',
  'Endgame',
  'Tactics',
  'Strategy',
  'Chess engine',
  'Chess bot',
  'Chess Personalities',
  'Over the board',
  'Tournament',
  'Chess variant',
  'Software Development',
  'Lichess',
  'Off topic',
];

/// A list of blog posts on lichess: a blog, the community's, a topic or a search.
@immutable
sealed class const BlogSource() {
  /// The page [page] of the list on lichess.org.
  Uri pageUri(int page);

  /// The Atom feed of the list's latest posts, if it has one: read when its pages can't be.
  Uri? get feedUri => null;
}

/// The blog of a player ('Lichess' for lichess's own).
class const UserBlogSource(final String username) extends BlogSource {
  @override
  Uri pageUri(int page) => Uri(path: '/@/$username/blog', queryParameters: {'page': '$page'});

  @override
  Uri get feedUri => Uri(path: '/@/$username/blog.atom');

  @override
  bool operator ==(Object other) =>
      other is UserBlogSource && other.username.toLowerCase() == username.toLowerCase();

  @override
  int get hashCode => Object.hash(UserBlogSource, username.toLowerCase());
}

/// The community's blogs, all languages.
class const CommunityBlogSource() extends BlogSource {
  @override
  Uri pageUri(int page) => Uri(path: '/blog/community', queryParameters: {'page': '$page'});

  @override
  Uri get feedUri => Uri(path: '/blog/community.atom');

  @override
  bool operator ==(Object other) => other is CommunityBlogSource;

  @override
  int get hashCode => (CommunityBlogSource).hashCode;
}

/// The posts of a topic ([kBlogTopics]), newest first.
class const TopicBlogSource(final String topic) extends BlogSource {
  @override
  Uri pageUri(int page) => Uri(
    path: '/blog/topic/${topic.replaceAll(' ', '_')}',
    queryParameters: {'by': 'newest', 'page': '$page'},
  );

  @override
  bool operator ==(Object other) => other is TopicBlogSource && other.topic == topic;

  @override
  int get hashCode => Object.hash(TopicBlogSource, topic);
}

/// The posts found for [text].
class const SearchBlogSource(final String text) extends BlogSource {
  @override
  Uri pageUri(int page) =>
      Uri(path: '/blog/search', queryParameters: {'text': text, 'page': '$page'});

  @override
  bool operator ==(Object other) => other is SearchBlogSource && other.text == text;

  @override
  int get hashCode => Object.hash(SearchBlogSource, text);
}

/// A post in a list: the post and its intro.
typedef BlogCard = ({BlogPost post, String? intro});

/// The posts of a list loaded so far, and whether there are more.
typedef BlogPage = ({IList<BlogCard> cards, bool hasMore});

/// The posts of a [BlogSource], page by page ([BlogPosts.loadMore]).
final blogPostsProvider = AsyncNotifierProvider.autoDispose.family<BlogPosts, BlogPage, BlogSource>(
  BlogPosts.new,
  name: 'BlogPostsProvider',
);

class BlogPosts(final BlogSource source) extends AsyncNotifier<BlogPage> {
  int _page = 1;
  bool _loading = false;

  @override
  Future<BlogPage> build() async {
    _page = 1;
    final client = ref.read(lichessClientProvider);
    try {
      final cards = blogCardsFromPage(await client.read(source.pageUri(1)));
      if (cards.isNotEmpty || source.feedUri == null) {
        return (cards: cards, hasMore: cards.isNotEmpty);
      }
    } catch (_) {
      if (source.feedUri == null) rethrow;
    }
    // The page couldn't be read (or lichess changed it): the latest posts, from the feed.
    final cards = blogCardsFromFeed(await client.read(source.feedUri!));
    return (cards: cards, hasMore: false);
  }

  /// Loads the next page.
  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || !current.hasMore || _loading) return;
    _loading = true;
    try {
      final client = ref.read(lichessClientProvider);
      final next = blogCardsFromPage(await client.read(source.pageUri(_page + 1)));
      if (!ref.mounted) return;
      _page++;
      // Without the posts already shown (a new post moves the others down a page).
      final known = {for (final card in current.cards) card.post.id};
      final added = next.where((card) => !known.contains(card.post.id));
      state = AsyncData((cards: current.cards.addAll(added), hasMore: added.isNotEmpty));
    } catch (_) {
      // Kept as it was: tried again when the end of the list shows again.
    } finally {
      _loading = false;
    }
  }
}

/// The posts of a lichess blog list page (a blog, the community's, a topic, a search).
@visibleForTesting
IList<BlogCard> blogCardsFromPage(String page) {
  final document = html_parser.parse(page);
  return [
    for (final card in document.querySelectorAll('a.ublog-post-card'))
      ?_cardFrom(
        href: card.attributes['href'],
        title: card.querySelector('.ublog-post-card__title')?.text.trim(),
        authorId: card.classes
            .firstWhere((c) => c.startsWith('ublog-post-card--by-'), orElse: () => '')
            .replaceFirst('ublog-post-card--by-', ''),
        authorName: card.querySelector('.pos-top, .pos-bottom')?.text.trim(),
        date: card.querySelector('time')?.attributes['datetime'],
        image: card.querySelector('img')?.attributes['src'],
        intro: card.querySelector('.ublog-post-card__intro')?.text.trim(),
      ),
  ].toIList();
}

/// The posts of a lichess blog Atom feed.
IList<BlogCard> blogCardsFromFeed(String feed) {
  final document = XmlDocument.parse(feed.trim());
  return [
    for (final entry in document.findAllElements('entry'))
      ?_cardFrom(
        href: entry.getElement('link')?.getAttribute('href'),
        title: entry.getElement('title')?.innerText.trim(),
        authorId: null,
        authorName: entry.getElement('author')?.getElement('name')?.innerText.trim(),
        date: entry.getElement('published')?.innerText.trim(),
        image: entry.getElement('media:thumbnail')?.getAttribute('url'),
        intro: entry.getElement('summary')?.innerText.trim(),
      ),
  ].toIList();
}

/// A card, if [href] is a blog post's: /@/{author}/blog/{slug}/{id}.
BlogCard? _cardFrom({
  required String? href,
  required String? title,
  required String? authorId,
  required String? authorName,
  required String? date,
  required String? image,
  required String? intro,
}) {
  if (href == null || title == null || title.isEmpty) return null;
  final url = Uri.https('lichess.org').resolve(href);
  final segments = url.pathSegments;
  if (segments.length != 5 || segments[0] != '@' || segments[2] != 'blog') return null;
  final username = authorName != null && authorName.isNotEmpty ? authorName : segments[1];
  return (
    post: BlogPost(
      id: StringId(segments[4]),
      title: title,
      slug: segments[3],
      // A "timeless" post has no date on its card.
      createdAt: (date != null ? DateTime.tryParse(date)?.toLocal() : null) ?? kNoBlogDate,
      url: Uri(path: url.path),
      author: LightUser(
        id: UserId(authorId != null && authorId.isNotEmpty ? authorId : segments[1].toLowerCase()),
        name: username,
      ),
      imageUrl: image != null ? Uri.https('lichess.org').resolve(image) : null,
    ),
    intro: intro != null && intro.isNotEmpty ? intro : null,
  );
}

/// The date of a post whose date isn't known (not shown).
final kNoBlogDate = DateTime.utc(1970);
