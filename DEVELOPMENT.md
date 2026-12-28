# MeasurePlan – Developer Guide

Everything you need to understand, change and extend MeasurePlan.
Give this file to a developer, or to an AI coding assistant, as the starting context.

- **Repository:** https://github.com/alisamy686-cell/measure-plan
- **Current version:** 1.0.0+1 (build-3). Features: rooms, openings, AR measuring, PDF and DXF export, freehand drawing and notes.
- **Platform:** Android only (Flutter + one native Kotlin screen for ARCore)
- **Size:** about 4,100 lines (Dart about 3,540, Kotlin about 460, Python about 85)

---

## 1. What the app does

MeasurePlan is a site-survey tool for finishing engineers and contractors. The workflow:

1. Create a **project** (client, address, engineer, date, wall thickness, paper size, units).
2. Add **rooms**. Each room is measured **wall by wall**: a length for each wall, then the
   turn at the corner after it (right 90°, left 90° or a custom angle).
3. The app checks the **closing error** (how far the last wall misses the start point). It can
   spread the error over all walls, or add a closing wall automatically.
4. Add **doors, windows and openings** on any wall.
5. Arrange the rooms on a **plan canvas**: drag, rotate 90°, snap wall to wall.
6. Mark up the plan with **freehand strokes and text notes** (finger or stylus).
7. Export a **PDF** (scaled plan, title block, schedules) or a **DXF** for AutoCAD.

Lengths can be typed, or measured with the camera (**ARCore**, point to point) on supported phones.

---

## 2. Tech stack

| Part | Choice |
|---|---|
| UI | Flutter (Material 3), Dart ≥ 3.4 |
| PDF | `pdf` ^3.11 (drawing and layout) + `printing` ^5.13 (preview, print, share) |
| Files | `path_provider` ^2.1 (storage), `share_plus` ^11 (sharing the DXF) |
| Math | `vector_math` ^2.1 (Matrix4 for PDF transforms) |
| AR | Native Kotlin `Activity` + Google ARCore `com.google.ar:core:1.45.0`, OpenGL ES 2 |
| Fonts | Amiri Regular/Bold (SIL OFL), used in the PDF so Arabic text is shaped |
| Build/CI | GitHub Actions: `flutter create` → `tool/patch_android.py` → `flutter build apk` → GitHub Release |
| Storage | One JSON file per project in the app documents folder. Offline, no backend. |

---

## 3. Repository layout

```
measure-plan/
├── pubspec.yaml                  dependencies + assets/fonts/
├── README.md                     user-facing overview
├── DEVELOPMENT.md                this file
├── .github/workflows/build-apk.yml   CI: builds the APK and publishes a release
├── tool/patch_android.py         wires the native code into the generated android/ folder
├── android_src/                  native Kotlin sources (copied into android/ by the patch script)
│   ├── MainActivity.kt           FlutterActivity + MethodChannel "measureplan/ar"
│   └── ArMeasureActivity.kt      ARCore tape measure (+ OverlayView, BackgroundRenderer)
├── assets/fonts/                 Amiri fonts (downloaded by the patch script, not committed)
└── lib/
    ├── main.dart                 MaterialApp, theme
    ├── models.dart               data model + JSON + RoomGeom (all geometry)
    ├── drawing.dart              renderer-agnostic drawing primitives (buildDrawing)
    ├── storage.dart              load/save/delete projects (JSON files)
    ├── ar.dart                   Dart side of the AR channel
    ├── widgets/
    │   └── plan_painter.dart     CustomPainter for the primitives + fitMatrix()
    ├── screens/
    │   ├── projects_screen.dart        project list (home)
    │   ├── project_info_screen.dart    project metadata and settings form
    │   ├── plan_screen.dart            plan canvas, tools, export actions
    │   ├── room_editor_screen.dart     wall-by-wall editor + previewProject()
    │   ├── opening_editor_screen.dart  door/window editor with live preview
    │   └── pdf_preview_screen.dart     PdfPreview wrapper
    └── export/
        ├── pdf_export.dart       buildPdf(): plan sheet + schedules sheet
        └── dxf_export.dart       buildDxf(): AutoCAD R12 text DXF
```

> **Important:** the `android/` folder is **not** in git (it is in `.gitignore`).
> The build generates it with `flutter create` and then patches it. Any native change goes
> in `android_src/` or `tool/patch_android.py`, never in `android/` directly.

---

## 4. Building

