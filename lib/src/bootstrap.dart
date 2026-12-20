import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/app.dart';
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/init.dart';
import 'package:lichess_mobile/src/intl.dart';
import 'package:lichess_mobile/src/service/app_log_service.dart';
import 'package:lichess_mobile/src/service/sound_service.dart';
import 'package:lichess_mobile/src/utils/riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' show LiquidGlassWidgets;
import 'package:material_ui/material_ui.dart';

Future<void> bootstrapApp(
  LichessBindingBase Function() initializeBinding, {
  Widget app = const AppInitializationScreen(),
}) async {
  final widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  final lichessBinding = initializeBinding();

  // Show splash screen until app is ready
  // See src/app.dart for splash screen removal
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);

  await Future.wait([
    lichessBinding.preloadSharedPreferences(),
    if (defaultTargetPlatform != TargetPlatform.linux) lichessBinding.initializeFirebase(),
    // Liquid glass is only used on iOS: pre-warm its shaders there.
    if (defaultTargetPlatform == TargetPlatform.iOS) LiquidGlassWidgets.initialize(),
  ]);

  // Loads the system colors (for the "System" board theme) and sets up the display.
  if (defaultTargetPlatform == TargetPlatform.android) {
    await androidDisplayInitialization(widgetsBinding);
  }

  final locale = setupIntl(widgetsBinding);

  // The bundled fonts' and fenshot's licences, listed with the packages' ones.
  LicenseRegistry.addLicense(() async* {
    for (final (font, file) in [
      ('Source Serif 4', 'SourceSerif4-OFL.md'),
      ('JetBrains Mono', 'JetBrainsMono-OFL.txt'),
    ]) {
      yield LicenseEntryWithLineBreaks([
        font,
      ], await rootBundle.loadString('assets/fonts/licenses/$file'));
    }
    // The board scanner's model and code (lib/src/model/board_scan).
    yield LicenseEntryWithLineBreaks([
      'fenshot',
    ], await rootBundle.loadString('assets/fenshot/LICENSE'));
  });

  // Background initialization tasks (non-blocking for first frame)
  unawaited(preloadPieceImages());
  unawaited(initializeApp());
  unawaited(SoundService.initialize());
  unawaited(initializeLocalNotifications(locale));

  runApp(
    LiquidGlassWidgets.wrap(
      theme: const .ios27(),
      brightnessResolver: Theme.maybeBrightnessOf,
      child: ProviderScope(observers: [ProviderLogger()], retry: lichessProviderRetry, child: app),
    ),
  );
}
