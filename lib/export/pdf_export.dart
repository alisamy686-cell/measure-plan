import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import '../drawing.dart';
import '../models.dart';

const _ptPerCm = 28.3464567; // 1 cm of paper in PDF points
const _scales = [20, 25, 50, 75, 100, 125, 150, 200, 250, 300, 400, 500, 750, 1000];

pw.TextDirection _dir(String s) => isRtl(s) ? pw.TextDirection.rtl : pw.TextDirection.ltr;

// Arabic must be drawn with an Arabic font directly: the pdf package's Arabic
// shaping breaks when glyphs come from a fallback font.
pw.Font? _arabic, _arabicBold;

pw.Text _t(String s, pw.TextStyle style, {pw.TextAlign? align, int? maxLines}) {
  final rtl = isRtl(s);
  final st = rtl && _arabic != null
      ? style.copyWith(font: style.fontWeight == pw.FontWeight.bold ? _arabicBold : _arabic)
      : style;
  return pw.Text(s, style: st, textDirection: _dir(s), textAlign: align, maxLines: maxLines);
}

String fmtDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

const _typeNames = {
  RoomType.living: 'Living',
  RoomType.bedroom: 'Bedroom',
  RoomType.kitchen: 'Kitchen',
  RoomType.bathroom: 'Bathroom',
  RoomType.corridor: 'Corridor',
  RoomType.balcony: 'Balcony',
  RoomType.storage: 'Storage',
  RoomType.other: 'Other',
};

String roomTypeName(Room r) =>
    r.type == RoomType.other ? (r.customType ?? 'Other') : (_typeNames[r.type] ?? '-');

