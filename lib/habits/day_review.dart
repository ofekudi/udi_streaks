import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/dates.dart';
import '../db_helper.dart';
import '../ui/kit.dart';
import 'habit_tile.dart';
import 'widget_sync.dart';

/// The route the nightly alarm opens the popup on: `/review/<yyyy-MM-dd>`.
const reviewRoutePrefix = '/review/';

/// The day [route] names, or [now]'s day when it names none.
///
/// The alarm stamps the day it fired on, so a popup first seen after midnight
/// still writes into the evening it was raised for.
DateTime reviewDayFrom(String route, DateTime now) {
  if (route.startsWith(reviewRoutePrefix)) {
    final d = DateTime.tryParse(route.substring(reviewRoutePrefix.length));
    if (d != null) return startOfDay(d);
  }
  return startOfDay(now);
}

/// The nightly popup: every habit still open on [day], one card at a time.
/// Swipe right is done, swipe left is not done, and the buttons below say the
/// same for a tap.
///
/// It can't be dismissed: back and a tap outside the card do nothing, so the
/// only way out is answering every card. Each answer writes as it is given.
/// "Not done" writes nothing: the habit was already open. The popup closes
/// itself after the last card, and on load when nothing is open.
class DayReview extends StatefulWidget {
  final DateTime day;
  final VoidCallback onClose;

  const DayReview({super.key, required this.day, required this.onClose});

  @override
  State<DayReview> createState() => _DayReviewState();
}

class _DayReviewState extends State<DayReview> {
  static const _sync = WidgetSync();

  bool _loaded = false;
  Map<String, Map<String, dynamic>> _habits = {};

  /// Habits still to answer, the top card first.
  final List<String> _queue = [];

  /// Answers in the order given, so Undo takes back the latest.
  final List<({String id, bool done})> _answered = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final habits = await DBHelper().getHabits();
    final done = await DBHelper().habitIdsCompletedOn(widget.day);
    final isToday = widget.day == todayStart();
    final open = [
      for (final h in habits)
        // A skip already answers the day; it is only recorded for today.
        if (!done.contains(h['id']) && !(isToday && h['skipped_today'] == true))
          h['id'] as String,
    ];
    if (!mounted) return;
    if (open.isEmpty) {
      widget.onClose();
      return;
    }
    setState(() {
      _habits = {for (final h in habits) h['id'] as String: h};
      _queue.addAll(open);
      _loaded = true;
    });
  }

  Future<void> _answer(bool done) async {
    final id = _queue.first;
    HapticFeedback.selectionClick();
    setState(() {
      _queue.removeAt(0);
      _answered.add((id: id, done: done));
    });
    if (done) {
      await DBHelper().addRetroactiveCompletion(id, widget.day);
      _sync.push();
    }
    // Only once the write has landed: closing ends this engine.
    if (_queue.isEmpty) widget.onClose();
  }

  Future<void> _undo() async {
    final last = _answered.removeLast();
    setState(() => _queue.insert(0, last.id));
    if (last.done) {
      await DBHelper().deleteCompletionOn(last.id, widget.day);
      _sync.push();
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _queue.length + _answered.length;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.6)),
            ),
            if (_loaded && _queue.isNotEmpty)
              SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(kGapLg),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 400),
                      // One solid panel, so nothing is set straight onto
                      // whatever app lies under the scrim.
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(
                            kGapLg, kGapLg, kGapLg, kGapXs),
                        decoration: BoxDecoration(
                          color: kPage,
                          borderRadius: BorderRadius.circular(kRadiusSheet),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                      fmtWeekdayDate(widget.day).toUpperCase(),
                                      style: kTypeAreaLabel),
                                ),
                                Text('${_answered.length + 1} of $total',
                                    style: kTypeMetaNum),
                              ],
                            ),
                            const SizedBox(height: kGapMd),
                            Dismissible(
                              key: ValueKey(_queue.first),
                              onDismissed: (direction) => _answer(
                                  direction == DismissDirection.startToEnd),
                              background: const _SwipeHint(done: true),
                              secondaryBackground:
                                  const _SwipeHint(done: false),
                              // Dismissible stacks the card over its hint with
                              // loose constraints, which would shrink it to its
                              // text.
                              child: SizedBox(
                                width: double.infinity,
                                child:
                                    _HabitCard(habit: _habits[_queue.first]!),
                              ),
                            ),
                            const SizedBox(height: kGapMd),
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: kCard,
                                      foregroundColor: kCaution,
                                      side: const BorderSide(color: kHairline),
                                    ),
                                    onPressed: () => _answer(false),
                                    icon: const Icon(Icons.close_rounded),
                                    label: const Text('Not done'),
                                  ),
                                ),
                                const SizedBox(width: kGapSm),
                                Expanded(
                                  child: FilledButton.icon(
                                    onPressed: () => _answer(true),
                                    icon: const Icon(Icons.check_rounded),
                                    label: const Text('Done'),
                                  ),
                                ),
                              ],
                            ),
                            // Held in place while hidden, so the card doesn't
                            // jump when the first answer reveals it.
                            Visibility(
                              visible: _answered.isNotEmpty,
                              maintainSize: true,
                              maintainAnimation: true,
                              maintainState: true,
                              child: TextButton(
                                style: TextButton.styleFrom(
                                    foregroundColor: kInkSoft),
                                onPressed: _answered.isEmpty ? null : _undo,
                                child: const Text('Undo'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One habit, as large as the popup allows: its name, its streak, and whether
/// tonight is the night that streak breaks.
class _HabitCard extends StatelessWidget {
  final Map<String, dynamic> habit;

  const _HabitCard({required this.habit});

  @override
  Widget build(BuildContext context) {
    final start = habit['streak_start_date'];
    final badge = StreakBadge(
      currentStreak: habit['current_streak'] as int,
      longestStreak: habit['longest_streak'] as int,
      negativeStreak: habit['negative_streak'] as int,
    );
    return AppCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: kGapLg, vertical: kGapXl + kGapSm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              habit['name'],
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: kTypeObjective.copyWith(fontSize: 20),
            ),
            if (badge.isVisible) ...[
              const SizedBox(height: kGapMd),
              badge,
            ],
            const SizedBox(height: kGapSm),
            Text(
              start != null
                  ? 'Since ${fmtDayMonth(DateTime.parse(start.toString()))}'
                  : 'No active streak',
              style: kTypeMeta,
            ),
            if (habit['streak_at_risk'] == true)
              Padding(
                padding: const EdgeInsets.only(top: kGapXs),
                child: Text('Streak resets tomorrow',
                    style: kTypeMeta.copyWith(color: kCaution)),
              ),
          ],
        ),
      ),
    );
  }
}

/// What a swipe will say, revealed under the card as it moves: done on the
/// left as the card goes right, not done on the right as it goes left.
class _SwipeHint extends StatelessWidget {
  final bool done;

  const _SwipeHint({required this.done});

  @override
  Widget build(BuildContext context) {
    final color = done ? kAccent : kCaution;
    return Container(
      decoration: BoxDecoration(
        color: done ? kAccentDim : kCaution.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(kRadiusCard),
      ),
      padding: const EdgeInsets.symmetric(horizontal: kGapLg),
      alignment: done ? Alignment.centerLeft : Alignment.centerRight,
      child: Icon(done ? Icons.check_rounded : Icons.close_rounded,
          color: color, size: 32),
    );
  }
}