### 4.1 CI (normal path)
Every push to any branch runs `.github/workflows/build-apk.yml`:

1. Java 17 + Flutter stable
2. `flutter create --platforms=android --org com.measureplan --project-name measure_plan .`
   (creates only the missing files; existing `lib/` and `pubspec.yaml` are kept)
3. `python3 tool/patch_android.py`
4. `flutter build apk --release` → copies the APK to `MeasurePlan.apk`
5. Uploads the APK as a workflow artifact **and** publishes it as GitHub Release `build-<run_number>`.
   Direct link: `https://github.com/alisamy686-cell/measure-plan/releases/download/build-N/MeasurePlan.apk`

The release build is signed with the **debug key** (the default in the Flutter template).
That is fine for side-loading, but not for Google Play (see §13).

### 4.2 Local
```bash
flutter create --platforms=android --org com.measureplan --project-name measure_plan .
python3 tool/patch_android.py      # needs internet the first time (fonts)
flutter run                        # or: flutter build apk --release
```

### 4.3 What `patch_android.py` does (idempotent, safe to run more than once)
1. Copies `android_src/*.kt` → `android/app/src/main/kotlin/com/measureplan/measure_plan/`
   (overwrites the template `MainActivity.kt`).
2. Gradle (`build.gradle.kts` or `build.gradle`): `minSdk = 24`, adds `implementation("com.google.ar:core:1.45.0")`.
3. `AndroidManifest.xml`: CAMERA permission, `camera.ar` and `camera` features (`required=false`),
   `<meta-data com.google.ar.core = optional>`, registers `.ArMeasureActivity`, sets the label to `MeasurePlan`.
4. Downloads `Amiri-Regular.ttf` and `Amiri-Bold.ttf` from `github.com/google/fonts` into `assets/fonts/`.

Package / applicationId: **`com.measureplan.measure_plan`**.

---

## 5. Conventions (read before changing anything)

| Topic | Rule |
|---|---|
| **Units** | Every length in the model is in **centimetres** (`double`). Areas are shown in m². Display format is set by `Project.unit` (`'m'` → `3.45`, `'cm'` → `345`) through `Project.fmtLen()`. |
| **Model space** | 2D, **y-down** (same as the screen). x right, y down. The PDF and DXF flip y when they export. |
| **Angles** | `Wall.turn` is in **degrees**: positive = turn **right** (clockwise on screen), negative = left. Drawing primitives use **radians** in y-down space. |
| **Wall order** | Walls form a walked path starting at local (0,0) with heading 0° (east). Users may walk clockwise or anticlockwise. Orientation is detected from the signed area (`RoomGeom.orient`). |
| **Inner faces** | Measured lengths are **internal finished faces**. The wall thickness is drawn **outwards**. |
| **IDs** | `newId()` (time + random, base-36). Rooms, openings, strokes and notes have ids. |
| **Mutability** | Models are plain mutable classes. Screens change them directly, then call `Storage.save(project)`. There is no state-management package. |
| **Language** | UI strings are English and hard-coded (no l10n yet). User content (names, notes) can be Arabic: use `isRtl()` to choose the text direction. |

---

## 6. Data model (`lib/models.dart`)

```
Project
 ├─ id, name, address, client, engineer, date, updated
 ├─ northAngle   (deg, clockwise from the top of the plan)
 ├─ wallThickness (cm, default for walls)
 ├─ paper  'A4' | 'A3'          unit 'm' | 'cm'
 ├─ rooms:   List<Room>
 ├─ strokes: List<Stroke>       freehand markup (model cm)
 └─ notes:   List<Note>         text markup (model cm)

Room
 ├─ id, name, height (ceiling, cm)
 ├─ x, y (placement on the plan, cm), rotation (deg)
 ├─ adjustClosure (bool, compass-rule correction)
 ├─ walls:    List<Wall>        length (cm), turn (deg), thickness? (cm, null = project default)
 └─ openings: List<Opening>

Opening
 ├─ type: door | window | opening
 ├─ wall (index into room.walls), offset (cm from the wall start, walking direction)
 ├─ width, height, sill (cm)
 └─ hingeAtStart (bool), swingIn (bool)       (doors)

Stroke  id, pts: List<Offset>, color (ARGB int), width (cm)
Note    id, p (top-left, Offset), text, color (ARGB int), size (text height, cm)
```

### 6.1 JSON on disk
`<appDocuments>/projects/<projectId>.json`. It is written atomically (`.tmp` file, then rename). Example:

