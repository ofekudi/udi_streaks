# UdiStreaks

Flutter habit-streak tracker with an OKR/life-tracker layer and an Android
home-screen widget. Local-only: sqflite, no backend, no accounts.

## Flutter SDK
- Path: `/opt/homebrew/bin/flutter` (Homebrew cask, Flutter 3.44.4 / Dart 3.12.2)
- Run app: `flutter run`
- Get dependencies: `flutter pub get`
- Test: `flutter test` · Analyze: `flutter analyze` (keep both clean)

## Android SDK Configuration
`android/app/build.gradle` inherits the Flutter Gradle defaults rather than
pinning numbers, so these track the SDK version above:
- compileSdk: 36 (`flutter.compileSdkVersion`)
- minSdk: 24 (`flutter.minSdkVersion`)
- targetSdk: 36 (`flutter.targetSdkVersion`)
- Java/Kotlin: VERSION_17, on AGP 8.11.1, Kotlin 2.2.20 and Gradle 8.14.3 — the
  versions the sibling Flutter projects in `~/YOO` use, so their cached
  downloads serve this one too.
- `glance-appwidget` is pinned to 1.1.1 — the open range resolves to an alpha
  needing compileSdk 37.

## Architecture

Dependencies point downward; nothing may import from a layer above it.

```
main.dart          app setup + bottom-nav shell (two tabs: Habits, OKR), and
                   `reviewMain`, the nightly popup's entrypoint
habits/  okr/      feature modules: screens, sheets, dialogs
ui/kit.dart        shared design kit (widgets: cards, sheets, dialogs, charts)
ui/theme.dart      buildAppTheme() — the ColorScheme and every component theme
ui/tokens.dart     colour, spacing, radius, type and motion consts
db_helper.dart     all persistence — schema, migrations, CRUD
core/ + *_rules/scoring/rollup/period    pure domain logic
```

`ui/tokens.dart` is plain top-level `const`s and **not** a `ThemeExtension`,
because five widget tests pump a bare `MaterialApp` with no theme, where an
extension lookup would throw. Light-only is what licenses literal colours: with
no second brightness to derive, a semantic value can just *be* a colour instead
of being squeezed into whichever `ColorScheme` role nearly fits. `kit.dart`
re-exports it, so a screen needs one import to build a row.

Colour carries **four meanings**, and adding a fifth needs a reason: `kAccent`
teal is progress, done, and a delta going the right way; `kCaution` amber is at
risk, skipped, or a delta going backwards; `kDanger` red is destructive or a
broken streak; `kDown` blue marks only the "lower is better" side of the
direction toggle in `KrEditScreen`, the one control whose subject *is* direction.
`theme.dart`
also maps these onto the scheme roles the kit reads (`primary`, `tertiary`,
`error`, the `surfaceContainer*` set, `outlineVariant`), so a widget still on a
`Theme.of(context)` lookup lands on the right colour anyway. Don't reach for a
`Colors.*` swatch — that is what left orange meaning "skipped", "at risk" *and*
"streak flame" on one habit row.

Component themes are not decoration: they are how a bare `showModalBottomSheet`,
`AlertDialog` or `TextField` gets the same chrome as its dressed-up sibling.
`bottomSheetTheme` is why the action and reorder sheets have `showAppSheet`'s
rounded top and drag handle without repeating it, and `inputDecorationTheme` is
why every field is filled at `kRadiusField` — a filled field reads as somewhere
to type, which an outlined box the colour of the card does not. `appBarTheme`
paints the bar `kPage` and closes it with a hairline, so **no screen sets its own
`backgroundColor`**; three once set `inversePrimary`, the Flutter template's
lavender, and fought it.

Type is the **system font** throughout — no font asset, no `google_fonts`.
Precision comes from weight, size, tracking, and `FontFeature.tabularFigures()`
on every number, without which a value column reflows each time a digit changes
width. The hierarchy's three levels are a real ramp — area `kTypeAreaLabel` 11
faint caps, objective `kTypeObjective` 15, key result `kTypeKr` 14 — where they
were once all 14sp separated only by weight. An area label is the *smallest*
thing on a page on purpose: it marks a section, it isn't the subject of one.

**Define drops its key results to `kInkSoft` as well.** Everywhere else an
objective and a key result are also told apart by a bar's thickness and a value
cell beside the title; Define has neither, and 1sp with one weight step is not
enough on its own. The ink ramp is what covers the difference — not an indent,
which the containment rule forbids, and not a new token.

