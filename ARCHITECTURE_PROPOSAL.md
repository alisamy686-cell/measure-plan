# ARCHITECTURE PROPOSAL – ARCHMIX MeasurePlan 2.0

Status: **Proposal for approval**. Based on `TECHNICAL_AUDIT.md` (findings are referenced as A1, G1, R2…).

---

## 1. Principles

1. **Strangler, not rewrite.** New modules wrap the existing classes. `RoomGeom`, `buildDrawing()`, the `Prim` types, `PlanPainter`, `buildPdf()`, `buildDxf()`, `ArMeasureActivity` all keep working through every sprint.
2. **One source of geometry.** `RoomGeom.of()` stays the authority for a single room. A new `ApartmentGeometry` *consumes* `RoomGeom`s and never recomputes room polygons.
3. **One mutation gateway.** All edits go through `ProjectStore.execute(Command)`. That gives undo/redo, change tracking, cache invalidation and saving in one place.
4. **Measured ≠ displayed.** Inputs (walls as measured, observations) are never overwritten by derived geometry. Derived data is recomputed, not stored, unless the user overrides it.
5. **Mode is a UI concern.** Simple and Professional modes read and write the *same* model. Switching modes changes which tools are visible, never the data.
6. **No new runtime dependencies** unless they are justified in writing. Everything below uses Flutter/Dart built-ins (`ChangeNotifier`, `ListenableBuilder`, `dart:ui` `Picture`) and the packages already in `pubspec.yaml`.

---

## 2. Target structure (incremental)

Existing files stay where they are until a sprint deliberately moves one. When a file moves, the old path keeps a one-line `export` for one release.

```
lib/
├── main.dart                         (theme → core/theme)
├── models.dart                       KEEP: Project/Room/Wall/Opening/Stroke/Note + RoomGeom
├── drawing.dart                      KEEP: Prim types + buildDrawing() (becomes a thin wrapper)
├── storage.dart                      KEEP API: delegates to core/storage
├── ar.dart                           KEEP: + measureV2(), capabilities()
│
├── core/
│   ├── geometry/
│   │   ├── polygon_utils.dart        shoelace, centroid, pointInPolygon, segment ops, RDP, polylabel
│   │   │                             (pure functions extracted from RoomGeom privates; RoomGeom calls them)
│   │   ├── apartment_geometry.dart   ApartmentGeometry: wall segments, shared walls, issues  (G1)
│   │   ├── snapping_engine.dart      SnapEngine (moved out of plan_screen._snapRoom)        (G3)
│   │   ├── validation_engine.dart    overlaps, gaps, self-intersection, closure thresholds
│   │   ├── dimension_engine.dart     auto + manual dimensions → Dimension list             (E4)
│   │   ├── shape_presets.dart        rectangle/square/L/U → List<Wall>
│   │   └── sketch_recognizer.dart    freehand stroke → List<Wall> (FR-02 method B)
│   ├── model/
│   │   ├── schema.dart               schemaVersion, migrations v1→v2               (A4)
│   │   ├── drawing_settings.dart     DrawingSettings, DimensionStyle
│   │   └── revision.dart             Revision (title-block revisions)
│   ├── commands/
│   │   ├── command.dart              Command, PatchCommand, CompositeCommand
│   │   ├── history.dart              undo/redo stacks, coalescing                   (U2)
│   │   └── project_store.dart        ProjectStore (ChangeNotifier), the single mutation gateway
│   ├── scene/
│   │   ├── scene_builder.dart        cached Drawing per room + apartment layer      (R1)
│   │   ├── overlay.dart              screen-only prims: selection, snap marks, grid, previews
│   │   └── text_cache.dart           TextPainter cache                              (R2, R3)
│   ├── storage/
│   │   ├── project_repository.dart   SaveQueue, .bak, corrupt quarantine, export/import (A1, A2, A6)
│   │   └── app_settings.dart         mode (simple/pro), last values; JSON in app documents
│   └── theme/
│       ├── app_colors.dart  app_typography.dart  app_theme.dart  (DESIGN_SYSTEM.md)
│
├── features/                         new UI, built from the existing screens
│   ├── projects/        (from screens/projects_screen.dart, project_info_screen.dart)
│   ├── plan_editor/     (from screens/plan_screen.dart split: canvas, gestures, toolbars, panels)
│   ├── room_builder/    (shape builder, sketch, wall-by-wall = screens/room_editor_screen.dart)
│   ├── openings/        (screens/opening_editor_screen.dart)
│   ├── annotations/     (markers, issue pins, notes)
│   └── export/          (screens/pdf_preview_screen.dart + export center)
│
├── widgets/plan_painter.dart         KEEP: + text cache, + static Picture layer
└── export/
    ├── pdf_export.dart               KEEP: + SheetBuilder, render profiles, ARCHMIX title block
    ├── dxf_export.dart               KEEP (R12 writer = "Compatibility DXF")
    └── dxf_writer_2000.dart          NEW AC1015 writer (units, LWPOLYLINE, DIMENSION, HATCH)
```

