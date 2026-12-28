import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_settings.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../drawing.dart';
import '../files.dart';
import '../models.dart';
import '../storage.dart';
import 'project_info_screen.dart';
import 'plan_screen.dart';
import '../widgets/mode_chip.dart';
import '../widgets/plan_painter.dart';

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
      engineer: last?.engineer ?? AppSettings.instance.lastEngineer,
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
              leading: const Icon(Icons.delete_outline, color: AppColors.error),
              title: const Text('Delete', style: TextStyle(color: AppColors.error)),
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
        titleSpacing: 16,
        title: Row(children: [
          Image.asset('assets/brand/monogram_gold.png', height: 28),
          const SizedBox(width: 10),
          Text('MeasurePlan', style: AppText.h2),
        ]),
        actions: [
          const ModeChip(),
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
      floatingActionButton: (_projects?.isEmpty ?? true)
          ? null
          : FloatingActionButton.extended(
              onPressed: _new,
              icon: const Icon(Icons.add),
              label: const Text('New project'),
            ),
      body: _projects == null
          ? const Center(child: CircularProgressIndicator())
          : _projects!.isEmpty
              ? _emptyState()
              : CustomScrollView(slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                      child: Text('${_projects!.length} PROJECTS', style: AppText.label),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: TextField(
                        decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search), hintText: 'Search projects, clients, addresses'),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                  ),
                  if (list.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text('No project matches "$_query".',
                            textAlign: TextAlign.center, style: AppText.caption),
                      ),
                    ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                    sliver: SliverGrid(
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 420,
                        mainAxisExtent: 232,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (c, i) => _ProjectCard(
                          project: list[i],
                          onOpen: () => _open(list[i]),
                          onMenu: () => _menu(list[i]),
                        ),
                        childCount: list.length,
                      ),
                    ),
                  ),
                ]),
    );
  }

  Widget _emptyState() => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Image.asset('assets/brand/logo_stacked_gold.png', width: 180),
            const SizedBox(height: 28),
            Text('Measure your apartment.\nDraw your floor plan.', textAlign: TextAlign.center, style: AppText.h1),
            const SizedBox(height: 10),
            Text('Export a professional drawing as PDF or AutoCAD DXF.',
                textAlign: TextAlign.center, style: AppText.body.copyWith(color: AppColors.textSecondary)),
            const SizedBox(height: 28),
            FilledButton.icon(
              onPressed: _new,
              icon: const Icon(Icons.add),
              label: const Text('New project'),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _import,
              icon: const Icon(Icons.file_open_outlined),
              label: const Text('Import a project file'),
            ),
          ]),
        ),
      );
}

class _ProjectCard extends StatelessWidget {
  final Project project;
  final VoidCallback onOpen, onMenu;
  const _ProjectCard({required this.project, required this.onOpen, required this.onMenu});

  static String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  @override
  Widget build(BuildContext context) {
    final p = project;
    final drawing = buildDrawing(p, overallDims: false);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        onLongPress: onMenu,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: 124,
            child: ColoredBox(
              color: AppColors.canvas,
              child: p.rooms.isEmpty && p.strokes.isEmpty && p.notes.isEmpty
                  ? Center(child: Icon(Icons.grid_4x4, color: AppColors.gridMajor, size: 40))
                  : LayoutBuilder(
                      builder: (c, cons) => CustomPaint(
                        size: cons.biggest,
                        painter: PlanPainter(
                          drawing: drawing,
                          view: fitMatrix(drawing.bounds, cons.biggest, pad: 10),
                          thumbnail: true,
                        ),
                      ),
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 4, 0),
            child: Row(children: [
              Expanded(
                child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title),
              ),
              IconButton(icon: const Icon(Icons.more_vert), onPressed: onMenu),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
            child: Text(
              [if (p.client.isNotEmpty) p.client, p.rooms.length == 1 ? '1 room' : '${p.rooms.length} rooms', _date(p.updated)].join('  ·  '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption,
            ),
          ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Text('${p.totalArea.toStringAsFixed(2)} m²',
                style: AppText.numeric.copyWith(color: AppColors.goldLight)),
          ),
        ]),
      ),
    );
  }
}
