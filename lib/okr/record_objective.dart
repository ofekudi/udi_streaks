import 'package:flutter/material.dart';

import '../db_helper.dart';
import '../ui/kit.dart';
import 'log_value.dart';
import 'objective_actions.dart';
import 'okr_screens.dart';
import 'rollup.dart';
import 'rows.dart';

/// What the value may claim on the title's line. Wide enough for a number
/// carrying both a target and a unit (`3x10 / 3x12 reps`) at `dense`.
const double _kValueWidth = 140;

/// What the field claims on the bar's line — narrower than the value above it,
/// because what gets typed is short (`85`, `3x12`, `10,9,8`) and the room it
/// gives up goes to the bar.
const double _kFieldWidth = 92;

/// The height of the second row on both sides, so the bar centres against the
/// field rather than sitting at the top of it.
const double _kControlHeight = 40;

/// One objective: where it stands, and every key result fillable at once.
///
/// **The page reads and writes with one set of rows**, because the two are the
/// same glance — you decide what to log by looking at where a key result is.
/// Each row is the tree's own two-line row with the field on the bar's line.
///
/// Its own summary is the first row of the same card, above the first rule, and
/// it reserves an empty field column so its `kBarThick` bar ends on exactly the
/// right edge every `kBarThin` bar below it does. Length is what makes two
/// scores on one 0..1 scale comparable, so the objective's bar may be taller
/// than its children's but never longer. The empty column also says something
/// true: you log into key results, never into an objective.
///
/// Filling is objective-scoped: a workout is every key result under one
/// objective, not rows scattered through everything. Every value key result
/// holds its own text until one commit writes them all, and a blank field is a
/// key result you didn't do — which is why there is no selection step.
class RecordObjectiveScreen extends StatefulWidget {
  final Map<String, dynamic> objective;

  /// Fired on every successful log with the row that took it, so the tab that
  /// opened Record can land on what was recorded. Forwarded straight through
  /// from [RecordScreen].
  final void Function(Map<String, dynamic> kr)? onLogged;

  const RecordObjectiveScreen(
      {super.key, required this.objective, this.onLogged});

  @override
  State<RecordObjectiveScreen> createState() => _RecordObjectiveScreenState();
}

class _RecordObjectiveScreenState extends State<RecordObjectiveScreen> {
  List<Map<String, dynamic>> _krs = [];
  bool _loading = true;

  /// The objective as this page currently states it. Seeded from the row that
  /// opened the page, then kept current by [_load] — a rename has to reach the
  /// app bar, and the summary bar has to move the moment a value is logged.
  late Map<String, dynamic> _objective = {...widget.objective};

  String get _id => _objective['id'] as String;
  String get _title => _objective['title'] as String;
  bool get _archived => _objective['status'] == 'archived';