Motion is subtle and short (`kDurFast` 120 … `kDurSlow` 260, all on `kCurve`).
Every animated widget takes its duration from `motion(context, …)`, so honouring
reduce-motion is one call rather than a convention to remember. That covers
`ScoreBar` growing to value, `Sparkline` drawing itself in, and the habit tick.

**Three surfaces, one question each.** `okr/goals_tab.dart` is the OKR tab, a
flat grid of objective tiles — *what should I do*.
`okr/record_objective.dart` is one objective, where it stands and where you log
into it — *how is this one going*. `okr/define_screen.dart`, behind the tab's
overflow, is areas → objectives → key results as titles — *what exists*. Each
answers its own question and states nothing the others own: Define carries no
numbers at all, and the grid carries no structure.

That replaced an accordion tree (`okr/okr_tree.dart`) plus a separate pushed
Record picker, which were two near-identical renderings of one list, and a fill
page that duplicated the tree's own objective card. The price, paid knowingly:
**no screen shows the current quarter's key-result numbers all at once.** A
closed quarter still reads that way in `PeriodReportScreen`, but `getPeriodTree`
selects on `start_date`, so it can't be pointed at the quarter you're in — don't
try. If that read is ever wanted back, it belongs as numbers on Define, not as a
fourth surface.

Entity actions live on long-press (`showActionSheet`) wherever a row can carry
one, including adding a child — "Add objective" on an area, "Add key result" on
an objective — so no row carries a permanent add affordance. The exception is
the objective screen, whose summary block is static: there the sheet is an app-bar
`⋮`. **`okr/objective_actions.dart` holds that sheet once**, because the grid's
tile long-press and the objective screen's `⋮` offer the same five actions, and
two copies would drift. `InlineAddField` survives at the bottom of a list, once
per surface: "Add area" on Define and "Add streak" on the habits list (where the
picked emoji is prefixed onto the name — habits have no icon column).