`screens/` keeps working while `features/` grows. Each screen moves in its own PR, with a "no behaviour change" review.

---

## 3. Data model changes (JSON schema v2)

All additions are **optional with safe defaults**. Missing `schemaVersion` means v1.

### 3.1 Changes to existing classes (`lib/models.dart`)

| Class | New field | Type / default | Why |
|---|---|---|---|
| `Project` | `schemaVersion` | `int`, written as `2` | migrations (A4) |
| | `drawingNo` | `String`, `''` | title block (E5) |
| | `revisions` | `List<Revision>`, `[]` | title block / revision history |
| | `settings` | `DrawingSettings`, defaults | grid, snap, dimension style |
| | `wallLinks` | `List<WallLink>`, `[]` | **user overrides only** for shared walls (§4.3) |
| | `dimensions` | `List<Dimension>`, `[]` | **manual** dimensions only (auto ones are derived) |
| | `extra` | `Map<String,dynamic>`, `{}` | unknown keys preserved on save (forward compatibility) |
| `Room` | `locked` | `bool`, `false` | FR-03 |
| | `shape` | `ShapeSpec?`, `null` | preset parameters while they still describe the walls |
| | `rev` | `int`, runtime only (**not serialized**) | bumped by commands; cache key for geometry and scene |
| | `extra` | as above | |
| `Wall` | `id` | `String`, generated at migration | stable reference (A5) |
| | `source` | `'manual'│'ar'│'laser'│'sketch'│'preset'`, `'manual'` | provenance (Smart Survey) |
| | `confirmed` | `bool`, `true` (`false` for sketch) | sketch walls must be confirmed |
| | `observations` | `List<SurveyMeasurement>`, `[]` | raw AR/laser readings, never overwritten |
| `Opening` | `wallId` | `String?` | stable reference; `wall` index kept and kept in sync |
| `Note` | `roomId`, `kind` (`note│marker│issue`), `number` | `null`, `'note'`, `null` | FR-07 |
| `Stroke` | `roomId` | `null` | optional attachment |

### 3.2 New classes

```dart
class DrawingSettings { bool showGrid = true; double gridCm = 10; bool snapGrid = true;
  bool snapEndpoints = true; bool snapWalls = true; DimensionStyle dim = DimensionStyle(); }
class DimensionStyle  { int precision = 0 /*cm decimals*/; double textMm = 2.5;
  double offsetMm = 8; bool showInternal = true; bool showOverall = true; bool showOpenings = false; }
class Revision        { String no; DateTime date; String by; String description; }
class WallLink        { String id; String roomA, wallA, roomB, wallB;   // wall ids
                        String mode /* 'auto'|'forced'|'separated' */; double? thickness; }
class Dimension       { String id; Offset a, b; double offsetCm; String kind; // manual only
                        String? text /* override */; }
class ShapeSpec       { String type /* rect|square|L|U */; Map<String,double> params; }
class SurveyMeasurement { String id; double cm; double? cmHorizontal; String source;
                        double? uncertaintyCm; String? confidence; bool validated; DateTime at; }
```

These complete the PRD §10.3 sketches. `ApartmentPlan.roomIds` is **not** needed: a project is one apartment (multiple floors are out of scope in 2.0). Shared walls are derived (§4.3), not stored.

### 3.3 Migration strategy (`core/model/schema.dart`)

```
load(file):
  json = decode(file)
  v = json['schemaVersion'] ?? 1
  if v < CURRENT:
      copy file → projects/_backup/<id>.v<v>.json   (once; never overwritten)
      json = migrate(json, from: v)                 (pure function, unit-tested)
  project = Project.fromJson(json)                  (unknown keys → extra)
```

- **v1 → v2:** give every wall an `id`; set `opening.wallId` from `opening.wall`; `schemaVersion = 2`. Nothing else changes, and geometry is identical (asserted by test).
- The migrated file is written **only on the next real save**. Opening a project never rewrites it.
- `test/fixtures/legacy_build1.json` + a v1 file from each future release become permanent golden fixtures.

---

## 4. Geometry engine

### 4.1 Layers

