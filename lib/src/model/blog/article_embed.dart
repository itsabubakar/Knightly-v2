import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/speed.dart';
import 'package:lichess_mobile/src/model/common/time_increment.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:logging/logging.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _logger = Logger('ArticleEmbed');

/// A lichess game or study chapter shown as a board in a blog post (lichess embeds them as
/// iframes): written in the article's markdown as a marker on a line of its own.
@immutable
sealed class const ArticleEmbed() {
  /// The ply the post points to (`#15`), if any.
  int? get ply;

  /// The marker in the article's markdown.
  String get marker;

  /// The PGN of the game or chapter on lichess.
  Uri get pgnUri;

  /// The embed of a lichess [url]: a game or study embed (`/embed/game/{id}`, `/embed/{id}`,
  /// `/study/embed/{study}/{chapter}`), or a link to a game or a study chapter; null otherwise.
  static ArticleEmbed? fromUrl(Uri url) {
    if (url.host != 'lichess.org' && url.host != 'www.lichess.org') return null;
    final ply = int.tryParse(url.fragment);
    final segments = url.pathSegments.where((s) => s.isNotEmpty).toList();
    bool isGameId(String s) => RegExp(r'^[a-zA-Z0-9]{8}$').hasMatch(s);
    bool isStudyId(String s) => RegExp(r'^[a-zA-Z0-9]{8}$').hasMatch(s);
    bool isRandom(String s) => RegExp('[0-9A-Z]').hasMatch(s);
    return switch (segments) {
      ['embed', 'game', final id] ||
      ['embed', final id] when isGameId(id) => EmbeddedGame(GameId(id), ply: ply),
      ['study', 'embed', final study, final chapter] || ['study', final study, final chapter]
          when isStudyId(study) && isStudyId(chapter) =>
        EmbeddedStudy(StudyId(study), StudyChapterId(chapter), ply: ply),
      // A game link: /{id}, /{id}/white, /{id}/black (a full id has 12 characters: the first 8).
      // An id has a digit or a capital: an 8-letter word is a lichess page (/training).
      [final id] when isGameId(id) && isRandom(id) => EmbeddedGame(GameId(id), ply: ply),
      [final id, final side && ('white' || 'black')] when isGameId(id) && isRandom(id) =>
        EmbeddedGame(GameId(id), ply: ply, flipped: side == 'black'),
      [final id] when id.length == 12 && isGameId(id.substring(0, 8)) && isRandom(id) =>
        EmbeddedGame(GameId(id.substring(0, 8)), ply: ply),
      _ => null,
    };
  }

  /// The embed of a [marker] line, if it is one.
  static ArticleEmbed? fromMarker(String line) {
    final match = _kMarker.firstMatch(line.trim());
    if (match == null) return null;
    final ply = match[4] != null ? int.tryParse(match[4]!) : null;
    return switch (match[1]) {
      'game' => EmbeddedGame(GameId(match[2]!), ply: ply, flipped: match[5] != null),
      'study' when match[3] != null => EmbeddedStudy(
        StudyId(match[2]!),
        StudyChapterId(match[3]!),
        ply: ply,
      ),
      _ => null,
    };
  }
}

/// `[[lichess:game:abcdefgh#15]]`, `[[lichess:game:abcdefgh#15@black]]` (seen from black),
/// `[[lichess:study:abcdefgh/ijklmnop]]`.
final _kMarker = RegExp(
  r'^\[\[lichess:(game|study):([a-zA-Z0-9]{8})(?:/([a-zA-Z0-9]{8}))?(?:#(\d+))?(@black)?\]\]$',
);

class const EmbeddedGame(
  final GameId id, {
  @override final int? ply,

  /// Whether the board is seen from black (a link to the game as black).
  final bool flipped = false,
}) extends ArticleEmbed {
  @override
  String get marker =>
      '[[lichess:game:$id${ply != null ? '#$ply' : ''}${flipped ? '@black' : ''}]]';

  @override
  Uri get pgnUri => lichessUri('/game/export/$id', {'clocks': 'false', 'evals': 'false'});

  @override
  bool operator ==(Object other) =>
      other is EmbeddedGame && other.id == id && other.ply == ply && other.flipped == flipped;

  @override
  int get hashCode => Object.hash(id, ply, flipped);
}

