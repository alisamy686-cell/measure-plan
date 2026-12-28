import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_settings.dart';
import '../../core/commands/project_commands.dart';
import '../../core/geometry/polygon_edit.dart';
import '../../core/history.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../drawing.dart';
import '../../models.dart';
import '../../screens/room_editor_screen.dart' show previewProject;
import '../../widgets/plan_painter.dart';
import '../editor/editor_core.dart' show parseLength;
import 'ar_survey.dart';

/// Review of an AR-surveyed room before it is used (V2 §4.B): wall list with
/// AR length and quality, area/perimeter, warnings, corrections (ordinary
/// commands, provenance kept) and a tape reference per wall for the log.
class SurveyReviewScreen extends StatefulWidget {
  final Project project;
  final Room room;
  final Survey survey;
  const SurveyReviewScreen({super.key, required this.project, required this.room, required this.survey});

  @override
  State<SurveyReviewScreen> createState() => _SurveyReviewScreenState();
}

class _SurveyReviewScreenState extends State<SurveyReviewScreen> {
  Project get p => widget.project;
  Room get r => widget.room;
  int? _active;
  final Map<String, TextEditingController> _tc = {};

  @override
  void dispose() {
    for (final c in _tc.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> get _tape {
    final s = r.survey ??= <String, dynamic>{};
    final t = s['tape'];
    if (t is Map<String, dynamic>) return t;
    return s['tape'] = <String, dynamic>{};
  }

  Color _qColor(SurveyQuality q) => switch (q) {
        SurveyQuality.high => AppColors.success,
        SurveyQuality.verify => AppColors.warning,
        SurveyQuality.low => AppColors.error,
      };

  Future<void> _correct(int i) async {
    final g = RoomGeom.of(r, p);
    final c = TextEditingController(text: g.edgeLen(i).toStringAsFixed(1));
    final v = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Correct W${i + 1}'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(suffixText: 'cm', helperText: 'The AR value is kept in the history.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Apply')),
        ],
      ),
    );
    if (v == null) return;
    final cm = parseLength(v, metres: false);
    if (cm == null) return;
    final pols = lengthPolicies(r, i);
    final err = ProjectCommands(p).setWallLength(r.id, i, cm,
        pols.contains(LengthPolicy.keepAngles) ? LengthPolicy.keepAngles : LengthPolicy.moveCorner);
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
    setState(() {});
  }

  Future<void> _exportLog() async {
    final dir = await getTemporaryDirectory();
    final safe = r.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
    final f = File('${dir.path}/survey_${safe.isEmpty ? 'room' : safe}.json');
    await f.writeAsString(surveyLog(p, r));
    await SharePlus.instance.share(ShareParams(
      files: [XFile(f.path, mimeType: 'application/json')],
      subject: '${p.name} – ${r.name} survey log',
    ));
  }

  Future<void> _discard() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Discard this survey?'),
        content: const Text('The room is removed from the plan. You can undo it on the plan.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Discard')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    ProjectCommands(p).deleteRoom(r.id);
    Navigator.pop(context, false);
  }

  @override
  Widget build(BuildContext context) {
    final pro = AppSettings.instance.isPro;
    final g = RoomGeom.of(r, p);
    final prev = previewProject(p, r);
    final pg = RoomGeom.of(prev.rooms.first, prev);
    final drawing = buildDrawing(prev, overallDims: false);
    final warnings = surveyWarnings(widget.survey, r);
    return Scaffold(
      appBar: AppBar(
        title: Text('Review: ${r.name}'),
        actions: [
          IconButton(tooltip: 'Export survey log', icon: const Icon(Icons.ios_share), onPressed: _exportLog),
        ],
      ),
      body: Column(children: [
        SizedBox(
          height: 220,
          child: LayoutBuilder(
            builder: (c, cons) => Container(
              color: AppColors.canvas,
              child: CustomPaint(
                size: cons.biggest,
                painter: PlanPainter(
                  drawing: drawing,
                  view: fitMatrix(drawing.bounds.inflate(40), cons.biggest, pad: 12),
                  showWallNumbers: true,
                  numbered: pg,
                  highlightWall: _active,
                ),
              ),
            ),
          ),
        ),
        Material(
          color: AppColors.surface1,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(children: [
              Expanded(
                child: Text(g.closed ? '${g.area.toStringAsFixed(2)} m²  ·  perimeter ${p.fmtLen(g.perimeter)}' : 'Not closed',
                    style: AppText.bodyStrong),
              ),
              Text('${r.walls.length} walls', style: AppText.caption),
            ]),
          ),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
            for (final w in warnings)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.warning_amber, color: AppColors.warning),
                title: Text(w),
              ),
            if (warnings.isNotEmpty) const Divider(),
            Text(
                pro
                    ? 'AR lengths are field values. Quality is a rule (steadiness, distance, floor), not an accuracy figure.'
                    : 'Check the walls marked in orange or red with a tape before you use the plan.',
                style: AppText.caption),
            const SizedBox(height: 8),
            for (var i = 0; i < r.walls.length; i++) _wallRow(i, g, pro),
          ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(children: [
              Expanded(
                child: OutlinedButton(onPressed: _discard, child: const Text('Discard')),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton(
                    key: const Key('useSurvey'),
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Use this room')),
              ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _wallRow(int i, RoomGeom g, bool pro) {
    final w = r.walls[i];
    final ar = w.measured;
    final q = qualityOf(ar?.quality);
    final cur = g.closed ? g.edgeLen(i) : w.length;
    final corrected = ar != null && (cur - ar.value).abs() > 0.05;
    final tape = _tape[w.id];
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(children: [
          SizedBox(width: 40, child: Text('W${i + 1}', style: AppText.bodyStrong)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(corrected ? '${cur.toStringAsFixed(1)} cm  (AR ${ar.value.toStringAsFixed(1)})' : '${cur.toStringAsFixed(1)} cm',
                  style: AppText.numeric),
              const SizedBox(height: 4),
              Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                      color: _qColor(q).withValues(alpha: 0.18), borderRadius: BorderRadius.circular(8)),
                  child: Text(qualityLabel(q, pro: pro), style: AppText.caption.copyWith(color: _qColor(q))),
                ),
                if (corrected) ...[
                  const SizedBox(width: 6),
                  Text(ProjectCommands.sourceName(w.source ?? MeasureSource.arMeasured), style: AppText.caption),
                ],
              ]),
            ]),
          ),
          SizedBox(
            width: 92,
            child: TextField(
              key: Key('tape$i'),
              controller: _tc.putIfAbsent(
                  w.id, () => TextEditingController(text: tape is num ? tape.toStringAsFixed(1) : '')),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(isDense: true, labelText: 'Tape', suffixText: 'cm'),
              onTap: () => setState(() => _active = i),
              onSubmitted: (v) => _setTape(w, v),
              onChanged: (v) => _setTape(w, v, rebuild: false),
            ),
          ),
          IconButton(tooltip: 'Correct length', icon: const Icon(Icons.edit_outlined), onPressed: () => _correct(i)),
        ]),
      ),
    );
  }

  void _setTape(Wall w, String v, {bool rebuild = true}) {
    final cm = parseLength(v, metres: false);
    if (cm == null) {
      _tape.remove(w.id);
    } else {
      _tape[w.id] = cm;
    }
    History.of(p).checkpoint('Tape reference', mergeKey: 'tape:${r.id}');
    if (rebuild) setState(() {});
  }
}
