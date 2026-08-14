import 'package:flutter/material.dart';

import '../db_helper.dart';
import '../ui/kit.dart';
import 'close_period.dart';
import 'okr_screens.dart';
import 'period.dart';
import 'period_report.dart';
import 'record_screen.dart';
import 'rows.dart';

/// The OKR tab: the whole tree in one scrolling outline.
///
/// Areas are headings rather than destinations — an area has no properties
/// worth a screen. Objectives are the only expand/collapse level, so the
/// chevron always means the same thing.
///
/// Deliberately a flat [ListView] of heterogeneous children rather than nested
/// [ExpansionTile]s: ExpansionTile imposes its own ListTile padding and chevron
/// placement, and nesting two of them stacks two scroll-affecting animations.
///
/// **Hierarchy comes from containment, never from horizontal offset.** An
/// objective and its key results are one filled card, and every row in the tree
/// starts on the same edge — `kGapSm` of page padding plus `kGapMd` of card
/// padding — with an area heading spending that column on its emoji and the two
/// title levels on their titles. The chevron is trailing for the same reason: a
/// leading one occupied 24dp and pushed an objective's own title in to 32 while
/// its key results stayed at 4, so a child rendered left of its parent.
/// Indenting the children instead was tried and reverted — it left 136dp of
/// title on a 360dp phone. Weight tells the levels apart: an objective is
/// `titleSmall` w700, a key result `bodyMedium` w600.
/// `test/okr_tree_layout_test.dart` pins the shared edge.
class GoalsTab extends StatefulWidget {
  const GoalsTab({super.key});
  @override
  State<GoalsTab> createState() => GoalsTabState();
}

/// What a key result's number may claim, sharing its row with a title. Narrower
/// than [KrValueCell]'s default, which the detail screen keeps.
const double _kKrValueWidth = 118;

class GoalsTabState extends State<GoalsTab> {
  List<Map<String, dynamic>> _areas = [];
  bool _loading = true;
  bool _showArchived = false;
  String _newAreaEmoji = kAreaIconFallback;

  /// Objectives the user has *closed* — a mirror of `objectives.collapsed`,
  /// seeded by [_load] and written back on every toggle so the tree reopens
  /// the way it was left. The column defaults to 0, which is what keeps a new
  /// or renewed objective expanded.
  final Set<String> _collapsed = {};

  bool _isExpanded(String id) => !_collapsed.contains(id);