class const EmbeddedStudy(
  final StudyId study,
  final StudyChapterId chapter, {
  @override final int? ply,
}) extends ArticleEmbed {
  @override
  String get marker => '[[lichess:study:$study/$chapter${ply != null ? '#$ply' : ''}]]';

  @override
  Uri get pgnUri => lichessUri('/api/study/$study/$chapter.pgn', {'clocks': 'false'});

  @override
  bool operator ==(Object other) =>
      other is EmbeddedStudy &&
      other.study == study &&
      other.chapter == chapter &&
      other.ply == ply;

  @override
  int get hashCode => Object.hash(study, chapter, ply);
}

/// A part of an article: text (markdown) or an embedded game.
sealed class const ArticlePart();

class const ArticleText(final String markdown) extends ArticlePart;

class const ArticleBoard(final ArticleEmbed embed) extends ArticlePart;

/// [markdown] cut at its embed markers: the text between them, and the boards.
IList<ArticlePart> splitArticle(String markdown) {
  final parts = <ArticlePart>[];
  final text = <String>[];
  void flush() {
    final joined = text.join('\n').trim();
    if (joined.isNotEmpty) parts.add(ArticleText(joined));
    text.clear();
  }

  for (final line in markdown.split('\n')) {
    if (ArticleEmbed.fromMarker(line) case final embed?) {
      flush();
      parts.add(ArticleBoard(embed));
    } else {
      text.add(line);
    }
  }
  flush();
  return parts.lock;
}

/// The game or chapter of an embed, ready to step through.
typedef EmbedGame = ({
  String white,
  String black,
  String result,

  /// The event, or the chapter's name.
  String? event,

  /// The time control's name (Blitz, Rapid...), for a game.
  String? speed,
  String? opening,

  /// The positions from the start, after each move.
  IList<Position> positions,

  /// The moves (SAN), and the comment after each, if any.
  IList<SanMove> moves,
  IList<String?> comments,
});

/// The game of [pgn]: its players, result, event and opening, its positions and moves.
EmbedGame parseEmbedPgn(String pgn) {
  final game = PgnGame.parsePgn(pgn);
  final headers = game.headers;
  Position position = PgnGame.startingPosition(headers);
  final positions = <Position>[position];
  final moves = <SanMove>[];
  final comments = <String?>[];
  for (final node in game.moves.mainline()) {
    final move = position.parseSan(node.san);
    if (move == null) break;
    position = position.playUnchecked(move);
    positions.add(position);
    moves.add(SanMove(node.san, move));
    final comment = node.comments?.join(' ').trim();
    comments.add(comment != null && comment.isNotEmpty ? comment : null);
  }
  String? header(String key) {
    final value = headers[key];
    return value == null || value.isEmpty || value == '?' ? null : value;
  }

  return (
    white: header('White') ?? 'White',
    black: header('Black') ?? 'Black',
    result: header('Result') ?? '*',
    event: header('ChapterName') ?? header('Event'),
    speed: switch (header('TimeControl')?.split('+')) {
      [final base, final increment] when int.tryParse(base) != null =>
        switch (Speed.fromTimeIncrement(
          TimeIncrement(int.parse(base), int.tryParse(increment) ?? 0),
        )) {
          final speed => speed.name[0].toUpperCase() + speed.name.substring(1),
        },
      _ => null,
    },
    opening: header('Opening'),
    positions: positions.lock,
    moves: moves.lock,
    comments: comments.lock,
  );
}

const _kCacheKey = 'article_embed:';

/// The game or chapter of an embed: fetched once, then kept on the phone so that a saved article
/// plays offline too.
final articleEmbedProvider = FutureProvider.autoDispose.family<EmbedGame, ArticleEmbed>((
  ref,
  embed,
) async {
  final db = await ref.read(knightlyDatabaseProvider.future);
  final key = '$_kCacheKey${embed.pgnUri.path}';
  final cached = await db.query('kv', where: 'key = ?', whereArgs: [key]);
  if (cached.isNotEmpty) {
    try {
      return parseEmbedPgn(cached.first['value']! as String);
    } catch (e) {
      _logger.warning('Could not read the kept PGN of ${embed.pgnUri.path}', e);
    }
  }
  final pgn = await ref
      .read(lichessClientProvider)
      .read(embed.pgnUri, headers: {'Accept': 'application/x-chess-pgn'});
  final game = parseEmbedPgn(pgn);
  await db.insert('kv', {'key': key, 'value': pgn}, conflictAlgorithm: ConflictAlgorithm.replace);
  return game;
}, name: 'ArticleEmbedProvider');
