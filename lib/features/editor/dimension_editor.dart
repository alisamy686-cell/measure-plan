import 'package:flutter/material.dart';

import '../../core/app_settings.dart';
import '../../core/commands/project_commands.dart';
import '../../core/geometry/polygon_edit.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models.dart';
import 'editor_core.dart';

/// Inline length editor for one wall, docked above the keyboard (V2 §2.2).
/// Shows the value, unit, where the value came from and, only when the two
/// rules give different results, a choice of what moves.
class DimensionEditor extends StatefulWidget {
  final Project project;
  final Room room;
  final int wall;
  final VoidCallback onClose;
  final void Function(String message) onError;

  const DimensionEditor({
    super.key,
    required this.project,
    required this.room,
    required this.wall,
    required this.onClose,
    required this.onError,
  });

  @override
  State<DimensionEditor> createState() => _DimensionEditorState();
}

class _DimensionEditorState extends State<DimensionEditor> {
  static bool _metres = false; // remembered for the session
  static LengthPolicy _policy = LengthPolicy.keepAngles;
  late final TextEditingController _c;
  String? _error;

  Room get r => widget.room;
  Wall get w => r.walls[widget.wall];

  String _fmt(double cm) {
    if (_metres) {
      final m = cm / 100;
      return m.toStringAsFixed(m == (m * 100).roundToDouble() / 100 ? 2 : 3);
    }
    return cm == cm.roundToDouble() ? cm.toStringAsFixed(0) : cm.toStringAsFixed(1);
  }

  @override
  void initState() {
    super.initState();
    _c = TextEditingController(text: _fmt(w.length));
    _c.selection = TextSelection(baseOffset: 0, extentOffset: _c.text.length);
  }

  @override
  void didUpdateWidget(covariant DimensionEditor old) {
    super.didUpdateWidget(old);
    if (old.wall != widget.wall || old.room != widget.room) {
      _c.text = _fmt(w.length);
      _c.selection = TextSelection(baseOffset: 0, extentOffset: _c.text.length);
      _error = null;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  List<LengthPolicy> get _policies {
    final g = RoomGeom.of(r, widget.project);
    if (!g.closed) return const [];
    if (r.isPolygon) return lengthPolicies(r, widget.wall);
    // a walk room is converted first; the choice is the same
    final probe = Room.fromJson(r.toJson());
    convertToPolygon(probe);
    return lengthPolicies(probe, widget.wall);
  }

  void _apply() {
    final cm = parseLength(_c.text, metres: _metres);
    if (cm == null) {
      setState(() => _error = 'Enter a length, for example ${_metres ? '4.25' : '425'}.');
      return;
    }
    if (cm > 100000) {
      setState(() => _error = 'That is more than 1 km.');
      return;
    }
    final pols = _policies;
    final policy = pols.contains(_policy) ? _policy : (pols.isEmpty ? LengthPolicy.moveCorner : pols.first);
    final err = ProjectCommands(widget.project).setWallLength(r.id, widget.wall, cm, policy);
    if (err != null) {
      setState(() => _error = err);
      widget.onError(err);
      return;
    }
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final pro = AppSettings.instance.isPro;
    final pols = _policies;
    final typed = parseLength(_c.text, metres: _metres);
    return Material(
      color: AppColors.surface1,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text('${r.name} · wall W${widget.wall + 1}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title),
              ),
              Text(ProjectCommands.sourceLabel(w), style: AppText.caption.copyWith(color: AppColors.goldLight)),
              IconButton(tooltip: 'Cancel', icon: const Icon(Icons.close), onPressed: widget.onClose),
            ]),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: TextField(
                  key: const Key('dimField'),
                  controller: _c,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.done,
                  style: AppText.numeric.copyWith(fontSize: 22),
                  decoration: InputDecoration(
                    suffixText: _metres ? 'm' : 'cm',
                    errorText: _error,
                    helperText: _metres && typed != null ? '= ${typed.toStringAsFixed(1)} cm' : null,
                  ),
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: (_) => _apply(),
                ),
              ),
              const SizedBox(width: 8),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('cm')),
                  ButtonSegment(value: true, label: Text('m')),
                ],
                selected: {_metres},
                onSelectionChanged: (v) {
                  final cm = parseLength(_c.text, metres: _metres);
                  setState(() {
                    _metres = v.first;
                    if (cm != null) _c.text = _fmt(cm);
                  });
                },
              ),
            ]),
            if (pols.length > 1) ...[
              const SizedBox(height: 8),
              Text(pro ? 'Length policy' : 'When this wall changes:', style: AppText.caption),
              const SizedBox(height: 4),
              Wrap(spacing: 8, children: [
                ChoiceChip(
                  label: Text(pro ? 'Keep angles' : 'Keep the room shape'),
                  selected: _policy == LengthPolicy.keepAngles,
                  onSelected: (_) => setState(() => _policy = LengthPolicy.keepAngles),
                ),
                ChoiceChip(
                  label: Text(pro ? 'Move end corner' : 'Move one corner only'),
                  selected: _policy == LengthPolicy.moveCorner,
                  onSelected: (_) => setState(() => _policy = LengthPolicy.moveCorner),
                ),
              ]),
            ],
            const SizedBox(height: 6),
            Row(children: [
              const Spacer(),
              TextButton(onPressed: widget.onClose, child: const Text('Cancel')),
              const SizedBox(width: 8),
              FilledButton(key: const Key('dimApply'), onPressed: _apply, child: const Text('Apply')),
            ]),
          ]),
        ),
      ),
    );
  }
}
