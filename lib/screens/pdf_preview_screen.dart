import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../core/app_settings.dart';
import '../drawing.dart';
import '../export/pdf_export.dart';
import '../models.dart';

class PdfPreviewScreen extends StatefulWidget {
  final Project project;
  const PdfPreviewScreen({super.key, required this.project});

  @override
  State<PdfPreviewScreen> createState() => _PdfPreviewScreenState();
}

class _PdfPreviewScreenState extends State<PdfPreviewScreen> {
  var _profile = DrawingProfile.survey;
  var _appendix = false;

  @override
  Widget build(BuildContext context) {
    final project = widget.project;
    final safe = project.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
    final kind = _profile == DrawingProfile.architectural ? 'Architectural' : 'Survey';
    return Scaffold(
      appBar: AppBar(title: const Text('PDF drawing')),
      body: Column(children: [
        if (AppSettings.instance.isPro)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: SegmentedButton<DrawingProfile>(
              segments: const [
                ButtonSegment(
                    value: DrawingProfile.survey,
                    icon: Icon(Icons.straighten),
                    label: Text('Survey plan')),
                ButtonSegment(
                    value: DrawingProfile.architectural,
                    icon: Icon(Icons.architecture),
                    label: Text('Architectural')),
              ],
              selected: {_profile},
              onSelectionChanged: (s) => setState(() => _profile = s.first),
            ),
          ),
        if (AppSettings.instance.isPro && project.rooms.any((r) => r.survey != null))
          SwitchListTile(
            dense: true,
            title: const Text('Add the AR survey quality table'),
            value: _appendix,
            onChanged: (v) => setState(() => _appendix = v),
          ),
        Expanded(
          child: PdfPreview(
            key: ValueKey('$_profile$_appendix'),
            build: (_) => buildPdf(project, profile: _profile, surveyAppendix: _appendix),
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
            allowPrinting: true,
            allowSharing: true,
            pdfFileName: '${safe.isEmpty ? 'plan' : safe} – $kind.pdf',
          ),
        ),
      ]),
    );
  }
}
