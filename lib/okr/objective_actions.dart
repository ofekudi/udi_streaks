import 'package:flutter/material.dart';

import '../db_helper.dart';
import '../ui/kit.dart';
import 'okr_screens.dart';

/// Everything you can do *to* an objective, in one place.
///
/// Two surfaces offer it — a tile's long-press on the OKR grid, and the
/// objective screen's app bar — because the thing you act on is reachable from
/// both, and one of them being a shortcut to the other is not a reason to write
/// the sheet twice. The five actions and their copy have to stay identical, so
/// they live here rather than in either caller.
///
/// [onChanged] fires when the objective or its key results were written and the
/// caller should reload. [onDeleted] fires instead when the objective itself is
/// gone — a screen showing it must leave, a grid holding it need only reload.
Future<void> showObjectiveMenu(
  BuildContext context, {
  required Map<String, dynamic> objective,
  required List<Map<String, dynamic>> keyResults,
  required VoidCallback onChanged,
  required VoidCallback onDeleted,
}) {
  final id = objective['id'] as String;
  final title = objective['title'] as String;
  final archived = objective['status'] == 'archived';

  Future<void> addKr() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => KrEditScreen(objectiveId: id)),
    );
    if (created == true) onChanged();
  }

  Future<void> rename() async {
    final next =
        await promptText(context, title: 'Rename objective', initial: title);
    if (next == null || next.isEmpty) return;
    await DBHelper().updateObjective(id, title: next);
    onChanged();
  }

  Future<void> reorderKrs() async {
    final ids =
        await showReorderSheet(context, title: 'Reorder key results', entries: [
      for (final k in keyResults) (k['id'] as String, k['title'] as String),
    ]);
    if (ids == null) return;
    await DBHelper().reorderKeyResults(ids);
    onChanged();
  }

  Future<void> setStatus(String status) async {
    await DBHelper().updateObjectiveStatus(id, status);
    onChanged();
  }

  Future<void> confirmDeleteObjective() async {
    final ok = await confirmDelete(context,
        title: 'Delete objective',
        message: 'Delete "$title" and its key results?');
    if (!ok) return;
    await DBHelper().deleteObjective(id);
    onDeleted();
  }

  return showActionSheet(context, title: title, actions: [
    SheetAction(icon: Icons.add, label: 'Add key result', onTap: addKr),
    SheetAction(
        icon: Icons.drive_file_rename_outline,
        label: 'Rename',
        onTap: rename),
    if (keyResults.length > 1)
      SheetAction(
          icon: Icons.swap_vert,
          label: 'Reorder key results',
          onTap: reorderKrs),
    // Archiving is per-objective; *closing* a quarter is the period-wide flow.
    if (archived)
      SheetAction(
          icon: Icons.unarchive_outlined,
          label: 'Reopen',
          onTap: () => setStatus('active'))
    else
      SheetAction(
          icon: Icons.archive_outlined,
          label: 'Archive',
          onTap: () => setStatus('archived')),
    SheetAction(
        icon: Icons.delete_outline,
        label: 'Delete',
        destructive: true,
        onTap: confirmDeleteObjective),
  ]);
}
