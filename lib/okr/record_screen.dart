import 'package:flutter/material.dart';

import '../db_helper.dart';
import '../ui/kit.dart';
import 'record_objective.dart';
import 'rows.dart';

/// The objectives worth recording into: those with at least one key result.
/// An objective with none has nothing to record, so it's left out rather than
/// offered as a dead end.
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

/// The capture surface, behind the "Record" FAB on both tabs: **pick the
/// objective, then fill its key results** on [RecordObjectiveScreen].
///
/// Two steps rather than one flat list, because filling is objective-scoped —
/// a workout is every key result under one objective. A flat list had to repeat
/// each key result's objective on the row itself, and that third line is what
/// made the rows unreadable.
///
/// Step one is a **grid**, not the tree's outline: picking is only ever "which
/// objective am I filling?", and a full-width card with a heading above it is a
/// lot of screen to scroll for that. The grid is flat across areas and ordered
/// by `record_order`, which the overflow menu reorders — so the objective
/// filled daily leads it whichever area it sits in, something the tree's
/// per-area `sort_order` can't express. Archived objectives are absent, and one
/// hidden from Record is too unless asked for.
class RecordScreen extends StatefulWidget {
  /// Fired on every successful log with the row that took it, so the caller
  /// can land on what was recorded. A pop result can't carry this — the system
  /// back gesture pops with null. Passed straight down to the fill page, which
  /// is where logging happens.
  final void Function(Map<String, dynamic> kr)? onLogged;

  const RecordScreen({super.key, this.onLogged});
  @override
  State<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends State<RecordScreen> {
  /// Every recordable objective, hidden ones included — [_showHidden] filters
  /// on the way into the grid rather than in the query, because the menu has to
  /// know whether anything is hidden even while it isn't showing them.
  List<Map<String, dynamic>> _all = [];
  bool _showHidden = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final objectives =
        await DBHelper().getRecordObjectives(includeHidden: true);
    if (!mounted) return;
    setState(() {
      _all = recordable(objectives);
      _loading = false;
    });
  }

  bool get _anyHidden => _all.any((o) => o['record_hidden'] == 1);

  List<Map<String, dynamic>> get _objectives => _showHidden
      ? _all
      : [
          for (final o in _all)
            if (o['record_hidden'] != 1) o,
        ];

  @override
  Widget build(BuildContext context) {
    final objectives = _objectives;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Record'),
        actions: [if (_menuActions.isNotEmpty) _menu()],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : objectives.isEmpty
              ? const Center(
                  child: EmptyState(Icons.flag_outlined, 'No key results yet'))
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(
                      kGapSm, kGapMd, kGapSm, kGapXl),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: _kTileColumns,
                    crossAxisSpacing: kGapSm,
                    mainAxisSpacing: kGapSm,
                    // A tile is as tall as its type, not a fixed ratio of its
                    // width: at a large text scale a ratio clips the bar off
                    // the bottom.
                    mainAxisExtent: _tileExtent(context),
                  ),
                  itemCount: objectives.length,
                  itemBuilder: (_, i) => _tile(objectives[i]),
                ),
    );
  }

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
  /// stands. An objective has no emoji of its own, and choosing what to fill
  /// wants the bar — the same reason the fill page's rows carry one.
  Widget _tile(Map<String, dynamic> o) {
    final title = o['title'] as String;
    final hidden = o['record_hidden'] == 1;
    return AppCard(
      deeper: hidden,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: () => _openObjective(o),
        onLongPress: () => _tileMenu(o),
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
      MaterialPageRoute(
        builder: (_) =>
            RecordObjectiveScreen(objective: o, onLogged: widget.onLogged),
      ),
    );
    // The bars behind are stale the moment anything was logged.
    _load();
  }

  /// Hiding is the only thing a tile carries beyond opening it: an objective
  /// that fills itself from a linked habit shouldn't take a tile. Long-press is
  /// where every other entity action in the app lives.
  Future<void> _tileMenu(Map<String, dynamic> o) async {
    final hidden = o['record_hidden'] == 1;
    await showActionSheet(
      context,
      title: o['title'] as String,
      actions: [
        SheetAction(
          icon: hidden ? Icons.visibility_outlined : Icons.visibility_off,
          label: hidden ? 'Show in Record' : 'Hide from Record',
          onTap: () async {
            await DBHelper()
                .setObjectiveRecordHidden(o['id'] as String, !hidden);
            await _load();
          },
        ),
      ],
    );
  }

  /// Both entries say nothing until there is something to say, so an app that
  /// has never arranged the grid shows no overflow at all.
  List<PopupMenuEntry<VoidCallback>> get _menuActions => [
        if (_objectives.length > 1)
          PopupMenuItem(
              value: _reorder, child: const Text('Reorder objectives')),
        if (_anyHidden)
          PopupMenuItem(
            value: () => setState(() => _showHidden = !_showHidden),
            child: Text(_showHidden ? 'Hide hidden' : 'Show hidden'),
          ),
      ];

  Widget _menu() => PopupMenuButton<VoidCallback>(
        onSelected: (fn) => fn(),
        itemBuilder: (_) => _menuActions,
      );

  /// One flat list spanning every area — the grid's own order, not a sibling
  /// level's. With hidden tiles not shown this renumbers only the visible ones,
  /// the same accepted edge the tree has with the archive hidden.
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
    await _load();
  }
}