  /// One controller per value key result, by id. Kept for the visit only —
  /// nothing here is persisted, and leaving with text in it asks first.
  final Map<String, TextEditingController> _fields = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final krs = await DBHelper().getKeyResultsWithProgress(
      _id,
      objective: _objective,
    );
    if (!mounted) return;
    final live = {for (final k in krs) k['id'] as String};
    setState(() {
      _krs = krs;
      // The rollup is folded from the rows just read, the same rule the tree
      // and the grid use, so the bar can never disagree with what's under it.
      _objective = {..._objective, 'score': weightedScore(krs)};
      _loading = false;
      // A row can be deleted from its long-press sheet mid-visit.
      for (final id in _fields.keys.toList()) {
        if (!live.contains(id)) _fields.remove(id)!.dispose();
      }
    });
  }

  bool _isCount(Map<String, dynamic> k) => k['aggregation'] == 'COUNT';

  /// The key results that take a typed value. A COUNT doesn't: its tap is the
  /// record, so it has nothing pending.
  Iterable<Map<String, dynamic>> get _valueKrs =>
      _krs.where((k) => !_isCount(k));

  /// The commit bar's count and the exit guard both read every field, so a
  /// keystroke in any one of them rebuilds the page.
  TextEditingController _fieldFor(String id) => _fields.putIfAbsent(id, () {
        final c = TextEditingController();
        c.addListener(() {
          if (mounted) setState(() {});
        });
        return c;
      });

  String _textFor(Map<String, dynamic> k) =>
      _fields[k['id']]?.text.trim() ?? '';

  int get _filled => _valueKrs.where((k) => _textFor(k).isNotEmpty).length;

  Future<void> _bump(Map<String, dynamic> k) async {
    await bumpKr(k);
    widget.onLogged?.call(k);
    _load();
  }

  /// Writes every filled field, one measurement each. A row whose text doesn't
  /// parse keeps it, so the pass can be fixed rather than retyped.
  Future<void> _logAll() async {
    final pending = [
      for (final k in _valueKrs)
        if (_textFor(k).isNotEmpty) k,
    ];
    if (pending.isEmpty) return;
    var rejected = false;
    for (final k in pending) {
      if (await logKrValue(k, _textFor(k))) {
        _fields[k['id']]?.clear();
        widget.onLogged?.call(k);
      } else {
        rejected = true;
      }
    }
    if (!mounted) return;
    if (rejected) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text(kLogValueHelp)));
    }
    FocusScope.of(context).unfocus();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _filled == 0,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        final count = _filled;
        if (await confirmDiscard(context,
            title:
                'Discard $count unlogged ${count == 1 ? 'value' : 'values'}?')) {
          navigator.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
              icon: const Icon(Icons.more_vert),
              // The sheet, not a popup menu: it names its subject and renders
              // Delete in kDanger, which a PopupMenuItem does neither of.
              onPressed: _objectiveMenu,
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding:
                    const EdgeInsets.fromLTRB(kGapSm, kGapMd, kGapSm, kGapMd),
                children: [
                  if (_objective['area_name'] case final String area)
                    _areaLine(area),
                  AppCard(
                    deeper: _archived,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _summaryRow(),
                        for (var i = 0; i < _krs.length; i++) ...[
                          const AppRule(),
                          _row(_krs[i]),
                        ],
                      ],
                    ),
                  ),
                  if (_krs.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: kGapXl),
                      child: EmptyState(Icons.flag_outlined,
                          'No key results yet — add one from the menu'),
                    ),
                ],
              ),
        bottomNavigationBar:
            _loading || _valueKrs.isEmpty ? null : _commitBar(),
      ),
    );
  }

  /// Which area this objective sits in. The grid's tile can only wear the
  /// area's emoji, so this is the one place on the doing side the area is named
  /// — and it's what tells two areas sharing an emoji apart.
  Widget _areaLine(String area) => Padding(
        padding: const EdgeInsets.fromLTRB(kGapMd, 0, kGapMd, kGapSm),
        child: Text(
            '${(_objective['area_icon'] as String?) ?? kAreaIconFallback}  $area',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: kTypeMeta),
      );

  /// The objective's own row: title and percent on the first line, its rollup
  /// bar on the second. Gestureless — its actions are in the app bar, and
  /// nothing here is tappable.
  ///
  /// The second line reserves an empty [_kFieldWidth] where a key result puts
  /// its field, so this bar ends where every bar below it does. It is thicker,
  /// never longer.
  Widget _summaryRow() {
    final score = _objective['score'] as double?;
    return Padding(
      padding: const EdgeInsets.all(kGapMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(_title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _archived
                        ? kTypeObjective.copyWith(color: kInkSoft)
                        : kTypeObjective),
              ),
              const SizedBox(width: kGapSm),
              if (score != null)
                Text(fmtPct(score),
                    style: kTypeMetaNum.copyWith(
                        color: kInk, fontWeight: FontWeight.w700)),
            ],
          ),
          if (_archived) _archivedBadge(),
          const SizedBox(height: kGapSm),
          Row(
            children: [
              Expanded(
                child: ScoreBar(score ?? 0, label: _title, height: kBarThick),
              ),
              const SizedBox(width: kGapMd),
              // Empty on purpose: the column a key result types into.
              const SizedBox(width: _kFieldWidth),
            ],
          ),
        ],
      ),
    );
  }

  /// A badge, not a line of prose: bare text below a title reads as part of it.
  Widget _archivedBadge() => Container(
        margin: const EdgeInsets.only(top: kGapXs),
        padding: const EdgeInsets.symmetric(horizontal: kGapSm, vertical: 2),
        decoration: BoxDecoration(
          color: kTrack,
          borderRadius: BorderRadius.circular(kRadiusChip),
        ),
        child: Text('ARCHIVED',
            style: kTypeAreaLabel.copyWith(fontSize: 10, color: kInkSoft)),
      );

  /// Its own surface, closed by a hairline, so the button is separated from the
  /// list scrolling behind it.
  Widget _commitBar() => DecoratedBox(
        decoration: const BoxDecoration(
          color: kCard,
          border: Border(top: BorderSide(color: kHairline)),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(kGapMd),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _filled == 0 ? null : _logAll,
                child: Text(_filled == 0 ? 'Log' : 'Log $_filled'),
              ),
            ),
          ),
        ),
      );

  /// Two lines, right-aligned into a column of controls: the title over the bar
  /// it measures, the value over the field that changes it.
  ///
  /// Two rows rather than two columns, because the value and the field want
  /// different widths — the value needs room for `3x10 / 3x12 reps`, while what
  /// gets typed is short, and every dp the field gives up goes to the bar. They
  /// still read as one column: both end on the card's right edge.
  ///
  /// Tapping the row opens the key result; the field and the `+1` take their own
  /// taps.
  Widget _row(Map<String, dynamic> k) {
    final score = k['score'] as double?;
    final title = k['title'] as String;
    return InkWell(
      onTap: () => _open(k),
      onLongPress: () => _menu(k),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kTapTarget),
        child: Padding(
          padding: const EdgeInsets.all(kGapMd),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                // A two-line title and a value carrying a delta must top-align,
                // not centre against each other.
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: kTypeKr),
                  ),
                  const SizedBox(width: kGapSm),
                  KrValueCell(k, maxWidth: _kValueWidth, dense: true),
                ],
              ),
              const SizedBox(height: kGapSm),
              Row(
                children: [
                  Expanded(
                    child: k['target'] == null
                        ? const SizedBox.shrink()
                        : ScoreBar(score ?? 0, label: title, height: kBarThin),
                  ),
                  const SizedBox(width: kGapMd),
                  SizedBox(
                    width: _kFieldWidth,
                    height: _kControlHeight,
                    child: _isCount(k)
                        ? _bumpButton(k)
                        // No unit and no hint: `KrValueCell` states both
                        // directly above it, and the field's own fill is what
                        // says it takes input.
                        : LogValueField(
                            controller: _fieldFor(k['id'] as String),
                            hintText: '',
                            compact: true,
                            onSubmit: _logAll,
                          ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A COUNT's one tap. The same width as the field it stands in for, so the
  /// right-hand column keeps one edge, and labelled in text rather than by a
  /// tooltip, which a touch screen never shows.
  Widget _bumpButton(Map<String, dynamic> k) => SizedBox(
        height: 40,
        child: FilledButton(
          onPressed: () => _bump(k),
          style: FilledButton.styleFrom(
            backgroundColor: kAccentDim,
            foregroundColor: kAccent,
            padding: EdgeInsets.zero,
            minimumSize: const Size(0, 40),
            textStyle: kTypeNumber.copyWith(color: kAccent),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(kRadiusField)),
          ),
          child: const Text('+1'),
        ),
      );

  void _open(Map<String, dynamic> k) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => KrDetailScreen(kr: k)),
    ).then((_) => _load());
  }

  void _menu(Map<String, dynamic> k) {
    showActionSheet(context, title: k['title'], actions: [
      SheetAction(
          icon: Icons.edit_outlined, label: 'Edit', onTap: () => _editKr(k)),
      SheetAction(
          icon: Icons.delete_outline,
          label: 'Delete',
          destructive: true,
          onTap: () => _confirmDelete(k)),
    ]);
  }

  Future<void> _editKr(Map<String, dynamic> k) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => KrEditScreen(kr: k)),
    );
    if (changed == true) _load();
  }

  Future<void> _confirmDelete(Map<String, dynamic> k) async {
    if (!await confirmDelete(context,
        title: kDeleteKrTitle, message: deleteKrMessage(k['title']))) {
      return;
    }
    await DBHelper().deleteKeyResult(k['id']);
    _load();
  }

  // ---------- The objective itself ----------

  /// The shared sheet, in the app bar rather than on a long-press: the summary
  /// above is a static block, and a long-press on something that doesn't
  /// otherwise respond can't be found.
  ///
  /// A rename and an archive have to reach the app bar and the card's tone, so
  /// this re-reads the row rather than only reloading the key results.
  void _objectiveMenu() {
    showObjectiveMenu(
      context,
      objective: _objective,
      keyResults: _krs,
      onChanged: _reloadObjective,
      onDeleted: () => Navigator.of(context).pop(),
    );
  }

  Future<void> _reloadObjective() async {
    final rows = await DBHelper().getObjective(_id);
    if (!mounted) return;
    if (rows != null) setState(() => _objective = {..._objective, ...rows});
    await _load();
  }
}
