import 'package:flutter/material.dart';

import '../db_helper.dart';
import '../ui/kit.dart';
import 'close_period.dart';
import 'define_screen.dart';
import 'objective_actions.dart';
import 'period.dart';
import 'period_report.dart';
import 'record_objective.dart';
import 'rows.dart';

/// The objectives worth recording into: those with at least one key result.
/// An objective with none has nothing to record, so it takes no tile — it isn't
/// lost, it's on [DefineScreen] until it has one.
List<Map<String, dynamic>> recordable(List<Map<String, dynamic>> objectives) => [
      for (final o in objectives)
        if ((o['key_results'] as List).isNotEmpty) o,
    ];

/// How wide the tile's emoji is set. Big enough to be the thing the eye lands
/// on, which is what lets the title below it stay at the tree's own size.
const double _kTileEmoji = 26;

/// Two across. On a 360dp phone that leaves ~168dp a tile, wide enough for a
/// full title to land on one or two comfortable lines rather than one word each.
/// A tile is a button here more than a thumbnail, and it reads as one.
const int _kTileColumns = 2;

/// The tile's padding, vertical the wider of the two: the emoji wants air above
/// it and the bar wants room off the bottom edge, while the title between them
/// is centred and needs less at the sides. Shared by the tile and the height it
/// is given, which is what keeps the two from drifting apart.
const EdgeInsets _kTilePadding =
    EdgeInsets.symmetric(horizontal: kGapMd, vertical: kGapLg);

/// The OKR tab: **a grid of objectives, and the place you record into them.**
///
/// It was an accordion tree of areas → objectives → key results, which answered
/// "how is everything going" in one scroll but cost a full-width card and an
/// area heading for what is usually the one question worth asking — *which
/// objective am I filling?* The grid answers that in one tap, and tapping a tile
/// opens the objective, where its key results are both read and filled.
///
/// Three surfaces, one question each: this tab is **what should I do**,
/// [RecordObjectiveScreen] is **how is this one going, and log it**, and
/// [DefineScreen] behind the overflow is **what exists**. The price, paid
/// deliberately, is that no screen shows the current quarter's key-result
/// numbers all at once — a closed quarter still reads that way in
/// [PeriodReportScreen], but `getPeriodTree` selects on `start_date` and so
/// cannot be pointed at the quarter you are in.
///
/// The grid is flat across areas and ordered by `record_order`, which the
/// overflow reorders, so the objective filled daily leads it whichever area it
/// sits in — something the tree's per-area `sort_order` could not express. A
/// tile wears its **area's** emoji, an objective having no icon of its own.
class GoalsTab extends StatefulWidget {
  const GoalsTab({super.key});

  @override
  State<GoalsTab> createState() => GoalsTabState();
}

class GoalsTabState extends State<GoalsTab> {
  List<Map<String, dynamic>> _objectives = [];
  bool _loading = true;

  /// The period "Close …" would act on, or null when there is nothing to close.
  /// Read on every [reload] because carrying the last objective out of a period
  /// is what empties it.
  Period? _closable;

  /// Whether any period has been closed, which is all "Past periods" needs to
  /// know to decide whether it is worth offering.
  bool _hasClosed = false;

  @override
  void initState() {
    super.initState();
    reload();
  }

  /// Public so the nav shell can reload the tab on entry.
  Future<void> reload() async {
    final db = DBHelper();
    final objectives = await db.getRecordObjectives();
    final closable = await db.closablePeriod();
    final closed = await db.closedPeriods();
    if (!mounted) return;
    setState(() {
      _objectives = recordable(objectives);
      _closable = closable;
      _hasClosed = closed.isNotEmpty;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = Period.current();
    return Scaffold(
      appBar: AppBar(
        // Two facts, not one string: which quarter it is, and how much of it is
        // gone. At one weight the second read as part of the first.
        title: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(p.label),
            const SizedBox(width: kGapSm),
            Text('${fmtPct(p.fractionElapsed)} elapsed', style: kTypeMetaNum),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'close':
                  _closePeriod();
                case 'past':
                  _openPastPeriods();
                case 'define':
                  _openDefine();
                case 'reorder':
                  _reorder();
              }
            },
            itemBuilder: (_) => [
              // Named with the quarter rather than "start a new period":
              // *which* one is the fact you need before tapping.
              if (_closable case final c?)
                PopupMenuItem(value: 'close', child: Text('Close ${c.label}')),
              if (_hasClosed)
                const PopupMenuItem(
                    value: 'past', child: Text('Past periods')),
              if (_closable != null || _hasClosed) const PopupMenuDivider(),
              // Never withheld: on a fresh install it is the only door to
              // creating the first area, and an empty grid has nothing to say.
              const PopupMenuItem(value: 'define', child: Text('Define')),
              if (_objectives.length > 1)
                const PopupMenuItem(
                    value: 'reorder', child: Text('Reorder objectives')),
            ],
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: reload,
              child: _objectives.isEmpty ? _empty() : _grid(),
            ),
    );
  }

