# ARCHMIX MeasurePlan V2 – Build Prompt (Phases 1–3, single delivery)

## Role
You are the lead engineer of ARCHMIX MeasurePlan (Flutter + Kotlin/ARCore, Android).
Repository: https://github.com/alisamy686-cell/measure-plan, baseline `main` = v1.5.0 (signed release `v1.5.0-38`).
Read `DEVELOPMENT.md` and `V2_PHASES_1-3_AUDIT_AND_PLAN.md` (branch `docs/v2-phases-audit`) before you change anything. The audit is complete and its decisions are approved (section 3 below). Do **not** repeat the audit.

## Goal
One release (v2.0.0) that lets a user:
1. **draw** any room (point-by-point or freehand) and **edit it on the canvas**: tap a wall, type its length, drag or add or delete corners;
2. **survey** a room with the camera, corner by corner, and get the same editable room;
3. **assemble** the apartment: rooms connected by confirmed shared walls, with doors, windows and structural columns placed on the canvas;
4. export it to the existing PDF and DXF, and reopen every older project.

Users: homeowners (Simple mode) and engineers (Professional mode), on **one data model**.

## 1. Delivery rules
- **One delivery**: all of Phases 1–3 ship together as v2.0.0. There's no approval stop between parts, but **every push must keep `main`-quality CI green** (analyze with no warnings, all tests, signed APK build).
- Work on branch `feature/v2`, in small commits, and merge to `main` once at the end. If the work spans several sessions, push after every working step so nothing is lost.
- **Never rewrite** working systems. Extend: `RoomGeom.of()` (single-room geometry), `ApartmentGeometry.of()` (relations), `buildDrawing()` (single drawing pipeline for screen/PDF/DXF), `History` (undo/redo), `Storage` (safe saving), `ArMeasureActivity` (kept as is).
- No new Flutter packages. Native code only in `android_src/`; manifest/gradle changes only via `tool/patch_android.py`.
- Out of scope: quantity takeoff, elevations, ceiling plans, MEP, CAD import, multiple floors, iOS.

## 2. Hard rules
1. Lengths are in **cm**, the model is **2D y-down**; AR works in metres natively and converts at the Dart boundary.
2. **Nothing is adjusted silently**: snapping, closure and validation report or suggest, and the user confirms. An invalid edit is refused with a visible reason.
3. **Measured values are never overwritten**. Corrections are added, with their source: `AR_MEASURED`, `MANUALLY_ENTERED`, `MANUALLY_CORRECTED`, `IMPORTED`, `DERIVED`.
4. Every geometry change goes through a **validated command** inside `History` (one undo step per user action). Widgets never mutate geometry directly.
5. **Old projects must open unchanged** (schema 1 and 2). Schema 3 is additive: new fields are optional, unknown keys are preserved, there's a one-time backup before migration, and nothing is converted until the user edits it.
6. No accuracy percentages for AR. Quality = `HIGH CONFIDENCE` / `NEEDS VERIFICATION` / `LOW CONFIDENCE` with stated rules. The AR result is always reviewed before use.
7. ARCHMIX design system only (`DESIGN_SYSTEM.md`): gold `#B8913A` for actions/selection on dark, `#7A5C1E` for gold on paper; AR confirmed lines `#B8913A`, preview `#E5CB88`.

## 3. Approved technical decisions
- **D1 Geometry modes:** `Room.geometryMode = walk | polygon`. Walk rooms (all legacy) stay as they are. Polygon rooms store `vertices` (stable ids, local cm). The first canvas geometry edit converts a walk room (one undoable command), keeping the original walk in `walkSource` and each wall's measured length in `Wall.measured`. `RoomGeom.of()` accepts both and returns the same outputs.
- **D2 Wall-length edit:** the start corner stays fixed; the end moves along the wall. Policies: **Keep angles** (default; translate the corners up to the opposite parallel wall, which stretches) and **Move corner only**. Show the choice only when both are possible and differ. A live preview is shown; Apply is disabled with a reason if the result would self-intersect or create a zero/negative wall.
- **D3 Commands over History:** `core/commands/project_commands.dart`. Each command validates, applies, keeps relationships, and records one History step.
- **D4 AR room survey:** new `ArSurveyActivity.kt`, one ARCore session per room. The user locks the floor plane once; the centre ray is intersected with that plane (works beyond the detected patch, flagged); each capture averages 15 frames and records the spread; native overlay (no per-frame channel calls); one JSON result at the end (raw metres preserved).
- **D5 Shared walls:** detection makes **suggestions**; the user confirms or rejects (Simple mode auto-confirms only exact matches, with an undo toast). A confirmed `SharedWall` has one identity and thickness, renders once, and an edit of its face or thickness updates both rooms in one step.
- **D6** One apartment per project.
- **D7** Freehand straightening is a setting (on in Simple, off in Pro). Snapping never forces a rectangle.

## 4. Scope

