import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/book/book_converter.dart';
import 'package:lichess_mobile/src/model/book/epub_reader.dart';

/// A small EPUB: two pages in the spine (in an order different from the files'), a game whose
/// pieces are pictures with their names as descriptions.
List<int> _epub({bool drm = false, bool pictures = false}) {
  final archive = Archive();
  void addBytes(String name, List<int> bytes) =>
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
  void add(String name, String text) => addBytes(name, utf8.encode(text));

  add('mimetype', 'application/epub+zip');
  add('META-INF/container.xml', '''
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''');
  add('OEBPS/content.opf', '''
<package xmlns="http://www.idpf.org/2007/opf" version="2.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Classic Games</dc:title><dc:creator>A. Writer</dc:creator>
  </metadata>
  <manifest>
    <item id="b" href="text/part2.xhtml" media-type="application/xhtml+xml"/>
    <item id="a" href="text/part1.xhtml" media-type="application/xhtml+xml"/>
    ${pictures ? '<item id="c" href="images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>' : ''}
  </manifest>
  <spine><itemref idref="a"/><itemref idref="b"/></spine>
</package>''');
  add('OEBPS/text/part1.xhtml', '''
<html><body>
  <h2>Game 1 · Morphy – Duke Karl, Paris 1858</h2>
  <p>1 e4 e5 2 <img src="n.png" alt="Knight"/>f3 d6</p>
</body></html>''');
  add('OEBPS/text/part2.xhtml', '''
<html><body>
  <p>3 d4 <img src="b.png" alt="B"/>g4 4 dxe5 <img src="b.png" alt="B"/>xf3</p>
  <p>A <b>famous</b> game.</p>
  ${pictures ? '<p><img src="../images/d1.png" alt="Diagram 1"/></p>' : ''}
</body></html>''');
  if (pictures) {
    addBytes('OEBPS/images/cover.jpg', [1, 2, 3]);
    addBytes('OEBPS/images/d1.png', [4, 5, 6]);
  }
  if (drm) add('META-INF/encryption.xml', '<encryption/>');
  return ZipEncoder().encode(archive);
}

void main() {
  test('the pages in reading order, the piece pictures as letters, the title and author', () {
    final book = readEpub(_epub());
    expect(book.title, 'Classic Games');
    expect(book.author, 'A. Writer');
    expect(book.blocks.map((b) => (b.text, b.heading)), [
      ('Game 1 · Morphy – Duke Karl, Paris 1858', true),
      ('1 e4 e5 2 Nf3 d6', false),
      ('3 d4 Bg4 4 dxe5 Bxf3', false),
      ('A famous game.', false),
    ]);
    // Its game, across the two pages.
    expect(findBookGames(book.blocks).single.moves, hasLength(8));
  });

  test('a protected book, or a file that is no EPUB: a clear error', () {
    expect(() => readEpub(_epub(drm: true)), throwsA(isA<EpubException>()));
    expect(() => readEpub(utf8.encode('not a zip')), throwsA(isA<EpubException>()));
  });

  test('for reading: the diagrams as pictures, the piece pictures as letters, the cover', () {
    final book = readEpubForReading(_epub(pictures: true));
    expect(book.title, 'Classic Games');
    expect(book.cover, [1, 2, 3]);
    expect(book.blocks.map((b) => (b.text, b.heading, b.image)), [
      ('Game 1 · Morphy – Duke Karl, Paris 1858', true, null),
      ('1 e4 e5 2 Nf3 d6', false, null),
      ('3 d4 Bg4 4 dxe5 Bxf3', false, null),
      ('A famous game.', false, null),
      ('', false, 'OEBPS/images/d1.png'),
    ]);
    expect(book.images['OEBPS/images/d1.png'], [4, 5, 6]);
  });
}
