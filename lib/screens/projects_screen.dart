import 'package:flutter/material.dart';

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
    if (mounted) setState(() => _projects = p);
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
    if (a == 'dup') {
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
      appBar: AppBar(title: const Text('MeasurePlan')),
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
