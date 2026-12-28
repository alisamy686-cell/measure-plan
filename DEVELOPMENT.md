# ARCHMIX MeasurePlan – Developer Guide (v2.0)

Everything you need to understand, change and extend the app. Give this file
to a developer or an AI coding assistant as the starting context. The design
documents that drove v1.1–1.5 are `TECHNICAL_AUDIT.md`,
`ARCHITECTURE_PROPOSAL.md`, `IMPLEMENTATION_ROADMAP.md` and `DESIGN_SYSTEM.md`;
v2.0 was built from `ARCHMIX-MeasurePlan-V2-Prompt.md` (plan:
`V2_PHASES_1-3_AUDIT_AND_PLAN.md`). AR field testing: `AR_FIELD_TEST.md`.

- **Repository:** https://github.com/alisamy686-cell/measure-plan
- **App id:** `com.archmixdesign.measure_plan` (it installs next to the old `com.measureplan.measure_plan` 1.0)
- **Platform:** Android (Flutter 3.50.4 pinned, Dart 3.14) + native Kotlin for ARCore and the file picker
- **Size:** about 6,700 lines of Dart, 540 of Kotlin, 230 of Python; 66 unit tests plus 10 screen/export renders

---

## 1. What the app does

A site-survey and floor-plan app with two working modes over **one shared data model**:

| | Simple | Professional |
|---|---|---|
| Rooms | shape cards, freehand, guided wall-by-wall, **draw on the plan** (corners or freehand, straightened), **AR room survey** | the same, plus the full wall list, custom angles, per-wall thickness, closure correction; freehand not straightened by default |
| Plan editor | select corner / length / opening / wall / column / dimension / room; inline length editor; drag corners; add/delete corners; doors & windows on a wall; columns; dimensions; room types; multi-select + align; join / keep separate shared walls | the same, plus free rotation, wall thickness, drawing number/revisions, architectural PDF, AR quality appendix |
| Wording | plain sentences ("doesn't close – 2 cm gap") | technical ("Misclosure 2.0 cm (compass rule)") |

Outputs: **PDF** (survey or architectural plan, ARCHMIX title block, schedules), **DXF** (AutoCAD R12, cm), and **.mplan** project files (export/import/backup).

---

### Two geometry modes (v2)
A room is either a **walk** (v1: wall lengths + turns, possibly compass-corrected) or a **polygon** (corner points). Legacy rooms stay walks. The first geometry edit on the canvas (length via the inline editor, corner drag, add/delete corner) converts a walk into a polygon in the same undo step, keeping the original walk in `walkSource` and each wall's first value in `Wall.measured`. Drawn rooms and AR rooms are polygons from the start. `RoomGeom.of()` gives the same outputs for both.

## 2. Repository layout