/// [surveyAppendix] adds the AR survey quality table (Pro).
Future<Uint8List> buildPdf(Project p,
    {DrawingProfile profile = DrawingProfile.survey, bool surveyAppendix = false}) async {
  final doc = pw.Document(
      title: p.name, author: p.engineer, creator: 'ARCHMIX MeasurePlan', subject: 'Floor plan');
  final fmt = (p.paper == 'A4' ? PdfPageFormat.a4 : PdfPageFormat.a3).landscape;
  final font = PdfFont.helvetica(doc.document);
  final bold = PdfFont.helveticaBold(doc.document);
  final arabic = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Regular.ttf'));
  final arabicBold = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Bold.ttf'));
  // ARCHMIX fonts (DESIGN_SYSTEM §9): Jost for text, Marcellus for the project
  // name, Amiri as fallback for Arabic (shaped by pw.Text).
  _arabic = arabic;
  _arabicBold = arabicBold;
  final jost = pw.Font.ttf(await rootBundle.load('assets/fonts/Jost.ttf'));
  final marcellus = pw.Font.ttf(await rootBundle.load('assets/fonts/Marcellus-Regular.ttf'));
  final theme = pw.ThemeData.withFont(
      base: jost, bold: jost, fontFallback: [arabic, arabicBold]);
  final drawing = buildDrawing(p, profile: profile);
  final b = drawing.bounds;

  const margin = 22.0, titleH = 64.0;
  final areaW = fmt.width - 2 * margin;
  final areaH = fmt.height - 2 * margin - titleH - 6;

  int? scale; // null = does not fit any standard scale: drawn "NTS"
  for (final s in _scales) {
    final k = _ptPerCm / s;
    if (b.width * k <= areaW - 30 && b.height * k <= areaH - 30) {
      scale = s;
      break;
    }
  }
  final k = scale != null
      ? _ptPerCm / scale
      : math.min((areaW - 30) / b.width, (areaH - 30) / b.height); // fit (TECHNICAL_AUDIT E1)
  final ox = (areaW - b.width * k) / 2, oy = (areaH - b.height * k) / 2;
  final textMul = p.paper == 'A3' ? 1.2 : 1.0;

  PdfPoint map(Offset w) =>
      PdfPoint(ox + (w.dx - b.left) * k, areaH - (oy + (w.dy - b.top) * k));

  void painter(PdfGraphics c, PdfPoint size) {
    // frame
    c
      ..setStrokeColor(PdfColors.grey600)
      ..setLineWidth(0.6)
      ..drawRect(0, 0, size.x, size.y)
      ..strokePath();

    for (final prim in drawing.prims) {
      if (prim is PPoly) {
        final color = switch (prim.layer) {
          Layer.roomFill => PdfColor.fromInt(0xFFF4F6F8),
          Layer.wallFill => PdfColor.fromInt(0xFF2B2B2B),
          Layer.mask => PdfColors.white,
          Layer.columns => PdfColor.fromInt(0xFF555555),
          _ => PdfColors.black,
        };
        c.setFillColor(color);
        for (final ring in prim.rings) {
          for (var i = 0; i < ring.length; i++) {
            final q = map(ring[i]);
            i == 0 ? c.moveTo(q.x, q.y) : c.lineTo(q.x, q.y);
          }
          c.closePath();
        }
        c.fillPath(evenOdd: true);
      } else if (prim is PLine) {
        if (prim.layer == Layer.walls || prim.layer == Layer.centerline) continue;
        _stroke(c, prim.layer);
        final a = map(prim.a), e = map(prim.b);
        c
          ..moveTo(a.x, a.y)
          ..lineTo(e.x, e.y)
          ..strokePath();
      } else if (prim is PArc) {
        _stroke(c, prim.layer);
        _arc(c, prim, map);
        c.strokePath();
      } else if (prim is PStroke) {
        c
          ..setStrokeColor(PdfColor.fromInt(prim.color))
          ..setLineWidth(math.max(prim.width * k, 0.5))
          ..setLineCap(PdfLineCap.round)
          ..setLineJoin(PdfLineJoin.round);
        final s0 = map(prim.pts.first);
        c.moveTo(s0.x, s0.y);
        if (prim.pts.length == 1) {
          c.lineTo(s0.x + 0.01, s0.y);
        }
        for (final q in prim.pts.skip(1)) {
          final m = map(q);
          c.lineTo(m.x, m.y);
        }
        c
          ..strokePath()
          ..setLineCap(PdfLineCap.butt)
          ..setLineJoin(PdfLineJoin.miter);
      } else if (prim is PText && prim.layer != Layer.text) {
        final f = prim.bold ? bold : font;
        final size = textMul *
            switch (prim.size) {
              TextSize.small => 5.5,
              TextSize.medium => 7.0,
              TextSize.large => 8.5,
            };
        final w = f.stringMetrics(prim.text).advanceWidth * size;
        final q = map(prim.p);
        c
          ..saveContext()
          ..setFillColor(prim.layer == Layer.dims ? PdfColors.grey800 : PdfColors.black)
          ..setTransform(Matrix4.identity()
            ..translateByDouble(q.x, q.y, 0, 1)
            ..rotateZ(-prim.angle))
          ..drawString(f, size, prim.text, -w / 2, -size * 0.35)
          ..restoreContext();
      }
    }

    _north(c, PdfPoint(size.x - 34, size.y - 38), p.northAngle, bold);
    if (scale != null) _scaleBar(c, PdfPoint(14, 16), scale, k, font);
  }

  final logo = pw.MemoryImage(
      (await rootBundle.load('assets/brand/logo_horizontal_black.png')).buffer.asUint8List());
  final drawingTitle = profile == DrawingProfile.architectural ? 'Architectural plan' : 'Survey plan';
  final title = _titleBlock(p, scale, logo, drawingTitle, marcellus);

  // Room names / areas and user notes are laid out as widgets so Arabic text is shaped.
  final overlays = <pw.Widget>[];
  for (final prim in drawing.prims) {
    if (prim is PText && prim.layer == Layer.text) {
      final fs = textMul *
          switch (prim.size) {
            TextSize.small => 5.5,
            TextSize.medium => 7.0,
            TextSize.large => 8.5,
          };
      final q = map(prim.p);
      overlays.add(pw.Positioned(
        left: q.x - 70,
        top: areaH - q.y - fs * 0.8,
        child: pw.SizedBox(
          width: 140,
          // long names wrap to two lines instead of being cut (TECHNICAL_AUDIT E2)
          child: _t(prim.text,
              pw.TextStyle(fontSize: fs, fontWeight: prim.bold ? pw.FontWeight.bold : null),
              align: pw.TextAlign.center, maxLines: 2),
        ),
      ));
    } else if (prim is PNote) {
      final fs = math.max(prim.size * k, 5.0);
      final q = map(prim.p);
      overlays.add(pw.Positioned(
        left: q.x,
        top: areaH - q.y,
        child: _t(prim.text,
            pw.TextStyle(
                fontSize: fs,
                fontWeight: pw.FontWeight.bold,
                color: PdfColor.fromInt(prim.color))),
      ));
    }
  }

  doc.addPage(pw.Page(
    pageFormat: fmt,
    theme: theme,
    margin: const pw.EdgeInsets.all(margin),
    build: (ctx) => pw.Column(children: [
      pw.SizedBox(
        width: areaW,
        height: areaH,
        child: pw.Stack(children: [
          pw.CustomPaint(size: PdfPoint(areaW, areaH), painter: painter),
          ...overlays,
        ]),
      ),
      pw.SizedBox(height: 6),
      pw.SizedBox(height: titleH, child: title),
    ]),
  ));

  // ---------------------------------------------------------- schedules
  final rows = <List<String>>[];
  var i = 0;
  for (final r in p.rooms) {
    final g = RoomGeom.of(r, p);
    if (!g.closed) continue;
    i++;
    final openingsArea = r.openings.fold<double>(0, (s, o) => s + o.width * o.height) / 10000;
    final wallArea = g.perimeter * r.height / 10000 - openingsArea;
    rows.add([
      '$i',
      r.name,
      roomTypeName(r),
      g.area.toStringAsFixed(2),
      (g.perimeter / 100).toStringAsFixed(2),
      (r.height / 100).toStringAsFixed(2),
      wallArea.toStringAsFixed(2),
      g.misclosure.toStringAsFixed(1),
    ]);
  }
  final opRows = <List<String>>[];
  for (final r in p.rooms) {
    for (final o in r.openings) {
      opRows.add([
        r.name,
        o.label,
        'W${o.wall + 1}',
        o.width.toStringAsFixed(0),
        o.height.toStringAsFixed(0),
        o.type == OpeningType.window ? o.sill.toStringAsFixed(0) : '-',
        o.offset.toStringAsFixed(0),
        o.type == OpeningType.door ? (o.swingIn ? 'In' : 'Out') : '-',
      ]);
    }
  }

  final surveyRows = <List<String>>[];
  for (final r in p.rooms) {
    if (r.survey == null) continue;
    final g = RoomGeom.of(r, p);
    final tape = (r.survey!['tape'] as Map?) ?? const {};
    for (var k = 0; k < r.walls.length; k++) {
      final w = r.walls[k];
      final m = w.measured;
      if (m == null || m.source != MeasureSource.arMeasured) continue;
      final t = tape[w.id];
      surveyRows.add([
        r.name,
        'W${k + 1}',
        m.value.toStringAsFixed(1),
        switch (m.quality) { 'high' => 'HIGH', 'low' => 'LOW', _ => 'VERIFY' },
        g.closed ? g.edgeLen(k).toStringAsFixed(1) : w.length.toStringAsFixed(1),
        t is num ? t.toStringAsFixed(1) : '-',
        (w.corrections.isEmpty ? 'AR' : 'corrected'),
      ]);
    }
  }

  pw.Widget table(List<String> head, List<List<String>> data) {
    pw.Widget cell(String s, {bool header = false}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3),
          child: _t(s,
              pw.TextStyle(fontSize: 9, fontWeight: header ? pw.FontWeight.bold : null)),
        );
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey600, width: 0.5),
      children: [
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: PdfColors.grey300),
          children: [for (final h in head) cell(h, header: true)],
        ),
        for (final r in data) pw.TableRow(children: [for (final v in r) cell(v)]),
      ],
    );
  }

  doc.addPage(pw.MultiPage(
    pageFormat: fmt,
    theme: theme,
    margin: const pw.EdgeInsets.all(margin + 8),
    header: (ctx) => pw.Container(
      padding: const pw.EdgeInsets.only(bottom: 6),
      margin: const pw.EdgeInsets.only(bottom: 10),
      decoration: const pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey600, width: 0.6))),
      child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        _t(p.name, pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)),
        pw.Text('Schedules · ${fmtDate(p.date)}', style: const pw.TextStyle(fontSize: 9)),
      ]),
    ),
    footer: (ctx) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Text('Sheet ${ctx.pageNumber} of ${ctx.pagesCount}',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
    ),
    build: (ctx) => [
      pw.Text('Room schedule', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 6),
      table(['#', 'Room', 'Type', 'Area m²', 'Perimeter m', 'Ceiling m', 'Net wall area m²', 'Closing err. cm'],
          rows),
      pw.SizedBox(height: 4),
      pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Total net floor area: ${p.totalArea.toStringAsFixed(2)} m²',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
      ),
      if (opRows.isNotEmpty) ...[
        pw.SizedBox(height: 16),
        pw.Text('Doors & windows', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        table(['Room', 'Type', 'Wall', 'Width cm', 'Height cm', 'Sill cm', 'From wall start cm', 'Opens'],
            opRows),
      ],
      if (p.columns.isNotEmpty) ...[
        pw.SizedBox(height: 16),
        pw.Text('Columns', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        table(['#', 'Shape', 'Size cm', 'Rotation °', 'Kind', 'Label'], [
          for (var k = 0; k < p.columns.length; k++)
            [
              'C${k + 1}',
              p.columns[k].shape.name,
              p.columns[k].shape == ColumnShape.circle
                  ? 'Ø ${p.columns[k].width.toStringAsFixed(0)}'
                  : p.columns[k].shape == ColumnShape.square
                      ? '${p.columns[k].width.toStringAsFixed(0)} × ${p.columns[k].width.toStringAsFixed(0)}'
                      : '${p.columns[k].width.toStringAsFixed(0)} × ${p.columns[k].depth.toStringAsFixed(0)}',
              p.columns[k].rotation.toStringAsFixed(0),
              p.columns[k].kind,
              p.columns[k].label ?? '',
            ]
        ]),
      ],
      if (surveyAppendix && surveyRows.isNotEmpty) ...[
        pw.SizedBox(height: 16),
        pw.Text('AR survey quality', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        table(['Room', 'Wall', 'AR cm', 'Quality', 'Drawn cm', 'Tape cm', 'Source'], surveyRows),
        pw.SizedBox(height: 4),
        pw.Text(
          'Quality is a rule, not an accuracy figure: HIGH = on the detected floor, steady within 1 cm, '
          'within 3 m; VERIFY = beyond the detected floor, 1–3 cm spread, 3–6 m, or floor drift; '
          'LOW = 3–5 cm spread or tracking interrupted. Check VERIFY and LOW walls with a tape.',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey800),
        ),
      ],
      if (p.revisions.isNotEmpty) ...[
        pw.SizedBox(height: 16),
        pw.Text('Revisions', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        table(['Rev', 'Date', 'By', 'Description'],
            [for (final r in p.revisions) [r.no, fmtDate(r.date), r.by, r.description]]),
      ],
      pw.SizedBox(height: 16),
      pw.Text(
        'Notes: all dimensions are internal, measured on site to finished wall faces. '
        'Wall thickness is drawn from project settings and is not measured. '
        'Net wall area = perimeter × ceiling height − openings. Verify on site before fabrication.',
        style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey800),
      ),
    ],
  ));

  return doc.save();
}

