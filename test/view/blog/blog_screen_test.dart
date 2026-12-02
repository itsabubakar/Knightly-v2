import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/blog/blog_reader_screen.dart';
import 'package:lichess_mobile/src/view/blog/blog_screen.dart';
import 'package:material_ui/material_ui.dart';

Widget? _screenOf(String url) => (blogRouteFor(Uri.parse(url)) as ScreenRoute<dynamic>?)?.screen;

void main() {
  test('lichess blog links open in the app', () {
    expect(
      _screenOf('https://lichess.org/@/Lichess/blog/some-post/Abcd1234'),
      isA<BlogReaderScreen>(),
    );
    expect(_screenOf('https://lichess.org/@/someone/blog'), isA<BlogListScreen>());
    expect(_screenOf('https://lichess.org/blog/community'), isA<BlogScreen>());
    expect(_screenOf('https://lichess.org/blog/topic/Chess_engine'), isA<BlogListScreen>());
    expect(_screenOf('https://lichess.org/blog/search?text=endgame'), isA<BlogListScreen>());
    expect(_screenOf('https://lichess.org/tournament/abc'), isNull);
  });
}