```
 Input (never mutated by derivation)        Derived (recomputed, cached)
 ───────────────────────────────────        ──────────────────────────────────────────────
 Room.walls (measured)  ───────────────►  RoomGeom (existing, authoritative per room)
 Room.x / y / rotation                         │
 Project.wallLinks (overrides)  ───────►  ApartmentGeometry
 Project.settings                              ├─ wallSegments: physical walls (each drawn once)
                                               ├─ sharedWalls: pairs + thickness + overlap interval
                                               ├─ exteriorBoundary
                                               └─ issues: overlaps, gaps, bad joins, misclosure
                                          DimensionEngine(apartment, settings) → auto Dimensions
```

### 4.2 `RoomGeom`: unchanged, made testable
- Its private helpers (`_offset`, centroid, `contains`, shoelace) move to `polygon_utils.dart` as pure functions. `RoomGeom` calls them, so the results are **bit-identical** (verified by the existing 7 geometry tests + new fixtures).
- A memo cache: `RoomGeom.of(room, project)` is keyed by `(room.rev, project.wallThickness)`. `Room.rev` is bumped by commands (G8).
- Measured vs displayed (G2): `RoomGeom` already keeps both (`room.walls[i].length` vs `edgeLen(i)`). Add `double displayDelta(i)` so the UI and PDF can flag labels where they differ by more than the display precision.

### 4.3 `ApartmentGeometry` (shared walls, G1)
**Detection (auto):** for each pair of edges (i in room A, j in room B):
- antiparallel within 1°,
- perpendicular distance `d` between the inner faces with `|d − t| ≤ tolerance`, where t ∈ {tA, tB} and the tolerance is 3 cm (a setting),
- projected overlap ≥ 20 cm.
The result is a `SharedWall { roomA, edgeA, roomB, edgeB, interval, thickness = d }`.

**Overrides:** `WallLink.mode = forced` (treat as shared even if it is outside tolerance; set the thickness) or `separated` (never merge). These are stored in `Project.wallLinks`, referencing **wall ids**.

