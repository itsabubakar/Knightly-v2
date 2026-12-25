// Knightly: helpers of the screenshot tests: the app at a phone's size, with the app's fonts and
// dark theme, captured to build/screenshots/<name>.png (see scripts/compare_screens.py).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override, ProviderOrFamily;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/l10n/l10n.dart';
import 'package:lichess_mobile/src/model/settings/board_preferences.dart';
import 'package:lichess_mobile/src/model/settings/general_preferences.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/theme.dart';
import 'package:material_ui/material_ui.dart';

import '../mock_server_responses.dart';
import '../model/auth/fake_auth_storage.dart';
import '../model/puzzle/mock_server_responses.dart';
import '../network/fake_http_client_factory.dart';
import '../test_helpers.dart';
import '../test_provider_scope.dart';

/// A Galaxy A15's screen: 1080 × 2340 pixels at 2.625.
const kScreenshotPhone = Size(411, 891);
const kScreenshotPixelRatio = 2.625;
final kScreenshotDir = Directory('build/screenshots');

Future<void> loadScreenshotFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? r'C:\dev\flutter';
  final material = '$flutterRoot/bin/cache/artifacts/material_fonts';
  Future<ByteData> file(String path) async =>
      ByteData.sublistView(Uint8List.fromList(await File(path).readAsBytes()));
  final fonts = <String, List<Future<ByteData>>>{
    'Roboto': [
      for (final name in ['regular', 'medium', 'bold', 'italic', 'light'])
        file('$material/roboto-$name.ttf'),
    ],
    // The symbols Flutter's Roboto doesn't have (→, ✕...), which the phone's system font has.
    'Symbols': [file(r'C:\Windows\Fonts\seguisym.ttf')],
    'MaterialIcons': [file('$material/materialicons-regular.otf')],
    'SourceSerif4': [
      for (final name in ['Regular', 'It', 'Semibold', 'Bold'])
        rootBundle.load('assets/fonts/SourceSerif4-$name.ttf'),
    ],
    'JetBrainsMono': [
      for (final name in ['Regular', 'Medium', 'Bold'])
        rootBundle.load('assets/fonts/JetBrainsMono-$name.ttf'),
    ],
    'LichessIcons': [rootBundle.load('assets/fonts/LichessIcons.ttf')],
    'ChessFont': [rootBundle.load('assets/fonts/ChessSansPiratf.ttf')],
    // The board's Previous and Next.
    'packages/cupertino_icons/CupertinoIcons': [
      rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
    ],
  };
  for (final MapEntry(key: family, value: data) in fonts.entries) {
    final loader = FontLoader(family);
    for (final font in data) {
      loader.addFont(font);
    }
    await loader.load();
  }
}

const _fallback = ['Symbols'];

/// [theme] with Roboto where it names no font, as on the phone: tests draw such text in a
/// placeholder font. The buttons' text styles replace the theme's entirely.
ThemeData _withSystemFont(ThemeData theme) {
  ButtonStyle? roboto(ButtonStyle? style) => style?.copyWith(
    textStyle: WidgetStateProperty.resolveWith(
      (states) => (style.textStyle?.resolve(states) ?? const TextStyle()).copyWith(
        fontFamily: 'Roboto',
        fontFamilyFallback: _fallback,
      ),
    ),
  );
  TextStyle? named(TextStyle? style) =>
      style?.copyWith(fontFamily: style.fontFamily ?? 'Roboto', fontFamilyFallback: _fallback);
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamilyFallback: _fallback),
    // The list tiles' styles replace the text's too.
    listTileTheme: theme.listTileTheme.copyWith(
      titleTextStyle: named(theme.listTileTheme.titleTextStyle),
      subtitleTextStyle: named(theme.listTileTheme.subtitleTextStyle),
      leadingAndTrailingTextStyle: named(theme.listTileTheme.leadingAndTrailingTextStyle),
    ),
    chipTheme: theme.chipTheme.copyWith(labelStyle: named(theme.chipTheme.labelStyle)),
    snackBarTheme: theme.snackBarTheme.copyWith(
      contentTextStyle: named(theme.snackBarTheme.contentTextStyle),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(style: roboto(theme.segmentedButtonTheme.style)),
    textButtonTheme: TextButtonThemeData(style: roboto(theme.textButtonTheme.style)),
    filledButtonTheme: FilledButtonThemeData(style: roboto(theme.filledButtonTheme.style)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: roboto(theme.outlinedButtonTheme.style)),
  );
}

final _boundary = GlobalKey();

/// lichess, answering what the Train tab asks: the puzzle of the day, puzzles, the account.
final _lichess = MockClient((request) {
  return switch (request.url.path) {
    '/api/puzzle/daily' => mockResponse(mockDailyPuzzleResponse, 200),
    '/api/puzzle/batch/mix' => mockResponse(mockMixBatchResponse, 200),
    '/api/puzzle/activity' => mockResponse(mockActivityResponse, 200),
    '/api/account' => mockResponse(mockApiAccountResponse('testUser'), 200),
    '/api/games/user/testuser' => mockResponse(mockUserRecentGameResponse('testUser'), 200),
    _ => mockResponse('', 404),
  };
});

/// The app as in app.dart: its dark theme, at a phone's size, inside a boundary to capture.
///
/// [overrides] come on top of lichess's answers to the Train tab.
Future<Widget> screenshotApp(
  WidgetTester tester,
  Widget home, {
  Map<ProviderOrFamily, Override> overrides = const {},
}) => makeTestProviderScope(
  tester,
  authUser: fakeAuthUser,
  surfaceSize: kScreenshotPhone,
  overrides: {
    httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
      (ref) => FakeHttpClientFactory(() => _lichess),
    ),
    ...overrides,
  },
  child: RepaintBoundary(
    key: _boundary,
    child: Consumer(
      builder: (context, ref, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: _withSystemFont(
          makeAppTheme(
            context,
            themeMode: BackgroundThemeMode.dark,
            backgroundColor: null,
            backgroundImage: null,
            systemColors: false,
            boardTheme: ref.watch(boardPreferencesProvider).boardTheme,
          ),
        ),
        home: home,
      ),
    ),
  ),
);

/// Lets the database and the images load (real time) while the widgets are pumped.
Future<void> settleScreenshot(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

/// Captures the screen to build/screenshots/[name].png, once the database and images have loaded
/// ([settle]); without, as it is now (a state that lasts until the database answers).
Future<void> shoot(WidgetTester tester, String name, {bool settle = true}) async {
  if (settle) await settleScreenshot(tester);
  await tester.runAsync(() async {
    final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: kScreenshotPixelRatio);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    kScreenshotDir.createSync(recursive: true);
    File('${kScreenshotDir.path}/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}