void _stroke(PdfGraphics c, Layer l) {
  switch (l) {
    case Layer.doors:
      c
        ..setStrokeColor(PdfColors.black)
        ..setLineWidth(0.35);
    case Layer.windows:
      c
        ..setStrokeColor(PdfColors.black)
        ..setLineWidth(0.4);
    case Layer.dims:
      c
        ..setStrokeColor(PdfColors.grey700)
        ..setLineWidth(0.3);
    case Layer.sketch:
      c
        ..setStrokeColor(PdfColors.orange800)
        ..setLineWidth(1.2);
    default:
      c
        ..setStrokeColor(PdfColors.black)
        ..setLineWidth(0.4);
  }
}

/// Arc as cubic Béziers (≤ 90° each), built in model space then mapped.
void _arc(PdfGraphics c, PArc a, PdfPoint Function(Offset) map) {
  final segs = (a.sweep.abs() / (math.pi / 2)).ceil().clamp(1, 4);
  final d = a.sweep / segs;
  final kk = 4 / 3 * math.tan(d / 4);
  Offset pt(double t) => a.c + Offset(math.cos(t), math.sin(t)) * a.r;
  Offset tan(double t) => Offset(-math.sin(t), math.cos(t)) * a.r;
  var t0 = a.start;
  final s = map(pt(t0));
  c.moveTo(s.x, s.y);
  for (var i = 0; i < segs; i++) {
    final t1 = t0 + d;
    final p1 = map(pt(t0) + tan(t0) * kk);
    final p2 = map(pt(t1) - tan(t1) * kk);
    final p3 = map(pt(t1));
    c.curveTo(p1.x, p1.y, p2.x, p2.y, p3.x, p3.y);
    t0 = t1;
  }
}

