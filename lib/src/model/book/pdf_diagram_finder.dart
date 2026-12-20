import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:lichess_mobile/src/model/board_scan/board_scan.dart';
import 'package:lichess_mobile/src/model/board_scan/board_scanner.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/model/book/pdf_diagrams.dart';
import 'package:lichess_mobile/src/model/book/pdf_text.dart';
import 'package:logging/logging.dart';
import 'package:pdfrx/pdfrx.dart';

final _logger = Logger('PdfDiagramFinder');

/// The longer side, in pixels, of a page rendered to look for diagrams on it.
const _renderSide = 1600.0;

/// A diagram narrower than this fraction of its page is no diagram (a piece of page furniture).
const _minDiagramWidth = 0.08;

/// A page with fewer characters than this has no text to read captions from: a scanned page.
const _minPageText = 20;

/// A provider for a [PdfDiagramFinder].
final pdfDiagramFinderProvider = Provider.autoDispose<PdfDiagramFinder>((Ref ref) {
  final finder = PdfDiagramFinder(ref.read(bookLibraryProvider), ref.watch(boardScannerProvider));
  ref.onDispose(() => unawaited(finder.close()));
  return finder;
}, name: 'PdfDiagramFinderProvider');

Future<GrayImage> _grayIn(Uint8List bgra, int width, int height) =>
    Isolate.run(() => bgraToGray(bgra, width, height));

/// Finds the diagrams on the pages of PDF books, reads their positions ([BoardScanner]) and their
/// captions' side to play (from the PDF's text, or read off the page with ML Kit on a scanned
/// page), and keeps them in the [BookLibrary].
class PdfDiagramFinder(final BookLibrary _library, final BoardScanner _scanner) {
  TextRecognizer? _textRecognizer;
  bool _closed = false;

  /// Searches the pages of [document], the PDF book [bookId], not yet searched: from [fromPage] to
  /// the end, then from the start. [pageTexts] are its pages' texts, when read.
  ///
  /// Stops when [stop] says so, or the finder is closed; the pages searched are kept, so a next
  /// search carries on. [onPage] is told each page searched, and how many there are to search.
  Future<void> find(
    String bookId,
    PdfDocument document, {
    required int fromPage,
    List<PdfPageChars>? pageTexts,
    required bool Function() stop,
    void Function(int done, int total)? onPage,
  }) async {
    final scanned = await _library.scannedPages(bookId);
    final count = document.pages.length;
    final order = [
      for (var i = 0; i < count; i++)
        if ((fromPage + i) % count case final page when !scanned.contains(page)) page,
    ];
    for (final (done, pageIndex) in order.indexed) {
      if (stop() || _closed) return;
      try {
        final diagrams = await _findOnPage(
          document.pages[pageIndex],
          pageIndex,
          pageTexts != null && pageIndex < pageTexts.length ? pageTexts[pageIndex] : null,
        );
        if (stop() || _closed) return;
        await _library.saveDiagrams(bookId, pageIndex, diagrams);
      } catch (e, st) {
        _logger.warning('Could not search page ${pageIndex + 1} for diagrams:', e, st);
      }
      onPage?.call(done + 1, order.length);
    }
  }

  Future<List<PdfDiagram>> _findOnPage(PdfPage page, int pageIndex, PdfPageChars? text) async {
    final scale = _renderSide / math.max(page.width, page.height);
    final rendered = await page.render(
      fullWidth: page.width * scale,
      fullHeight: page.height * scale,
      backgroundColor: 0xffffffff,
    );
    if (rendered == null) return const [];
    final width = rendered.width;
    final height = rendered.height;
    final pixels = Uint8List.fromList(rendered.pixels);
    rendered.dispose();

    final gray = await _grayIn(pixels, width, height);
    final scans = [
      for (final scan in await _scanner.scanPage(gray))
        if ((scan.box.x1 - scan.box.x0) / width >= _minDiagramWidth) scan,
    ];
    if (scans.isEmpty) return const [];

    final List<PageWord> words;
    if (text != null && text.text.trim().length >= _minPageText) {
      words = wordsOfPdfPage(text, pageWidth: page.width, pageHeight: page.height);
    } else {
      words = await _readWords(pixels, width, height);
    }

    // Reading order: top to bottom, then left to right on a row.
    final boxes =
        [
          for (final scan in scans)
            (
              scan: scan,
              box: Rect.fromLTRB(
                scan.box.x0 / width,
                scan.box.y0 / height,
                scan.box.x1 / width,
                scan.box.y1 / height,
              ),
            ),
        ]..sort((a, b) {
          final sameRow = (a.box.top - b.box.top).abs() < a.box.height / 2;
          return sameRow ? a.box.left.compareTo(b.box.left) : a.box.top.compareTo(b.box.top);
        });
    return [
      for (final (index, (:scan, :box)) in boxes.indexed)
        () {
          final (:placement, :orientation) = resolveOrientation(scan.read.placement);
          return (
            page: pageIndex,
            index: index,
            box: box,
            placement: placement,
            orientation: orientation,
            toPlay: sideToPlayNear(words, box),
            sure: scan.reliable,
            unsure: unsureSquares(scan.read.confidences, flipped: orientation == Side.black),
          );
        }(),
    ];
  }

  /// The words on a page rendered as [bgra] pixels, read with ML Kit.
  Future<List<PageWord>> _readWords(Uint8List bgra, int width, int height) async {
    try {
      final recognizer = _textRecognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
      // Black text on a white page reads the same with its red and blue swapped.
      final text = await recognizer.processImage(
        InputImage.fromBitmap(bitmap: bgra, width: width, height: height),
      );
      return [
        for (final block in text.blocks)
          for (final line in block.lines)
            for (final element in line.elements)
              (
                text: element.text,
                box: Rect.fromLTRB(
                  element.boundingBox.left / width,
                  element.boundingBox.top / height,
                  element.boundingBox.right / width,
                  element.boundingBox.bottom / height,
                ),
              ),
      ];
    } catch (e, st) {
      _logger.warning('Could not read the text of a page:', e, st);
      return const [];
    }
  }

  /// Releases the text reader. The finder cannot be used afterwards.
  Future<void> close() async {
    _closed = true;
    await _textRecognizer?.close();
    _textRecognizer = null;
  }
}
