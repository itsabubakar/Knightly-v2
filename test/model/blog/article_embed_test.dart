import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/blog/article_embed.dart';
import 'package:lichess_mobile/src/model/blog/blog_article.dart';
import 'package:lichess_mobile/src/model/common/id.dart';

const _pgn = '''
[Event "Titled Arena"]
[White "AnaB"]
[Black "BlitzBaron"]
[Result "1-0"]
[Opening "Ruy Lopez: Berlin Defense"]

1. e4 e5 2. Nf3 Nc6 { The usual. } 3. Bb5 Nf6 1-0
''';

void main() {
  group('ArticleEmbed.fromUrl', () {
    test('game and study embeds, game and chapter links', () {
      expect(
        ArticleEmbed.fromUrl(Uri.parse('https://lichess.org/embed/game/AbCd1234?theme=auto#15')),
        const EmbeddedGame(GameId('AbCd1234'), ply: 15),
      );
      expect(
        ArticleEmbed.fromUrl(Uri.parse('https://lichess.org/embed/AbCd1234')),
        const EmbeddedGame(GameId('AbCd1234')),
      );
      expect(
        ArticleEmbed.fromUrl(Uri.parse('https://lichess.org/study/embed/St4dy001/Ch4pt001#4')),
        const EmbeddedStudy(StudyId('St4dy001'), StudyChapterId('Ch4pt001'), ply: 4),
      );
      expect(
        ArticleEmbed.fromUrl(Uri.parse('https://lichess.org/AbCd1234/black#20')),
        const EmbeddedGame(GameId('AbCd1234'), ply: 20, flipped: true),
      );
      // A full id (12 characters): the game is its first 8.
      expect(
        ArticleEmbed.fromUrl(Uri.parse('https://lichess.org/AbCd1234wxyz')),
        const EmbeddedGame(GameId('AbCd1234')),
      );
    });

    test('not a board: other sites, lichess pages, 8-letter words', () {
      expect(ArticleEmbed.fromUrl(Uri.parse('https://www.youtube.com/embed/AbCd1234')), isNull);
      expect(ArticleEmbed.fromUrl(Uri.parse('https://lichess.org/training')), isNull);
      expect(ArticleEmbed.fromUrl(Uri.parse('https://lichess.org/broadcast/x')), isNull);
    });
  });

  test('markers read back as the embed', () {
    for (final embed in const [
      EmbeddedGame(GameId('AbCd1234'), ply: 7),
      EmbeddedGame(GameId('AbCd1234'), ply: 7, flipped: true),
      EmbeddedStudy(StudyId('St4dy001'), StudyChapterId('Ch4pt001')),
    ]) {
      expect(ArticleEmbed.fromMarker(embed.marker), embed);
    }
  });

  test('htmlToMarkdown: lichess iframes and lone game links become boards', () {
    final markdown = htmlToMarkdown(
      '<p>Before.</p>\n'
      '<iframe src="https://lichess.org/embed/game/AbCd1234#3"></iframe>\n'
      '<p><a href="https://lichess.org/Xy9z8765">https://lichess.org/Xy9z8765</a></p>\n'
      '<p>See <a href="https://lichess.org/Xy9z8765">this game</a> again.</p>\n'
      '<iframe src="https://www.youtube.com/embed/v1"></iframe>',
    );
    final parts = splitArticle(markdown);
    expect(parts.length, 4);
    expect((parts[0] as ArticleText).markdown, 'Before.');
    expect((parts[1] as ArticleBoard).embed, const EmbeddedGame(GameId('AbCd1234'), ply: 3));
    expect((parts[2] as ArticleBoard).embed, const EmbeddedGame(GameId('Xy9z8765')));
    // A link in a sentence stays a link; a video stays a link.
    final after = (parts[3] as ArticleText).markdown;
    expect(after, contains('[this game]'));
    expect(after, contains('Watch the video'));
  });

  test('parseEmbedPgn: players, result, event, opening, moves and comments', () {
    final game = parseEmbedPgn(_pgn);
    expect(game.white, 'AnaB');
    expect(game.black, 'BlitzBaron');
    expect(game.result, '1-0');
    expect(game.event, 'Titled Arena');
    expect(game.opening, 'Ruy Lopez: Berlin Defense');
    expect(game.moves.map((m) => m.san), ['e4', 'e5', 'Nf3', 'Nc6', 'Bb5', 'Nf6']);
    expect(game.positions.length, 7);
    expect(game.comments[3], 'The usual.');
    expect(game.comments[0], isNull);
  });
}