void _north(PdfGraphics c, PdfPoint at, double deg, PdfFont bold) {
  const r = 16.0;
  c
    ..saveContext()
    ..setTransform(Matrix4.identity()
      ..translateByDouble(at.x, at.y, 0, 1)
      ..rotateZ(-deg * math.pi / 180))
    ..setStrokeColor(PdfColors.black)
    ..setLineWidth(0.6)
    ..drawEllipse(0, 0, r, r)
    ..strokePath()
    ..setFillColor(PdfColors.black)
    ..moveTo(0, r - 2)
    ..lineTo(5, -r * 0.55)
    ..lineTo(0, -r * 0.25)
    ..closePath()
    ..fillPath()
    ..moveTo(0, r - 2)
    ..lineTo(-5, -r * 0.55)
    ..lineTo(0, -r * 0.25)
    ..closePath()
    ..strokePath();
  final w = bold.stringMetrics('N').advanceWidth * 9;
  c
    ..drawString(bold, 9, 'N', -w / 2, r + 3)
    ..restoreContext();
}

void _scaleBar(PdfGraphics c, PdfPoint at, int scale, double k, PdfFont font) {
  final metres = scale <= 100 ? 5 : (scale <= 250 ? 10 : 20);
  final step = metres <= 5 ? 1 : (metres == 10 ? 2 : 5);
  final segW = step * 100 * k;
  const h = 4.0;
  for (var i = 0; i * step < metres; i++) {
    c
      ..setFillColor(i.isEven ? PdfColors.black : PdfColors.white)
      ..setStrokeColor(PdfColors.black)
      ..setLineWidth(0.4)
      ..drawRect(at.x + i * segW, at.y, segW, h)
      ..fillAndStrokePath();
  }
  c.setFillColor(PdfColors.black);
  for (var m = 0; m <= metres; m += step) {
    final s = '$m';
    final w = font.stringMetrics(s).advanceWidth * 6;
    c.drawString(font, 6, s, at.x + m / step * segW - w / 2, at.y + h + 2);
  }
  c.drawString(font, 6, 'm   Scale 1:$scale', at.x + metres / step * segW + 6, at.y);
}