```
lib/
├── main.dart                      app, theme, lifecycle flush, global snackbar for storage errors
├── models.dart                    Project, Room, Wall, Opening, Stroke, Note, Revision, Vertex, Measurement,
│                                  SharedWallLink, StructColumn, DimensionNote + RoomGeom (schema 3)
├── drawing.dart                   buildDrawing(): primitives for screen/PDF/DXF, DrawingProfile
├── storage.dart                   save queue, .bak, quarantine, schema-1 backup, export/import (.mplan)
├── ar.dart  files.dart            native channels (measureplan/ar, measureplan/files)
├── core/
│   ├── app_settings.dart          Simple/Pro mode, grid, last engineer (app_settings.json)
│   ├── history.dart               undo/redo for every edit (snapshot steps, checkpoint API)
│   ├── commands/
│   │   └── project_commands.dart  validated one-step commands (lengths, corners, rooms, links,
│   │                              openings, columns, dimensions, align) + shared-wall propagation
│   ├── geometry/
│   │   ├── polygon_utils.dart     shoelace, perimeter, offset, centroid, point-in-polygon, validation
│   │   ├── polygon_edit.dart      convert walk→polygon, wall length (keep angles / move corner),
│   │   │                          move/add/delete corner, opening re-index & clamp, room from points
│   │   ├── dimension_engine.dart  wall labels, facade chains, overall dims, manual dims (stacking)
│   │   ├── apartment_geometry.dart shared walls, overlaps, gaps, open rooms, misclosure issues
│   │   ├── snapping_engine.dart   room-to-room snap (in line / wall-to-wall)
│   │   ├── shape_presets.dart     rectangle, square, L, U → walls (+ validation, area)
│   │   └── sketch_recognizer.dart freehand stroke → squared walls (marked `sketched`)
│   └── theme/                     app_colors, app_typography, app_theme (DESIGN_SYSTEM.md)
├── features/editor/
│   ├── editor_core.dart           hit testing, selection, point snapping, overlay model, length parsing
│   └── dimension_editor.dart      inline length editor docked above the keyboard
├── features/ar_survey/
│   ├── ar_survey.dart             payload validation, metres → plan cm, room from survey, quality, log
│   └── survey_review_screen.dart  review: wall list + quality, corrections, tape refs, log export
├── features/room_builder/
│   ├── new_room_screen.dart       name chips + shape cards + lettered dimension form
│   ├── guided_walls_screen.dart   Simple wall-by-wall (one wall per step), also confirms sketches
│   └── sketch_room_screen.dart    draw the outline on a 1 m grid
├── screens/                       projects (dashboard), project info, plan, room editor,
│                                  opening editor, PDF preview (profile switch in Pro)
├── widgets/                       plan_painter (canvas, text cache, grid, markers), mode_chip
└── export/                        pdf_export.dart, dxf_export.dart

android_src/                       MainActivity.kt (channels), ArMeasureActivity.kt (ARCore tape),
                                   ArSurveyActivity.kt (AR room survey)
tool/patch_android.py              patches the generated android/: Kotlin, ARCore, signing, icon, splash, fonts
tool/render_exports.py             CI: ezdxf audit + DXF → PNG
assets/brand/                      logos (PNG) and launcher icon sources (android/res/mipmap-*)
assets/fonts/                      downloaded by patch_android.py (not in git)
test/                              unit + widget tests (run by `flutter test` and CI)
test_screens/                      screen and export renders (CI only, `--update-goldens`)
.github/workflows/                 build-apk.yml, baseline.yml (checks), screenshots.yml
```

`android/` is generated by `flutter create` on every build and is **never committed**. Native changes go in `android_src/` or `tool/patch_android.py`.

---

## 3. Build, CI and release

| Workflow | Runs on | Does |
|---|---|---|
| **Checks** (`baseline.yml`) | push to `feature/**`, `audit/**`, PRs | fonts → `flutter analyze` (fails on warnings/errors) → `flutter test` |
| **Build APK** (`build-apk.yml`) | push to `main`, `feature/**` | `flutter create --org com.archmixdesign` → `patch_android.py` → `flutter test` → `flutter build apk --build-number=<run>` → **release only from `main` and only when signed with the fixed key** |
| **Screenshots** (`screenshots.yml`) | push to `feature/**` | renders 16 app screens (incl. the V2 editor states) + sample PDFs (A3, A4, architectural, V2) + two DXFs to PNG and audits the DXFs with ezdxf → force-pushes them to the `screenshots` branch |

### Signing (required for releases)
GitHub → Settings → Secrets and variables → Actions:
- `MP_KEYSTORE_BASE64`: the base64 of `archmix-measureplan-release.jks`
- `MP_KEYSTORE_PASSWORD`: its password (key alias `measureplan`, same password)

Without them CI builds with a temporary debug key, reports `SIGNING=debug`, and **does not publish**. That protects users from installing a build that later updates can't replace. Keep the `.jks` safe. If it's lost, updates can't be installed over the app.

### Local build
```bash
flutter create --platforms=android --org com.archmixdesign --project-name measure_plan .
python3 tool/patch_android.py         # MP_KEYSTORE_* env vars optional
flutter test && flutter run
```

### Version
`pubspec.yaml` holds `version: X.Y.Z+1`. CI overrides the build number with the run number (`versionCode` always rises).