```json
{
  "id": "lq3x9k2abc", "name": "Villa 12", "address": "", "client": "Mr. Ali",
  "engineer": "Eng. Sami", "date": "2026-12-09T00:00:00.000",
  "northAngle": 0, "wallThickness": 12, "paper": "A3", "unit": "m",
  "rooms": [{
    "id": "r1", "name": "Bedroom", "height": 280, "x": 0, "y": 0, "rotation": 0,
    "adjustClosure": true,
    "walls": [{"length": 400, "turn": 90, "thickness": null}, …],
    "openings": [{"id": "o1", "type": "door", "wall": 0, "offset": 10, "width": 90,
                  "height": 210, "sill": 0, "hingeAtStart": true, "swingIn": true}]
  }],
  "strokes": [{"id": "s1", "pts": [x0, y0, x1, y1, …], "color": 4293212469, "width": 4}],
  "notes": [{"id": "n1", "x": 120, "y": 80, "text": "رطوبة هنا", "color": 4279592384, "size": 25}],
  "updated": "2026-12-09T19:40:00.000"
}
```

Stroke points are stored as a **flat list** rounded to 0.1 cm (`_r()`) to keep files small.
Every `fromJson` uses defaults for missing keys, so **adding a field never breaks old files**.
Keep it that way.

### 6.2 Geometry – `RoomGeom.of(room, project)`
This is the only place where room geometry is computed. Everything else calls it.

1. **`localPath(room)`**: starts at (0,0) with heading 0. For each wall it moves `length` along the
   heading, then adds `turn` to the heading. The result has `n + 1` points.
2. **Misclosure** = distance(last point, first point) (only when `n ≥ 3`).
3. **Compass (Bowditch) rule** (`adjustClosure`): each vertex k moves by `−err · cumLen_k / totalLen`,
   so the path closes exactly.
4. **Polygon** = the first `n` points, then **placed**: rotated by `room.rotation`, translated by `(x, y)` → `inner`.
5. **Signed area** (shoelace) → `area` (m²) and `orient` (+1 / −1). `perimeter` is in cm.
6. **Interior normal** of edge i: `nIn(i) = orient · (−u.dy, u.dx)`. The outward normal is its negative.
7. **Outer polygon** (`_offset`): each edge is offset outwards by its own thickness, and neighbouring
   offset lines are intersected. Parallel edges use the offset point. Very sharp corners
   (distance > 4 × thickness) fall back to the same point, so they don't spike.
8. Helpers: `dir(i)`, `edgeLen(i)`, `centroid` (polygon centroid), `contains(p)` (ray casting on `outer`, or on `path` if the room is open).

A room with fewer than 3 walls is **open** (`closed == false`). It is drawn as an orange sketch line.

---

## 7. Drawing pipeline (`lib/drawing.dart`)

`buildDrawing(project, {overallDims = true})` turns the whole project into a flat list of
**primitives** in model space. **All three renderers (screen, PDF, DXF) use this one list**,
so a feature added here shows up everywhere.

| Primitive | Fields | Notes |
|---|---|---|
| `PPoly` | `rings` (even-odd fill) | room fill, wall band (outer + inner ring), opening masks |
| `PLine` | `a, b` | |
| `PArc` | `c, r, start, sweep` (rad) | door swings |
| `PText` | `p` (centre), `text`, `angle`, `size`, `bold` | `angle` is already kept upright with `upright()` |
| `PStroke` | `pts, color, width` | user freehand drawing |
| `PNote` | `p` (top-left), `text, color, size` | user text |

### 7.1 Layers and who draws what

| Layer | Content | Screen | PDF | DXF layer |
|---|---|---|---|---|
| `roomFill` | light room interior | ✔ | ✔ | – |
| `wallFill` | solid wall band | ✔ | ✔ | – |
| `mask` | white patch that cuts openings into the wall band | ✔ | ✔ | – |
| `walls` | wall outlines split at openings + jambs | – | – | `A-WALL` (7) |
| `sketch` | open (unclosed) room path | ✔ orange | ✔ | `A-WALL-SKETCH` (30) |
| `doors` | leaf + swing arc | ✔ | ✔ | `A-DOOR` (4) |
| `windows` | 3 parallel lines + jambs | ✔ | ✔ | `A-GLAZ` (5) |
| `dims` | wall lengths + overall dimension lines | ✔ | ✔ | `A-ANNO-DIMS` (8) |
| `text` | room name + area | ✔ | ✔ (as widget overlay) | `A-AREA-IDEN` (2) |
| `annot` | strokes + notes | ✔ | ✔ (notes as widget overlay) | `A-ANNO-MARKUP` (1) |