  /// The period "Close …" would act on, or null when there is nothing to close
  /// — see [DBHelper.closablePeriod]. Read on every [reload] because carrying
  /// the last objective out of a period is what empties it.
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
    final areas = await db.getAreasWithRollup(includeArchived: _showArchived);
    final closable = await db.closablePeriod();
    final closed = await db.closedPeriods();
    if (!mounted) return;
    setState(() {
      _areas = areas;
      _closable = closable;
      _hasClosed = closed.isNotEmpty;
      _loading = false;
      _collapsed
        ..clear()
        ..addAll([
          for (final a in areas)
            for (final o in (a['objectives'] as List))
              if (o['collapsed'] == 1) o['id'] as String,
        ]);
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
          // Areas reorder from here rather than from a row's long-press: every
          // other level reorders from its parent, and an area's parent is the
          // tab.
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'close':
                  _closePeriod();
                case 'past':
                  _openPastPeriods();
                case 'archived':
                  setState(() => _showArchived = !_showArchived);
                  reload();
                case 'reorder':
                  _reorderAreas();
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
              if (_closable != null || _hasClosed)
                const PopupMenuDivider(),
              PopupMenuItem(
                value: 'archived',
                child: Text(_showArchived
                    ? 'Hide archived objectives'
                    : 'Show archived objectives'),
              ),
              if (_areas.length > 1)
                const PopupMenuItem(
                    value: 'reorder', child: Text('Reorder areas')),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openRecord,
        icon: const Icon(Icons.add),
        label: const Text('Record'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: reload,
              child: ListView(
                // Narrower than [kListPadding]: the objective cards carry their
                // own inset, and together the two put every title at kGapMd +
                // kGapSm from the screen edge.
                padding:
                    const EdgeInsets.fromLTRB(kGapSm, kGapMd, kGapSm, kGapMd),
                children: [
                  for (final a in _areas) ..._areaSection(a),
                  const SizedBox(height: kGapMd),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: kGapXs),
                    child: InlineAddField(
                      label: 'Add area',
                      hint: 'Training, Books, Body…',
                      leading: _areaEmojiButton(),
                      onSubmit: (name) async {
                        await DBHelper().insertArea(name, icon: _newAreaEmoji);
                        _newAreaEmoji = kAreaIconFallback;
                        await reload();
                      },
                    ),
                  ),
                  // Room to scroll the last row clear of the FAB.
                  const SizedBox(height: kFabGutter),
                ],
              ),
            ),
    );
  }

  /// Expands one objective and reloads — the landing move after a Record
  /// session. The write must precede the reload, which re-seeds [_collapsed]
  /// from the rows. Public so the nav shell can land here from another tab.
  Future<void> reveal(String? objectiveId) async {
    if (objectiveId != null) {
      await DBHelper().setObjectiveCollapsed(objectiveId, false);
    }
    await reload();
  }

  Future<void> _openRecord() async {
    Map<String, dynamic>? last;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => RecordScreen(onLogged: (k) => last = k)));
    await reveal(last?['objective_id'] as String?);
  }

  // ---------- Areas ----------

  List<Widget> _areaSection(Map<String, dynamic> a) {
    final objectives = (a['objectives'] as List).cast<Map<String, dynamic>>();
    return [
      _areaHeading(a),
      // No per-area add field: an "Add objective" row under every area is noise
      // once the whole tree is on one screen. Adding lives on long-press, and
      // the empty state is what teaches it.
      if (objectives.isEmpty)
        // The gesture is the one thing here that can't be seen.
        _hint('Long-press to add an objective'),
      for (final o in objectives) _objectiveCard(o),
    ];
  }

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(kGapMd, kGapXs, kGapMd, kGapSm),
        child: Text(text, style: kTypeMeta),
      );

  /// [AreaHeading], with the tree's own gesture on it: long-press is the menu,
  /// and there is no tap — an area isn't a destination.
  Widget _areaHeading(Map<String, dynamic> a) => InkWell(
        onLongPress: () => _areaMenu(a),
        child: AreaHeading(a),
      );

  void _areaMenu(Map<String, dynamic> a) {
    showActionSheet(context, title: a['name'], actions: [
      SheetAction(
          icon: Icons.add,
          label: 'Add objective',
          onTap: () => _addObjective(a)),
      SheetAction(
          icon: Icons.edit_outlined, label: 'Edit', onTap: () => _editArea(a)),
      if ((a['objectives'] as List).length > 1)
        SheetAction(
            icon: Icons.swap_vert,
            label: 'Reorder objectives',
            onTap: () => _reorderObjectives(a)),
      SheetAction(
          icon: Icons.delete_outline,
          label: 'Delete',
          destructive: true,
          onTap: () => _confirmDeleteArea(a)),
    ]);
  }

  Future<void> _reorderAreas() async {
    final ids =
        await showReorderSheet(context, title: 'Reorder areas', entries: [
      for (final a in _areas) (a['id'] as String, '${areaIcon(a)}  ${a['name']}'),
    ]);
    if (ids == null) return;
    await DBHelper().reorderAreas(ids);
    reload();
  }

  /// The emoji well next to the "Add area" field.
  Widget _areaEmojiButton() {
    return EmojiWell(
      emoji: _newAreaEmoji,
      onTap: () async {
        final emoji = await pickEmoji(context);
        if (emoji != null) setState(() => _newAreaEmoji = emoji);
      },
    );
  }

  Future<void> _addObjective(Map<String, dynamic> a) async {
    final title =
        await promptText(context, title: 'New objective', initial: '');
    if (title == null || title.isEmpty) return;
    final p = Period.current();
    await DBHelper().insertObjective(
      areaId: a['id'] as String,
      title: title,
      start: p.start,
      end: p.end,
    );
    reload();
  }

  /// Emoji and name in one dialog, written in one [DBHelper.updateArea] call.
  Future<void> _editArea(Map<String, dynamic> a) async {
    final edit = await promptNameAndEmoji(context,
        title: 'Edit area',
        initialName: a['name'] as String,
        initialEmoji: areaIcon(a));
    if (edit == null) return;
    await DBHelper().updateArea(a['id'], name: edit.name, icon: edit.emoji);
    reload();
  }

  Future<void> _confirmDeleteArea(Map<String, dynamic> a) async {
    final ok = await confirmDelete(context,
        title: 'Delete area',
        message: 'Delete "${a['name']}" and everything under it? '
            'Its objectives, key results and their measurements go too.');
    if (!ok) return;
    await DBHelper().deleteArea(a['id']);
    reload();
  }

  // ---------- Objectives ----------

  /// An objective and its key results as one card. Containment is what says a
  /// key result belongs to the objective above it, which is what lets every row
  /// share one left edge.
  Widget _objectiveCard(Map<String, dynamic> o) {
    final open = _isExpanded(o['id'] as String);
    final archived = o['status'] == 'archived';
    return AppCard(
      deeper: archived,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _objectiveHeader(o, open),
          AnimatedSize(
            duration: motion(context),
            curve: kCurve,
            alignment: Alignment.topCenter,
            child: open
                ? _krBlock(o)
                : const SizedBox(width: double.infinity, height: 0),
          ),
        ],
      ),
    );
  }

  /// The card's own row: title, trailing chevron, and the objective's rollup as
  /// a bar the full width of the card — the same width every key result's bar
  /// gets, so the two can be compared by eye.
  Widget _objectiveHeader(Map<String, dynamic> o, bool open) {
    final score = o['score'] as double?;
    final archived = o['status'] == 'archived';
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: () {
          final id = o['id'] as String;
          setState(() => open ? _collapsed.add(id) : _collapsed.remove(id));
          DBHelper().setObjectiveCollapsed(id, open);
        },
        onLongPress: () => _objectiveMenu(o),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kTapTarget),
          child: Padding(
            padding: const EdgeInsets.all(kGapMd),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(o['title'],
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: archived
                                  ? kTypeObjective.copyWith(color: kInkSoft)
                                  : kTypeObjective),
                          if (archived) _archivedLabel(),
                        ],
                      ),
                    ),
                    const SizedBox(width: kGapSm),
                    // No tap target of its own — the whole header toggles.
                    AnimatedRotation(
                      duration: motion(context),
                      // The same curve as the AnimatedSize it fires with — the
                      // default here is linear, which reads as a different
                      // gesture.
                      curve: kCurve,
                      turns: open ? 0 : -0.25,
                      child: const Icon(Icons.expand_more,
                          size: 20, color: kInkFaint),
                    ),
                  ],
                ),
                if (score != null) ...[
                  const SizedBox(height: kGapSm),
                  ScoreBar(score,
                      label: o['title'] as String, height: kBarThick),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// A badge, not a line of prose: bare text below a title reads as part of it.
  Widget _archivedLabel() => Container(
        margin: const EdgeInsets.only(top: kGapXs),
        padding: const EdgeInsets.symmetric(horizontal: kGapSm, vertical: 2),
        decoration: BoxDecoration(
          color: kTrack,
          borderRadius: BorderRadius.circular(kRadiusChip),
        ),
        child: Text('ARCHIVED',
            style: kTypeAreaLabel.copyWith(fontSize: 10, color: kInkSoft)),
      );

  void _objectiveMenu(Map<String, dynamic> o) {
    showActionSheet(context, title: o['title'], actions: [
      SheetAction(
          icon: Icons.add, label: 'Add key result', onTap: () => _addKr(o)),
      SheetAction(
          icon: Icons.drive_file_rename_outline,
          label: 'Rename',
          onTap: () => _renameObjective(o)),
      if ((o['key_results'] as List).length > 1)
        SheetAction(
            icon: Icons.swap_vert,
            label: 'Reorder key results',
            onTap: () => _reorderKrs(o)),
      ..._closeOrReopen(o),
      SheetAction(
          icon: Icons.delete_outline,
          label: 'Delete',
          destructive: true,
          onTap: () => _confirmDeleteObjective(o)),
    ]);
  }

  /// The area's objectives as loaded, so with the archive hidden a reorder
  /// renumbers only the visible rows.
  Future<void> _reorderObjectives(Map<String, dynamic> a) async {
    final ids =
        await showReorderSheet(context, title: 'Reorder objectives', entries: [
      for (final o in (a['objectives'] as List).cast<Map<String, dynamic>>())
        (o['id'] as String, o['title'] as String),
    ]);
    if (ids == null) return;
    await DBHelper().reorderObjectives(ids);
    reload();
  }

  /// Archiving is per-objective; *closing* is not. Grading and renewing moved
  /// to the period-wide flow in the overflow menu, because doing it one
  /// objective at a time was twelve separate acts with nothing recording that
  /// the quarter itself was over.
  List<SheetAction> _closeOrReopen(Map<String, dynamic> o) {
    if (o['status'] == 'archived') {
      return [
        SheetAction(
            icon: Icons.unarchive_outlined,
            label: 'Reopen',
            onTap: () => _setObjectiveStatus(o, 'active')),
      ];
    }
    return [
      SheetAction(
          icon: Icons.archive_outlined,
          label: 'Archive',
          onTap: () => _setObjectiveStatus(o, 'archived')),
    ];
  }

  Future<void> _setObjectiveStatus(
      Map<String, dynamic> o, String status) async {
    await DBHelper().updateObjectiveStatus(o['id'], status);
    // Reopening while the archive is hidden would drop the row out of sight;
    // archiving while it's hidden is the point.
    reload();
  }

  Future<void> _renameObjective(Map<String, dynamic> o) async {
    final t = await promptText(context,
        title: 'Rename objective', initial: o['title']);
    if (t != null && t.isNotEmpty) {
      await DBHelper().updateObjective(o['id'], title: t);
      reload();
    }
  }

  Future<void> _confirmDeleteObjective(Map<String, dynamic> o) async {
    final ok = await confirmDelete(context,
        title: 'Delete objective',
        message: 'Delete "${o['title']}" and its key results?');
    if (!ok) return;
    await DBHelper().deleteObjective(o['id']);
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

  // ---------- Key results ----------

  /// The objective's key results, inside its card and at the same left edge as
  /// everything else. No add button here either — long-press the objective.
  ///
  /// Ruled: one rule splits the objective's own summary from its children, and
  /// one between every pair of rows says where a key result ends. Proximity
  /// alone couldn't — a row's own title sits 8dp above its bar and only 16dp
  /// below the previous row's, so a bar read as easily up as down.
  Widget _krBlock(Map<String, dynamic> o) {
    final krs = (o['key_results'] as List).cast<Map<String, dynamic>>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppRule(),
        if (krs.isEmpty)
          _hint('No key results yet — long-press the objective to add one.'),
        for (var i = 0; i < krs.length; i++) ...[
          if (i > 0) const AppRule(),
          _krRow(krs[i]),
        ],
        const SizedBox(height: kGapXs),
      ],
    );
  }

  /// Two lines — title and value, then the bar. The number shares the first
  /// line so the bar can span the card, matching the objective's above it.
  Widget _krRow(Map<String, dynamic> k) {
    final score = k['score'] as double?;
    return InkWell(
      onTap: () => _openKr(k),
      onLongPress: () => _krMenu(k),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kTapTarget),
        child: Padding(
          // The same inset as the objective header above it, so rows in one card
          // keep one rhythm.
          padding: const EdgeInsets.all(kGapMd),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                // A two-line title and a value carrying a delta must top-align,
                // not centre against each other.
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(k['title'],
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: kTypeKr),
                  ),
                  const SizedBox(width: kGapSm),
                  KrValueCell(k, maxWidth: _kKrValueWidth),
                ],
              ),
              if (k['target'] != null) ...[
                const SizedBox(height: kGapSm),
                ScoreBar(score ?? 0,
                    label: k['title'] as String, height: kBarThin),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openKr(Map<String, dynamic> k) async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => KrDetailScreen(kr: k)));
    reload();
  }

  Future<void> _addKr(Map<String, dynamic> o) async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
          builder: (_) => KrEditScreen(objectiveId: o['id'] as String)),
    );
    if (created == true) reload();
  }

  void _krMenu(Map<String, dynamic> k) {
    showActionSheet(context, title: k['title'], actions: [
      SheetAction(
          icon: Icons.edit_outlined, label: 'Edit', onTap: () => _editKr(k)),
      SheetAction(
          icon: Icons.delete_outline,
          label: 'Delete',
          destructive: true,
          onTap: () => _confirmDeleteKr(k)),
    ]);
  }

  Future<void> _reorderKrs(Map<String, dynamic> o) async {
    final ids =
        await showReorderSheet(context, title: 'Reorder key results', entries: [
      for (final k in (o['key_results'] as List).cast<Map<String, dynamic>>())
        (k['id'] as String, k['title'] as String),
    ]);
    if (ids == null) return;
    await DBHelper().reorderKeyResults(ids);
    reload();
  }

  Future<void> _editKr(Map<String, dynamic> k) async {
    final changed = await Navigator.push<bool>(
        context, MaterialPageRoute(builder: (_) => KrEditScreen(kr: k)));
    if (changed == true) reload();
  }

  Future<void> _confirmDeleteKr(Map<String, dynamic> k) async {
    if (!await confirmDelete(context,
        title: kDeleteKrTitle, message: deleteKrMessage(k['title']))) {
      return;
    }
    await DBHelper().deleteKeyResult(k['id']);
    reload();
  }
}
