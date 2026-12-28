# ARCHMIX MeasurePlan V2 – Phases 1–3
## Milestone 0: Technical Audit and Implementation Plan

| | |
|---|---|
| Baseline | `main` @ `16e0e31` (v1.5.0, release `v1.5.0-38`, signed), clean working tree, no uncommitted user changes |
| Inputs | Master prompt "Phase 1 + 2 + 3", `DEVELOPMENT.md` v1.5, the code, CI (Checks / Build APK / Screenshots), 66 unit tests |
| Status | **Plan for approval. No code changes.** Decisions needed: §9 |

---

## 1. Summary

v1.5 already has a solid base for this cycle: one geometry authority (`RoomGeom.of`), one drawing pipeline (`buildDrawing` → screen/PDF/DXF), schema-versioned JSON with stable room/wall ids and forward-compatible `extra` keys, snapshot-based undo for every edit, apartment-level analysis (`ApartmentGeometry`: shared walls, overlaps, gaps), shape presets, a freehand recognizer, and an ARCore tape measure.

Three structural gaps block Phases 1–3:

1. **Rooms are stored as a walk (`length` + `turn` per wall), not as vertices.** That's good for site measuring, but it can't support "keep this anchor, move that end", vertex dragging, or a room captured by AR as points. → **Add a vertex-based geometry mode** next to the walk mode (§4.1).
2. **There's no element-level interaction on the canvas.** Hit-testing stops at "which room" (and notes). There's no wall, vertex, dimension or opening selection and no inline editing. → **A selection and hit-test layer plus an inline editor** (§5).
3. **Shared walls are only detected at render time.** They have no identity, no confirmation and no edit propagation. AR is a 2-point tape that returns one number. → **Persistent `SharedWall` records** (§7.2) and **a separate AR room-survey activity** that returns structured points (§6).

Everything else extends existing files. Nothing is rewritten.

---

## 2. Answers to the mandatory audit questions

**A. Does the Room model support arbitrary polygon geometry?**
Partly. `Room.walls` is a walk: each `Wall` has `length` (cm) and `turn` (deg, any value, + = right). Any polygon with any angles and concave corners can be expressed (custom angles exist in Pro; L/U presets use −90° turns). But the vertices are **derived, not stored**. So you can't move a corner, insert a vertex or keep an anchor without re-solving lengths and angles. There's no self-intersection or degenerate-edge validation.

**B. Can `RoomGeom.of()` represent rooms with any number of vertices?**
Yes for n ≥ 3 (n < 3 is treated as an open path). It computes the walked path → optional compass-rule closure (`adjustClosure`) → placement (rotation, x, y) → signed area/orientation → per-edge outer offset (`offsetPolygon`, miter with a ×4 fallback for sharp corners) → centroid / point-in-polygon. Missing: self-intersection, zero-length edges, duplicate vertices, collinear-vertex detection, and a polygon (vertex) input path.

**C. How are walls stored and associated with rooms?**
`Room.walls: List<Wall>` in order. `Wall = {id (schema 2), length, turn, thickness?, sketched?}`. Wall *i* is polygon edge *i*. Thickness is per wall (null = project default) and drawn **outwards from the inner face**. There's no centreline object: the "wall" is the room's inner edge plus a thickness band.

**D. Does the drawing system support interactive selection?**
Only at room level: `RoomGeom.contains()` on the outer polygon, plus note hit-testing. `PlanPainter` can highlight a room (`selected`), a wall index (`highlightWall`, room-editor preview only) and issue markers. There's no wall, vertex, opening, dimension or column selection, no handles, and no inline editor on the plan.

**E. How are Free Draw strokes converted into walls or room geometry?**
Two separate features:
- (i) **Markup strokes** (`Stroke` in `Project.strokes`) are annotations, never geometry.
- (ii) **"Draw it"** (`SketchRecognizer`): RDP → merge near-straight corners (< 20°) → snap edges within **15° of the axes** → walls with `sketched = true`; the user confirms lengths after.

Gaps against the PRD: snapping is not optional, there's no point-by-point drawing, no endpoint/midpoint/intersection snapping, no temporary snap disable, and "don't force 90°" is only partly met (the 15° squaring is on by default).

