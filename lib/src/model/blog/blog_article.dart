import 'dart:convert';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/model/blog/article_embed.dart';
import 'package:lichess_mobile/src/model/blog/blog.dart';
import 'package:lichess_mobile/src/model/blog/blog_browse.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/user/user.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:xml/xml.dart';

/// Storage key of the saved blog articles, a JSON list of [BlogArticle]s.
const kSavedArticlesStorageKey = 'knightly.savedArticles';

/// A lichess blog post with its text (as markdown), to be read in the app.
///
/// Lichess has no API for a post's text, but the Atom feed of its author's blog has it, as HTML.
@immutable
class const BlogArticle({
  required final BlogPost post,
  required final String markdown,

  /// When it was saved, null if it isn't.
  final DateTime? savedAt,
}) {
  /// The reading time, at 220 words a minute (at least a minute).
  Duration get readingTime {
    final words = RegExp(r'\S+').allMatches(markdown).length;
    return Duration(minutes: (words / 220).ceil().clamp(1, 999));
  }

  BlogArticle copyWith({required DateTime? savedAt}) =>
      BlogArticle(post: post, markdown: markdown, savedAt: savedAt);

  factory fromJson(Map<String, dynamic> json) {
    final author = json['author'] as Map<String, dynamic>?;
    return BlogArticle(
      post: BlogPost(
        id: StringId(json['id'] as String),
        title: json['title'] as String,
        slug: json['slug'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        url: Uri.parse(json['url'] as String),
        author: author != null
            ? LightUser(id: UserId(author['id'] as String), name: author['name'] as String)
            : null,
        imageUrl: json['image'] != null ? Uri.tryParse(json['image'] as String) : null,
      ),
      markdown: json['markdown'] as String,
      savedAt: json['savedAt'] != null ? DateTime.parse(json['savedAt'] as String) : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': post.id.value,
    'title': post.title,
    'slug': post.slug,
    'createdAt': post.createdAt.toIso8601String(),
    'url': post.url.toString(),
    if (post.author != null) 'author': {'id': post.author!.id.value, 'name': post.author!.name},
    if (post.imageUrl != null) 'image': post.imageUrl.toString(),
    'markdown': markdown,
    if (savedAt != null) 'savedAt': savedAt!.toIso8601String(),
  };
}

/// Thrown when neither the author's feed nor the post's page has its text: it can only be read on
/// lichess.org.
class BlogArticleNotFoundException() implements Exception {
  @override
  String toString() => 'BlogArticleNotFoundException';
}

/// The article of [BlogPost]: the saved copy when there is one (so that it reads offline),
/// otherwise fetched from its author's feed.
final blogArticleProvider = FutureProvider.autoDispose.family<BlogArticle, BlogPost>((
  ref,
  post,
) async {
  final saved = ref.read(savedArticlesProvider.notifier).find(post.id);
  if (saved != null) return saved;
  final client = ref.read(lichessClientProvider);
  // The post's url: /@/{author}/blog/{slug}/{id}.
  final segments = post.url.pathSegments;
  final author = segments.length > 1 && segments[0] == '@' ? segments[1] : post.author?.id.value;
  if (author == null) throw BlogArticleNotFoundException();
  // The feed has the author's recent posts; an older one is read from its page.
  String? html;
  var details = post;
  try {
    final feed = await client.read(Uri(path: '/@/$author/blog.atom'));
    html = articleHtmlFromFeed(feed, post.id);
    // A post opened from a link: its title, date and image, from its entry.
    if (html != null && post.title.isEmpty) {
      details =
          blogCardsFromFeed(feed).where((card) => card.post.id == post.id).firstOrNull?.post ??
          post;
    }
  } catch (_) {
    html = null;
  }
  if (html == null) {
    final page = await client.read(Uri(path: post.url.path));
    html = articleHtmlFromPage(page);
    if (html != null && post.title.isEmpty) details = postDetailsFromPage(page, post);
  }
  if (html == null) throw BlogArticleNotFoundException();
  return BlogArticle(post: details, markdown: htmlToMarkdown(html));
}, name: 'BlogArticleProvider');

/// The HTML of the post [id] in the Atom [feed] of a lichess blog, or null if it isn't in it.
@visibleForTesting
String? articleHtmlFromFeed(String feed, StringId id) {
  final document = XmlDocument.parse(feed.trim());
  for (final entry in document.findAllElements('entry')) {
    final entryId = entry.getElement('id')?.innerText.trim();
    if (entryId != null && entryId.endsWith('/${id.value}')) {
      return entry.getElement('content')?.innerText;
    }
  }
  return null;
}

/// [post] (opened from a link, without its title) with the title, date and image of its page.
@visibleForTesting
BlogPost postDetailsFromPage(String page, BlogPost post) {
  final document = html_parser.parse(page);
  final title = document.querySelector('.ublog-post__title')?.text.trim();
  final date = document.querySelector('.ublog-post__meta time')?.attributes['datetime'];
  final image = document.querySelector('img.ublog-post__image')?.attributes['src'];
  return post.copyWith(
    title: title != null && title.isNotEmpty ? title : post.title,
    createdAt: (date != null ? DateTime.tryParse(date)?.toLocal() : null) ?? post.createdAt,
    imageUrl: image != null ? Uri.https('lichess.org').resolve(image) : post.imageUrl,
  );
}

/// The HTML of a post from its lichess page (its image, its intro and its text), or null if the
/// page doesn't have it.
@visibleForTesting
String? articleHtmlFromPage(String page) {
  final document = html_parser.parse(page);
  final markup = document.querySelector('.ublog-post__markup');
  if (markup == null) return null;
  final image = document.querySelector('img.ublog-post__image')?.attributes['src'];
  final intro = document.querySelector('.ublog-post__intro')?.text.trim();
  return [
    if (image != null) '<p><img src="${const HtmlEscape().convert(image)}" alt="" /></p>',
    if (intro != null && intro.isNotEmpty)
      '<p><strong>${const HtmlEscape().convert(intro)}</strong></p>',
    markup.innerHtml,
  ].join();
}

/// Converts the HTML of a blog post to markdown, for the reader: paragraphs, headings, lists,
/// quotes, images, links and emphasis. Tables become one line per row.
@visibleForTesting
String htmlToMarkdown(String html) {
  final fragment = html_parser.parseFragment(html);
  final blocks = <String>[];
  _blocks(fragment.nodes, blocks);
  return blocks.where((block) => block.trim().isNotEmpty).join('\n\n');
}

const _kBlockTags = {
  'p',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'ul',
  'ol',
  'blockquote',
  'pre',
  'hr',
  'table',
  'div',
  'section',
  'figure',
  'iframe',
};

void _blocks(List<dom.Node> nodes, List<String> out) {
  final inline = StringBuffer();
  void flush() {
    final text = inline.toString().trim();
    if (text.isNotEmpty) out.add(text);
    inline.clear();
  }

  for (final node in nodes) {
    if (node is dom.Element && _kBlockTags.contains(node.localName)) {
      flush();
      _block(node, out);
    } else {
      inline.write(_inline(node));
    }
  }
  flush();
}

void _block(dom.Element element, List<String> out) {
  switch (element.localName) {
    case 'p':
      // A game or study link alone in its paragraph: a board.
      final links = element.querySelectorAll('a');
      final href = links.length == 1 ? links.single.attributes['href'] : null;
      final embed = href != null && element.text.trim() == links.single.text.trim()
          ? ArticleEmbed.fromUrl(Uri.parse(_absolute(href)))
          : null;
      out.add(embed?.marker ?? _inline(element).trim());
    case 'h1' || 'h2':
      out.add('## ${_inline(element).trim()}');
    case 'h3' || 'h4' || 'h5' || 'h6':
      out.add('### ${_inline(element).trim()}');
    case 'ul' || 'ol':
      final ordered = element.localName == 'ol';
      final items = element.children.where((child) => child.localName == 'li').indexed;
      out.add(
        [
          for (final (index, item) in items)
            '${ordered ? '${index + 1}.' : '-'} ${_inline(item).trim().replaceAll('\n', '\n   ')}',
        ].join('\n'),
      );
    case 'blockquote':
      final inner = <String>[];
      _blocks(element.nodes, inner);
      out.add(
        inner.map((block) => block.split('\n').map((line) => '> $line').join('\n')).join('\n>\n'),
      );
    case 'pre':
      out.add('```\n${element.text.trimRight()}\n```');
    case 'hr':
      out.add('---');
    case 'table':
      for (final row in element.querySelectorAll('tr')) {
        final cells = row.children
            .map((cell) => _inline(cell).trim())
            .where((cell) => cell.isNotEmpty);
        if (cells.isNotEmpty) out.add(cells.join(' · '));
      }
    case 'iframe':
      final src = element.attributes['src'];
      if (src == null) break;
      // lichess's games and studies: boards; anything else (a video): a link.
      final url = _absolute(src);
      out.add(ArticleEmbed.fromUrl(Uri.parse(url))?.marker ?? '[Watch the video](<$url>)');
    case _:
      _blocks(element.nodes, out);
  }
}

String _inline(dom.Node node) {
  if (node is dom.Text) return _escape(node.text.replaceAll(RegExp(r'\s+'), ' '));
  if (node is! dom.Element) return '';
  String children() => node.nodes.map(_inline).join();
  switch (node.localName) {
    case 'strong' || 'b':
      return _wrap('**', children());
    case 'em' || 'i':
      return _wrap('*', children());
    case 'code':
      return '`${node.text}`';
    case 'br':
      return '  \n';
    case 'img':
      final src = node.attributes['src'];
      if (src == null) return '';
      return '\n\n![${_escape(node.attributes['alt'] ?? '')}](<${_absolute(src)}>)\n\n';
    case 'a':
      final text = children().trim();
      final href = node.attributes['href'];
      // The anchors lichess puts before the headings have no text.
      if (text.isEmpty) return '';
      if (href == null || href.startsWith('#')) return text;
      return '[$text](<${_absolute(href)}>)';
    case _:
      return children();
  }
}

/// [text] between [marker]s, its outer spaces kept outside (or markdown wouldn't see them).
String _wrap(String marker, String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return text;
  final before = text.startsWith(' ') ? ' ' : '';
  final after = text.endsWith(' ') ? ' ' : '';
  return '$before$marker$trimmed$marker$after';
}

String _absolute(String url) => Uri.https('lichess.org').resolve(url).toString();

String _escape(String text) => text.replaceAllMapped(RegExp(r'[\\`*_\[\]<>]'), (m) => '\\${m[0]}');

/// The saved blog articles, most recently saved first, with their text so that they read offline.
final savedArticlesProvider = NotifierProvider<SavedArticles, IList<BlogArticle>>(
  SavedArticles.new,
  name: 'SavedArticlesProvider',
);

class SavedArticles() extends Notifier<IList<BlogArticle>> {
  @override
  IList<BlogArticle> build() {
    final stored = LichessBinding.instance.sharedPreferences.getString(kSavedArticlesStorageKey);
    if (stored == null) return const IListConst([]);
    try {
      return (jsonDecode(stored) as List<dynamic>)
          .map((json) => BlogArticle.fromJson(json as Map<String, dynamic>))
          .toIList();
    } catch (e) {
      debugPrint('[SavedArticles] Error reading the saved articles: $e');
      return const IListConst([]);
    }
  }

  BlogArticle? find(StringId id) {
    for (final article in state) {
      if (article.post.id == id) return article;
    }
    return null;
  }

  bool isSaved(StringId id) => find(id) != null;

  /// Saves [article] (now), or puts it back where it was if it has a date (an undone removal).
  Future<void> save(BlogArticle article) {
    final saved = article.savedAt != null ? article : article.copyWith(savedAt: DateTime.now());
    final articles = state.removeWhere((a) => a.post.id == article.post.id).add(saved);
    return _save(articles.sort((a, b) => b.savedAt!.compareTo(a.savedAt!)));
  }

  Future<void> remove(StringId id) => _save(state.removeWhere((a) => a.post.id == id));

  Future<void> _save(IList<BlogArticle> articles) async {
    state = articles;
    await LichessBinding.instance.sharedPreferences.setString(
      kSavedArticlesStorageKey,
      jsonEncode(articles.map((article) => article.toJson()).toList()),
    );
  }
}