### Visual review without a phone
Push to a `feature/` branch, then `git fetch origin screenshots` → PNGs of the screens and exports. Add new screens to `test_screens/screens_test.dart`.

---

## 4. Conventions (unchanged from 1.0, still mandatory)

| Topic | Rule |
|---|---|
| Units | All model lengths are **cm** (double). Areas are m². Display uses `Project.fmtLen()` (`unit` `m`/`cm`) |
| Space | 2D, **y-down**. The PDF and DXF flip y |
| Angles | `Wall.turn` in degrees, + = right (clockwise on screen). Primitives use radians |
| Measured vs drawn | Labels show the **measured** `Wall.length`; geometry may be compass-corrected. `~` marks sketched (unconfirmed) lengths |
| Geometry authority | `RoomGeom.of()` for a room, `ApartmentGeometry.of()` for relations. Screens and exports never compute geometry themselves |
| Mutations | Geometry and relationship changes go through `ProjectCommands` (validate → apply → keep links → one undo step; failure = a plain reason and no change). Simple field edits may change the model and call `History.of(project).checkpoint('Label', mergeKey: …)` |
| Provenance | Measured values are never overwritten: `Wall.measured` keeps the first value and source, `Wall.corrections` (≤ 10) the later ones (`arMeasured`, `manuallyEntered`, `manuallyCorrected`, `imported`, `derived`) |
| AR quality | Rules, never percentages: HIGH / VERIFY / LOW (see §10) |
| Colours / text styles | Only from `core/theme` (no raw `Color(0x…)` in new UI code) |
| User text | Can be Arabic: `isRtl()` on screen; `_t()` in the PDF (Arabic is drawn with Amiri directly, never as a fallback) |

---

## 5. Data model and file format (schema 3)

```
Project  schemaVersion=3, id, name, address, client, engineer, date, northAngle,
         wallThickness, paper A4|A3, unit m|cm, drawingNo, revisions[], rooms[], strokes[], notes[],
         links[]?, columns[]?, dimensions[]?, updated, …extra
Room     id, name, type?, customType?, height, x, y, rotation, adjustClosure, locked,
         geometryMode walk|polygon, vertices[]? (id, x, y, source; local cm), walkSource?, survey?,
         walls[], openings[], …extra
Wall     id, length, turn, thickness?, sketched?, measured? {value, source, at, quality?}, corrections[]?
Link     id, roomA, wallA, roomB, wallB, status confirmed|rejected, thickness?
Column   id, shape rectangle|square|circle, width, depth, x, y (world centre), rotation, kind, label?
Dimension id, a, b (world cm), offset
Opening  id, type door|window|opening, wall (index), wallId, offset, width, height, sill, hingeAtStart, swingIn
Revision no, date, by, description
Stroke   id, pts[x0,y0,…] (0.1 cm), color, width       Note  id, x, y, text, color, size
```

- **Backward compatible:** every field has a default; a 1.0 file (no `schemaVersion`) loads as schema 1, a 1.5 file as schema 2. On load, a one-time copy goes to `projects/_backup/<id>.v<N>.json`, and the file is rewritten as schema 3 on the next save. All legacy rooms load as walks; their geometry is unchanged.
- **Forward compatible:** unknown keys are kept in `extra` and written back unchanged.
- `Opening.wallId` wins over the index when both exist (stable after wall edits).
- Optional fields (`locked`, `sketched`, `drawingNo`, `revisions`, all v3 fields) are written only when set.
- `Room.survey` keeps the raw AR result (metres) plus `tape` (wall id → typed tape cm) for the survey log.

### Storage (`storage.dart`)
One JSON file per project in `<appDocuments>/projects/`. There is a per-project save queue (serialised, newest state wins); each write goes to a unique temp file (flushed), the previous version is kept as `.bak`, then the temp file is renamed. `loadAll()` restores a damaged file from `.bak` or moves it to `_corrupt/`; the dashboard reports both. `flushAll()` runs when the app goes to the background. Export: `exportProject()` / `exportAll()` → `.mplan`. Import: `parseImport()` accepts a project, a backup or a raw 1.0 JSON; an id clash becomes a copy.