**Rendering rules (fix G1):**
- Exterior edges: band outwards by their own thickness (exactly as today).
- Shared intervals: **one** band between the two inner faces; outlines emitted once; each room's outward band is suppressed over the interval.
- Openings in a shared interval cut **both** faces (they are reprojected onto the other room's edge).
- Room polygons, areas and perimeters are **untouched**. Shared walls are topology + rendering only.

**Issues** (`validation_engine.dart`): room overlap (edge intersection or a vertex inside another polygon), gaps between `t + tolerance` and `2t` (the user probably meant them to touch), misclosure above the thresholds, self-intersecting rooms, openings that don't fit (already checked in `OpeningEditorScreen`; centralize it).

Algorithms: segment intersection + point-in-polygon. That is enough for **detection**. Exact overlap areas are not required in 2.0, so there is no polygon-clipping dependency.

### 4.4 Snapping (`snapping_engine.dart`)
The current logic is moved out of `plan_screen.dart:415-450` unchanged first (with tests), then extended. The API is pure:
`SnapResult snap(Offset delta, Room moving, ApartmentGeometry a, DrawingSettings s, double tolPx/scale)`.
It returns the corrected delta plus the **snap targets** (for on-screen indicators): endpoint, wall-to-wall (gap = t), collinear, grid, perpendicular. It handles rotated edges and requires range overlap for wall-to-wall snaps.

### 4.5 Room creation inputs (all produce `List<Wall>`)
- `shape_presets.dart`: `rectangle(l, w)`, `square(s)`, `lShape(a, b, c, d)`, `uShape(...)` → walls with `source: 'preset'`, plus `Room.shape` stored. Editing any wall detaches the preset (`shape = null`).
- `sketch_recognizer.dart` (freehand):
  1. resample the stroke;
  2. Ramer–Douglas–Peucker simplification (ε = 12 px / scale);
  3. merge nearly-collinear segments (< 10°);
  4. snap turns within ±12° of ±90° to exactly ±90 (setting);
  5. close the polygon if the end is within 40 px of the start;
  6. emit walls with `source: 'sketch'` and `confirmed: false`.
  The room editor then asks the user to confirm each length. Until all walls are confirmed, the room shows a "sketch – not measured" badge, and the PDF prints lengths in *italic with ~*.
- Wall-by-wall: the existing `RoomEditorScreen` flow, unchanged in logic.

### 4.6 Dimensions (`dimension_engine.dart`, FR-06)
- **Auto (derived, never stored):** per-wall internal dims (today's labels), overall chained dims per side of the exterior boundary, and opening position dims (Pro). They are regenerated from `ApartmentGeometry`, so moving a wall updates them automatically.
- **Manual (stored):** `Project.dimensions`, two picked points + offset.
- Output: a new primitive `PDim(a, b, offset, text, kind)` in `drawing.dart`. Renderers draw extension lines, the dimension line, ticks and text. Collision avoidance is simple: stack the offsets per side.

---

## 5. Drawing scene

Keep `Drawing`, `Prim` and `Layer`. Add:

| Addition | Purpose |
|---|---|
| `PDim` primitive | dimensions in all 3 renderers |
| `Layer.wallExt`, `Layer.wallInt`, `Layer.opening`, `Layer.reference`, `Layer.marker` | PRD DXF layers |
| Screen-only overlay prims (`core/scene/overlay.dart`): selection, snap marks, grid, live stroke, sketch preview, issue badges | never passed to the PDF/DXF |
| `SceneBuilder` | caches the primitives **per room** (keyed by `room.rev`) + the apartment layer (keyed by a hash of the room revs). `buildDrawing(project)` stays as the public function and calls the builder |
| **Render profiles** | `survey` (all dims, measured labels, closure info), `architectural` (clean walls, weights, chained dims), `screen`. A profile filters layers and sets line weights, so one scene serves PDF A/B (FR-08) |

### Painter (fix R1, R2, R4)
- `PlanPainter` gets a `TextLayoutCache` (LRU, keyed by text + size + weight + colour).
- Static content is recorded once into a `ui.Picture` whenever the scene changes. Pan and zoom only change the transform: `CustomPaint(painter: StaticLayer(picture, viewNotifier), foregroundPainter: Overlay(...))`.
- View transform in a `ValueNotifier<Matrix4>` so pan/zoom don't call `setState` on the whole screen.
- **Do this only after profiling on a device confirms R2** (PRD §10.7).

---

## 6. Commands, undo/redo, change flow

```
UI gesture ─► Command ─► ProjectStore.execute(cmd)
                            ├─ cmd.apply(project)
                            ├─ history.push(cmd)  (coalesce with the previous one if cmd.mergeKey matches)
                            ├─ bump rev of touched rooms / annotations
                            ├─ notifyListeners() ─► SceneBuilder invalidates ─► repaint
                            └─ SaveQueue.schedule(project)  (debounced 500 ms; flush on app pause)
```

- **`PatchCommand`** (generic): stores the JSON *before* and *after* of the entities it touches (a room, a note, the project settings). Undo writes back *before*. This is robust and covers every editable object with little code.
- **Named commands** (PRD §10.5) are thin factories over `PatchCommand`/`CompositeCommand`: `AddRoom`, `DeleteRoom`, `MoveRoom` (mergeKey = room id, so one drag = one undo step), `RotateRoom`, `UpdateWall`, `InsertWall`/`RemoveWall` (**re-index openings inside the command**, fixing A3 for good), `AddOpening`, `UpdateOpening`, `AddNote`, `EraseStrokes` (makes the eraser undoable), `ApplyShapePreset`, `AcceptSketch`.
- History: 200 steps per open project, in memory (not persisted in 2.0). It is cleared on project switch.
- **Migration path:** screens currently mutate directly. Each screen is converted in its own PR. Until then, `ProjectStore.legacyChanged()` marks "dirty, no undo", so nothing breaks in between.
- State management: `ProjectStore extends ChangeNotifier` + `ListenableBuilder`. **No Provider/Riverpod/Bloc dependency.**

---

## 7. Storage (`core/storage/project_repository.dart`)

| Feature | Design | Fixes |
|---|---|---|
| Save queue | One pending write per project; a new request replaces a queued one; writes are awaited sequentially; `writeAsString(flush: true)` to a unique temp file, then rename | A1 |
| Backup | Before overwriting, rename the current file to `<id>.json.bak` (one generation) | A1, A2 |
| Corrupt files | Moved to `projects/_corrupt/` + a banner "1 project could not be opened, restore backup?" | A2 |
| Lifecycle | `AppLifecycleListener.onPause` → `flushAll()` | data loss on kill |
| Export / import | Share `<name>.mplan` (the JSON); import from file. **Must ship before the signing-key change** | A6, audit §2.4 |
| App settings | `app_settings.json`: mode (simple/pro), last engineer, units | modes |

There is no database (PRD §10.8). One JSON file per project stays.

---

## 8. Modes

| | Simple | Professional |
|---|---|---|
| Room creation | Shape builder (cards with drawings), sketch, guided wall-by-wall (one wall per screen, a big number pad) | + the full wall list, custom angles, per-wall thickness, compass toggle |
| Canvas tools | Move, Add room, Door, Window, Draw, Text, Undo/Redo, Fit | + multi-select, align, lock, grid settings, measure tool, manual dimensions, layer visibility, coordinates panel |
| Wording | "Corner turns right/left", "Gap at the end: 2 cm" | "Turn +90°", "Misclosure 2.0 cm (compass rule)" |
| Export | PDF (survey plan) | PDF survey / architectural, DXF (R2000 / R12), sheet settings |

It is implemented as `AppMode` in `AppSettings` and read by toolbars and panels through a `ModeScope` inherited widget. No model field depends on the mode.

---

## 9. Native / Smart Survey integration (addendum)

Keep `measure` (returns a `double`) exactly as it is. Add these to the same channel:

| Method | Returns | Sprint |
|---|---|---|
| `deviceCapabilities` | `{arcore: supported/unsupported/transient, depth: bool, rawDepth: bool, model, sdk}` | S5 |
| `measureV2` | `{cm3d, cmHorizontal, cmVertical, samples, spreadCm, tracking, depthUsed, hitTypes}` | S5 |
| `startRoomScan / captureObservation / getScanStatus / finalizeRoomScan / cancelRoomScan` | structured survey data | after 2.0 (addendum phases B–C) |

- Use the **Activity Result API**, and complete pending results in `onDestroy` (N2).
- `ArMeasure._supported` caches only definitive answers (N3).
- The "Use" button offers **horizontal vs 3D** (N1). The value is stored as `SurveyMeasurement` in `Wall.observations`, and the user decides which reading becomes `Wall.length`.
- No confidence percentages: report the **spread of repeated samples** (cm) and the tracking state only, until field calibration exists (addendum §4).

---

## 10. Export

### PDF (`pdf_export.dart`)
- `SheetBuilder` + `TitleBlock` (ARCHMIX, DESIGN_SYSTEM §9): drawing no., revision, sheet *n of N*, logo.
- Render profiles `survey` and `architectural` (§5). Line weights per layer (PRD FR-08 B).
- Fit check (E1); label measurement (E2); one helper for Arabic-safe text (E6).

### DXF
- Keep `buildDxf()` as **"DXF R12 (compatibility)"**.
- Add `dxf_writer_2000.dart` (AC1015): `$INSUNITS = 5` (cm), `LWPOLYLINE` walls, `HATCH` (solid) for wall bands, real `DIMENSION` entities with anonymous blocks, layer table with colour + lineweight:

| Layer | Content | ACI | Lineweight |
|---|---|---:|---:|
| A-WALL-EXT | exterior wall outlines | 7 | 0.50 |
| A-WALL-INT | interior/shared wall outlines | 7 | 0.35 |
| A-WALL | wall hatch | 8 | 0.00 |
| A-DOOR | leaves + swings | 4 | 0.25 |
| A-GLAZ | windows | 5 | 0.25 |
| A-OPENING | openings without leaf | 6 | 0.18 |
| A-ANNO-DIMS | dimensions | 1 | 0.18 |
| A-AREA-IDEN | room name + area | 2 | 0.18 |
| A-TEXT | notes | 3 | 0.18 |
| A-ANNO-MARKUP | strokes, issue pins | 1 | 0.18 |
| A-CENTER | wall centrelines (optional) | 1 | 0.13, CENTER linetype |
| A-REFERENCE | grid / reference geometry | 9 | 0.13 |

- **CI validation:** a Python step with `ezdxf` (CI only, not an app dependency) audits every DXF produced by the tests.

---

## 11. Testing seams

Every new core module is **pure Dart** (no Flutter widgets) and takes plain data. That makes it unit-testable in `flutter test` with no device. The UI talks only to `ProjectStore`. Native code is behind `ar.dart`, which can be faked in widget tests through `TestDefaultBinaryMessenger`. See `IMPLEMENTATION_ROADMAP.md §4`.

---

## 12. Decisions requested

| # | Decision | Recommendation |
|---|---|---|
| D1 | Generic `PatchCommand` (JSON before/after) vs hand-written commands | **Patch-based**, with named factories |
| D2 | Shared walls stored or derived | **Derived** + stored user overrides (`WallLink`) |
| D3 | DXF: replace R12 or add R2000 | **Add R2000 as the default**, keep R12 as a compatibility option |
| D4 | State management | **Built-in `ChangeNotifier`**, no package |
| D5 | Flutter version | **Pin 3.50.4** now; migrate to `material_ui` in a dedicated sprint |
| D6 | Signing | **Fixed release keystore in GitHub secrets.** Ship export/import in the same release |
| D7 | App id | Keep `com.measureplan.measure_plan`, or change to `com.archmixdesign.measureplan`. A change = a new app (no update path), so decide **before** the first signed release |