pw.Widget _titleBlock(
    Project p, int? scale, pw.ImageProvider logo, String drawingTitle, pw.Font display) {
  const line = PdfColors.grey700;
  pw.Widget cell(String label, pw.Widget value, {int flex = 1}) => pw.Expanded(
        flex: flex,
        child: pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: line, width: 0.5)),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            mainAxisAlignment: pw.MainAxisAlignment.center,
            children: [
              pw.Text(label.toUpperCase(),
                  style: const pw.TextStyle(fontSize: 5.5, color: PdfColors.grey700, letterSpacing: 0.4)),
              pw.SizedBox(height: 1.5),
              value,
            ],
          ),
        ),
      );
  pw.Widget v(String s, {double size = 8.5}) =>
      _t(s.isEmpty ? '-' : s, pw.TextStyle(fontSize: size), maxLines: 1);

  return pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
    pw.Container(
      width: 130,
      padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: pw.BoxDecoration(border: pw.Border.all(color: line, width: 0.5)),
      child: pw.Center(child: pw.Image(logo, fit: pw.BoxFit.contain)),
    ),
    pw.Expanded(
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        pw.Expanded(
          child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
            cell('Project', _t(p.name, pw.TextStyle(font: display, fontSize: 10.5), maxLines: 1), flex: 4),
            cell('Client', v(p.client), flex: 3),
            cell('Address', v(p.address), flex: 4),
            cell('Net floor area', v('${p.totalArea.toStringAsFixed(2)} m²'), flex: 2),
          ]),
        ),
        pw.Expanded(
          child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
            cell('Drawing', v(drawingTitle), flex: 3),
            cell('Dwg no.', v(p.drawingNo), flex: 3),
            cell('Rev', v(p.currentRevision), flex: 1),
            cell('Surveyed by', v(p.engineer), flex: 3),
            cell('Date', v(fmtDate(p.date)), flex: 2),
            cell('Scale', v(scale == null ? 'NTS' : '1:$scale'), flex: 2),
            cell('Sheet', pw.Builder(builder: (ctx) => v('${ctx.pageNumber} of ${ctx.pagesCount}')),
                flex: 2),
          ]),
        ),
      ]),
    ),
  ]);
}
