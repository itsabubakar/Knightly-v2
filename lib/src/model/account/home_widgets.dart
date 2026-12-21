import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:lichess_mobile/l10n/l10n.dart';

/// Enum representing the editable widgets on the home screen.
enum HomeEditableWidget(
  /// True if the widget should always be enabled and cannot be disabled.
  final bool alwaysEnabled,
) {
  /// No longer shown (the greeting is in the app bar): kept so that stored preferences listing it
  /// as disabled can still be read.
  hello(false),
  perfCards(false),
  friends(false),
  ongoingGames(true),
  blogCarousel(false),
  quickPairing(false),
  featuredTournaments(false),
  recentGames(false),

  /// Knightly: games today, streak, level, this week's study and analysis time.
  today(false),

  /// Knightly: today's training (puzzle, game, review, study).
  dailyTraining(false),

  /// Lichess's puzzle of the day.
  dailyPuzzle(false),

  /// The bookmarked studies.
  bookmarkedStudies(false),

  /// Knightly: the books read last, to continue.
  books(false);

  /// The widgets the user orders on the phone's Home, in their default order.
  static const defaultOrder = IListConst<HomeEditableWidget>([
    today,
    dailyTraining,
    quickPairing,
    dailyPuzzle,
    ongoingGames,
    bookmarkedStudies,
    books,
    friends,
    recentGames,
    blogCarousel,
  ]);

  String label(AppLocalizations l10n) => switch (this) {
    // not shown in the UI, so no need to localize
    HomeEditableWidget.ongoingGames => 'Ongoing games',
    HomeEditableWidget.hello => l10n.mobileHello,
    // not shown in the UI, so no need to localize
    HomeEditableWidget.perfCards => 'Performance Cards',
    HomeEditableWidget.friends => 'Friends online',
    HomeEditableWidget.quickPairing => l10n.quickPairing,
    HomeEditableWidget.featuredTournaments => l10n.openTournaments,
    HomeEditableWidget.recentGames => l10n.recentGames,
    HomeEditableWidget.blogCarousel => l10n.blog,
    HomeEditableWidget.today => 'Today',
    HomeEditableWidget.dailyTraining => "Today's training",
    HomeEditableWidget.dailyPuzzle => l10n.puzzlePuzzleOfTheDay,
    HomeEditableWidget.bookmarkedStudies => 'Bookmarked studies',
    HomeEditableWidget.books => 'Books',
  };

  /// What the widget shows, under its name in the customize screen.
  String get description => switch (this) {
    HomeEditableWidget.today => 'Games, streak, level, this week',
    HomeEditableWidget.dailyTraining => 'Puzzle, game, review, study',
    HomeEditableWidget.quickPairing => 'Rapid and Classical seeks',
    HomeEditableWidget.dailyPuzzle => "Lichess's daily puzzle",
    HomeEditableWidget.ongoingGames => 'Live and correspondence',
    HomeEditableWidget.bookmarkedStudies => 'Your saved lichess studies',
    HomeEditableWidget.books => 'The books you read last',
    HomeEditableWidget.friends => 'Watch or challenge',
    HomeEditableWidget.recentGames => 'Your last finished games',
    HomeEditableWidget.blogCarousel => 'Lichess blog posts',
    HomeEditableWidget.featuredTournaments => 'Featured lichess arenas',
    HomeEditableWidget.hello || HomeEditableWidget.perfCards => '',
  };
}