A **popup menu acts on the view, a sheet acts on the thing it names.** The tab's
`⋮` is a `PopupMenuButton` (which period, Define, the grid's order); everything
that acts on an area, an objective or a key result is a `showActionSheet`, which
titles itself with its subject and renders Delete in `kDanger`. Don't unify them.

Both tabs now speak one visual language: the habits list is **one `AppCard`
ruled between habits**, the same containment an objective and its key results
get, and it uses the kit's type set rather than raw `TextStyle(fontSize: …)`.
Both also have a loading state, an empty state and pull-to-refresh — the habits
tab had none of the three, which is why `_select` in `main.dart` can say
re-tapping the open tab is covered by pull-to-refresh and be telling the truth.

The habit tick (`HabitCheck`) is the app's one core gesture, so it is the one
place with a haptic: it fires `HapticFeedback.selectionClick()`, animates its
fill, and **paints optimistically** — the row flips under the finger while the
write and reload settle behind it. It is a filled box with a check, not an
`IconButton`, and the streak number beside it is the loudest thing on the row at
`kTypeNumber` 15. It used to be 14sp, exactly the size of the habit's name, in an
app named after streaks.

Every level can be **reordered**, and **a row reorders its children, never its
siblings** — on Define, "Reorder objectives" is on the area and "Reorder key
results" on the objective, with "Reorder areas" in Define's own overflow, an
area's parent being the page. That is one entry per list instead of the same
entry repeated on every row of a level, where it read as a property of the row.
It is offered only once the list has two rows in it, and opens
`showReorderSheet` (`ui/kit.dart`), a drag-handle list of that one level — no
list carries a drag affordance of its own. It writes `sort_order`, which every
tree query already ordered by: a reorder renumbers the list 0..n-1 in one
transaction (`reorderAreas` / `reorderObjectives` / `reorderKeyResults`), and
inserts take `MAX(sort_order)+1` among their siblings so a new row lands last
instead of tying at 0 and surfacing mid-list. With the archive hidden, a reorder
renumbers only the visible objectives — accepted; archived rows are an edge
state.

The grid is the **one deliberate exception**, and the reason it exists: its
"Reorder objectives" is one flat list spanning every area, because `sort_order`
is per-area and so cannot put a Mind objective ahead of a Health one — and what
belongs first is whatever you fill daily, wherever it sits. It writes
`record_order` through `reorderRecord`, a second column rather than a second
meaning for the first. **Each order is visible where it is set**: Define shows
`sort_order`, the grid shows `record_order`, so reordering one never looks like
a bug in the other. It lives in the tab's overflow on the same reasoning as
"Reorder areas": the grid's parent is the screen.
`test/reorder_test.dart` covers every round trip, including that the two orders
don't touch each other.

Every row is two lines: a title, and a `ScoreBar` spanning the full width of the
card beneath it. A key result's `X / Y` shares the *first* line with its title,
right-aligned — which is what lets its bar be as long as its objective's, so two
bars on the same 0..1 scale can be compared by eye instead of ending at
different arbitrary places. An area heading, having no bar, states its rollup as
`fmtPct` on the right of its label; `fmtScore` (a raw 0..1) belongs to the
close flow's score step alone, where the number is the thing being graded
against rather than a rollup being read. Those rows live in `okr/rows.dart`: `KrValueCell` is the
`X / Y` cell, `KrSummaryRow` is the whole row — which is how `KrDetailScreen`
opens, the same shape the row you tapped had, so the number can't read
differently on the two screens (**restructure one and you must restructure the
other**) — and `AreaHeading` is the heading Define, the close flow and a period's
report share, gestureless, so each caller wraps it in its own. Define passes it
an area with a null score, which is how a heading states no rollup.

Two things hold those rows together. A bar's **height** says which level it
measures — `kBarThick` on an objective, `kBarThin` on a key result — while its
**length is deliberately identical**, since length is what makes two scores on one
0..1 scale comparable by eye. Don't "fix" the heights back: at one weight a
rollup and a leaf metric were pixel-identical, and only a hairline said which was
which. And a value cell is sized to the title beside it (15/15 on the detail
screen, 14/13 when `dense`), which is what puts the two on one
baseline — a `FittedBox` reports no baseline for `CrossAxisAlignment.baseline` to
use, so equal sizes are the only alignment available. Inside the cell the current
value is loud (`kTypeNumber`) and `/ target unit` recedes (`kTypeUnit`); it is one
`Text.rich` rather than sibling `Text`s so `find.text('1 / 20')` still matches.

**Every bar is one colour filling one direction, always 0..100.** `scoreFor` has
already folded direction into the fraction — "84kg heading for 78" is a portion
of the distance covered — so the bar has nothing left to say about which way the
number moves, and a bar that changed colour or grew from the other end only
raised the question of how to read it. A pace tick marking how far through the
quarter you are was tried here and removed for the same reason: one bar readable
in two directions is one too many. The quarter's elapsed percent stays in the app
bar, stated once.

**Hierarchy comes from containment, never from horizontal offset.** An objective
and its key results are one card — `AppCard` (`ui/kit.dart`): `kCard` white at
`kRadiusCard`, a `kHairline` border, one 4%-ink micro-shadow, and `deeper: true`
for `kCardDeep` and no shadow once archived. It carries its own bottom `margin`,
which the Record grid overrides to zero so the grid's own spacing owns every gap
rather than two things setting the same one. Pure white was once rejected here as
"glowing against the page", and that was true only while the page was itself
near-white; against `kPage` the white is what makes the card an object. Its
hairline is a **`foregroundDecoration`**, not a border in `decoration` — a border
there insets the child by its width, and that one pixel pushes an objective's
title off the edge its area heading and key results share
(`test/define_layout_test.dart` catches exactly this). It's in the kit rather
than any one screen because the grid, Define, the objective screen, the reports
and the habits list all build the same card, and copies would drift. Every row starts on one edge — `kGapSm` of page padding plus
`kGapMd` of card padding — so nothing is indented and, crucially, **no child sits
left of its parent**. That was the bug: a *leading* chevron took 24dp and pushed
an objective's own title in to 32 while its key results stayed at 4. Indenting
the children instead was tried and reverted — it left 136dp of title on a 360dp
phone. Don't reintroduce a level indent or a leading chevron; the card and the
type ramp already say what an indent would. The tree that first held this rule is
gone, but its nesting moved intact to Define, and
`test/define_layout_test.dart` pins the shared edge there. That test can't run
through the tab: a grid tile prints its area's emoji too, so `find.text('🎯')`
would match on a screen with no heading at all and pass while testing nothing.

The card is **ruled**, by `AppRule` (`ui/kit.dart`): between an objective's own
summary and its children, between every pair of key-result rows, and between
habits. The fill and the two-line rhythm were not enough on a real screen — a card
only a tone off the page had an ambiguous edge, and a row's title sits 8dp above
its own bar but only 16dp below the previous row's, so a bar read as easily
upward as downward. Proximity can't carry that at a 2:1 ratio; the rules can.
`AppRule.flush()` is the same line without the inset, for a rule that closes a
page section (an area heading, a quarter heading) rather than parting two rows of
one card. **Those two are the only dividers in the app** — there were four, one of
them a hand-rolled `Divider(indent: 72)` in the habits list that was also
misaligned, since that text column started at 80.

Only leaf pages push: `DefineScreen`, `RecordObjectiveScreen`, `KrDetailScreen`,
`KrEditScreen`, `ClosePeriodScreen`, `PastPeriodsScreen` and
`PeriodReportScreen`. **Neither tab carries a FAB.** The OKR tab *is* the
capture surface, so there is nothing for one to point at; the Habits tab had a
"Record" FAB that pushed the old picker, and once the tab replaced it the FAB
was a second door to a room the nav bar already opens. `KrDetailScreen` keeps
the app's only FAB, scoped to its one key result, which is what `kFabGutter` is
still for. Measurement writes go through `okr/log_value.dart` so every logging
surface stays in step — the one exception is `DBHelper._insertCompletion`, below.

**The tab is a grid, and a tile is one tap from filling.** `okr/goals_tab.dart`
renders every recordable objective flat across areas. A full-width card with an
area heading above it was a lot of screen for what is usually one question —
*which objective am I filling?* Two tiles across is one tap with nothing in
between, and wide enough that a real objective title lands on one or two lines
instead of one word each; a tile is a button more than a thumbnail. It carries
its **area's** emoji — an objective has no icon column and isn't getting one, so
`area_icon` comes down with `getRecordObjectives` — the title at `kTypeKr` over
two lines, and a `kBarThin` bar. The bar is what replaced `N KR`: choosing what
to fill wants to know where the objective stands. Its height is summed from that
type rather than fixed as a ratio of its width (`mainAxisExtent`, not
`childAspectRatio`), because at a large text scale a ratio clips the bar off the
bottom.

A tile does two things: **tap opens the objective, long-press opens its action
sheet** — the same `showObjectiveMenu` its own screen carries, so acting on an
objective never costs a push you didn't want. There is deliberately no "pinned"
flag and no hide: pinning is only ever "move to the front", which reordering
already is, and hiding an objective from the only surface that reaches it would
orphan it. **Archiving is the one "don't show me this"**, and archived
objectives are absent from the grid outright — you don't log into a closed
quarter — living on in Define and in their period's report.

An objective with no key results **takes no tile** (`recordable()`), which is
correct rather than a trap only because Define exists: there is nothing to
record in one, and it is one menu entry away. "Define" is therefore the single
menu entry that is **never withheld** — on a fresh install it is the only door
to the first area.

`okr/record_objective.dart` is the objective: **it reads and writes with one set
of rows**, because the two are the same glance — you decide what to log by
looking at where a key result stands. Its own summary is the first row of the
same card, above the first rule, and it reserves an **empty field column** so its
`kBarThick` bar ends exactly where every `kBarThin` bar below it does. Length is
what makes two scores on one 0..1 scale comparable, so the objective's bar may be
taller than its children's but never longer, and the empty column states
something true: you log into key results, never into an objective. The rollup is
folded from the rows just read (`weightedScore`), so the bar can't disagree with
what's under it, and an `area_name` meta line above the card is the one place the
area is named on the doing side — which is what tells two areas sharing an emoji
apart. Below that summary it is the fill page: that objective's key results in one
ruled card, each a two-line row with a value field beside it, and one
`Log N` bar (or the keyboard's done key) writing every filled field through
`logKrValue`. Text lives in a `Map<String, TextEditingController>` keyed by id,
for the visit only.

A row is **two lines that end on one right edge**: the title over the bar it
measures, the value over the field that changes it.

```
Bench press                 3x10 / 3x12 reps
▓▓▓▓▓▓▓▓▓▓▓▓▓▓░░░░░░░░              [      ]
```

Two rows, not two columns, because the value and the field want different
widths. The value needs `_kValueWidth` for a number carrying both a target and a
unit — scaled down to fit, it stops being readable, which is the one thing a page
for reading numbers can't do to them — while what gets *typed* is short, so the
field takes `_kFieldWidth` and the difference goes to the bar. Sizing the two
together forces one of them wrong. `test/record_multi_test.dart` pins the shared
right edge, that the value is the wider of the two, and that the bar outweighs
the field.

A flat list of every *key result*, ordered by recency, came first and was wrong:
every row had to repeat its objective in a subtitle *beside* a bar *beside* a
field, which wrapped into three cramped lines. Knowing the objective is what buys
the space back, and that is the grid → objective split — the grid is a flat list
of *objectives*, which is a dozen tiles rather than three dozen rows.
`byRecency` went with it: an order you arrange by hand doesn't move under you
between visits, which is what makes a grid learnable by position and is also why
there's no search box.

Five things hold the fill half together and shouldn't be undone piecemeal:

- **A blank field is a key result you didn't do**, which is why there's no
  selection step. A field whose text won't parse keeps it, so one bad entry
  doesn't cost the rest of the pass.
- **Each row states value *and* progress**, via `KrValueCell` and `ScoreBar` —
  choosing what to fill has to be possible without leaving the page. The field
  carries no unit and no hint of its own: `80 / 90 kg` sits directly above it, so
  repeating either only cost width, and its `kField` fill is what says it takes
  input. `KrValueCell(dense: true)` keeps the number a step down, so the field
  below stays the tappable half of the column.
- **A `COUNT` keeps its one-tap `+1` and gets no field.** `aggregateValues` counts
  *rows*, so a "3" typed into a COUNT would write one row worth 3 and score as 1.
  A tally's unit of record is one occurrence. The `+1` is a filled button the same
  width as the field it stands in for, so the column keeps one right edge, and its
  label is *text* — as a round `IconButton` with a `+1` tooltip, the only thing
  naming it was invisible to a touch screen and misread by a screen reader.
- **Leaving with text in a field asks first** (`PopScope` + `confirmDiscard`).
  Committing is already reversible — any measurement can be deleted from its
  entry — so the guard exists for the typing, not the writes. Nothing is
  persisted: no draft outlives the visit.
- **An objective with no key results takes no tile.** There's nothing to record
  in one. `recordable()` in `goals_tab.dart` is the filter, and Define is where
  the objective waits until it has a key result — without that second surface
  this rule would hide a freshly created objective from the only screen that
  reaches it.

`test/record_multi_test.dart` walks the grid and the objective and pins all five.

`KrDetailScreen` **states the number, shows the history, and records into it**.
Its history is one list with no view switch: `byPeriodDesc` (`okr/period.dart`)
buckets entries into quarters, and each quarter heading carries the total and the
grade the by-quarter view used to show. The sparkline plots `trendSeries`
(`okr/scoring.dart`), a running total for `SUM` and `COUNT` — a COUNT's raw
values are all 1 and would draw a flat line.

It carries a "Record" FAB scoped to the one key result, and splits the same two
ways the objective screen's rows do: a `COUNT` is a one-tap
`bumpKr`, anything else asks for a value through `promptLogValue` (`ui/kit.dart`)
and writes it with `logKrValue`. The FAB is the only logging affordance here —
the old inline form is gone — but both surfaces still go through
`okr/log_value.dart`, which is what keeps them from drifting.

Long-pressing an entry deletes it, the same `showActionSheet` idiom as every
other row. `deleteMeasurement` is the only way a measurement is removed
deliberately, and an entry a habit produced is removed by deleting *that
completion* so the cascade takes the count — the tick and the count are one fact,
and the sheet's label says the habit gets un-ticked rather than reporting it
after. It returns whether a completion went with it.

**The nightly review is a popup, not a notification.** At 21:30
(`DayReview.HOUR`/`MINUTE` in `DayReview.kt`) an exact alarm opens
`ReviewActivity` over whatever app is showing: a transparent `FlutterActivity`
running `reviewMain` in an engine of its own, which shows
`habits/day_review.dart` — every habit still open that day as one swipe card at
a time, right for done, left for not done, with buttons saying the same. It
**can't be dismissed** — back and a tap on the scrim do nothing (`PopScope`), so
it closes only once every card is answered; Home still leaves it, which no app
can block. Android
blocks background activity starts unless the app may "Display over other apps"
(`SYSTEM_ALERT_WINDOW`), so without that grant the alarm fires and nothing
shows. `DayReviewReceiver` re-arms on every broadcast it gets — the alarm, boot,
an app update, a clock change — and `MainActivity` arms it on launch. The alarm
stamps its day into the initial route (`/review/yyyy-MM-dd`), so a popup first
seen after midnight writes into the evening it was raised for. Done goes through
`addRetroactiveCompletion`, so a linked key result counts it; not done writes
nothing, the habit being open already. The popup writes from a second engine,
which is why the habits tab reloads on resume. Android only. To fire it on
demand: `adb shell am broadcast -n com.example.udi_streaks/.DayReviewReceiver -a
com.example.udi_streaks.SHOW_DAY_REVIEW`.

**Anything recorded can be un-recorded**, since nothing here is worth keeping by
accident. Long-press deletes an OKR entry (above), and a day in
`HabitHistoryDialog` — `deleteCompletionOn` takes it by date, because a
completion *is* a day: both write paths refuse a second one for the same day.
That dialog is the only way to reach any day that isn't today — the nightly
review reaches only its own evening, and the tile's toggle none. An objective can be archived from its long-press sheet, and an archived
one reopened from the same place.

**Closing a period is one guided flow, not twelve separate acts.**
`okr/close_period.dart` runs off the OKR tab's overflow menu and walks three
steps — **score**, **carry**, **close** — with the step named in the app bar
rather than numbered, and `Score · Carry · Close` stated above it. Grading and
renewing used to live on each objective's long-press sheet, which meant nothing
recorded that the quarter itself was over and a half-finished close was
invisible.

One **objective** per card, not one key result. The objective is the level that
carries both a decision and a grade of its own, a full tree is a dozen of them
against three dozen key results, and it is the grain Record already fills at.
The score step asks 1–10 on every key result and on the objective — not a second
completeness number, which the bar beside it already gives, but how well the
thing was *run*. The carry step offers exactly three answers: carry, carry with
adjusted targets, or don't. `DBHelper.renewObjective` takes `dropKeyResults` and
`newTargets` for the middle one; with neither it is the plain renewal it always
was. A target field cleared to blank drops that key result, and clearing all of
them says so instead of cloning an empty shell.

**Every tap writes.** A grade upserts the moment it is set, a carry decision runs
the moment its button is pressed. That is what makes resuming free: re-entering
finds its grades in `reviews` and a carry queue holding only objectives still
active, with no draft stored anywhere. It is also why the flow has *no* discard
guard, unlike `RecordObjectiveScreen` — the sole exception is the adjust-targets
panel, which holds typed text until its button commits and so reuses
`confirmDiscard`. Scoring is re-runnable, from "Score again" on a period's
report; **carrying is not**, because a second pass would clone every objective
again. `test/close_period_test.dart` walks all three steps and pins every one
of these.

`okr/period_report.dart` is the way back: `PastPeriodsScreen` lists the closed
quarters, `PeriodReportScreen` shows one as the same outline the tab has. An
objective's period comes from its `start_date`, so `getPeriodTree` reconstructs
a finished quarter from columns that already exist and a renewal's clone lands
in the next period rather than this one — **no lineage column, and don't add
one for this.** Unlike `getAreasWithRollup`, archived objectives *do* count
towards a period's rollup: there, being archived is the normal end state, and
excluding them would score a finished quarter at nothing.

`reviews` has no foreign key, deliberately: a grade has to outlive the objective
`renewObjective` archives. That means nothing reclaims a grade when its subject is
genuinely deleted, so `_deleteReviewsUnder` does, running before the parent delete
while the subtree is still there to find. Add a level to the hierarchy and it
needs a branch there.

**Nothing exports.** There is no backup, no import, and no share — with no
account and no backend, the database on the phone is the only copy. A clipboard
JSON dump (`exportAll` / `exportedTables`) existed and was removed as more menu
than it earned. The OKR tab's overflow menu holds "Close ⟨quarter⟩" and "Past
periods" above a divider, then the archived toggle and "Reorder areas". The
first two are withheld when there is nothing to close and nothing closed, so an
app that has never finished a quarter shows the menu it always did.

A habit can **feed a COUNT key result**: ticking the habit also counts there.
The link is offered on the habit side only — `habit_detail_sheet.dart` gains
"Link to OKR" / "Unlink from …" and `habits/link_kr_sheet.dart` is the picker.
The OKR tab shows no sign of it and needs none; a linked key result just
receives measurements from a second source. Don't add an affordance for it
there. Habits still import nothing from `okr/` — they reach the OKR tables
through `DBHelper`, which sits below both. `HabitsScreen` used to take an
injected `onRecord` for exactly this reason, brokered by `RootNav`; with the FAB
gone the callback went too, and the module boundary now needs nothing to hold
it up.

**Nothing computed is ever stored.** Streaks, KR scores, pace and rollups are
folded from the log on every read. Those rules live in pure functions that take
their inputs explicitly (including `now`), so they are unit tested without a
database — `habits/streak_rules.dart`, `okr/scoring.dart`, `okr/rollup.dart`,
`okr/period.dart`, `core/dates.dart`. Don't add a `score` or `streak` column,
and don't recompute a rule inline in a widget.

## Conventions

- Rows are raw `Map<String, dynamic>`, sometimes merged with computed fields
  (`{...kr, ...computeKr(kr)}`). No model layer — column names are the map keys.
- State is plain `setState`; each screen has a `_load()` that queries
  `DBHelper()` (a singleton) and refreshes after a push. Both tab roots
  name theirs `reload()`, public, because `RootNav` calls it on the tab being
  entered — the `IndexedStack` keeps sibling tabs alive across writes, so tab
  entry is what reloads them (`test/tab_reload_test.dart` pins this). UI-only
  state — whether Define is showing archived objectives — lives in `setState` and
  is never persisted. Nothing else needs to be: the grid's arrangement is
  `record_order`, which is a choice rather than a view state, so it is a column.
- Spacing, colour, radius, type and motion all come from `ui/tokens.dart`
  (`kGapXs`=4 … `kGapXl`=24). Never use a spacing const as a radius — there is a
  radius ladder (`kRadiusCard`/`Sheet`/`Field`/`Chip`), and `circular(kGapMd)` is
  what it replaced. Reuse `showActionSheet`, `confirmDelete`, `promptText`,
  `pickEmoji`, `EmojiWell`, `InlineAddField`, `ScoreBar`, `EmptyState`,
  `SectionHeader`. A row carrying both an emoji and a name edits them in one
  action: `promptNameAndEmoji` is `promptText` with an `EmojiWell` beside the
  field, which is what an area's "Edit" opens, writing both in one `updateArea`
  call. Two menu entries for one edit is what it replaced.
- `ScoreBar` is always `kAccent` and takes no direction — see above. It is pure
  colour, so pass it a `label`: that plus its percentage is all a screen reader
  gets. `GradeBar` likewise carries its own `Semantics`.
- A 1–10 grade has **two widgets, deliberately**: `GradeBar` reads one back in
  ten 8dp segments, `GradeInput` sets one. They can't be one widget with an
  `onChanged`, because a readout that small is nowhere near a tap target —
  `GradeInput` is a single `kTapTarget`-high bar where the x you press picks the
  grade, so there is nothing small to miss and no drag to release. Both take
  `kAccent`: a grade is a judgement about progress, not a fifth meaning.
- There is **one heading treatment** (`SectionHeader`, caps at `kTypeAreaLabel`),
  shared by an area, a form section and a quarter, and **one empty state**
  (`EmptyState`: an icon and a line). Each was three. An empty state states the
  state and explains only what can't be seen — the constraint in
  `link_kr_sheet.dart` earns a sentence; "No streaks yet" does not.
- Anything the user waits on must not sit behind a platform channel.
  `WidgetSync.push()` is best-effort — there may be no widget placed, and none
  exists on iOS — so `reload()` fires it without awaiting. `InlineAddField` clears
  its field *before* awaiting the write for the same reason, and the habit tick
  paints its new state from `HabitsScreenState._pending` while the write settles
  behind it.
- **The Android widget is the same app, so it wears the same accent.** Its
  palette is named in `android/app/src/main/res/values/colors.xml` and mirrors
  `ui/tokens.dart` by hand — Dart consts can't reach Android XML, so the two move
  together or not at all. `widget_accent` *is* `kAccent`. The widget's own bar
  follows `ScoreBar`'s rule (flat fill, flat track, no gradient), inverted for a
  dark surface: white on the accent showing through at 25%. Keep white at 90% or
  above for the small label — 80% falls under 4.5:1 against the accent.

## Schema

Version 8, ten tables. `areas → objectives → key_results` is intent;
`executions → measurements` is doing; `reviews` holds quarterly grades.
`executions` and `trackables` exist but have no CRUD yet — leave them.

**No table stores a period.** An objective's quarter is implied by its
`start_date`, a measurement's by its `recorded_at`, and `reviews.period` is the
only period string in the schema. `okr/period.dart` derives the rest, which is
what let the whole close-and-report flow ship without a migration.

`reviews.subject_kind` is an open string, and `'period'` is one: the row saying
a quarter was closed is `('period', '2026-Q3', '2026-Q3')` with a **null
grade** — the user ranks key results and objectives, never the quarter, so what
that row carries is `graded_at`. Because its `subject_id` is a period id rather
than a uuid, `_deleteReviewsUnder` can never match it, which is right: a record
that a quarter happened must outlive the areas it held. `DBHelper.closePeriod`
writes it through the same `saveGrade` upsert as everything else, so closing
twice is one row.
`key_results.target_raw`, `key_results.baseline_raw` and `measurements.note`
hold the notation the user typed ("3x10"); it's input, not a computed value —
display it wherever a target, a starting point or an entry is *stated*, but
every comparison runs on the parsed number. `currentLabel` / `targetLabel` in
`okr/log_value.dart` are how rows render it, so `3x10 / 3x12 reps` is what the
tree shows; with nothing logged `currentLabel` reads as the baseline, because
that is where the key result stands.

`key_results.baseline_value` is where a KR started. When set, `scoreFor`
measures `(current - baseline) / (target - baseline)`, so `3x10 → 3x12` reads 0%
at 3x10 instead of 83%, and the sign of `target - baseline` carries the
direction (`wantsDown`) — the `direction` column only matters without a
baseline. Offered on `LATEST` key results only: `SUM` and `COUNT` restart at
zero each quarter by definition. `renewObjective` seeds the next quarter's
baseline from the KR's last entry, so progressive goals need no rebuilding —
and a target raised through the close flow does *not* move it, because where a
quarter starts and what it aims at are two different facts. That whole clone is
one transaction: the close flow calls it once per objective in a row, and a
failure between the clone and the archive would otherwise leave a quarter
half-renewed with no way to tell which half.

`objectives.record_order` is the grid's arrangement — user input, not a computed
value, which is why it doesn't break the rule above. It is **global, not
per-area**: that is the whole point, since a per-area number can't put one area's
objective ahead of another's. `getRecordObjectives` falls back to
`area.sort_order, objectives.sort_order` behind it, which is why the column
defaults to 0 and the migration seeds nothing — an unarranged grid reads in the
same order Define does. **`renewObjective` carries it forward**, so a close
doesn't scatter the grid.

**Two columns are dormant, and neither is a feature waiting to be finished.**
`objectives.collapsed` was the accordion's fold state; the accordion went with
the tree, and Define never folds because without bars a card is a title and a few
one-line rows. `objectives.record_hidden` was "don't offer this in the picker",
which stopped making sense once the tile became the objective's only door on the
grid — hiding one would have orphaned it, and archiving already says "don't show
me this" while also excluding it from rollups. Both columns stay because dropping
a column costs a table rebuild and buys nothing; `setObjectiveCollapsed` and
`setObjectiveRecordHidden` stay with them, still covered by
`test/okr_collapse_migration_test.dart` and
`test/record_order_migration_test.dart`. Don't reintroduce a feature to justify
either one.

New migrations go in `_onUpgrade` behind `if (oldVersion >= 3 && oldVersion < N)`
— the `>= 3` half matters, because `_createOkrTables` builds the current schema
for anything older and the `ALTER TABLE` would then hit a column already there.

`key_results.habit_id` is the habit → COUNT key result link, at most one habit
per KR and one KR per habit. Every path that completes a habit goes through
`DBHelper._insertCompletion`, which writes the completion *and* mirrors it as one
measurement tagged `measurements.habit_completion_id`. That tag is the whole undo
story: the FK cascades, so un-ticking a habit or deleting one takes its counts
back off the key result with no code to run. Two consequences to preserve —
mirror straight to `key_result_id` (`logKrValue` would route a trackable-backed
KR somewhere `computeKr` can't see), and `renewObjective` clears `habit_id` on
the archived copy so the link doesn't end up claimed at both ends. Dropping a
linked key result through the close flow therefore leaves the habit linked to
nothing — there is no clone to hand it to — which is correct: the habit and its
streak are untouched, it just stops feeding an objective that no longer exists.

Because the migrations and these cascades are SQLite behaviour rather than pure
rules, they are tested against a real database via `sqflite_common_ffi` and
`DBHelper.openAt` — see `test/renew_carry_test.dart` (carrying with a key result
dropped or a target raised), `test/period_report_test.dart` (a period
reconstructing from `start_date`, and what the overflow menu asks before drawing
itself), `test/habit_okr_link_test.dart`, `test/reorder_test.dart` (both orders,
and that neither touches the other) and the `*_migration_test.dart` files, which
declare the pre-migration schema verbatim because `_onCreate` always builds the
current one.

## Keeping this file current

Update it in the same change that makes it stale: a new top-level `lib/`
directory or layering change, a schema/version bump, an SDK upgrade, or a new
command. Treat a wrong statement here as a bug and fix it in passing.
