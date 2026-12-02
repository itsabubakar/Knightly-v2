import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/blog/blog.dart';
import 'package:lichess_mobile/src/model/blog/blog_browse.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/blog/blog_post_row.dart';
import 'package:lichess_mobile/src/view/blog/blog_reader_screen.dart';
import 'package:lichess_mobile/src/view/blog/saved_articles_screen.dart';
import 'package:lichess_mobile/src/widgets/haptic_refresh_indicator.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/platform_search_bar.dart';
import 'package:lichess_mobile/src/widgets/platform_tab_bar.dart';
import 'package:material_ui/material_ui.dart';

/// The screen of a lichess blog link, if it's one: a post, a player's blog, the community's, a
/// topic or a search. Null otherwise.
Route<dynamic>? blogRouteFor(Uri uri) {
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  switch (segments) {
    case ['@', final username, 'blog', final slug, final id]:
      return BlogReaderScreen.buildRoute(
        BlogPost(
          id: StringId(id),
          title: '',
          slug: slug,
          createdAt: kNoBlogDate,
          url: Uri(path: '/@/$username/blog/$slug/$id'),
        ),
      );
    case ['@', final username, 'blog']:
      return BlogListScreen.buildRoute(UserBlogSource(username), title: '$username blog');
    case ['blog'] || ['blog', 'community']:
      return BlogScreen.buildRoute();
    case ['blog', 'topic', final topic]:
      final name = topic.replaceAll('_', ' ');
      return BlogListScreen.buildRoute(TopicBlogSource(name), title: name);
    case ['blog', 'search'] when uri.queryParameters['text'] != null:
      final text = uri.queryParameters['text']!;
      return BlogListScreen.buildRoute(SearchBlogSource(text), title: text);
    case _:
      return null;
  }
}

/// The lichess blog in the app: lichess's own posts, the community's and the topics, with a search.
class const BlogScreen({super.key}) extends StatefulWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const BlogScreen());

  @override
  State<BlogScreen> createState() => _BlogScreenState();
}

class _BlogScreenState() extends State<BlogScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController = TabController(length: 3, vsync: this);

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: const Text('Blog'),
        actions: [
          SearchHeroButton(
            heroTag: BlogSearchScreen.heroTag,
            onPressed: () => Navigator.of(context).push(BlogSearchScreen.buildRoute()),
          ),
          IconButton(
            tooltip: 'Saved articles',
            icon: const Icon(Icons.bookmarks_outlined),
            onPressed: () => Navigator.of(context).push(SavedArticlesScreen.buildRoute()),
          ),
        ],
        bottom: PlatformTabBar(
          controller: _tabController,
          tabs: const ['Lichess', 'Community', 'Topics'],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          const BlogPostList(UserBlogSource('Lichess')),
          const BlogPostList(CommunityBlogSource(), showAuthor: true),
          ListView(
            children: [
              for (final topic in kBlogTopics)
                ListTile(
                  title: Text(topic),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      Navigator.of(context)
                          .push(BlogListScreen.buildRoute(TopicBlogSource(topic), title: topic)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A list of blog posts on a screen of its own: a player's blog, a topic.
class const BlogListScreen(final BlogSource source, {required final String title, super.key})
    extends StatelessWidget {
  static Route<dynamic> buildRoute(BlogSource source, {required String title}) =>
      buildScreenRoute(screen: BlogListScreen(source, title: title));

  @override
  Widget build(BuildContext context) {
    return PlatformScaffold(
      appBar: PlatformAppBar(title: Text(title)),
      body: BlogPostList(source, showAuthor: source is! UserBlogSource),
    );
  }
}

/// Searches the lichess blogs.
class const BlogSearchScreen({super.key}) extends StatefulWidget {
  static const heroTag = 'blog-search';

  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const BlogSearchScreen());

  @override
  State<BlogSearchScreen> createState() => _BlogSearchScreenState();
}

class _BlogSearchScreenState() extends State<BlogSearchScreen> {
  String? _text;

  @override
  Widget build(BuildContext context) {
    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: SearchFieldHero(
          tag: BlogSearchScreen.heroTag,
          child: PlatformSearchBar(
            hintText: 'Search the blogs',
            autoFocus: true,
            inAppBar: true,
            onSubmitted: (value) {
              final text = value.trim();
              setState(() => _text = text.isEmpty ? null : text);
            },
          ),
        ),
        // The search field fills the bar.
        centerTitle: false,
      ),
      body: _text == null
          ? const SizedBox.shrink()
          : BlogPostList(SearchBlogSource(_text!), key: ValueKey(_text), showAuthor: true),
    );
  }
}

/// The posts of [source], newest first, the next page loading at the end of the list. Pull to
/// refresh.
class const BlogPostList(final BlogSource source, {final bool showAuthor = false, super.key})
    extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final posts = ref.watch(blogPostsProvider(source));
    return switch (posts) {
      AsyncData(:final value) when value.cards.isEmpty => const Center(child: Text('No posts')),
      AsyncData(:final value) => HapticRefreshIndicator(
        onRefresh: () => ref.refresh(blogPostsProvider(source).future),
        child: ListView.builder(
          itemCount: value.cards.length + (value.hasMore ? 1 : 0),
          itemBuilder: (context, index) {
            if (index == value.cards.length) {
              // The end of the list: the next page.
              ref.read(blogPostsProvider(source).notifier).loadMore();
              return const Padding(
                padding: EdgeInsets.all(16.0),
                child: Center(child: CircularProgressIndicator.adaptive()),
              );
            }
            final (:post, :intro) = value.cards[index];
            return BlogPostRow(
              post: post,
              subtitle: [
                if (showAuthor && post.author != null) post.author!.name,
                if (post.createdAt != kNoBlogDate) DateFormat.yMMMd().format(post.createdAt),
                ?intro,
              ].join(' · '),
            );
          },
        ),
      ),
      AsyncError() => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Could not load the posts.'),
            TextButton(
              onPressed: () => ref.invalidate(blogPostsProvider(source)),
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
      _ => const Center(child: CircularProgressIndicator.adaptive()),
    };
  }
}
