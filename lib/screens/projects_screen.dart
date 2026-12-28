import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../files.dart';

import '../models.dart';
import '../storage.dart';
import 'project_info_screen.dart';
import 'plan_screen.dart';

class ProjectsScreen extends StatefulWidget {
  const ProjectsScreen({super.key});

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen> {
  List<Project>? _projects;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await Storage.loadAll();
    if (!mounted) return;
    setState(() => _projects = p);
    final msgs = [
      if (Storage.recovered.isNotEmpty)
        'Restored from backup: ${Storage.recovered.join(', ')}',
      if (Storage.quarantined.isNotEmpty)
        '${Storage.quarantined.length} damaged project file(s) could not be opened '
            'and were set aside (projects/_corrupt).',
    ];
    if (msgs.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(msgs.join('\n')), duration: const Duration(seconds: 8)));
    }
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _shareFile(String path, String subject) async {
    await SharePlus.instance.share(ShareParams(
      files: [XFile(path, mimeType: 'application/json')],
      subject: subject,
    ));
  }

  Future<void> _exportOne(Project p) async {
    final f = await Storage.exportProject(p);
    await _shareFile(f.path, '${p.name} – MeasurePlan project');
  }

  Future<void> _backupAll() async {
    final list = _projects ?? [];
    if (list.isEmpty) {
      _toast('There are no projects to back up yet.');
      return;
    }
    final f = await Storage.exportAll(list);
    await _shareFile(f.path, 'MeasurePlan backup (${list.length} projects)');
  }

  Future<void> _import() async {
    String? text;
    try {
      text = await NativeFiles.pickText();
    } catch (e) {
      _toast('$e');
      return;
    }
    if (text == null) return;
    try {
      final incoming = Storage.parseImport(text);
      final ids = {for (final p in _projects ?? <Project>[]) p.id};
      final n = await Storage.importProjects(incoming, ids);
      await _load();
      _toast(n == 1 ? '1 project imported' : '$n projects imported');
    } on FormatException {
      _toast('This file is not a MeasurePlan project (.mplan).');
    } catch (e) {
      _toast('Import failed: $e');
    }
  }

  Future<void> _new() async {
    final last = _projects?.isNotEmpty == true ? _projects!.first : null;
    final p = Project(
      engineer: last?.engineer ?? '',
      wallThickness: last?.wallThickness ?? 12,
      paper: last?.paper ?? 'A3',
      unit: last?.unit ?? 'm',
    );
    final ok = await Navigator.push<bool>(context,
        MaterialPageRoute(builder: (_) => ProjectInfoScreen(project: p, isNew: true)));
    if (ok != true) return;
    await Storage.save(p);
    await _open(p);
  }

  Future<void> _open(Project p) async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => PlanScreen(project: p)));
    _load();
  }

  Future<void> _menu(Project p) async {
    final a = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.ios_share),
              title: const Text('Export project file (.mplan)'),
              onTap: () => Navigator.pop(c, 'export')),
          ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Duplicate'),
              onTap: () => Navigator.pop(c, 'dup')),
          ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('Delete', style: TextStyle(color: Colors.red)),
              onTap: () => Navigator.pop(c, 'del')),
        ]),
      ),
    );
    if (a == 'export') {
      await _exportOne(p);
    } else if (a == 'dup') {
      final c = Project.fromJson(p.toJson())
        ..id = newId()
        ..name = '${p.name} (copy)';
      await Storage.save(c);
      _load();
    } else if (a == 'del') {
      if (!mounted) return;
      final sure = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Delete project?'),
          content: Text('"${p.name}" will be deleted permanently.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
          ],
        ),
      );
      if (sure == true) {
        await Storage.delete(p);
        _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = (_projects ?? [])
        .where((p) =>
            _query.isEmpty ||
            '${p.name} ${p.client} ${p.address}'
                .toLowerCase()
                .contains(_query.toLowerCase()))
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('MeasurePlan'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'import') _import();
              if (v == 'backup') _backupAll();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'import', child: Text('Import project / backup')),
              PopupMenuItem(value: 'backup', child: Text('Back up all projects')),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _new,
        icon: const Icon(Icons.add),
        label: const Text('New project'),
      ),
      body: _projects == null
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: TextField(
                  decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search), hintText: 'Search projects'),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? const Center(
                        child: Padding(
                        padding: EdgeInsets.all(32),
                        child: Text(
                          'No projects yet.\nTap "New project" to start measuring.',
                          textAlign: TextAlign.center,
                        ),
                      ))
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 96),
                        itemCount: list.length,
                        itemBuilder: (c, i) {
                          final p = list[i];
                          return ListTile(
                            leading: const CircleAvatar(child: Icon(Icons.home_work_outlined)),
                            title: Text(p.name),
                            subtitle: Text([
                              if (p.client.isNotEmpty) p.client,
                              '${p.rooms.length} rooms',
                              '${p.totalArea.toStringAsFixed(2)} m²',
                            ].join(' · ')),
                            trailing: IconButton(
                                icon: const Icon(Icons.more_vert),
                                onPressed: () => _menu(p)),
                            onTap: () => _open(p),
                            onLongPress: () => _menu(p),
                          );
                        },
                      ),
              ),
            ]),
    );
  }
}