  /// Centred, but still scrollable so pull-to-refresh works with nothing in it.
  /// It names the one way forward: Define is behind a menu, which is the only
  /// thing here that can't be seen.
  Widget _empty() => LayoutBuilder(
        builder: (_, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: const Center(
              child: Padding(
                padding: EdgeInsets.all(kGapXl),
                child: EmptyState(Icons.flag_outlined,
                    'Nothing to record yet — add an objective and its key '
                    'results from Define'),
              ),
            ),
          ),
        ),
      );

  Widget _grid() => GridView.builder(
        padding: const EdgeInsets.fromLTRB(kGapSm, kGapMd, kGapSm, kGapXl),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: _kTileColumns,
          crossAxisSpacing: kGapSm,
          mainAxisSpacing: kGapSm,
          // A tile is as tall as its type, not a fixed ratio of its width: at a
          // large text scale a ratio clips the bar off the bottom.
          mainAxisExtent: _tileExtent(context),
        ),
        itemCount: _objectives.length,
        itemBuilder: (_, i) => _tile(_objectives[i]),
      );

  /// The tile's height, summed from what it actually stacks: [_kTilePadding],
  /// the emoji, two lines of title and the bar.
  double _tileExtent(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return _kTilePadding.vertical +
        scaler.scale(_kTileEmoji) * 1.2 +
        kGapXs +
        scaler.scale(kTypeKr.fontSize!) * kTypeKr.height! * 2 +
        kGapSm +
        kBarThin;
  }

  /// The objective as a way in: its area's emoji, its title, and where it
  /// stands. Long-press is its entity sheet — the same one its own screen
  /// carries, so acting on an objective never costs a push you didn't want.
  Widget _tile(Map<String, dynamic> o) {
    final title = o['title'] as String;
    return AppCard(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: () => _openObjective(o),
        onLongPress: () => showObjectiveMenu(
          context,
          objective: o,
          keyResults: (o['key_results'] as List).cast<Map<String, dynamic>>(),
          onChanged: reload,
          onDeleted: reload,
        ),
        child: Padding(
          padding: _kTilePadding,
          // The grid gives the tile a fixed height, which is what lets the
          // title take whatever the emoji and the bar leave.
          child: Column(
            children: [
              Text((o['area_icon'] as String?) ?? kAreaIconFallback,
                  style: const TextStyle(fontSize: _kTileEmoji, height: 1.2)),
              const SizedBox(height: kGapXs),
              Expanded(
                child: Text(title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: kTypeKr),
              ),
              const SizedBox(height: kGapSm),
              ScoreBar(o['score'] as double? ?? 0,
                  label: title, height: kBarThin),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openObjective(Map<String, dynamic> o) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => RecordObjectiveScreen(objective: o)),
    );
    // The bars behind are stale the moment anything was logged.
    reload();
  }

  /// One flat list spanning every area — the grid's own order, not a sibling
  /// level's. The tree's per-area order lives on in [DefineScreen], where it is
  /// the order you see, so the two never write over each other.
  Future<void> _reorder() async {
    final ids = await showReorderSheet(
      context,
      title: 'Reorder objectives',
      entries: [
        for (final o in _objectives)
          (
            o['id'] as String,
            '${(o['area_icon'] as String?) ?? kAreaIconFallback}  '
                '${o['title']}'
          ),
      ],
    );
    if (ids == null) return;
    await DBHelper().reorderRecord(ids);
    await reload();
  }

  Future<void> _openDefine() async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => const DefineScreen()));
    reload();
  }

  Future<void> _closePeriod() async {
    final p = _closable;
    if (p == null) return;
    await Navigator.push(context,
        MaterialPageRoute(builder: (_) => ClosePeriodScreen(period: p)));
    reload();
  }

  Future<void> _openPastPeriods() async {
    await Navigator.push(context,
        MaterialPageRoute(builder: (_) => const PastPeriodsScreen()));
    // Re-scoring from a report writes grades, and the menu's own entries
    // depend on what is closed.
    reload();
  }
}