**Order of the list** (painter's algorithm): fills → wall bands → masks → lines/arcs → dims → texts → annotations.
Masks must come after **all** wall bands, so a door in a shared wall isn't covered by the neighbouring room's band.

### 7.2 Openings geometry (per wall i)
`p0 = a + u·s0`, `p1 = a + u·s1` on the inner face, `q0/q1 = p0/p1 + nOut·t` on the outer face.

- **Door:** the hinge is at `p0` (hingeAtStart) or `p1`. If `swingIn` is true, the hinge stays on the inner face and the door swings toward `nIn`. Otherwise the hinge moves to the outer face and the door swings toward `nOut`. The leaf is drawn open, perpendicular to the wall, with an arc back to the closed position.
- **Window:** lines on the inner face, the outer face and the centre line, plus jambs.
- **Opening:** mask + jambs only.

### 7.3 Labels and bounds
- The wall length label shows the **measured** value (`room.walls[i].length`), not the adjusted geometry. It is placed 20 cm inside the wall.
- Overall dimensions use the bounding box of the outer polygons only. **Annotations are excluded** from it, but they are included in `Drawing.bounds` (used for fitting and scaling).
- `Drawing.bounds` = building box inflated by 110 cm (or 30 cm without dims), expanded to include annotations.

---

## 8. Screens

### 8.1 `ProjectsScreen` (home)
List sorted by `updated`, search over name, client and address, duplicate and delete (bottom sheet).
A new project copies the engineer, thickness, paper and unit from the most recent project.

### 8.2 `ProjectInfoScreen`
A form for the project fields. It returns `true` on save. The caller saves to disk.

### 8.3 `PlanScreen` (the main canvas)
**View transform:** `screen = world · _s + _t` (`_s` = px per cm). `_fit()` fits `Drawing.bounds`.

**Gestures:** a `Listener` (raw pointers, used for drawing) wraps a `GestureDetector` (scale, tap):

| Tool | 1 finger / pen | 2 fingers | Tap |
|---|---|---|---|
| `move` | pan; drag a note; drag the **selected** room | pinch-zoom/pan | select room / edit note |
| `pen` | draw a stroke (or pan, if "pen only" is on and the input is a finger) | zoom/pan, cancels the stroke | – |
| `text` | pan | zoom/pan | add a note / edit the tapped note |
| `eraser` | erase whatever you touch (strokes + notes) | zoom/pan | – |

- The inverted stylus end (`PointerDeviceKind.invertedStylus`) erases in pen mode.
- **Undo** (`_history`) holds the ids of strokes and notes added in this session only.
- **Snapping** (`_snapRoom`, on drag end): for axis-aligned edges, the candidate offsets are `0` (in line) and `±thickness` (wall to wall). The smallest one under 25 cm wins, in x and in y separately.
- The bottom bar for a selected room has: Edit, Rotate 90°, Duplicate, Delete, Close.
- The app bar has: Rooms list (with areas and closure warnings), PDF, and a menu (info, DXF, snap toggle, clear drawings).

### 8.4 `RoomEditorScreen`
- At the top, a preview of the room in **local** coordinates (`previewProject()` copies the room at 0,0, rotation 0). Walls are numbered, the focused wall is highlighted, and the start (green) and end (red) dots show while the room is open.
- A closure banner shows the misclosure (green ≤ 2, orange ≤ 5, red > 5 cm), with an **Auto-close** button. Auto-close changes the last wall's turn so it points to the start, then adds the closing wall.
- Name (with quick chips), ceiling height, the compass-rule switch, and a **Rectangle** dialog.
- `_WallRow`: length field (Next goes to the next wall, or adds one at the end), AR button, a corner toggle (R 90° ↔ L 90°) and a ⋮ menu (custom angle, thickness, insert, delete).
  Inserting or deleting a wall **re-indexes the openings**.
- It saves 600 ms after the last change (debounced) and again on dispose. Walls with length 0 are removed when you leave.

### 8.5 `OpeningEditorScreen`
It edits a **copy** and writes it back on save (it returns `'save'` or `'delete'`). The distance can be measured from the green (start) or red (end) corner. A warning shows when the opening doesn't fit on the wall, and Save is disabled.

### 8.6 `PdfPreviewScreen`
`PdfPreview(build: buildPdf)` with print and share. The file name is the project name, cleaned.

---

## 9. Exports

### 9.1 PDF (`lib/export/pdf_export.dart`)
- Landscape A3 or A4, margin 22 pt, title block 58 pt high.
- **Scale:** the smallest of `1:20, 25, 50, 75, 100, 125, 150, 200, 250, 300, 400, 500, 750, 1000` where
  the drawing fits. `k = 28.3465 / scale` pt per model cm. `map()` converts model (y-down) to PDF (y-up).
- **Sheet 1:** a `pw.CustomPaint` with all the vector primitives (Helvetica for dimension numbers), a north arrow and a scale bar.
  A `pw.Stack` overlay holds the **room labels and notes as `pw.Text` widgets** with the Amiri font and
  `textDirection` from `isRtl()`. This is needed because raw `drawString` doesn't shape Arabic.
- **Sheet 2+ (MultiPage):** the room schedule (area, perimeter, ceiling, net wall area = perimeter × height − openings, closing error), the door and window schedule, and notes.
- The theme uses `ThemeData.withFont(base: Amiri, bold: Amiri-Bold)` on both pages.
- Text sizes: small 5.5, medium 7, large 8.5 pt (× 1.2 on A3).

### 9.2 DXF (`lib/export/dxf_export.dart`)
- AutoCAD **R12 (AC1009)** ASCII. Units are **cm**. Y is flipped up. It contains HEADER (extents), TABLES (layers) and ENTITIES.
- Entities: `LINE`, `ARC` (angles converted for the y-flip, CCW), `TEXT` (centred, rotated).
- Non-ASCII characters are written as `\U+XXXX` (AutoCAD reads these). Stroke colours map to the nearest ACI colour (`_aci`).
- Fills and masks are not exported (no HATCH).
- The file is shared through `SharePlus.instance.share(ShareParams(files: [XFile]))`.

---

## 10. AR measuring (native)

### 10.1 Channel API – `MethodChannel('measureplan/ar')`
| Method | Returns | Notes |
|---|---|---|
| `isSupported` | `bool` | `ArCoreApk.checkAvailability`: supported or still checking → `true`. The result is cached in Dart. |
| `measure` | `double?` cm, or `null` if cancelled | Starts `ArMeasureActivity` for a result. Returns `BUSY` if one is already running. |

Dart side: `lib/ar.dart` (`ArMeasure.isSupported()`, `ArMeasure.measure()`). The value is rounded to 0.5 cm in the UI.

### 10.2 `ArMeasureActivity`
- `GLSurfaceView` (GLES2) draws the camera background (`BackgroundRenderer`, OES texture, `transformCoordinates2d`).
- `OverlayView` draws the crosshair (green when a surface is hit), the yellow points and the line.
- ARCore config: AUTO focus, **horizontal and vertical planes**, LATEST_CAMERA_IMAGE, depth AUTOMATIC when supported.
- Each frame: hit test at the **screen centre**. It accepts a Plane (pose inside the polygon), a Point with a surface normal, or a DepthPoint.
- Buttons: Cancel, Undo, + Point (max 2 anchors), Use (returns `cm` in the result intent).
- Errors (no camera permission, ARCore declined or unsupported, camera busy) show a toast and return CANCELED.
- Accuracy is about ±1–3 cm and depends on lighting and texture. The UI should keep calling it "check only".

---

## 11. How-to recipes

### Add a field to a model
1. Add the field + constructor default in `models.dart`.
2. Add it to `toJson()` and to `fromJson()` **with a default** (`?? …`), for backward compatibility.
3. Check `copy()` for rooms and openings (it goes through JSON, so this is usually automatic).
4. Show it in the screen that owns it, and call `_changed()` / `Storage.save`.

### Add a new kind of plan element (e.g. electrical points, columns)
1. Model: a new class plus a list on `Project` or `Room` (store room-attached items in room-local coordinates, like openings).
2. `drawing.dart`: emit primitives (prefer existing types; add a `Layer` if it needs its own DXF layer and colour).
3. Add the new layer to the `switch` in **all three** renderers: `plan_painter.dart`, `pdf_export.dart` (`_stroke` / painter), and `dxf_export.dart` (`layers` map).
4. UI: a tool in `PlanScreen` (`Tool` enum + `_toolBtn` + gesture branch), or a section in `RoomEditorScreen`.
5. If it should appear in the schedules, add a table in `buildPdf`'s MultiPage.

### Add a PDF page or section
Add a `pw.Page` / `pw.MultiPage` in `buildPdf()` with `theme: theme`, and use `_t()` for any user text (Arabic-safe).

### Add a native feature
Put the Kotlin in `android_src/`. Add any manifest or gradle changes to `tool/patch_android.py` (keep it idempotent).
Expose it through a new method on `measureplan/ar` or a new channel in `MainActivity`.

### Release
Push to `main`. CI publishes `build-N`. Bump `version:` in `pubspec.yaml` for user-visible releases.

---

## 12. Testing checklist (manual, until tests exist)

- [ ] Rectangle 400×300 → area 12.00 m², closing error 0.0.
- [ ] L-shaped room (6 walls, one left turn) → correct area and outline. Walking anticlockwise gives the same result.
- [ ] Enter 1–2 cm of error → orange/red banner; the compass switch closes the outline; Auto-close adds a wall.
- [ ] Door hinge on the start or end side, swinging in or out; window with a sill; an opening that doesn't fit is blocked.
- [ ] Insert or delete a wall that has openings after it → the openings stay on the right walls.
- [ ] Two rooms snap wall to wall with a gap equal to the wall thickness.
- [ ] Draw with a finger; "pen only" mode with a stylus (the finger pans); the eraser; undo; notes in Arabic and English.
- [ ] PDF on A4 and A3: scale chosen, Arabic room names and notes shaped correctly, schedules page.
- [ ] DXF opens in AutoCAD / LibreCAD with the correct layers, cm units and orientation.
- [ ] AR on an ARCore phone (measure a known 100 cm); on an unsupported phone the AR button is hidden.
- [ ] Kill the app during editing → the data is still there (debounced save).

Suggested first unit tests (`test/`): `RoomGeom` (area, orientation, misclosure, compass rule, offset),
`Project` JSON round-trip, `buildDxf` output parses (count of LINE entities).

---

## 13. Known limitations / technical debt

- No automated tests, and no `flutter analyze` step in CI (worth adding: `flutter analyze --no-fatal-infos`).
- The release is signed with the debug key. For Play Store: add a keystore + `key.properties` in the patch script and GitHub secrets.
- The whole drawing is rebuilt on every frame or change (`buildDrawing` in `build`). This is fine for apartments, but cache it if projects get big.
- The undo history covers only drawings and notes in the current session (not rooms or walls).
- Rooms rotate only in 90° steps. Snapping works only for axis-aligned edges.
- Room labels sit at the polygon centroid, which can fall outside a strongly L-shaped room.
- Single floor per project. No l10n (English UI only).
- The DXF has no HATCH or real DIMENSION entities (dimensions are TEXT + LINE).
- `flutter create` runs in CI with the latest Flutter stable. A breaking template change could need a patch-script update.

---

## 14. Roadmap (agreed ideas, by priority)

1. **Quantity take-off:** tiles/porcelain with waste %, paint by coats, gypsum board, skirting and cornices → a PDF page + Excel export.
2. **Bill of quantities / price offer:** unit prices per item → a client quote with the company branding.
3. **Bluetooth laser meter** (Bosch GLM / Leica DISTO BLE) → fills the focused length field.
4. **Photos** attached to a room or to a numbered pin on the plan → a photo appendix in the PDF.
5. **Electrical and plumbing points** (sockets, switches, lights, AC, taps, drains) with heights.
6. **Wall elevations** per wall (openings, heights) for carpenters and tilers.
7. **Diagonal check** to verify and correct the corner angles.
8. Multiple floors per project; company logo and signature in the title block.
9. Columns, beams, stairs and shafts as plan elements.
10. Backup / sync (Google Drive) and project import/export (`.json` share).
11. Full Arabic UI (Flutter l10n + RTL).

---

## 15. Notes for AI coding assistants

- Read §5 (conventions) and §7 (drawing pipeline) first. Most features touch `models.dart` → `drawing.dart` → the 3 renderers.
- Never edit `android/` (it is generated). Use `android_src/` and `tool/patch_android.py`.
- Keep the JSON backward compatible (defaults in `fromJson`).
- User text can be Arabic: use `isRtl()` on screen, and `_t()` plus the Amiri theme in the PDF. Never `drawString` user text.
- After a change, push and check the GitHub Actions run (`gh run watch`). The compile errors are in `gh run view <id> --log-failed`.