### A. Drawing core
- Polygons with any number of corners, convex or concave; area, perimeter, wall lengths; validation (≥ 3 unique corners, no zero-length or duplicate corners, no self-intersection, non-zero area, finite numbers) shown on the canvas.
- Element selection on the canvas (corner > dimension label > opening > wall > column > room > note; 24 dp touch radius) with gold-dark highlight and handles.
- **Inline dimension editor** docked above the keyboard: value + unit, measured value and source, policy toggle (D2), Apply/Cancel. "m" projects accept 4.5 → 450 cm. You never leave the canvas.
- Corner editing: drag (with live lengths of both neighbours), add (midpoint "+"), delete (keeps ≥ 3).
- Drawing tools: point-by-point with a rubber band and closing on the first point; freehand (existing recognizer → polygon room).
- Snapping, each toggleable, with visible markers: grid (10/50/100 cm), endpoint, midpoint, intersection, horizontal/vertical alignment, angle (15°). Long-press = temporary off. It applies only to the point being placed or dragged.
- Wall thickness per wall (10–25 cm presets + custom), clean corners, optional centreline (DXF layer `A-WALL-CNTR`).
- Dimension engine (`core/geometry/dimension_engine.dart`): today's labels and facade chains moved out of `drawing.dart` unchanged, plus manual dimension annotations, offset stacking to avoid overlaps, and zoom-aware label hiding on screen only. Editing a label = `ChangeWallLength`.
- Undo/redo for every action above.

### B. AR Smart Survey
- Flow: Start → lock floor → capture P1, P2, … (live polyline + preview to the reticle) → "Close room?" offered within 25 cm of P1 → confirm → validate → open in the editor in **Review** state.
- Per point: id, sequence, x/y/z (m), timestamp, tracking state, plane id, on-plane flag, depth confidence if available, spread (cm), quality, confirmed.
- Capabilities checked at runtime (`deviceCapabilities`); Depth API only if supported; raw depth behind a capability check, off by default.
- Rejected (with a message): tracking not normal, ray misses the floor, distance > 6 m, spread > 5 cm. A floor height drift > 2 cm shows a warning.
- Quality rules: HIGH = on plane, spread ≤ 1 cm, ≤ 3 m; VERIFY = extended plane, spread 1–3 cm, 3–6 m, or a drift warning; LOW = spread 3–5 cm or tracking interrupted since the last point.
- Controls: Add point, Undo point, Reset, Close room, Confirm, Cancel. Anchors are released on undo, reset and exit; the session closes on exit.
- Review: wall list with AR length and quality, area/perimeter, warnings; corrections are ordinary commands (provenance kept).
- In-app **Survey log** export (JSON + typed tape reference per wall) for field validation.

### C. Apartment builder (the existing plan screen, extended)
- Room types: living, bedroom, kitchen, bathroom, corridor, balcony, storage, other (custom), with icons; rename.
- Rooms panel and context properties; multi-select (long-press); align left/right/top/bottom/centre; free rotation with 15° snap (Pro); move, duplicate, delete, lock.
- Shared walls per D5: dashed gold suggestion links, Join/Reject, a detach prompt when moving a joined room, validation list (gaps, overlaps, duplicate segments, invalid links, thickness mismatch) with proposed fixes that are never applied automatically.
- Openings placed on a selected wall at the tap point, dragged along the host (clamped, no overlap), resized with handles; inline width/height/sill/offset; head height shown (sill + height); hinge/swing flip by tapping the symbol; clamped with a warning when the host shrinks; host changed only by an explicit "Move to another wall".
- Structural columns: rectangle, square, circle; width, depth, position, rotation, kind; placed and edited on the canvas; their own layer; they never cut walls in this release.

### D. Integration
- Schema 3 with migration tests for v1/v2 fixtures (geometry identical to 1e-6 cm).
- PDF: columns, manual dimensions, room types in the schedule, optional survey-quality appendix (Pro).
- DXF: R12 stays the default (new layers `S-COLS`, `A-WALL-CNTR`). R2000 (`$INSUNITS = 5`, LWPOLYLINE) is offered only if the ezdxf audit passes with 0 errors. Never claim DIMENSION entities that aren't generated.
- Performance: the view transform without full rebuilds, the drawing rebuilt only on model change, no per-frame channel traffic, a bounded undo history.

## 5. Tests (all automated, in CI)
Geometry (triangle, rectangle, irregular, concave, self-intersection, duplicates, zero edges, thickness at acute/reflex corners, walk == polygon results), editing (both policies on rectangle/L/U/irregular, corner operations, invalid edits refused, undo/redo of every command, shared-wall propagation, opening clamping), AR Dart side (recorded survey JSON → polygon, rejection of bad payloads, quality mapping, provenance after correction), storage (v1/v2/v3, mixed modes, shared walls, columns, dimensions, survey), export (PDF builds; DXF ezdxf 0 errors, layer/entity counts), integration (an AR room and a drawn room through the same commands give the same result), and screenshots of every new screen state.

## 6. Definition of done
All items in section 4 work, CI is green, the signed v2.0.0 installs over v1.5 and opens its projects, the PDF and DXF include the new elements, `DEVELOPMENT.md` is updated, and a short report lists the changed files, the test counts, the known limits, and the **field test protocol** for AR (which must be run on real phones before any accuracy claim).
