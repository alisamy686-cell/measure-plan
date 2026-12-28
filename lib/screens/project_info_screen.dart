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
      ..unit = _unit;
    p.updated = DateTime.now();
    AppSettings.instance.rememberEngineer(p.engineer);
    Navigator.pop(context, true);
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