---

## 6. Geometry

- **RoomGeom** (`models.dart`): walked path → compass rule (optional) → placed polygon → signed area/orientation → outer face by per-edge thickness (`offsetPolygon`). The results are pinned by `test/baseline_test.dart`.
- **Polygon rooms**: `RoomGeom` takes the vertices as the inner faces exactly (misclosure 0), orientation from the signed area, outer face by per-edge thickness. Validation (`polygonIssues`): ≥ 3 corners, no zero (< 0.5 cm) or duplicate edges, no self-intersection, non-zero area, finite numbers. Edits that would break it are refused with the reason.
- **Wall length policies** (`polygon_edit.dart`): the start corner stays; **Keep angles** moves every corner from the end corner up to the next antiparallel wall (that wall stretches); **Move corner** moves only the end corner. The editor offers the choice only when both exist.
- **ApartmentGeometry**: facing edges (antiparallel ±1°, overlap ≥ 20 cm, gap ≤ thickness + 3 cm) are classified as **auto** (gap = thickness ± 0.5 cm, as in v1.5), **confirmed** (a `SharedWallLink`, its thickness = the measured gap) or **suggested** (shown dashed with "?"; Join / Keep separate). Rejected links are never suggested again. A confirmed link moves the partner's face when one side is edited (one undo step). Issues: overlaps, gaps, open rooms, misclosure > 5 cm, invalid shapes, broken links, thickness mismatch; never fixed automatically.
- **Snapping**: in line with any parallel edge; wall-to-wall (gap = the neighbour's thickness) only where the ranges overlap; tolerance 25 cm; haptic tick.
- **Shape presets / sketch recognizer**: both output ordinary walls, so everything downstream is unchanged. Sketches: RDP (14 px), merge corners < 20°, square edges within 15° of the axes, clockwise from the top-left, lengths rounded to 5 cm, `sketched = true` until confirmed.

- **Editor hit testing** (`editor_core.dart`): 24 dp radius. Corners of the selected room first; then the nearest of length label / opening / shared-wall suggestion / wall (the priority order only breaks ties: zoomed out, a label and its wall are within one finger); then columns, manual dimensions, rooms. Drags hit-test where the finger touched down (Flutter only starts a drag after ~36 dp).
- **Point snapping**: endpoint → midpoint → x/y alignment (two alignments = intersection) → angle (15° from the previous point) → grid (1/10/50/100 cm). Snap kind and live length are shown at the cursor; a chip turns snapping off.

## 7. Drawing pipeline (`drawing.dart`)

`buildDrawing(project, {overallDims, profile})` → `Drawing(prims, bounds)`. The order of the list is the paint order:
**wall bands → room floors → DXF wall lines (+ centre lines) → opening masks → columns → doors/windows → dimensions → texts → annotations**.
Floors are painted after the bands, so a thicker wall never spills into the neighbouring room.

| Layer | Screen | PDF | DXF |
|---|---|---|---|
| wallFill / roomFill / mask | ✔ | ✔ | – |
| walls (faces split at openings; the outer face is skipped on shared stretches) | – | – | A-WALL |
| doors / windows / sketch | ✔ | ✔ | A-DOOR / A-GLAZ / A-WALL-SKETCH |
| dims (per-wall labels in the survey profile; chained + overall in both) | ✔ | ✔ | A-ANNO-DIMS |
| text (room name + area) | ✔ | ✔ (Jost/Amiri widgets) | A-AREA-IDEN |
| annot (strokes, notes) | ✔ | ✔ | A-ANNO-MARKUP |
| columns (fill + outline) | ✔ | ✔ (+ schedule) | S-COLS |
| centerline (once per shared wall) | – | – | A-WALL-CNTR |

Dimensions come from `core/geometry/dimension_engine.dart`. On screen, dimension labels that would overlap an earlier one (or be < 5 px) are hidden until you zoom in. DXF stays R12 (AC1009); there are no DIMENSION entities (dimensions are lines + text).

Chained dimensions use only the corners on each facade (both wall faces), so the top chain reads `wall | room | wall | room …`.

## 8. Undo / redo (`core/history.dart`)

`History.of(project)` per open project. `checkpoint(label, mergeKey)` records the difference since the last recorded state; checkpoints with the same `mergeKey` within 1.5 s merge (typing). `begin()`/`commit()` group changes explicitly. Undo/redo restore **in place** (same `Room`/`Wall`/`Opening`/`Note` objects, matched by id), so open screens stay valid. The limit is 200 steps, in memory only. Every edit on the plan, in the room editor, guided walls, the opening editor (through its caller) and project info is recorded.

## 9. Screens

**Plan editor states** (bottom bar follows the selection): room (Door/Window in Simple, Edit, Type, Rotate, Lock, Duplicate, Detach, Delete) · wall (Length, Add corner, Door, Window, Thickness in Pro, Room) · corner (Delete corner) · opening (Edit, Other wall, Hinge, Swing, Delete; head height for windows) · column (Size, Shape, Rotate, Duplicate, Delete) · dimension (Other side, Further, Delete) · multi-select (Align left/centre/right/top/middle/bottom) · inline length editor. Tools on the left: Select, Draw a room, Dimension, Pen, Text, Eraser, Undo, Redo. **Add**: measure a room, AR survey (when ARCore is available), draw on the plan, column.


- **Projects**: cards with live plan thumbnails, search, mode chip; menu: import, back up all; per project: export, duplicate, delete.
- **Plan**: paper canvas with an optional grid. The left rail has Move / Draw / Text / Erase / Undo / Redo. The top shows tool options or a "N things to check" chip, with red markers on the canvas. Selected room bar: (Door, Window in Simple) Edit, Rotate, Lock, Duplicate, Delete (undo snackbar). Rooms are dragged with snapping; locked rooms don't move.
- **Add room** → presets / Draw it / Wall by wall. Simple goes back to the plan or the guided steps; Pro opens the room editor.
- **Room editor**: preview with wall numbers, closure banner, name chips, ceiling, wall rows (length, AR, corner toggle, ⋮ menu; angle/thickness only in Pro), doors and windows, undo/redo.
- **PDF preview**: Survey / Architectural toggle (Pro), print, share.

## 10. Native

`measureplan/ar`: `isSupported`, `deviceCapabilities` → `{arcore, arcoreInstalled, depth, model}`, `surveyRoom` → JSON string or null, `measure` → `double` cm (the value chosen in the AR screen). The AR screen shows **Level** (horizontal, the default for walls) and **Direct** (3D) and returns `cm`, `cm3d`, `cmHorizontal`; the camera is labelled "check only". `measureplan/files`: `pickText` (SAF, ≤ 50 MB). Pending results are completed in `onDestroy`.

**AR room survey** (`ArSurveyActivity.kt`, one session per room, horizontal planes only): lock the floor on a detected upward plane → the screen-centre ray is intersected with that floor height (also beyond the detected patch, flagged `onPlane=false`) → "Add point" averages 15 frames and records the spread → "Close room" (gold when within 25 cm of P1) → "Confirm" returns one JSON (`version 1`, metres, points with id/seq/x/y/z/t/tracking/planeId/onPlane/depthConfidence/spreadCm/distanceM/quality/driftCm, warnings, device). Rejected: tracking not normal, ray misses the floor, > 6 m, spread > 5 cm, tracking lost during the capture. Quality: **HIGH** = on the plane, spread ≤ 1 cm, ≤ 3 m, no drift; **LOW** = spread > 3 cm or tracking interrupted since the last point; otherwise **VERIFY**. Floor drift > 2 cm is a warning. Overlay is native (gold `#B8913A` lines, pale gold `#E5CB88` preview); no per-frame channel traffic; anchors are released on undo, reset and exit. Dart (`ar_survey.dart`) validates the payload, converts metres → cm with P1 at the origin and P1→P2 along +x (x/z → plan x/y, not mirrored), builds a polygon room (`arMeasured`, wall quality = the weaker corner) and opens the review.

## 11. Tests

| File | Covers |
|---|---|
| `baseline_test.dart` | geometry golden values, JSON, primitives, DXF/PDF build (the shared-face test documents the Sprint 4 change 2 → 1) |
| `sprint0_test.dart` | wall removal re-indexing, save queue (50 rapid saves), .bak recovery, quarantine, export/import |
| `sprint2_test.dart` | presets close exactly, areas, validation, autoClose |
| `sprint3_test.dart` | schema 2 migration, wallId, extra keys, backup, undo/redo (+ identity, merge, fuzz, limit) |
| `sprint4_test.dart` | shared walls, DXF door cut, band order, overlaps, gaps, snapping, lock |
| `sprint5_test.dart` | sketch recognition (rectangle, L, rejects), sketched flag |
| `sprint6_test.dart` | chains, profiles, revisions, NTS, PDF builds with Arabic |
| `v2_geometry_test.dart` | polygon areas/validation, walk == polygon, both length policies, corner ops, opening re-index/clamp, commands (one undo step, refusals), shared-wall propagation, suggestions/reject, schema 3 round trip + migration backup |
| `v2_editor_test.dart` | hit priority and nearest-wins, snapping order and intersections, length parsing (m, cm, Arabic digits), columns/centre lines/manual dims in drawing and DXF, dimension stacking |
| `v2_ar_survey_test.dart` | recorded survey → room (cm, orientation, provenance, quality), bad payloads, correction keeps the AR value, AR room == drawn room through the same commands, survey log |
| `v2_plan_widget_test.dart` | real taps: inline length edit with "m", corner drag, point-by-point room |
| `widget_test.dart` | app smoke test (also stops `flutter create` from adding its template test) |

Rules: geometry changes must keep the golden numbers unless the PR explains why; every model field needs a JSON round-trip test; file IO in widget tests goes inside `tester.runAsync`.

## 12. Status

**Done in v2.0 (V2 prompt, phases 1–3):** polygon rooms with validation and provenance; schema 3; command layer; on-canvas selection, inline length editor, corner drag/add/delete; point-by-point and freehand room drawing with snapping; manual dimensions; dimension engine module; columns; room types; multi-select + align; free rotation (Pro); shared-wall suggestions with Join / Keep separate, propagation and detach prompt; openings placed at the tap point, dragged along their wall, moved with "Other wall"; native AR room survey with review, corrections and survey log; PDF columns/types/AR appendix; DXF `S-COLS` + `A-WALL-CNTR`.

**Known limits / not in v2.0:**
- AR accuracy is **not established**: it must be measured on real phones with `AR_FIELD_TEST.md` before any claim. The Kotlin compiles in CI but has not run on a device here.
- Exact-gap shared walls stay automatic in both modes (as in v1.5) instead of being suggestions in Pro; there is no "joined automatically" undo toast.
- Snapping is turned off with a chip, not by a long press; opening resize handles are not on the canvas (Edit sheet instead); hinge/swing flip via buttons, not by tapping the symbol.
- Walls are not cut by columns; no DXF R2000 / DIMENSION entities; Smart Survey phases 4–5 (raw depth, scan, BLE laser) are out of scope.

**Needs a real device:** AR survey and AR tape accuracy, performance on mid-range phones, printing a PDF at scale, opening the DXF in AutoCAD (ezdxf passes with 0 errors).

## 13. Notes for AI coding assistants

1. Read §4 (conventions) and §7 (pipeline) first. Most features touch `models.dart` → `drawing.dart` → the three renderers.
2. Never edit `android/`. Keep JSON backward and forward compatible. Geometry edits go through `ProjectCommands`; every edit is recorded through `History`.
3. Never overwrite a measured value; never show an AR accuracy percentage.
4. Work on `feature/<name>`, push, check **Checks**, **Build APK** and **Screenshots** (`gh run watch`, then `git fetch origin screenshots`), then fast-forward `main`.
5. Look at the rendered screens and PDFs before you call UI or export work done.
