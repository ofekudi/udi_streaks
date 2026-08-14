import 'package:flutter/material.dart';

import '../db_helper.dart';
import '../ui/kit.dart';
import 'objective_actions.dart';
import 'okr_screens.dart';
import 'period.dart';
import 'rows.dart';

/// The structure, and only the structure: areas → objectives → key results as
/// titles, with every entity action on them.
///
/// **It states no numbers at all** — no bar, no current value, not even the
/// target. That is what keeps it unmistakably the place you *define* things and
/// stops it competing with the grid, which answers how anything is going. The
/// target lives one level down in [KrEditScreen], which a key result's tap
/// opens; this page's job is what exists, not what it aims at.
///
/// Reached from the OKR tab's overflow. It is where the tree's area and
/// objective menus went when the tab became a grid, so a level is edited from
/// its parent here exactly as it was there — "Add objective" on an area,
/// "Add key result" on an objective, "Reorder areas" in this page's own
/// overflow, its parent being the page.
///
/// **Archived objectives are hidden by default.** Closing a quarter clones every
/// carried objective into the next one and archives the original, so showing
/// both would put two identical titles on screen with nothing to tell them
/// apart. The toggle is for when you want the finished ones back.
class DefineScreen extends StatefulWidget {
  const DefineScreen({super.key});

  @override
  State<DefineScreen> createState() => _DefineScreenState();
}

class _DefineScreenState extends State<DefineScreen> {
  List<Map<String, dynamic>> _areas = [];
  bool _loading = true;
  bool _showArchived = false;
  String _newAreaEmoji = kAreaIconFallback;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final areas =
        await DBHelper().getAreasWithRollup(includeArchived: _showArchived);
    if (!mounted) return;
    setState(() {
      _areas = areas;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Define'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'archived':
                  setState(() => _showArchived = !_showArchived);
                  _load();
                case 'reorder':
                  _reorderAreas();
              }
            },
            itemBuilder: (_) => [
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
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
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
                        await _load();
                      },
                    ),
                  ),
                  const SizedBox(height: kGapXl),
                ],
              ),
            ),
    );
  }

  // ---------- Areas ----------

  List<Widget> _areaSection(Map<String, dynamic> a) {
    final objectives = (a['objectives'] as List).cast<Map<String, dynamic>>();
    return [
      InkWell(
        onLongPress: () => _areaMenu(a),
        // The rollup comes off the row: this page states no numbers, and
        // AreaHeading only draws a percent when it is given one.
        child: AreaHeading({...a, 'score': null}),
      ),
      if (objectives.isEmpty) _hint('Long-press to add an objective'),
      for (final o in objectives) _objectiveCard(o),
    ];
  }

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(kGapMd, kGapXs, kGapMd, kGapSm),
        child: Text(text, style: kTypeMeta),
      );

  Widget _areaEmojiButton() => EmojiWell(
        emoji: _newAreaEmoji,
        onTap: () async {
          final emoji = await pickEmoji(context);
          if (emoji != null) setState(() => _newAreaEmoji = emoji);
        },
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
      for (final a in _areas)
        (a['id'] as String, '${areaIcon(a)}  ${a['name']}'),
    ]);
    if (ids == null) return;
    await DBHelper().reorderAreas(ids);
    _load();
  }

  /// Always the current quarter: an objective's period is implied by its
  /// `start_date` and nothing else.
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
    _load();
  }

  Future<void> _editArea(Map<String, dynamic> a) async {
    final edit = await promptNameAndEmoji(context,
        title: 'Edit area',
        initialName: a['name'] as String,
        initialEmoji: areaIcon(a));
    if (edit == null) return;
    await DBHelper().updateArea(a['id'], name: edit.name, icon: edit.emoji);
    _load();
  }

  Future<void> _confirmDeleteArea(Map<String, dynamic> a) async {
    final ok = await confirmDelete(context,
        title: 'Delete area',
        message: 'Delete "${a['name']}" and everything under it? '
            'Its objectives, key results and their measurements go too.');
    if (!ok) return;
    await DBHelper().deleteArea(a['id']);
    _load();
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
    _load();
  }

  // ---------- Objectives and key results ----------

  /// One objective and its key results as one card — containment is what says a
  /// key result belongs to the objective above it, so nothing is indented.
  /// Never folded: without bars and values there is nothing here worth hiding.
  Widget _objectiveCard(Map<String, dynamic> o) {
    final krs = (o['key_results'] as List).cast<Map<String, dynamic>>();
    final archived = o['status'] == 'archived';
    return AppCard(
      deeper: archived,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _objectiveRow(o, krs, archived),
          if (krs.isEmpty) ...[
            const AppRule(),
            _hint('No key results yet — long-press the objective to add one.'),
          ],
          for (final k in krs) ...[
            const AppRule(),
            _krRow(k),
          ],
        ],
      ),
    );
  }

  Widget _objectiveRow(
      Map<String, dynamic> o, List<Map<String, dynamic>> krs, bool archived) {
    return InkWell(
      onLongPress: () => showObjectiveMenu(
        context,
        objective: o,
        keyResults: krs,
        onChanged: _load,
        onDeleted: _load,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kTapTarget),
        child: Padding(
          padding: const EdgeInsets.all(kGapMd),
          child: Row(
            children: [
              Expanded(
                child: Text(o['title'],
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: archived
                        ? kTypeObjective.copyWith(color: kInkSoft)
                        : kTypeObjective),
              ),
              if (archived) ...[
                const SizedBox(width: kGapSm),
                _archivedBadge(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _archivedBadge() => Container(
        padding: const EdgeInsets.symmetric(horizontal: kGapSm, vertical: 2),
        decoration: BoxDecoration(
          color: kTrack,
          borderRadius: BorderRadius.circular(kRadiusChip),
        ),
        child: Text('ARCHIVED',
            style: kTypeAreaLabel.copyWith(fontSize: 10, color: kInkSoft)),
      );

  /// A key result is its title and nothing else. Tapping opens the form that
  /// holds its target — on a page about definitions, the definition is one tap
  /// away rather than behind a menu.
  ///
  /// `minWidth` is what makes the whole row the target rather than just the
  /// words: the card's Column aligns its children to the start, so a bare Text
  /// claims only its own width and the empty space beside a short title would
  /// swallow the tap.
  Widget _krRow(Map<String, dynamic> k) {
    return InkWell(
      onTap: () => _editKr(k),
      onLongPress: () => _krMenu(k),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
            minHeight: kTapTarget, minWidth: double.infinity),
        child: Padding(
          padding: const EdgeInsets.all(kGapMd),
          // A step down in ink as well as in size and weight. Everywhere else
          // the two levels are told apart by a bar's thickness and a value
          // cell; this page has neither, so the ink ramp does the whole job.
          child: Text(k['title'],
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: kTypeKr.copyWith(color: kInkSoft)),
        ),
      ),
    );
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

  Future<void> _editKr(Map<String, dynamic> k) async {
    final changed = await Navigator.push<bool>(
        context, MaterialPageRoute(builder: (_) => KrEditScreen(kr: k)));
    if (changed == true) _load();
  }

  Future<void> _confirmDeleteKr(Map<String, dynamic> k) async {
    if (!await confirmDelete(context,
        title: kDeleteKrTitle, message: deleteKrMessage(k['title']))) {
      return;
    }
    await DBHelper().deleteKeyResult(k['id']);
    _load();
  }
}