**F. Can dimensions be edited without the Walls page?**
No. Lengths are edited in `RoomEditorScreen` (wall list), `GuidedWallsScreen` or `NewRoomScreen` (presets). Canvas labels (`PText` on `Layer.dims`) are display-only.

**G. Does ARCore expose stable world coordinates?**
Inside one `ArMeasureActivity` session, yes: anchors (`hit.createAnchor()`) give stable world poses that ARCore refines. But the session is created per measurement, keeps only **2 anchors**, returns **only distances** (`cm`, `cm3d`, `cmHorizontal`), and is closed on exit (`session.close()`). There's no floor-plane selection, no point list, no quality data and no plane id. Depth is set to `AUTOMATIC` when supported. Raw depth and confidence images aren't used. **A room survey needs a new activity that keeps one session for the whole room** (§6).

**H. Can multiple rooms coexist in one Project?**
Yes. `Project.rooms` (each with x, y, rotation, lock) on one canvas; `ApartmentGeometry.of(project)` analyses them together. There's no explicit apartment object (the project *is* the apartment) and no room type (only a free-text name).

**I. How can shared walls be represented without duplicated geometry?**
Today: **derived at render time** (antiparallel ±1°, gap ≤ thickness + 3 cm, overlap ≥ 20 cm). Rendering skips the outer face on the shared stretch, so DXF has one line per face, and openings cut both faces. Missing: identity, persistence, confirm/reject, thickness on the shared wall itself, and propagation (editing one room doesn't move the partner). → §7.2.

**J. How are doors and windows represented?**
`Opening {id, type door|window|opening, wall (index) + wallId (wins on load), offset from wall start (cm), width, height, sill, hingeAtStart, swingIn}`. Drawn by `buildDrawing` (mask, jambs, leaf + arc, 3-line window), and validated against wall length in `OpeningEditorScreen`. Missing: head height (derivable as sill + height), on-canvas placement and dragging along the wall, re-clamping when the host wall shrinks, and sliding doors.

**K. What must change in PDF and DXF export?**
Little in the exporters themselves, because both consume `buildDrawing()` primitives:
- New primitives/layers for **columns** (`PPoly` fill + outline; DXF `S-COLS`).
- **Manual dimensions** (`PDim` or `PLine` + `PText`; DXF `A-ANNO-DIMS`).
- Room-type labels.
- Optionally centrelines (`A-WALL-CNTR`).

Vertex-mode rooms are invisible to the exporters, since `RoomGeom` still outputs `inner`/`outer`. R12 stays the default; R2000 is a separately flagged, ezdxf-validated option (§8.3). No native DIMENSION entities will be claimed (today they're LINE + TEXT).

**L. What is the safest migration strategy for legacy project JSON?**
Additive **schema 3**, following the existing pattern:
- New fields are optional with defaults; unknown keys stay in `extra`.
- One-time `_backup/<id>.v<n>.json` copy on load (already implemented for v1 → v2).
- **No automatic conversion of walk rooms to vertex rooms.** Conversion happens only when the user starts a canvas geometry edit on that room. It's an undoable command, and it keeps the original walk in `Room.walkSource` so the measured lengths are never lost.
- Tests: golden v1 and v2 fixtures must load with geometry identical to 1e-6 cm.

---

## 3. Current limitations (relevant to this cycle)

| # | Limitation | Where | Impact |
|---|---|---|---|
| L1 | Walk-only geometry (no stored vertices) | `models.dart` `Wall`, `RoomGeom.localPath` | blocks anchor-stable length edits, vertex editing, AR polygons |
| L2 | The compass rule redistributes the closure error over **all** walls | `RoomGeom.of` | violates "don't move unrelated geometry silently" for canvas edits; fine for survey data |
| L3 | No polygon validation | `RoomGeom` | self-intersecting or degenerate rooms render silently |
| L4 | Room-level hit-test only | `plan_screen.dart` `_onTap`, `_onStart` | no wall, vertex or opening interaction |
| L5 | Labels are display-only and placed ad hoc | `drawing.dart` | no dimension engine, no overlap handling, not editable |
| L6 | The recognizer squares within 15° and can't be disabled | `sketch_recognizer.dart` | conflicts with "never force a rectangle" |
| L7 | Widgets mutate models directly, then call `History.checkpoint` | screens | undo works, but there's no validation layer (PRD §12) |
| L8 | Shared walls are derived only | `apartment_geometry.dart` | no identity, confirmation or propagation |
| L9 | AR = 2-point tape, 1 number out, session per measure | `ArMeasureActivity.kt`, `MainActivity.kt`, `ar.dart` | no room survey, no provenance |
| L10 | No room type, no columns, no head height | `models.dart` | Phase 3 items |
| L11 | `plan_screen.dart` is 961 lines | – | editor work needs it split first |
| L12 | No physical device in the dev loop | – | AR and touch ergonomics can only be validated by you on site |

---

## 4. Proposed data model (schema 3, all additive)

### 4.1 Dual geometry mode per room (key decision D1)

```
Room
  geometryMode: 'walk' (default, = all v1/v2 rooms) | 'polygon'
  walls:   List<Wall>                         // walk mode: the source of truth (unchanged)
  vertices: List<Vertex>                      // polygon mode: the source of truth, local cm, y-down
  walkSource: List<Wall>?                     // the walk a polygon was converted from (kept, never edited)
  type: RoomType (living, bedroom, kitchen, bathroom, corridor, balcony, storage, other) + customType
  survey: RoomSurvey?                         // AR capture that created this room (§6)
```

- **Vertex** `{id, x, y, source, original?: {x, y}}`. In polygon mode, wall *i* = edge (vertex *i* → vertex *i+1*). `Wall` keeps `id`, `thickness`, provenance, and a **derived** length. Openings keep `wallId`, so they follow their host edge.
- **`RoomGeom.of` stays the single authority.** In polygon mode it takes the vertices directly (no compass rule: the user edits exact geometry). Then the same placement, orientation, offset and centroid code runs. Its output (`path`, `inner`, `outer`, `thick`, `area`, …) is identical in shape, so `drawing.dart`, `ApartmentGeometry`, the exporters and snapping need no change.
- **Conversion walk → polygon** (`ConvertToPolygonCommand`): vertices = current `RoomGeom` local polygon (closure-corrected if `adjustClosure`). Each wall stores `measured.length` = the original walk length, so labels can still show the *measured* value and flag the difference.
- **Polygon → walk** is never needed. The walk editors (wall list, guided) work on polygon rooms through the commands in §5.3, which edit vertices.

### 4.2 Measurement provenance (PRD §4.3)

```
Measurement { value (cm), source: AR_MEASURED|MANUALLY_ENTERED|MANUALLY_CORRECTED|IMPORTED|DERIVED,
              at, by?, quality?: HIGH|VERIFY|LOW, note? }
Wall.measured: Measurement?      // first real measurement, never overwritten
Wall.history:  List<Measurement> // later corrections (append-only, capped at 10)
```

Legacy walls load as `MANUALLY_ENTERED` (or `DERIVED` when `sketched`). AR points keep their raw world coordinates in `RoomSurvey` (§6.2), and a correction adds a new entry rather than replacing one.

### 4.3 Apartment level (PRD §7.1)
The project stays the apartment (one plan per project, consistent with the current product). Floors are out of scope. New project-level lists:

```
Project.sharedWalls: List<SharedWall>
SharedWall { id, roomAId, wallAId, roomBId, wallBId, thickness, source: DETECTED|USER,
             status: SUGGESTED|CONFIRMED|REJECTED, s0, s1 (interval on wall A) }
Project.columns: List<Column>
Column { id, shape: RECT|SQUARE|CIRCLE, width, depth (cm), x, y, rotation, kind: STRUCTURAL|DECORATIVE, label? }
Project.dimensions: List<DimensionAnnotation>   // manual only; automatic ones are derived
DimensionAnnotation { id, a: Anchor, b: Anchor, offset, textOverride? }   // Anchor = {roomId, vertexId} or free point
Opening.headHeight → derived (sill + height); add Opening.kind: HINGED|SLIDING (sliding drawn as 2 leaves, Phase 3 optional)
```

### 4.4 Ids and compatibility
Stable ids for rooms, walls, vertices, openings, shared walls, columns, dimensions and survey points. `kSchemaVersion = 3`. Every new field is written only when set, so v2 files stay byte-similar. JSON round-trip and migration tests come with every class.

---

## 5. Phase 1: Professional drawing core

### 5.1 Geometry foundation (`core/geometry/`)
- `polygon_utils.dart` (extend):
  - `validatePolygon()` → list of issues: < 3 unique vertices, zero-length edge (< 0.5 cm), duplicate consecutive points, self-intersection (O(n²) segment test; rooms have < 50 vertices), zero area, NaN/Inf.
  - `segmentIntersection`, `projectOnSegment`, `nearestOnPolyline`.
- `RoomGeom.of`: polygon-mode input; `issues` field (reported, never auto-fixed); `edgeId(i)`.
- **Corners and intersections**: the current miter offset is kept (no gaps at corners). Add a centreline (`inner + t/2`) to `RoomGeom` for snapping and an optional DXF centreline layer.

### 5.2 Editor architecture (split `plan_screen.dart`, behaviour-preserving first)
```
features/plan_editor/
  plan_editor_screen.dart   scaffold, panels, mode wiring (today's PlanScreen)
  canvas_controller.dart    view transform (ValueNotifier, audit R4), tool state
  hit_test.dart             vertex > dimension label > opening > wall > column > room > note (priority, 24 dp radius)
  selection.dart            Selection {roomId, kind: room|wall|vertex|opening|column|dimension, id}
  tools/                    select, draw_polygon, freehand, opening_place, column_place, dimension
  inline_dimension_editor.dart
  overlay_painter.dart      handles, snap markers, live preview (screen-only prims)
```
Hit-testing works on `RoomGeom`/`ApartmentGeometry` output (pure functions, unit-tested).

### 5.3 Commands (PRD §12, key decision D3)
`core/commands/project_commands.dart`: pure, validated operations over the model. Each one runs inside `History.begin/commit`, so undo/redo keeps the proven snapshot mechanism (in-place restore, merge window, 200-step cap).

| Command | Validates | Notes |
|---|---|---|
| `ConvertToPolygon(room)` | room closed | stores `walkSource` |
| `ChangeWallLength(room, wall, newCm, policy)` | > 0, result `validatePolygon` ok | §5.4 |
| `MoveVertex / AddVertex(edge, t) / DeleteVertex` | ≥ 3 vertices remain, no self-intersection | openings on deleted edges → ask |
| `ChangeWallThickness(room, wall, t)` | 1–100 cm | updates a CONFIRMED shared wall on both rooms |
| `AddRoom / DeleteRoom / MoveRoom / RotateRoom(angle)` | no NaN; overlap → warning, not refusal | free rotation in Pro |
| `AddOpening / MoveOpening(offset) / ResizeOpening` | inside host edge, no overlap with siblings | re-clamp on host change |
| `Create / Confirm / Reject / ModifySharedWall` | geometry within tolerance | §7.2 |
| `AddColumn / MoveColumn / DeleteColumn` | size > 0 | |
| `AddDimension / DeleteDimension` | anchors exist | |

The rule: widgets call commands, and commands are the only code that mutates geometry. Existing direct mutations (wall rows, guided steps) are moved behind commands screen by screen, with unchanged behaviour.

### 5.4 Wall-length editing policy (PRD §5.4, key decision D2)
The start vertex of the selected wall stays fixed. The end vertex moves along the wall's direction by Δ. Then one of these policies decides what absorbs the change:

| Policy | Effect | Default when |
|---|---|---|
| **Keep angles** | translate the chain of vertices from the end vertex up to (not including) the next edge **antiparallel** to the edited wall; that opposite wall stretches | that opposite wall exists (rectangles, L, U, most rooms): the room stays orthogonal |
| **Move corner only** | only the end vertex moves; the next wall changes length and angle | no antiparallel wall, or the user picks it |

The inline editor shows the policy as a 2-way toggle *only when both are possible and give different results*. It never guesses silently. If the result is invalid (self-intersection, negative length), Apply is disabled with the reason. In walk mode the edit converts the room first (one undo step covers both).

### 5.5 Inline dimension editor (PRD §5.3)
Tap a wall or its label → the wall is highlighted in gold-dark → a compact bar docks above the keyboard: `[ 420 ] cm  (measured 418 · AR)  [Keep angles | Move corner]  ✓ Apply  ✕ Cancel`. It accepts numbers only and shows the unit. "m" projects accept `4.5` → 450 cm. The preview updates live while you type, Apply commits one undo step, and you never leave the canvas. Simple mode shows only the number and Apply/Cancel, with "Keep angles" as the default.

### 5.6 Drawing tools
- **Point-by-point** (Pro + Simple): tap corners; a live rubber-band line shows its length; tap the first point to close; long-press while dragging = temporary snap off.
- **Freehand** (the existing "Draw it", improved): the squaring becomes a setting ("Straighten to right angles": on in Simple, off in Pro). The output becomes a **polygon-mode** room (`DERIVED` lengths, `sketched`).
- **Snapping** (`core/geometry/snapping_engine.dart` extended): grid (10/50/100 cm), endpoint, midpoint, intersection, alignment (horizontal/vertical with existing vertices), angle (15° steps), each toggleable. Visible markers in `overlay_painter`. **Snapping never changes an existing confirmed length.** It only applies to the point being placed or dragged.

### 5.7 Dimension engine (`core/geometry/dimension_engine.dart`)
It moves today's ad-hoc label code out of `buildDrawing` unchanged first, then adds:
- automatic wall labels (inside the room, upright, with a measured-vs-drawn marker);
- facade chains (exist);
- manual annotations;
- per-side offset stacking for overlaps;
- zoom-aware visibility: labels whose screen height is under ~6 px are hidden on screen (PDF unaffected).

Editing a label calls `ChangeWallLength`, never the text.

### 5.8 Vertex editing (PRD §5.5)
Select a wall → gold handles appear on its vertices (24 dp hit area) and a "+" at the midpoint (add a vertex). Drag a handle → `MoveVertex` with snapping, plus live lengths of both adjacent walls. Delete is in the context bar. Every step is undoable.

---

## 6. Phase 2: AR Smart Survey

### 6.1 Native design (key decision D4)
A **new `ArSurveyActivity.kt`** in `android_src/`. The existing `ArMeasureActivity` stays untouched for the tape.
- **One ARCore session** per room. Config: horizontal plane finding, AUTO focus, `LATEST_CAMERA_IMAGE`. Depth is `AUTOMATIC` only if `isDepthModeSupported`. Raw depth (`RAW_DEPTH_ONLY` confidence) is evaluated behind a capability check and off by default.
- **Floor reference**: the user aims at the floor until a HORIZONTAL_UPWARD_FACING plane is tracked, then taps "This is the floor". The plane id and the height `y0` are locked. The floor is monitored every frame: if the plane is subsumed (`subsumedBy`), the reference follows it; if its height drifts more than 2 cm, a warning shows.
- **Point capture**: the centre ray is intersected with the **locked floor plane** (an infinite-plane equation, so wall–floor corners just outside the detected polygon still work). The flag `insidePlanePolygon` records whether the point is on detected floor or on the extended plane. Each capture **averages 15 frames (~0.5 s)** of the ray hit while the user holds still, and records the spread (cm).
- **Rejections**: tracking ≠ TRACKING, a ray that doesn't hit the plane (looking up), distance > 6 m, and spread > 5 cm all ask the user to retry. Nothing is silently adjusted.
- **Quality per point** (no percentages):

| Level | Rule |
|---|---|
| HIGH CONFIDENCE | tracking normal, point on the detected plane, spread ≤ 1 cm, distance ≤ 3 m |
| NEEDS VERIFICATION | extended plane, or spread 1–3 cm, or distance 3–6 m, or a floor drift warning in the session |
| LOW CONFIDENCE | spread 3–5 cm, or tracking was interrupted since the previous point |

- **Room-level checks**: closure suggestion when the reticle is < 25 cm from P1, ≥ 3 unique points, no zero-length edges, no self-intersection (same `validatePolygon` logic, ported to Kotlin for live feedback and re-run in Dart on the result).
- **Overlay (native `OverlayView`, no per-frame MethodChannel)**: P1…Pn labels, confirmed lines in **#B8913A**, the preview line in **#E5CB88**, the live segment length, the running perimeter, a tracking chip, and a quality dot per point. Controls: Add point, Undo point, Reset, Close room, Confirm, Cancel.
- **Resources**: anchors are created per point and detached on undo, reset and exit. The session closes in `onDestroy`. Pending channel results complete with `null`.

### 6.2 Data out (one call at the end)
`measureplan/ar` → `surveyRoom()` returns JSON:
```
{ version: 1, device, depthMode, floor: {planeId, y0_m, normal},
  points: [{id, seq, x_m, y_m, z_m, t_ms, tracking, onPlane, depthConf?, spread_cm, quality, confirmed}],
  closed: true, issues: [...] }
```
Dart (`features/ar_survey/`) converts metres → cm and projects onto the floor plane. The plane axes put P1→P2 along +x and keep y-down; the orientation is normalised. The result is a **polygon-mode Room** with `vertices` (`source: AR_MEASURED`), `Wall.measured` = the AR edge lengths, and `survey: RoomSurvey` holding the raw JSON untouched.

### 6.3 Review and correction
The room opens in the **same Phase 1 editor**, in a "Review survey" state: per-wall list with AR length + quality, area/perimeter, warnings. Corrections are ordinary commands (`MANUALLY_CORRECTED` entries are appended, and the AR originals stay in `survey` and `Wall.measured`). "Confirm room" ends the review.

### 6.4 Physical accuracy validation (your part, essential)
I can't run AR on a phone from here. I'll deliver a test protocol plus an in-app "Survey log" export (JSON of every capture plus a tape reference you type in). Matrix: 3 room sizes × 2 shapes (rectangle, L) × 2 lighting × plain/textured floor × 3 repeats × your devices, recording absolute and relative error per wall and closure error. No accuracy claim is made in the app until this data exists.

---

## 7. Phase 3: Complete apartment builder

### 7.1 Builder UI
This is the evolution of today's plan screen (no second canvas):
- **Rooms panel** with type icons, areas and status.
- **Context properties**: name, type, thickness, lock.
- **Align tools**: left/right/top/bottom/centre for 2+ selected rooms.
- **Multi-select**: long-press to add.
- **Free rotation** in Pro (15° snap).

Gaps, overlaps and shared walls are shown with today's issue markers, extended with shared-wall markers.

### 7.2 Shared walls with identity (key decision D5)
- `ApartmentGeometry` detection stays, but now produces **suggestions** (`SharedWall.status = SUGGESTED`), shown as dashed gold links.
- The user confirms or rejects with one tap ("Join walls"). In Simple mode, unambiguous suggestions (exact thickness match, full overlap) are auto-confirmed with an undo toast.
- **Confirmed** shared walls drive rendering: one band whose thickness = `SharedWall.thickness`, and both faces cut by both rooms' openings. They also drive editing: `ChangeWallThickness` and moving the shared face move **the partner's edge vertices** too, so both rooms stay consistent. This requires the partner to be in polygon mode (auto-converted in the same command and undo step).
- **Rejected** pairs are never suggested again.
- Moving or rotating a room with a confirmed shared wall asks whether to "Detach" (the status goes back to SUGGESTED or nothing).
- **Validation** reports gaps, overlaps, duplicate segments, invalid links (geometry drifted beyond tolerance), unconnected boundaries and thickness mismatches. Every fix is proposed, never applied automatically.

### 7.3 Openings on the canvas
Select a wall → "Door" / "Window" places one at the tap point. Drag along the host edge (clamped; no overlap with siblings). Handles resize the width. The inline editor gives width / height / sill / offset (head height is shown as derived). The swing/hinge flip is a tap on the symbol. When the host wall changes length, the offset is preserved and the opening is clamped, with a warning if it no longer fits. The host link (`wallId`) is only broken by an explicit "Move to another wall".

### 7.4 Columns
A new tool places rectangular, square or circular columns. They're dragged, rotated and resized with handles. They are drawn by `buildDrawing` as a new `Layer.columns` (solid dark fill + outline), on DXF layer `S-COLS`, and they appear in the PDF schedule (count, sizes). They are kept separate from wall geometry: columns never cut walls in this cycle.

---

## 8. Integration

### 8.1 Storage (`storage.dart`, `models.dart`)
- `kSchemaVersion = 3`; v1 and v2 load unchanged (walk mode); backup-before-migrate already exists.
- New tests: a v2 fixture, a mixed walk/polygon fixture, shared-wall persistence, columns, survey payload size (< 200 KB per room).

### 8.2 PDF (`pdf_export.dart`)
- Columns layer.
- Manual dimensions.
- Room types in the schedule.
- A "Survey quality" appendix (per wall: source, quality) as an optional section in the Pro survey profile.

Scale and layout are unchanged (NTS fit exists).

### 8.3 DXF (`dxf_export.dart`)
- R12 default unchanged; new layers `S-COLS` and `A-WALL-CNTR` (optional).
- **R2000** as a controlled option in a separate writer (`dxf_writer_2000.dart`): `$INSUNITS = 5`, LWPOLYLINE walls and columns, no DIMENSION entities. Validated by the existing ezdxf CI step, and only enabled if ezdxf audits it with 0 errors.

### 8.4 Performance
The current measurement (CI VM) is about 0.3 ms per `buildDrawing` for 12 rooms. The editor adds hit-testing over ≤ ~1,000 segments: linear and trivial. Concrete steps:
- the view transform in a `ValueNotifier` (no full rebuild on pan/zoom);
- the drawing rebuilt only on a model change (History notifies);
- the AR overlay drawn natively (the channel is used only at the end);
- the anchor count ≤ points.

Device profiling happens before any picture caching.

---

## 9. Decisions needed before coding

| # | Decision | Recommendation |
|---|---|---|
| **D1** | Room geometry: add a **polygon (vertex) mode** next to the existing walk mode, with conversion only on the first canvas edit | **Yes.** It's the only way to meet §5.3–5.5 and AR without breaking survey semantics or legacy files |
| **D2** | Wall-length edit policy: start anchor fixed; **Keep angles** (opposite wall stretches) as the default, **Move corner** as the alternative, toggle shown only when it matters | **Yes** |
| **D3** | Command layer over the existing snapshot `History` (no second undo system) | **Yes** |
| **D4** | AR survey as a **new native activity** (one session per room, locked floor plane, 15-frame averaged capture, native overlay, one JSON result); keep `ArMeasureActivity` | **Yes** |
| **D5** | Shared walls: detection → **suggestion** → user confirms (auto-confirm unambiguous ones in Simple); confirmed walls drive rendering and edits | **Yes** |
| D6 | One apartment per project (floors out of scope) | Yes |
| D7 | Freehand squaring becomes a setting (on in Simple, off in Pro) | Yes |

---

## 10. File-by-file change plan

| File | Change | Milestone |
|---|---|---|
| `lib/models.dart` | `Vertex`, `Measurement`, `RoomType`, `RoomSurvey`, `SharedWall`, `Column`, `DimensionAnnotation`; `Room.geometryMode/vertices/walkSource/type/survey`; `Wall.measured/history`; schema 3; `RoomGeom` polygon input + `issues` | M1 |
| `lib/core/geometry/polygon_utils.dart` | validation, segment intersection, projections | M1 |
| `lib/core/geometry/polygon_edit.dart` **(new)** | wall-length policies, vertex add/move/delete (pure) | M1 |
| `lib/core/commands/project_commands.dart` **(new)** | all commands in §5.3 | M1–M4 |
| `lib/core/history.dart` | restore new fields (vertices, sharedWalls, columns, dimensions) | M1 |
| `lib/core/geometry/snapping_engine.dart` | point snapping (grid/endpoint/mid/intersection/alignment/angle) | M2 |
| `lib/core/geometry/dimension_engine.dart` **(new)** | labels and chains moved out of `drawing.dart`, manual dims, stacking | M2 |
| `lib/core/geometry/sketch_recognizer.dart` | squaring optional; polygon-mode output | M2 |
| `lib/drawing.dart` | uses the dimension engine; columns layer; shared-wall thickness from records | M2/M4 |
| `lib/screens/plan_screen.dart` → `lib/features/plan_editor/*` | split (no behaviour change), then hit-test, selection, handles, tools, inline editor | M2 |
| `lib/widgets/plan_painter.dart` | handles/snap markers via the overlay painter; columns; zoom-aware labels | M2/M4 |
| `lib/screens/room_editor_screen.dart`, `guided_walls_screen.dart` | mutations through commands; work on polygon rooms | M2 |
| `android_src/ArSurveyActivity.kt` **(new)** | room survey (§6.1) | M3 |
| `android_src/MainActivity.kt` | `surveyRoom`, `deviceCapabilities` methods | M3 |
| `tool/patch_android.py` | register `ArSurveyActivity` in the manifest | M3 |
| `lib/ar.dart` + `lib/features/ar_survey/*` **(new)** | channel, JSON → polygon room, review state | M3 |
| `lib/core/geometry/apartment_geometry.dart` | suggestions vs confirmed, validation list extended | M4 |
| `lib/features/plan_editor/tools/opening_place.dart`, `column_place.dart` **(new)** | canvas openings and columns | M4 |
| `lib/export/pdf_export.dart`, `dxf_export.dart` (+ `dxf_writer_2000.dart`) | columns, manual dims, quality appendix, optional R2000 | M4/M5 |
| `test/*`, `test_screens/*` | per §11 | all |
| `DEVELOPMENT.md` | updated per milestone | all |

No new Flutter packages. Native: the same ARCore 1.45 (an update only if a needed API is missing, decided in M3).

---

## 11. Testing strategy (additions to the 66 existing tests)

| Area | Tests |
|---|---|
| Geometry | triangle, rectangle, irregular, concave areas/perimeters; self-intersection; duplicate vertices; zero-length edge; collinear; thickness offsets at acute and reflex corners; polygon-mode `RoomGeom` == walk-mode result for the same shape (1e-6) |
| Editing | both length policies on rectangle, L, U, irregular; vertex add/move/delete; invalid edits refused; undo/redo of every command; shared-wall thickness and face moves update both rooms; opening clamp on a shrinking wall |
| AR (Dart) | survey JSON → polygon (orientation, axes, cm), rejection of invalid payloads, quality mapping, closure validation, provenance kept after corrections. Native logic is tested by recorded-session fixtures (JSON) |
| Storage | v1/v2/v3 fixtures load; mixed modes round-trip; shared walls, columns, dimensions, survey persisted; unknown keys preserved |
| Export | PDF builds with columns and manual dims; DXF ezdxf audit 0 errors (R12 and R2000), layer and entity counts |
| Integration | an AR-generated room and a hand-drawn room go through the same editor commands, giving identical results (widget test with a fake channel) |
| Visual | new screenshots: editor selection, inline editor, handles, snap markers, apartment with confirmed/suggested links, columns, AR review screen |

Gate per milestone: `flutter analyze` clean (warnings fatal), all tests green, APK built and signed, screenshots reviewed, changed files and open issues reported.

---

## 12. Milestones and effort (developer-days, AI-assisted)

| Milestone | Content | Est. |
|---|---|---|
| M1 Geometry foundation | polygon mode, validation, provenance, schema 3, commands skeleton, tests | 4 d |
| M2 Drawing editor | screen split, hit-test/selection, inline dimension editor, policies, vertex handles, point-by-point and freehand, snapping, dimension engine | 8 d |
| M3 AR Smart Survey | native survey activity, overlay, quality, channel, review flow, protocol + survey log | 7 d + **your field tests** |
| M4 Apartment builder | room types, multi-select/align, free rotation, shared-wall records and propagation, canvas openings, columns | 7 d |
| M5 Integration | PDF/DXF additions, R2000 option, migration fixtures, regression, performance check, docs | 4 d |

**≈ 30 developer-days.** Each milestone ends with a signed release that installs over the previous one.

---

## 13. Risks

| Risk | Mitigation |
|---|---|
| Two geometry modes diverge | One `RoomGeom` output; equality tests for the same shape in both modes; conversion is one-way and explicit |
| Length edits produce surprising shapes | Explicit policy, live preview, Apply disabled with a reason when invalid, one undo step |
| AR corners at the wall–floor junction are hard to hit | Extended-plane intersection, 15-frame averaging, quality flags, mandatory review; field protocol |
| No physical AR testing in the dev loop | Recorded-session fixtures for logic; your device tests decide release wording |
| Shared-wall propagation edits a room the user didn't touch | Only for CONFIRMED links; the toast names both rooms; one undo step |
| `plan_screen.dart` refactor regressions | Split first with no behaviour change, verified by the existing tests + screenshots before adding features |
| Scope creep (BIM, elevations, quantities) | PRD §2 out-of-scope list enforced; columns never cut walls this cycle |

---

## 14. Approval gate

Approve D1–D5 (or change them). After approval I start with **M1** and stop after each milestone with the report the prompt asks for (analyze, tests, signed APK, changed files, remaining issues).
