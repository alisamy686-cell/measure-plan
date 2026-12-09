import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../export/pdf_export.dart';
import '../models.dart';

class PdfPreviewScreen extends StatelessWidget {
  final Project project;
  const PdfPreviewScreen({super.key, required this.project});

  @override
  Widget build(BuildContext context) {
    final safe = project.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
    return Scaffold(
      appBar: AppBar(title: const Text('PDF plan')),
      body: PdfPreview(
        build: (_) => buildPdf(project),
        canChangePageFormat: false,
        canChangeOrientation: false,
        canDebug: false,
        allowPrinting: true,
        allowSharing: true,
        pdfFileName: '${safe.isEmpty ? 'plan' : safe}.pdf',
      ),
    );
  }
}
