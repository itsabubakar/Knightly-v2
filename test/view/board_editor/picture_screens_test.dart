import 'dart:typed_data';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/view/board_editor/picture_screens.dart';

import '../../model/auth/fake_auth_storage.dart';
import '../../test_provider_scope.dart';

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data!;

void main() {
  // Ra8 mates, but the reader wasn't sure of a1 (read as a knight) and h8.
  final read = (
    placement: '6k1/5ppp/8/8/8/8/5PPP/N5K1',
    bottom: Side.white,
    unsure: {'a1': 0.62, 'h8': 0.66}.lock,
    byPhotoReader: false,
  );

  testWidgets('the squares to check, fixed one by one, then what next', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: PictureScreen(picture: Uint8List(0), read: read),
      authUser: fakeAuthUser,
    );
    await tester.pumpWidget(app);
    await tester.pump();
    expect(_text(tester, 'picture-title'), 'Is this the position?');
    expect(_text(tester, 'picture-status'), '2 squares to check: a1 and h8, circled');
    expect(_text(tester, 'picture-seen-from'), "Seen from White's side · castling: none");

    await tester.tap(find.byKey(const ValueKey('picture-fix')));
    await tester.pump();
    expect(_text(tester, 'picture-title'), "What's on a1?");
    expect(_text(tester, 'picture-status'), 'Read as a white knight · 62 % sure');

    // A white rook on a1: h8 is next.
    await tester.tap(find.byKey(const ValueKey('picture-piece-R')));
    await tester.pump();
    expect(_text(tester, 'picture-title'), "What's on h8?");
    // Empty, as read.
    await tester.tap(find.byKey(const ValueKey('picture-piece-empty')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('picture-fix-done')));
    await tester.pump();
    expect(_text(tester, 'picture-status'), 'Read with confidence');

    await tester.ensureVisible(find.byKey(const ValueKey('picture-right')));
    await tester.tap(find.byKey(const ValueKey('picture-right')));
    await tester.pumpAndSettle();
    expect(find.text('White to play'), findsOneWidget);
    expect(find.byKey(const ValueKey('picture-make-puzzle')), findsOneWidget);
    expect(find.byKey(const ValueKey('picture-analyse')), findsOneWidget);
    expect(find.byKey(const ValueKey('picture-play')), findsOneWidget);
    expect(find.byKey(const ValueKey('picture-copy-fen')), findsOneWidget);
    expect(find.text('6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1'), findsOneWidget);
  });

  testWidgets('turned round by hand, and Black to play', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: PictureScreen(picture: Uint8List(0), read: read),
      authUser: fakeAuthUser,
    );
    await tester.pumpWidget(app);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('picture-flip')));
    await tester.pump();
    expect(_text(tester, 'picture-status'), '2 squares to check: h8 and a1, circled');
    expect(_text(tester, 'picture-seen-from'), startsWith("Seen from Black's side"));
  });

  testWidgets('not a legal position: says so', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: PictureScreen(
        picture: Uint8List(0),
        read: (
          placement: '8/8/8/8/8/8/8/R5K1',
          bottom: Side.white,
          unsure: const IMapConst<String, double>({}),
          byPhotoReader: false,
        ),
      ),
      authUser: fakeAuthUser,
    );
    await tester.pumpWidget(app);
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('picture-right')));
    await tester.tap(find.byKey(const ValueKey('picture-right')));
    await tester.pump();
    expect(find.textContaining("This isn't a legal position"), findsOneWidget);
  });
}
