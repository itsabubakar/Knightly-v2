import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lichess_mobile/src/model/board_editor/board_vision.dart';
import 'package:lichess_mobile/src/model/board_scan/board_scan.dart'
    show placementToFen, resolveOrientation;
import 'package:lichess_mobile/src/model/board_scan/board_scanner.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/view/board_editor/board_editor_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_action_sheet.dart';
import 'package:lichess_mobile/src/widgets/platform_alert_dialog.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

final _logger = Logger('BoardFromImage');

/// The largest side of the picture handed to the board reader: twice what the model reads, to
/// leave the final scaling to the engine's better filter, without decoding a full camera picture.
const _maxPictureSide = 1288.0;

/// Sets up the board from a photo of a chessboard, taken with the camera or picked from the photo
/// library, as chosen in an action sheet.
///
/// The caller keeps the [reader] alive while it is used, by watching [boardReaderProvider].
Future<void> showBoardFromImageSheet(
  BuildContext context,
  BoardReader reader, {
  required void Function(String) onPlacementRead,
}) {
  return showAdaptiveActionSheet<void>(
    context: context,
    actions: [
      BottomSheetAction(
        makeLabel: (context) => const Text('Take a photo'),
        onPressed: () => _readFrom(context, reader, ImageSource.camera, onPlacementRead),
      ),
      BottomSheetAction(
        makeLabel: (context) => const Text('Choose a photo or screenshot'),
        onPressed: () => _readFrom(context, reader, ImageSource.gallery, onPlacementRead),
      ),
    ],
  );
}

/// Reads the board in a picture shared into the app (a screenshot, a book page), then opens the
/// board editor on it, to check it and go on to analyse or play it.
Future<void> openBoardFromSharedPicture(BuildContext context, Uint8List imageBytes) async {
  final container = ProviderScope.containerOf(context, listen: false);
  // Keeps the photo model's reader (the fallback) while the picture is read.
  final reader = container.listen(boardReaderProvider, (_, _) {});
  try {
    final placement = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BoardFromImageDialog(imageBytes, reader.read(), flatFirst: true),
    );
    if (placement == null || !context.mounted) return;
    await Navigator.of(context).pushHidingTabBar(
      BoardEditorScreen.buildRoute((
        initialVariant: Variant.standard,
        initialFen: placementToFen(placement, 'w'),
        initialOrientation: null,
      )),
    );
  } finally {
    reader.close();
  }
}

Future<void> _readFrom(
  BuildContext context,
  BoardReader reader,
  ImageSource source,
  void Function(String) onPlacementRead,
) async {
  final XFile? picture;
  try {
    picture = await ImagePicker().pickImage(
      source: source,
      maxWidth: _maxPictureSide,
      maxHeight: _maxPictureSide,
      requestFullMetadata: false,
    );
  } catch (e, st) {
    _logger.warning('Could not get a picture:', e, st);
    return;
  }
  if (picture == null) return;
  final bytes = await picture.readAsBytes();
  if (!context.mounted) return;

  final placement = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    // A picture from the library is often a screenshot or a book page: fenshot's reader, made for
    // those, tries first.
    builder: (_) => _BoardFromImageDialog(bytes, reader, flatFirst: source == ImageSource.gallery),
  );
  if (placement != null) onPlacementRead(placement);
}

enum _Step() {
  checkingModel,
  confirmDownload,
  downloading,
  reading,
  failed,
}

/// Reads the board pictured in an image, downloading the model first if needed.
///
/// With [flatFirst], the board is first looked for as on a screenshot or a printed page, with the
/// [BoardScanner] shipped with the app; the photo model is the fallback.
///
/// Pops with the piece placement read, or with null if cancelled.
class const _BoardFromImageDialog(
  final Uint8List imageBytes,
  final BoardReader reader, {
  final bool flatFirst = false,
}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<_BoardFromImageDialog> createState() => _BoardFromImageDialogState();
}

class _BoardFromImageDialogState() extends ConsumerState<_BoardFromImageDialog> {
  _Step _step = .checkingModel;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.flatFirst) {
      _scanFlat();
    } else {
      _checkModel();
    }
  }

  /// Looks for a flat board (a screenshot, a book diagram), falling back to the photo model.
  Future<void> _scanFlat() async {
    setState(() => _step = .reading);
    try {
      final found = await ref.read(boardScannerProvider).scanImage(widget.imageBytes);
      if (!mounted) return;
      if (found != null && found.scan.plausible) {
        Navigator.of(context).pop(resolveOrientation(found.scan.read.placement).placement);
        return;
      }
    } catch (e, st) {
      _logger.warning('Could not scan the picture for a board:', e, st);
      if (!mounted) return;
    }
    _checkModel();
  }

  Future<void> _checkModel() async {
    final ready = await ref.read(boardVisionServiceProvider).isModelReady();
    if (!mounted) return;
    if (ready) {
      _read();
    } else {
      setState(() => _step = .confirmDownload);
    }
  }

  Future<void> _download() async {
    setState(() => _step = .downloading);
    final ready = await ref.read(boardVisionServiceProvider).downloadModel();
    if (!mounted) return;
    if (ready) {
      _read();
    } else {
      setState(() {
        _step = .failed;
        _error = 'Could not download the board recognition model.';
      });
    }
  }

  Future<void> _read() async {
    setState(() => _step = .reading);
    try {
      final placement = await widget.reader.readPlacement(widget.imageBytes);
      if (mounted) Navigator.of(context).pop(placement);
    } catch (e, st) {
      _logger.warning('Could not read the board:', e, st);
      if (!mounted) return;
      setState(() {
        _step = .failed;
        _error = 'Could not read the board from this picture.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(boardVisionServiceProvider);
    // Keeps the scanner's model while the dialog is open.
    ref.watch(boardScannerProvider);

    return PlatformAlertDialog(
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(widget.imageBytes, height: 160, fit: BoxFit.contain),
          ),
          const SizedBox(height: 16),
          switch (_step) {
            .checkingModel || .reading => const Column(
              children: [
                CircularProgressIndicator.adaptive(),
                SizedBox(height: 12),
                Text('Reading the board…'),
              ],
            ),
            .confirmDownload => const Text(
              'Reading a board from a picture needs a $boardVisionModelSizeMB download, once. '
              'Continue?',
            ),
            .downloading => ValueListenableBuilder<double>(
              valueListenable: service.downloadProgress,
              builder: (context, progress, _) => Column(
                children: [
                  LinearProgressIndicator(value: progress),
                  const SizedBox(height: 12),
                  Text('Downloading… ${(progress * 100).round()}%'),
                ],
              ),
            ),
            .failed => Text(_error ?? ''),
          },
        ],
      ),
      actions: [
        if (_step == .confirmDownload)
          PlatformDialogAction(onPressed: _download, child: const Text('Download')),
        if (_step == .confirmDownload || _step == .failed)
          PlatformDialogAction(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_step == .failed ? context.l10n.close : context.l10n.cancel),
          ),
      ],
    );
  }
}
