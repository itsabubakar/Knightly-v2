# Puzzle flows: what each "find the move" screen does

An audit of every screen where Knightly shows a position and asks for a move, before merging them
into one review flow (see the prototype, `design/knightly-minimal-mono.html#review-flow`).
Screenshots: `build/puzzle_audit/` (labelled sheets), from `test/screenshots/puzzle_screens_test.dart`
(01–13) and `test/screenshots/puzzle_audit_test.dart` (a01–a11).

## The screens

| # | Screen | File | Reached from | Tab bar |
|---|---|---|---|---|
| 1 | **Review** (your puzzles: mistakes, imported, book, openings) | `view/training/training_session_screen.dart` | Train › Review, Your puzzles › Due today / Practise these, a puzzle's page › Practise it, Home training card, Repertoire › Train, a pattern's **Go through the cases**, Home **Redo [focus]** | Hidden, **except** Go through the cases and Redo [focus] (plain push: shown) |
| 2 | **Weekly review › Redo** | `view/review/redo_screen.dart` | Weekly review step 4 | Hidden (the weekly review is) |
| 3 | A puzzle's page | `view/training/puzzle_detail_screen.dart` | Your puzzles lists | Shown (not a solving screen) |
| 4 | Make a puzzle | `view/training/new_puzzle_screen.dart` | Analysis ⋯, board editor, pictures, Your puzzles | Creating, not solving |
| 5 | **Book: Guess the move** | `view/book/book_board_panel.dart` (EPUB, PDF, diagram) | A book's board | Hidden |
| 6 | Pictures / PDF diagrams | `view/board_editor/picture_screens.dart`, `view/book/pdf_book_screens.dart` | Pictures, PDF | Creating, not solving |
| 7 | Review lock | `view/analysis/review_lock.dart` | Your game on the analysis board | A gate ("finish your review first"), no move checked |
| 8 | Repertoire | `view/training/repertoire_screen.dart` | Train | Builds lines; its drill is #1 |
| 9 | **Lichess puzzle** (themes, mix, daily, openings, history) | `view/puzzle/puzzle_screen.dart` | Train tab, dashboard, themes, a pattern's lichess themes, Home daily puzzle | Hidden |
| 10 | **Puzzle Streak** | `view/puzzle/streak_screen.dart` | Train tab | Hidden |
| 11 | **Puzzle Storm** | `view/puzzle/storm_screen.dart` | Train tab | Hidden |
| 12 | **Learn from your mistakes** | `view/analysis/retro_screen.dart` | Analysis ⋯ | Plain push |
| 13 | Learn, practice, study gamebooks, coordinates | `view/learn`, `view/practice`, `view/study`, `view/coordinate_training` | lichess's own | — |

## How they behave

| | 1 Review | 2 Weekly redo | 5 Book guess | 9 Lichess puzzle | 10 Streak | 11 Storm | 12 Retro |
|---|---|---|---|---|---|---|---|
| Header | ✕ · REVIEW · 3 OF 12 · END, a bar per puzzle | ← 4 of 6 · Redo · 1 of 9, the week's 6 steps | Guess the move: 1 of 2 | Theme name, rating | Streak count | Clock 3:00 | (3/7) |
| Title | White to play / Nf3: not this one / Solved | Black to play · find the best move / Not this one / Found it | Your guess / Right / The book plays | Your turn / That's not the move! / Success | Your turn | Move to start | Find a better move |
| Wrong move | Not played; red title; **Show solution / Try again**; comes back at the end | **Played, evaluated, and the opponent's best answer played**; Show the answer / Try again; "You played Nf6 again" | Book's move shown; no retry | Marked, taken back; try again | Ends the streak | −10 s | Evaluated ("You can do better") |
| Lines of several moves | Yes (replies at 700 ms) | No, one move | One move a guess | Yes | Yes | Yes | One move |
| Hint | — | — | — | Yes (after 4 s) | — | — | — |
| Skip | Yes (comes back) | — | — | — | Once | — | Yes |
| Thinking clock | Yes | — | Book's reading clock | Yes | — | Run clock | — |
| Game context | "You played X in the game", evals, your note after | Tag and note hidden until answered; eval swing after | — | — | — | — | — |
| Analyse | Yes, once solved (tab bar shows) | — | Yes | Yes | At the end | — | It's on the board |
| Summary | Done for today: puzzles, right first time, learnt, time spent, by kind, XP | On the weekly review (right per tag) | — | Session dots | Score | Score, combo, accuracy… | — |
| Effects | Spaced repetition, XP | Spaced repetition, the week's numbers | None | lichess rating, XP | lichess record | lichess record | None |
| Missed-before mark | "Right, after a miss" only | "the second time" only | — | — | — | — | — |

## What's shared, what's copied

- Shared: `PuzzleThinkingClock` (1 and 9), `GameLayout` (1, 2, repertoire).
- Copied between 1 and 2: the answer check (castling, also-right moves, mate), SAN and evaluation
  labels.
- Only 2 answers a wrong move with the engine; only 1 and 9 play lines through; only 1 has the
  summary and the clock; only 9 has a hint.
- Nothing marks a puzzle that was missed earlier in the same session.

## Recommendation

**Merge 1 and 2 into one review screen** (the prototype's *One review flow*), opened by every
Knightly entry point: Review, Due today, a pattern's cases, Redo [focus], a puzzle's page, the
weekly review's step 4. It takes:

- from 1: the header, the bar per puzzle, the thinking clock, lines played through, Skip, ‹ ›,
  Analyse, the summary, XP and scheduling;
- from 2: the wrong move played with the engine's answer and the evaluation, the note and eval
  swing after answering, "the game's move again";
- new: missed puzzles back at the end in **yellow** (bar, header, title, analysis strip,
  summary); no tab bar anywhere (fixes Go through the cases and Redo [focus]); no "Getting the
  positions ready" dialog (the board shows at once, "Checking the best move…" while the engine
  works); Analyse opens without the tab bar, with *Back to review*.

The weekly review passes its step label and gets the results back (as `onAnswered` does today), so
its step 5 numbers don't change.

**Keep the lichess modes (9–13) as they are.** They follow lichess's rules (rating, streak, storm
clock) and share their controller with upstream. Two small borrowings make them feel the same:
the thinking clock is already shared; the title wording could follow ours ("Not this one").

**Book: Guess the move (5)** stays a reading aid, not a puzzle: no retry, nothing scheduled. Its
**Puzzle** button already turns a position into a card that then plays in the merged review.

**Hint**: only lichess puzzles have one. Adding it to the merged review is possible (the first
move's piece, as lichess does), but it would need to count as a miss for scheduling.
