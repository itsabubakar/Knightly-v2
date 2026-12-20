import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/view/board_editor/board_from_image.dart';
import 'package:lichess_mobile/src/view/book/books_screen.dart';
import 'package:lichess_mobile/src/view/more/import_pgn_screen.dart';
import 'package:logging/logging.dart';

final _logger = Logger('SharedPgn');

const _methods = MethodChannel('mobile.lichess.org/share');
const _events = EventChannel('mobile.lichess.org/share/events');

final sharedPgnServiceProvider = Provider<SharedPgnService>((ref) {
  final service = SharedPgnService(ref);
  ref.onDispose(() => service.dispose());
  return service;
});

/// Handles PGN content shared into the app from other apps or opened from a
/// `.pgn` file, routing it to the import screen.
///
/// Knightly: also a picture shared into the app (on Android), whose board is read and opened in
/// the board editor, and a PDF or EPUB book shared or opened, added to Books and opened. The
/// native side copies the file into the app's cache and delivers it as a map: its `kind` (image,
/// pdf or epub), `path` and `name`.
///
/// The native side (Android [MainActivity], iOS [AppDelegate] + Share Extension)
/// reads the shared file content and delivers it as a plain [String], either as
/// the initial value the app was cold-started with or through an event stream
/// while the app is already running.
class SharedPgnService(final Ref ref) {
  StreamSubscription<dynamic>? _subscription;

  Future<void> start() async {
    // Handle the PGN the app was cold-started with (if any) after the first
    // frame so the navigator is ready.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final pgn = await _methods.invokeMethod<String>('getInitialPgn');
        if (pgn != null) _handlePgn(pgn);
      } catch (e, st) {
        _logger.severe('Error handling initial shared PGN:', e, st);
      }
      try {
        final file = await _methods.invokeMapMethod<String, String>('getInitialFile');
        if (file != null) await _handleFile(file);
      } on MissingPluginException {
        // No shared files on this platform.
      } catch (e, st) {
        _logger.severe('Error handling initial shared file:', e, st);
      }
    });

    // PGN shared while the app is already running.
    _subscription = _events.receiveBroadcastStream().listen((event) {
      if (event is String) _handlePgn(event);
      if (event is Map) unawaited(_handleFile(event.cast<String, String>()));
    }, onError: (Object e, StackTrace st) => _logger.severe('Error in shared PGN stream:', e, st));
  }

  void _handlePgn(String pgnText) {
    final context = ref.read(currentNavigatorKeyProvider).currentContext;
    if (context == null || !context.mounted) return;
    ImportPgnScreen.handlePgnText(context, pgnText);
  }

  Future<void> _handleFile(Map<String, String> file) async {
    final path = file['path'];
    if (path == null) return;
    final bytes = await File(path).readAsBytes();
    final context = ref.read(currentNavigatorKeyProvider).currentContext;
    if (context == null || !context.mounted) return;
    switch (file['kind']) {
      case 'image':
        await openBoardFromSharedPicture(context, bytes);
      case final kind && ('pdf' || 'epub'):
        // The book's format goes by the end of its name.
        final name = file['name'] ?? 'Book';
        await openSharedBook(
          context,
          name.toLowerCase().endsWith('.$kind') ? name : '$name.$kind',
          bytes,
        );
    }
  }

  void dispose() {
    _subscription?.cancel();
  }
}
