# Knightly Roadmap

Knightly is a personal fork of the Lichess Mobile app, tweaked to support my own chess learning.
Android only. Reorganised 2026-11-28 around the redesign.

Status: `[ ]` planned · `[~]` built, testing on the phone · `[x]` done. Releases: `.\release.ps1
patch` for Dart-only changes, a version bump and `.\release.ps1 major` for the rest (see
[Releasing](#releasing)).

## Overview

| Area | Status |
|---|---|
| Redesign: **Minimal Mono**, light and dark | spec done, building next |
| Progress: 100 levels, monthly reports, achievement tracks | levels built; reports designed |
| Daily training on Home | built, testing |
| Live play through the Board API | built, testing |
| Analysis, comments, study time | built, testing |
| Openings trainer, mistake puzzles | set aside |
| XP, achievements, streak, game review, backups | done |

## 1.5.0 (built, to release)

A full release (native files changed): `.
elease.ps1 major -Notes "..."`.

- [~] The tag snackbar closes after 2 seconds
- [~] Progress: the section rule above Game insights
- [~] No more lessons learned: tags and move notes are the review; a game is reviewed once gone
  through to its last move (+20 XP once, the "Review 10 games" achievement, Today's review)
- [~] Game screen: the action card's space is always kept, so the board never moves when a move to
  confirm, an offer or the result appears
- [~] Correspondence "Next game" goes to a game where it really is the user's turn (the games list
  learns the turn from the game screen)
- [~] Tapping the weekly review reminder opens the review, also when it opens the app
- [~] Train: Study continues the study last opened; All studies opens the list
- [~] Insights: "Go through the cases" makes every tagged move a puzzle (one clear best move: only
  it is right; several good moves: any nearly as good counts)
- [~] Train tab as in the spec: Puzzles headline with the rating, Start puzzles, theme chips, Modes
  with best scores, Learn with the analysis board
- [~] Weekly review reworked: six steps (Look back with the plan tracked, Review games with
  reasons, Tag the rest, Redo, What came back, Next week: focus, rule with suggestions, plan), the
  plan in Today, the rule when a game starts, the midweek check-in, past reviews on Progress
- [~] A book into a study: a DRM-free EPUB read on the phone, its games replayed (titles, headers,
  comments, side-lines), checked and fixed, then uploaded as a study (private by default; asks
  for `study:write`, so a new sign in)
- [~] Studies: All, Mine and Bookmarked tabs (Mine from lichess's public API, private studies
  included); a study made from a book is bookmarked too
- [~] The new notification icon in the status bar (old PNGs removed)
- [~] No Material Symbols font: its icons moved to Material Icons (faster builds, smaller app)

## Now: the redesign (Minimal Mono)

The look: one cobalt accent, hairlines instead of cards, serif numbers, a calm game screen, light
and dark (and System). Spec: `design/knightly-minimal-mono.html` (every screen in both themes, the
design system, implementation notes). Every lichess feature stays, restyled. The exploration of
four directions is kept in `design/knightly-design-directions.html`.

Build order, one phase at a time (each a patch unless it needs native code or a bundled asset):

1. [x] R1 Foundation: the Minimal Mono colour tokens as the light and dark ColorScheme (replacing
   the orange Flare palette), serif for headlines and numbers, mono for clocks, 4 dp ink / outlined / cobalt-text buttons,
   hairline dividers, zero elevation, navigation bar, switches, chips, dialogs, sheets, snackbars
   - [x] Colours, serif headlines, components (2026-11-28: `styles/knightly_theme.dart`, `Mono`)
   - [x] The "Stone" board (the default for new installs; dark mode through "dim the board"),
     the cobalt dot under the selected tab
   - [ ] Screen gradients and orange leftovers removed as each screen is restyled (R2 to R7)
2. [x] R2 Home (1.2.0): every card a widget the user turns on and off and orders, in this default order:
   Today card, Today's training, Quick pairing, Puzzle of the day, Ongoing games (correspondence
   with "your turn"), Bookmarked studies, Friends, Recent games; ink-ruled sections instead of cards
   - [x] Customize mode (pencil in the app bar): drag to reorder, switch off to Hidden, reset
   - [x] Sections without cards everywhere on Android (`ListSection`: ink rule, hairline rows)
   - [x] Today (date, games / streak / level in serif, XP line, this week), Today's training
     rows, the quick pairing grid with the Board API note, the puzzle of the day with Solve,
     ongoing games and friends as rows, bookmarked studies by last opened ("Chapter N of M ·
     Opened …")
   - [x] The wordmark in the app bar, the date and the greeting as the page's serif headline
   - [x] Recent games with a W / L / D box, empty and loading states in the new style
   - [x] Fonts bundled: Source Serif 4 (headlines, numbers), JetBrains Mono (clocks); their
     licences in Settings → About → Licences. New installs get the Stone board
3. [ ] R3 Live game: player bars (serif name, mono clock: idle / running / emergency), one action
   dock above the bottom bar for every state (offers, opponent left and claims, move confirmation,
   own offer pending, low time, berserk), so nothing is cut off or covers the board; chat in the
   app bar
   - [x] The action dock (result and rematch, opponent left, move to confirm, threefold, offers,
     own pending offer, berserk, next correspondence game), its space reserved
   - [x] Clocks in mono (idle / running / emergency) on every game screen; player bars with the
     serif name; the app bar's "RAPID · 10+5 · RATED"; a Menu in the bottom bar (flip,
     settings, notes, analysis board, tournament, bookmark, share); the chat sheet restyled
   - [ ] Check on the phone; the move line under the player bar (the spec) if wanted
4. [x] R4 Game over: the result sheet over the final position (option A): result, rating change,
   XP and level bar, accuracy, "Review this game", Rematch / Analyse / New opponent. With ratings
   hidden, each rating slot gets its replacement (moves and time used, names only, hours played)
   - [x] The result sheet (`game_result_sheet.dart`): score, "You won.", the strip (rating and
     change, XP, accuracy; or accuracy, moves, time used, XP with ratings hidden), the level bar,
     "Review this game", Rematch / Analyse / New opponent (or Back to tournament). Accuracy is a
     cobalt "Analyse" until the quick pass runs; dragged down, the result stays in the dock
   - [ ] The other rating slots with ratings hidden come with their screens (R5 Profile, R7 Play,
     Train, Progress, R8 reports)
5. [x] R5 Profile: header (level, ratings, "312 h played"), You, a grid of tools, Social, App;
   another player's profile the same way
   - [x] Yours (`more_tab_screen.dart`): initial on ink, serif name, level and title, member since;
     the rating strip (games, hours, puzzles with ratings hidden) and "312 h played · 642 games";
     You (profile, study tracker), the tools grid, Social, App (backup's last date), the version
   - [x] Another player's (`user_screen.dart`): header with title, flair, online dot, location;
     the strip; Challenge / Follow; the head-to-head with its split bar; bio; recent games; More
     (rating history and stats on their own screen, watch, message, block, report)
6. [x] R6 Analysis and Study: the computer analysis results (accuracy, breakdown, coloured graph,
   key moments, lichess colours, Knightly / lichess switch), the best move arrow apart from the
   engine switch, the menu and its settings; the study chapters sheet
   - [x] Results (`analysis_results.dart`, `analysis_report.dart`): accuracy rings, moves by
     category (Best < 0.5 % lost, Excellent < 2 %, Good, then lichess's judgements), key moments
     (tap to go), accuracy by phase, judgement dots on the graph, ?! / ? / ?? coloured in the move
     list; the Knightly · lichess switch (remembered while the app runs; "Also analyse on your
     phone" when only lichess's exists)
   - [x] The menu with icons, "Clear local data" last and confirmed; settings as Display /
     Computer analysis / Engine with a line each
   - [x] Study: chapters sheet (number, Current with a cobalt edge, a check when done: a local
     record), Previous / Next chapter; comments in italic serif
   - Not done: the best move from the engine for unjudged moves (neither analysis stores it, so
     "Best" is by evaluation), wins / draws / losses in the head-to-head (lichess gives the score)
7. [x] R7 Play, Train, Progress (one title, level-up popup, new-title celebration), modals, Settings
   → Appearance (Light / Dark / System as a segmented control)
   - [x] Settings: Appearance first (Light / Dark / System, "Follows your device. Now: …")
   - [x] Play: "Start a game.", the quick pairing, then Play the AI / Play a friend /
     Correspondence and tournaments
   - [x] Train: the puzzle rating as the headline (puzzles solved with ratings hidden), the puzzle
     of the day, the puzzles and modes, Learn
   - [x] Progress: the level (serif 72) and title, the XP bar, "Next title at level N", the streak,
     this week (study / analysis, all-time totals), the next achievement (opens them all), reviews,
     rating history; the level-up sheet (ordinary levels) and the new-title celebration (every
     10th)
   - Not done: Play the AI inline with the level control (it stays a sheet), Share on the title
     celebration, "Games by speed this month" for hidden ratings (with R8)
8. [x] R8 Monthly reports: opened directly, "Analyse the remaining N" running the quick pass
9. [ ] Logo (needs a major release, not a patch: native icon and splash): "The Two", by a designer
   friend, used with their permission (keep their OK in writing). Options and the pick in the spec
   (Logo section; the image in `design/refs/knight-two-gpt.png`)
   - [ ] Redraw it as a vector (or get their original SVG), checked at 22 px and in one colour
   - [ ] Launcher icon, Android adaptive icon (paper background), monochrome / notification icon,
     splash screen, light and dark
   - [ ] The mark next to the wordmark in the app bar and in About (a bundled asset)
   - [ ] Credit them in Settings → About, if they want it
   - [ ] Ship with the next major release
   - [x] `monthly_report.dart` (computed on open from Knightly's records: games by speed, puzzles,
     study / analysis time, active days and best streak; accuracy, mistakes and blunders per game
     from the saved analyses; mistake tags; the month before; ratings over the month) and
     `monthly_report_screen.dart` (the list by year, the report 01 / 02 / 03 with the calendar,
     "Analyse the remaining N" one game after another with Stop)
   - [x] Progress: the newest report ("New" until opened), All; Home: the notice until opened or
     dismissed; with ratings hidden, "Games by speed this month" instead of the rating history
   - [x] Play the AI inline on the Play tab (level 1–8 segmented, time control, side, "Play level
     N"); the same form in the sheet elsewhere
   - Not done: the 09:00 notification on the 1st, the share card image
10. [x] Daily goals where you train (spec: "Daily training: set where you train"): the first-time
   question on Today's training (Light / Regular / Serious, or your own), Edit and a long press
   open the Daily goals sheet (the one editor: Settings and the streak on Progress open it too),
   the streak's rule on Progress with Change; "goals chosen" kept in `knightly.dailyGoalsChosen`
9. [x] Logo: "The Two" (by a designer friend, with their permission; design/refs/): the ink knight on
   a paper tile (adaptive icon), a one-colour layer for themed icons, the white notification icon,
   the splash (ink on paper, paper on night). Traced as a vector (design/refs/knightly-mark.svg;
   Android vector drawables, no PNGs). Native resources: a release (1.3.0)

Decided with the redesign:

- [ ] Richer analysis results, like chess.com's and lichess's reviews: accuracy per player, a
  breakdown (best, excellent, good, inaccuracies, mistakes, blunders), the graph with the mistakes
  marked, key moments, accuracy by phase; judgements coloured as lichess does (inaccuracy blue,
  mistake orange, blunder red)
- [ ] A switch between Knightly's analysis and lichess's, for games that have both
- Agreed 2026-11-28 (spec, Computer analysis (f)–(h)): judgement colours lichess's in dark mode,
  darker shades in light (#1F6FA8, #9A5B00, #C0392F); Best = the engine's first choice, Excellent
  under 2 % of winning chances lost, Good 2–5 %; on lichess's analysis "Best" shows "—" (merged
  into "Best or excellent"); cobalt accuracy rings; the switch opens on Knightly's; "Also analyse
  on your phone" for games with lichess's only; tabs Moves · Computer analysis · Explorer · Move
  times; the result sheet shows "Analyse" until the game is analysed

- [x] Bookmarked studies on Home: the 3 most recently opened, "Chapter 4 of 8 · Opened 2 h ago"
  (needs a local record of when each was opened)
- [x] Chapters done in a study, ticked (a local record: lichess doesn't keep it)

## Now: Progress

- [~] Levels: a new title every 10 levels, Grandmaster at 100: The Newcomer (1–9), The Learner,
  The Apprentice, The Practitioner, The Tactician, The Strategist, The Expert, The Virtuoso, The
  Master, The Sage (90–99), The Grandmaster (100 and up). The XP curve is unchanged (level 100 at
  131,175 XP); the level-up popup names the title only when it changes. Progress shows only the
  current title (no ladder of levels); a new title is revealed with a celebration when reached (every
  10th level); every other level-up keeps a smaller popup (level, +1 streak freeze, next title)
- [ ] Monthly reports (designed in the spec): activity (games by speed, puzzles, study and
  analysis time, active days, streak), quality (accuracy, mistakes and blunders per game, most
  common tags), improvement (this month against the last, the month's rating change, highlights);
  each finished month listed on Progress, opened directly (worked out when opened, so always
  current; the newest marked "New" on the 1st). Every game counts; accuracy only from analysed
  games ("Accuracy from 12 of 33 games"), with "Analyse the remaining 21" running Knightly's quick
  analysis on them in the background
- [ ] Achievements: study time and play time as separate tracks (e.g. 100 h studied, 300 h played,
  from lichess's play time)
- [ ] Discipline levels: tactics, strategy, openings, endgames, analysis (the XP is already recorded
  per discipline)
- [ ] Weakness analytics: recurring mistakes from tags, and how they change over time

## Now: Scout a player

Preparation before playing someone (designed in the spec, "Scout a player"). No AI at first: every
point of the game plan comes from a rule and shows its numbers. Dart only (a patch).

- [~] The Scout row on another player's profile: **off** (faint, "Not while you're playing them")
  while a game against them is on, live or correspondence, and while the ongoing games can't be
  checked; back by itself when the game ends. The report checks again before fetching and closes
  if a game against them starts while it's open. Scouting yourself is allowed
- [~] A setup sheet: games (50, 100 by default, 200, 500 of their most recent), time control (All,
  Blitz, Rapid, Classical, filtered by lichess), accuracy from lichess's analysis only or **also
  analysed on this phone** (the most recent games without lichess analysis, up to 10, 20 by
  default, or 50); the choices remembered
- [~] Loading as steps: current games checked, their games fetched (counted as they arrive), the
  report worked out; Retry when offline, "No rapid games yet" with Change
- [~] The report (`/api/games/user/{name}`, no sign-in needed; standard chess against people,
  aborted games left out): games and score, as White and as Black; the 3 most played openings per
  colour (by family) with W/D/L and score; how they lose (resigned, checkmated, on time); accuracy
  by phase and blunders a game (3 or more analysed games, saying how many came from lichess and
  from the phone); their score against stronger and weaker players (50+ points apart)
- [~] The phone's analysis in the background while the report shows: Knightly's quick pass (about
  12 s a game), the accuracy updating after each game, Stop, paused while the user's own engine
  runs; each game's analysis kept, so scouting again only analyses new games
- [~] The game plan: up to 5 rule-based points, each a decision for the game: openings they score
  40% or less in to aim for, 65% or more to avoid; trade queens or keep them on (their score when
  the queens come off before move 25); keep the game short or long (over by move 30, past move
  50); make them use their clock (losses on time, clock used by move 15); whether they play on or
  resign. Each with enough games behind it (3 for an opening, 10 otherwise), the biggest
  difference first; none under 10 games. Accuracy by phase stays in the details, not the plan
- Later: tapping an opening to prepare it in the explorer; Maia 3 (after its feasibility test) for
  "compared with players at their rating"; an AI write-up (with the AI coach, needs an AI service)

## Now: Games in articles

Designed in the spec (Blog, "A lichess game in an article"). Dart only (a patch).

- [~] The blog reader shows lichess's embedded games (`/embed/game/{id}`, with its `#move`) and
  study chapters (`/study/embed/{study}/{chapter}`) as boards in the article, not links: players
  and result, the board at the post's move, first / back / forward / last and swipe, the current
  move and the opening, "Open in analysis". Today `htmlToMarkdown` turns every iframe into a
  "Watch the video" link
- [~] A lone lichess game link in a paragraph becomes a card too; links inside sentences stay
  links; videos stay "Watch the video"
- [~] The moves fetched once (`/game/export/{id}`) and kept with a saved article (offline); while
  loading an empty board with the names; a link if the game can't be fetched

## Built, testing on the phone

### Home and daily training

- [~] "Today's training", checked off on its own: lichess's puzzle of the day (from the synced
  puzzle activity), a game played to the end, a game reviewed (a move tagged or the game gone through to the end), 20
  minutes of study. Each item opens where it's done
- [~] Lichess's puzzle of the day on Home
- [~] No ratings on Home (a day's rating change is noise): the Today card shows this week's study
  and analysis time instead
- [~] Daily training goals (Settings → Daily training goals, 2026-11-28): Light / Regular /
  Serious presets (Regular = the targets above), each task on or off with its own target (games
  1–5, reviews 1–5, study 10–60 min), and the streak rule: a day counts with 1, 2, 3 or all of
  the tasks done. Home's list and count follow the goals. Days already settled keep their outcome;
  the puzzle of the day counts only once Home has shown it that day. Spec: Training goals section
- [ ] Not yet: XP per goal completed

### Study time

- [~] A clock under the board on the analysis board and on lichess studies: it runs while the
  screen is open (not in the background), and the time is saved as a session when it closes (a
  minute or more, +1 XP a minute). No timer to start or stop: the floating pill, its start buttons
  and the countdown and stopwatch are gone; the Study tracker keeps the sessions and "Log a past
  session"
- [~] Study time and analysis time apart: study is lichess studies and the sessions logged,
  analysis the analysis board's time. Progress shows both; the daily "study" counts the studies;
  the study hours achievement counts both
- [~] A study reopens on the chapter the user was last on (a link to a chapter still opens it)

### Live play (Board API)

Allowed: Rapid, Classical, Correspondence everywhere; Blitz only vs a friend or the AI (the lobby
refuses Blitz to third-party apps, rated or casual). No Bullet. No engine or analysis help during
live games. The event stream announces games and challenges, each game is followed through its
game stream, moves are sent with `POST /api/board/game/<id>/move/<uci>`; the game screen is
Knightly's own (`BoardGameView`).

- [~] Play the lichess AI (levels 1 to 8) and a friend; lobby seeks (quick pairing, "Create a
  game"); incoming challenges; correspondence games; tournaments (Rapid and Classical); a game that
  starts or is going on opens on its own
- [~] Game screen: takebacks as the setting says (the opponent's declined on their own otherwise),
  chat with quick phrases (not in kid mode or arenas), rematch offers, holding previous or next,
  the end of game popup leading with the XP
- [~] From lichess's own game screen, in seven batches: auto-queen, vibration, no premoves in
  correspondence, cancelling one's own offers, resign and draw confirmation; the low-time sound,
  tenths, clock on the left or right, lichess's low-time threshold; the confirmation sound, atomic
  explosions, no animation in bullet, sounds when going through the moves; the game's settings
  sheet (sound, move confirmation, auto-queen, zen mode, chat, blindfold); claiming a draw
  (threefold, or the opponent left), lichess's wording of the result, "New opponent", rating
  changes; the next correspondence game, bookmark, share (link, PGN, GIF), "Reconnecting…", full
  screen; head-to-head score, BOT title, patron and flair, berserk, back to the tournament
- [~] Move confirmation follows the setting for each kind of game; an unlimited game (no time per
  move) counts as correspondence too, so correspondence games always ask alike
- [~] The start "dong" of a new game
- [ ] Puzzles with the user's account (personal puzzle stream, saving results): check on the phone

### Analysis

- [~] Knightly's computer analysis on the phone instead of lichess's "Request a computer analysis"
  (only the official app can ask for it): a quick pass, then a deep one when asked for ("Deep
  analysis" in the analysis tab, 2026-11-28; it no longer starts on its own);
  judgements, best lines, graph, accuracy; lichess's own analysis shows when it exists; "Learn from
  your mistakes" works from it. The background pass waits while the user's engine evaluates
- [~] The user's comments on moves (long press, or the tag sheet's Comment tab), saved with their
  side lines, apart from the computer's, with their own switch ("Show my comments")
- [~] Correspondence games going on: an analysis board without engine (moves and opening explorer),
  and notes

### App

- [~] Updates: a new release on GitHub (`itsabubakar/knightly-releases`) is offered in the app
  ("New version available", downloaded and installed); Shorebird patches arrive in the background
  ("restart to update")
- [~] Backups: Knightly's own backup daily (7 kept), none while it has no data; Android's backup to
  the user's Google account takes them; after a reinstall, the newest is offered to restore
- [~] Profile builds are their own app (`app.knightly.profile`), debug builds too
  (`app.knightly.debug`): neither can replace the release
- [~] Version on Profile ("Version 1.1.0")

## Set aside (code and data kept, not reachable)

- Openings trainer (set aside 2026-11-24): repertoires built on a board (the user's move, the
  opponent's 3 most played replies down to move 10), drilled with spaced repetition
- Mistake puzzles (set aside 2026-11-28): the user's mistakes with one clear answer, found in their
  analysed and recent games, drilled with spaced repetition (the move played and its evaluations,
  then the best move's)
- Not built for them: importing a PGN or study into a repertoire, repertoire coverage of the user's
  games, puzzles from lichess's own analysis

## Later

- [ ] Home review queue: games waiting to be reviewed
- [ ] Spaced repetition for failed puzzles: designed as "Positions from anywhere" (spec, Train &
  analysis page): share a screenshot (Chess Tempo, chess.com...) or open a book diagram, make it a
  puzzle, review it with the training cards. Screenshots read with fenshot (1.3 MB, MIT), the
  camera keeps ChessQueries; text (Chess Tempo's move list, scanned captions) with Google ML Kit
  text recognition. Four kinds ("Your puzzles" in the spec): from your games (mistakes, missed
  wins, tagged, picked; checked after each game and on app open, held until the game is reviewed,
  released after 7 days), imported, lichess puzzles failed, openings that went wrong
- [~] Books and PDFs in a reader, in Train ("Books and PDFs" in the spec): tap a diagram to open it
  on a board, tap the moves in the text to follow them, a page of exercises into puzzles (the
  book's answer wins over the engine's). Engine always starts hidden; no highlights. Built in
  1.6.0, not yet tried on a phone: EPUB and PDF readers (pdfrx), diagrams found on PDF pages and in
  shared screenshots (fenshot ported to Dart, ML Kit for captions), your own moves, notes, guess
  the move, vs computer, and Make a puzzle (one position at a time, a "book" training card, in
  Training under "From your books"), Make puzzles for a page (engine's answers), All diagrams,
  Pages, search (text and moves), page colours, Fix / It's right for a misread diagram. Still to do:
  the book's own answers from its solutions section, exercise numbers, search by position and by
  opening, a diagram that disagrees with the moves, To study, a chapter or range into puzzles,
  finding diagrams in the background with the book closed, opening a puzzle's page from Training
- [ ] Guess the move, on a book diagram from a game: play the master's side, the app plays the
  game's other moves, each move compared with the game's ("12 of 20 matched"), with the book's
  comment; next to "vs computer" (rename "Play out" to that)
- [ ] Bug: "unable to fetch tournament data" on Home, seen only when the debug app runs without
  `flutter run` attached (check in a release build)
- [ ] Bug: the profile screen shows "Retry" for a moment before the real data

Ideas from ChessFlare (read from its app bundle's translation keys, 2026-11-23; ideas only, none of
its code, text or images):

- [ ] Routine builder: a weekly plan, missions per weekday, reminders (beyond Today's training)
- [ ] Weekly quests and a weekly summary to share; a streak challenge with a bonus
- [ ] Woodpecker method: the same puzzle set in cycles, faster each time
- [ ] The tactic shown on the board (fork, pin, skewer, overloaded, back rank...)
- [ ] Post-game report: opening, tactics, endgame and precision, against the user's own past games;
  key moments
- [ ] Courses with chapters and spaced review; an endgame path
- [ ] Bots with personalities (Maia exists as lichess bots); a board scanner (photo to position)
- [ ] Skill graph; badges with rarity; Chess.com games imported too
- [ ] An AI coach that sees the user's games and stats (needs an AI service); the same service
  would write the Scout a player game plan in words
- Not for Knightly: leaderboards and friends (no server), crowns, energy, the paywall, cosmetics

## Done

- **Setup:** standard lichess OAuth (own client id `knightly`), Home and profiles without the
  official-app-only endpoints, account preferences kept on the phone, study bookmarks on the phone,
  the inbox opening in the browser; removed what the API can't do (inbox, team updates, the Watch
  tab, Bullet and Blitz in the lobby). Rebranded: "Knightly", its icon and splash, own app id
  `app.knightly`, Firebase removed, no "Rate this app"
- **Foundation:** Knightly's own database (`knightly.db`, versioned migrations, now version 9),
  backup and restore to a file
- **XP:** from the first sign in, synced from lichess, each activity counted once (see the XP
  table)
- **Achievements:** 20, each earned once, with XP and streak freezes; a celebration popup
- **Streak:** a missed day uses a freeze; settled only after a successful sync. Which days count
  is now the daily goals' streak rule (see Home and daily training; a training done counts as a
  game); the days settled before it counted with a game finished or a training done
- **Move tagging and game review:** tags on the moves of one's finished games (suggested by the
  computer analysis or the engine), an editable tag list, "Lessons learned" notes, the reviewed
  games, Game insights on Progress
- **Study tracker:** sessions with categories, logged by hand or by the clock under the board

## Reference

### XP table

| Activity | XP |
|---|---|
| Rapid game finished | 15 |
| Classical or Correspondence game finished | 25 |
| Blitz game finished | 5 |
| Bullet or UltraBullet game finished | 0 |
| Game length (games from 2026-11-18) | ×0 under 10 moves, ×1 at 30, up to ×1.5 at 60; win, draw and loss alike |
| Puzzle solved | 2 |
| Move tagged | 5 |
| Game reviewed (gone through to the last move) | 20 |
| Streak day | 5, +1 per 7 days of streak, max 15 |
| A minute of study (a minute or more) | 1 |
| Achievement | its own XP |

### Lichess API limits

- Self-built apps can't use the official app's login: `web:mobile` tokens must be signed with
  lichess's private key, and the websocket server only accepts those. Knightly uses standard OAuth
  and the public API.
- Not possible with the public API: reading the inbox, notifications and timeline, push
  notifications, saving account preferences, saving Storm and Streak scores, the spectators of a
  game, giving time, Bullet, Blitz in the lobby.

### Releasing

- `pubspec.yaml` holds Knightly's version (from 1.0.0); bump it by the size of the change (see
  README.md). The build number after `+` must only go up.
- `.\release.ps1 patch`: a Shorebird patch (Dart code only) on the stable track; phones get it in
  the background and use it on the next restart.
- `.\release.ps1 major -Notes "..."`: after a version bump; a Shorebird release (APK, arm64) and a
  GitHub release in `itsabubakar/knightly-releases`, which installed apps offer to update to.
  Needed for new plugins, Android files, assets and fonts, and Flutter upgrades.

## Notes

- Run against the real site:
  `flutter run -d <device> --dart-define=LICHESS_HOST=lichess.org --dart-define=LICHESS_WS_HOST=socket.lichess.org`
- Use Firefox or Chrome as the default browser for the login (Brave doesn't redirect back).
- A database change needs the app fully restarted, not a hot reload.
- Add features in new files where possible, to keep merging upstream changes easy.
- Back up (Settings → Backup) before installing a build that isn't the release.
