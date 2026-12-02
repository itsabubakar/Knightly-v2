import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/blog/article_embed.dart';
import 'package:lichess_mobile/src/model/blog/blog.dart';
import 'package:lichess_mobile/src/model/blog/blog_article.dart';
import 'package:lichess_mobile/src/model/blog/blog_browse.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/service/app_links_service.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/utils/share.dart';
import 'package:lichess_mobile/src/view/blog/article_board_card.dart';
import 'package:lichess_mobile/src/view/blog/blog_screen.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// A lichess blog post, read in the app: the title in the serif, the text in Knightly's type (with
/// the post's images, the first one its cover), and a bookmark to save it (with its text, so that
/// it reads offline).
class const BlogReaderScreen(final BlogPost post, {super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute(BlogPost post) {
    return buildScreenRoute(screen: BlogReaderScreen(post));
  }

  Uri get _webUrl => lichessUri(post.url.path);

  void _toggleSaved(BuildContext context, WidgetRef ref, BlogArticle article) {
    final saved = ref.read(savedArticlesProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    if (saved.isSaved(post.id)) {
      final removed = saved.find(post.id)!;
      saved.remove(post.id);
      messenger.showSnackBar(
        SnackBar(
          content: const Text('Removed from saved articles'),
          action: SnackBarAction(label: 'Undo', onPressed: () => saved.save(removed)),
        ),
      );
    } else {
      saved.save(article);
      messenger.showSnackBar(
        SnackBar(
          content: const Text('Saved · in Profile → Saved articles'),
          action: SnackBarAction(label: 'Undo', onPressed: () => saved.remove(post.id)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final article = ref.watch(blogArticleProvider(post));
    final isSaved = ref.watch(
      savedArticlesProvider.select((articles) => articles.any((a) => a.post.id == post.id)),
    );
    final scheme = ColorScheme.of(context);
    final value = article.value;
    return PlatformScaffold(
      appBar: PlatformAppBar(
        actions: [
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.share_outlined),
            onPressed: () => launchShareDialog(context, ShareParams(uri: _webUrl)),
          ),
          IconButton(
            tooltip: 'Open on lichess.org',
            icon: const Icon(Icons.open_in_browser_outlined),
            onPressed: () => launchUrl(_webUrl),
          ),
          IconButton(
            key: const ValueKey('blog-save'),
            tooltip: isSaved ? 'Remove from saved articles' : 'Save',
            icon: Icon(isSaved ? Icons.bookmark : Icons.bookmark_border),
            onPressed: value != null ? () => _toggleSaved(context, ref, value) : null,
          ),
        ],
      ),
      body: switch (article) {
        AsyncData(:final value) => ListView(
          padding: const EdgeInsets.fromLTRB(20.0, 4.0, 20.0, 32.0),
          children: [
            Text(
              [
                '${value.post.author?.name ?? 'Lichess'} blog',
                if (value.post.createdAt != kNoBlogDate)
                  DateFormat.yMMMMd().format(value.post.createdAt),
              ].join(' · ').toUpperCase(),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6.0),
            Text(
              value.post.title,
              style: const TextStyle(
                fontFamily: Mono.serif,
                fontSize: 28,
                height: 1.12,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 6.0),
            Text(
              '${value.readingTime.inMinutes} min read',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 14.0),
            // The text, with lichess's embedded games and studies as boards between its parts.
            for (final part in splitArticle(value.markdown))
              switch (part) {
                ArticleBoard(:final embed) => ArticleBoardCard(embed),
                ArticleText() => MarkdownBody(
                  data: part.markdown,
                  styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
                    p: const TextStyle(fontSize: 15, height: 1.55),
                    pPadding: const EdgeInsets.only(bottom: 4.0),
                    h2: const TextStyle(fontFamily: Mono.serif, fontSize: 21, height: 1.2),
                    h2Padding: const EdgeInsets.only(top: 12.0),
                    h3: const TextStyle(fontFamily: Mono.serif, fontSize: 17.5, height: 1.25),
                    h3Padding: const EdgeInsets.only(top: 8.0),
                    listBullet: const TextStyle(fontSize: 15, height: 1.55),
                    blockSpacing: 12.0,
                    a: TextStyle(color: scheme.primary, decoration: TextDecoration.underline),
                    blockquoteDecoration: BoxDecoration(
                      border: Border(left: BorderSide(color: scheme.outlineVariant, width: 3)),
                    ),
                    blockquotePadding: const EdgeInsets.only(left: 12.0),
                  ),
                  onTapLink: (text, href, title) {
                    if (href == null) return;
                    final uri = Uri.parse(href);
                    // Lichess pages open in the app when it has them (blogs in the blog screens), the
                    // others in the browser.
                    if (uri.host != 'lichess.org') {
                      launchUrl(uri);
                    } else if (blogRouteFor(uri) case final route?) {
                      Navigator.of(context).push(route);
                    } else {
                      ref.read(appLinksServiceProvider).handleAppLink(context, uri);
                    }
                  },
                ),
              },
            if (value.post.url.pathSegments case ['@', final username, ...])
              Padding(
                padding: const EdgeInsets.only(top: 16.0),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).push(
                      BlogListScreen.buildRoute(
                        UserBlogSource(username),
                        title: '${value.post.author?.name ?? username} blog',
                      ),
                    ),
                    child: Text('More from ${value.post.author?.name ?? username}'),
                  ),
                ),
              ),
          ],
        ),
        AsyncError() => Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 12.0,
              children: [
                if (post.title.isNotEmpty)
                  Text(
                    post.title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFamily: Mono.serif, fontSize: 20),
                  ),
                const Text(
                  'This article can only be read on lichess.org.',
                  textAlign: TextAlign.center,
                ),
                FilledButton(
                  onPressed: () => launchUrl(_webUrl),
                  child: const Text('Open on lichess.org'),
                ),
              ],
            ),
          ),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}
