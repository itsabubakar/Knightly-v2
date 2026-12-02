import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/blog/blog.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/utils/http_network_image.dart';
import 'package:lichess_mobile/src/view/blog/blog_reader_screen.dart';
import 'package:lichess_mobile/src/view/home/blog_carousel.dart' show kDefaultBlogImage;
import 'package:material_ui/material_ui.dart';

/// A blog post as a row: its image, its title and a line under it. Opens it in the reader.
class const BlogPostRow({required final BlogPost post, required final String subtitle, super.key})
    extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      leading: ClipRRect(
        borderRadius: const BorderRadius.all(Radius.circular(3.0)),
        child: SizedBox(
          width: 64,
          height: 48,
          child: Image(
            fit: BoxFit.cover,
            image: post.imageUrl != null
                ? HttpNetworkImage(post.imageUrl.toString(), ref.read(imageClientProvider))
                : kDefaultBlogImage,
            errorBuilder: (_, _, _) => const Image(image: kDefaultBlogImage, fit: BoxFit.cover),
          ),
        ),
      ),
      title: Text(
        post.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: () => Navigator.of(context).push(BlogReaderScreen.buildRoute(post)),
    );
  }
}
