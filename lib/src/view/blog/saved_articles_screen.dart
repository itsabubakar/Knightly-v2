import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/blog/blog_article.dart';
import 'package:lichess_mobile/src/model/blog/blog_repository.dart';
import 'package:lichess_mobile/src/utils/l10n.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/blog/blog_post_row.dart';
import 'package:lichess_mobile/src/view/blog/blog_screen.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// The saved blog articles (newest saved first, a swipe removes one), then the latest posts.
class const SavedArticlesScreen({super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute() {
    return buildScreenRoute(screen: const SavedArticlesScreen());
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(savedArticlesProvider);
    final latest = ref.watch(blogCarouselProvider).value;
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Saved articles')),
      body: ListView(
        children: [
          ListSection(
            header: Text('Saved · ${saved.length}'),
            children: [
              if (saved.isEmpty)
                const ListTile(
                  title: Text('No saved articles yet'),
                  subtitle: Text('Save a blog post with the bookmark in its reader.'),
                ),
              for (final article in saved)
                Dismissible(
                  key: ValueKey(article.post.id),
                  direction: DismissDirection.endToStart,
                  background: ColoredBox(
                    color: ColorScheme.of(context).errorContainer,
                    child: const Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: EdgeInsets.only(right: 20.0),
                        child: Icon(Icons.delete_outline),
                      ),
                    ),
                  ),
                  onDismissed: (_) {
                    final notifier = ref.read(savedArticlesProvider.notifier);
                    notifier.remove(article.post.id);
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: const Text('Removed from saved articles'),
                          action: SnackBarAction(
                            label: 'Undo',
                            onPressed: () => notifier.save(article),
                          ),
                        ),
                      );
                  },
                  child: BlogPostRow(
                    post: article.post,
                    subtitle:
                        '${article.post.author?.name ?? 'Lichess'} · '
                        '${article.readingTime.inMinutes} min read · '
                        'saved ${relativeDate(context.l10n, article.savedAt!)}',
                  ),
                ),
            ],
          ),
          if (saved.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Text(
                'Saved articles can be read offline. Swipe one to remove it.',
                style: TextStyle(fontSize: 12, color: ColorScheme.of(context).onSurfaceVariant),
              ),
            ),
          if (latest != null && latest.isNotEmpty)
            ListSection(
              header: const Text('Latest from the blog'),
              onHeaderTap: () => Navigator.of(context).push(BlogScreen.buildRoute()),
              children: [
                for (final post in latest)
                  BlogPostRow(
                    post: post,
                    subtitle:
                        '${post.author?.name ?? 'Lichess'} · '
                        '${DateFormat.MMMd().format(post.createdAt)}',
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
