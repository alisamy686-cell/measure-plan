import 'package:flutter/material.dart';

import '../core/app_settings.dart';
import '../models.dart';

class ProjectInfoScreen extends StatefulWidget {
  final Project project;
  final bool isNew;
  const ProjectInfoScreen({super.key, required this.project, this.isNew = false});

  @override
  State<ProjectInfoScreen> createState() => _ProjectInfoScreenState();
}

class _ProjectInfoScreenState extends State<ProjectInfoScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.project.name);
  late final _address = TextEditingController(text: widget.project.address);
  late final _client = TextEditingController(text: widget.project.client);
  late final _engineer = TextEditingController(text: widget.project.engineer);
  late final _dwg = TextEditingController(text: widget.project.drawingNo);
  late final List<Revision> _revs = [...widget.project.revisions];
  late final _north =
      TextEditingController(text: widget.project.northAngle.toStringAsFixed(0));
  late final _thick =
      TextEditingController(text: widget.project.wallThickness.toStringAsFixed(0));
  late DateTime _date = widget.project.date;
  late String _paper = widget.project.paper;
  late String _unit = widget.project.unit;

  void _save() {
    if (!_form.currentState!.validate()) return;
    final p = widget.project
      ..name = _name.text.trim()
      ..address = _address.text.trim()
      ..client = _client.text.trim()
      ..engineer = _engineer.text.trim()
      ..northAngle = double.tryParse(_north.text) ?? 0
      ..wallThickness = double.tryParse(_thick.text) ?? 12
      ..date = _date
      ..paper = _paper
      ..unit = _unit
      ..drawingNo = _dwg.text.trim()
      ..revisions = _revs;
    p.updated = DateTime.now();
    AppSettings.instance.rememberEngineer(p.engineer);
    Navigator.pop(context, true);
  }

  Future<void> _addRevision() async {
    final next = _revs.isEmpty
        ? 'A'
        : String.fromCharCode((_revs.last.no.codeUnitAt(0) + 1).clamp(65, 90));
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Revision $next'),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'What changed?', hintText: 'e.g. Kitchen re-measured'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok == true) {
      setState(() => _revs.add(Revision(no: next, by: _engineer.text.trim(), description: c.text.trim())));
    }
  }

  String? _num(String? v) =>
      double.tryParse(v ?? '') == null ? 'Enter a number' : null;

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? 'New project' : 'Project info'),
        actions: [TextButton(onPressed: _save, child: const Text('SAVE'))],
      ),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          TextFormField(
            controller: _name,
            autofocus: widget.isNew,
            decoration: const InputDecoration(labelText: 'Project name *'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
          ),
          gap,
          TextFormField(
              controller: _client,
              decoration: const InputDecoration(labelText: 'Client')),
          gap,
          TextFormField(
              controller: _address,
              decoration: const InputDecoration(labelText: 'Address / unit no.')),
          gap,
          TextFormField(
              controller: _engineer,
              decoration: const InputDecoration(labelText: 'Surveyed by (engineer)')),
          gap,
          InkWell(
            onTap: () async {
              final d = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(2000),
                  lastDate: DateTime(2100));
              if (d != null) setState(() => _date = d);
            },
            child: InputDecorator(
              decoration: const InputDecoration(labelText: 'Survey date'),
              child: Text(
                  '${_date.day.toString().padLeft(2, '0')}/${_date.month.toString().padLeft(2, '0')}/${_date.year}'),
            ),
          ),
          gap,
          Row(children: [
            Expanded(
              child: TextFormField(
                controller: _thick,
                keyboardType: TextInputType.number,
                validator: _num,
                decoration: const InputDecoration(
                    labelText: 'Default wall thickness', suffixText: 'cm'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                controller: _north,
                keyboardType: const TextInputType.numberWithOptions(signed: true),
                validator: _num,
                decoration: const InputDecoration(
                    labelText: 'North direction', suffixText: '°',
                    helperText: 'Clockwise from top of plan'),
              ),
            ),
          ]),
          gap,
          if (AppSettings.instance.isPro) ...[
            TextFormField(
                controller: _dwg,
                decoration: const InputDecoration(
                    labelText: 'Drawing number', hintText: 'e.g. AMX-012-A-101')),
            gap,
            Row(children: [
              const Expanded(child: Text('Revisions')),
              TextButton.icon(
                onPressed: _addRevision,
                icon: const Icon(Icons.add),
                label: const Text('Add revision'),
              ),
            ]),
            for (final r in _revs.reversed)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(radius: 14, child: Text(r.no)),
                title: Text(r.description.isEmpty ? 'Revision ${r.no}' : r.description),
                subtitle: Text('${r.date.day}/${r.date.month}/${r.date.year}'
                    '${r.by.isEmpty ? '' : ' · ${r.by}'}'),
                trailing: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _revs.remove(r)),
                ),
              ),
            gap,
          ],
          const Text('Paper size'),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'A4', label: Text('A4')),
              ButtonSegment(value: 'A3', label: Text('A3')),
            ],
            selected: {_paper},
            onSelectionChanged: (s) => setState(() => _paper = s.first),
          ),
          gap,
          const Text('Dimensions on drawing'),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'm', label: Text('Metres (3.45)')),
              ButtonSegment(value: 'cm', label: Text('Centimetres (345)')),
            ],
            selected: {_unit},
            onSelectionChanged: (s) => setState(() => _unit = s.first),
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: Text(widget.isNew ? 'Create' : 'Save')),
        ]),
      ),
    );
  }
}
