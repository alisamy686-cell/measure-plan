# TECHNICAL AUDIT – MeasurePlan 1.0.0+1 → ARCHMIX MeasurePlan 2.0

| | |
|---|---|
| **Audited revision** | `main` @ `2c3de95` (build-4 = build-3 code + DEVELOPMENT.md) |
| **Audit branch** | `audit/baseline`: adds tests + an analyze/test workflow only. **No production code changed.** |
| **Baseline CI runs** | Analyze+test: run `52319704294` · APK build: run `52319704004` (both 28 Dec 2026) |
| **Toolchain in CI** | Flutter **3.50.4** stable · Dart **3.14.4** · Java 17 · ubuntu-latest |
| **Date** | 28 Dec 2026 |

---

## 0. Executive summary

The app is small (≈ 4,100 lines), coherent and **works**: it builds, it has zero analyzer errors or warnings, old project files load, and the PDF and DXF exporters produce valid output (all 17 new baseline tests pass). The geometry core (`RoomGeom`) is correct for the cases tested, and it is the right foundation to extend.

There are **four problems to fix before any 2.0 feature work**:

1. 🔴 **Every CI build is signed with a different random debug key** (verified, §2.4). An update cannot be installed over an older build. The user's only way to update is uninstall → reinstall, and an uninstall **deletes every saved project**. This is a data-loss path that exists today.
2. 🔴 **The toolchain is not pinned.** CI takes whatever Flutter stable is current and regenerates `android/` each time. Flutter 3.50 already deprecates `package:flutter/material.dart` (9 analyzer infos). A future stable can break the build with no change to our code.
3. 🟠 **Storage is not safe under concurrent saves**, and it silently hides unreadable files (§3.1 A1, A2).
4. 🟠 **Deleting empty walls on exit does not re-index openings**, so openings can move to the wrong wall (§3.1 A3).

For 2.0, the main structural gap is that **rooms are independent**. There is no shared-wall concept (each room draws its own full wall band), no command/undo model, no schema version, and the drawing is rebuilt in full on every frame. The proposal in `ARCHITECTURE_PROPOSAL.md` adds these around the existing classes without replacing them.

---

## 1. Scope and method

Files read in full:

| File | Lines | Role |
|---|---:|---|
| `pubspec.yaml` | 25 | deps: pdf, printing, path_provider, share_plus, vector_math; asset `assets/fonts/` |
| `lib/main.dart` | 26 | `MeasurePlanApp`, M3 theme seeded `#1E88E5` |
| `lib/models.dart` | 440 | `Wall`, `Opening`, `Room`, `Stroke`, `Note`, `Project`, `RoomGeom`, `newId()`, `isRtl()` |
| `lib/drawing.dart` | 252 | `Layer`, primitives `PPoly/PLine/PArc/PText/PStroke/PNote`, `buildDrawing()` |
| `lib/storage.dart` | 46 | `Storage.loadAll/save/delete` (one JSON per project) |
| `lib/ar.dart` | 29 | `ArMeasure` (MethodChannel `measureplan/ar`) |
| `lib/widgets/plan_painter.dart` | 215 | `PlanPainter`, `fitMatrix()` |
| `lib/screens/*.dart` | 1,952 | 6 screens (plan_screen.dart alone has 786 lines) |
| `lib/export/pdf_export.dart` | 420 | `buildPdf()` |
| `lib/export/dxf_export.dart` | 163 | `buildDxf()` |
| `android_src/MainActivity.kt` | 57 | channel handler, `startActivityForResult` |
| `android_src/ArMeasureActivity.kt` | 406 | ARCore activity, `OverlayView`, `BackgroundRenderer` |
| `tool/patch_android.py` | 84 | patches the generated `android/`, downloads fonts |
| `.github/workflows/build-apk.yml` | 46 | CI build + release |

Baseline evidence was produced by `test/baseline_test.dart` and `.github/workflows/baseline.yml` on the `audit/baseline` branch. The release step of `build-apk.yml` was limited to `main` **on that branch only**, so the audit did not publish an APK.

---

## 2. Technical baseline

### 2.1 Results

| Question | Result | Evidence |
|---|---|---|
| Does the app build? | ✅ Yes. Release APK **59.5 MB** (universal, 3 ABIs) | run 52319704004, `✓ Built … app-release.apk (59.5MB)` |
| Does `flutter analyze` pass? | ✅ **0 errors, 0 warnings, 15 infos** | run 52319704294 |
| Which tests exist? | ❌ **None** in `main` (`test/` is even in `.gitignore`) | `.gitignore` line `test/` |
| Baseline tests added | ✅ **17/17 pass** | `test/baseline_test.dart` (audit branch) |
| Do legacy JSON projects load? | ✅ Yes. A build-1-format file (no `strokes`, `notes`; one room without `adjustClosure`; Arabic room name) loads, defaults apply, and the round trip is byte-stable | tests `JSON/*` |
| Does PDF export work? | ✅ Generates. A4, 2 pages, 26.7 KB, with Arabic note and room name. ⚠️ Not yet checked visually on a printer | test `Export/PDF builds…` |
| Does DXF export work? | ✅ Generates. R12, ASCII-only, Arabic as `\U+XXXX`, 41 LINE / 1 ARC / 15 TEXT for the sample. ⚠️ Not yet opened in AutoCAD/LibreCAD | test `Export/DXF structure` |
| Does AR work? | ⚪ Not testable in CI. It needs a manual test on an ARCore device | – |

### 2.2 Analyzer infos (all 15)

| Count | Rule | Where | Meaning |
|---:|---|---|---|
| 9 | `deprecated_member_use` | `import 'package:flutter/material.dart'` in `main.dart`, 6 screens, `plan_painter.dart` | Flutter ≥ 3.47 moves Material to `package:material_ui`. **Migration needed before it is removed.** |
| 5 | `deprecated_member_use` | `Matrix4.translate/scale` in `pdf_export.dart:125,345`, `plan_screen.dart:562-563`, `plan_painter.dart:213-214` | Use `translateByDouble` / `scaleByDouble` |
| 1 | `unnecessary_import` | `test/baseline_test.dart:7` (audit file) | Trivial |

### 2.3 Measured characteristics (from the baseline tests)

| Metric | Value |
|---|---|
| `RoomGeom` rectangle 400×300 | area 12.000 m², perimeter 1400 cm, misclosure 0, outer box −12…412 × −12…312 ✔ |
| L-shape 600×400 minus 200×200 | area 20.000 m², perimeter 2000 cm ✔ |
| Anticlockwise walk | same area, `orient = −1` ✔ |
| Compass rule, 2 cm error | closes exactly; area 12.030 m² |
| No correction, 2 cm error | last drawn edge 300.01 cm, but the label shows the measured 300 (by design, see G2) |
| Primitives, 2 rooms + 1 door + 1 window | 2 roomFill, 2 wallFill, 24 wall lines, 2 masks, 1 door line + 1 arc, 5 window lines, 10 dim lines, 10 dim texts, 4 room texts |
| Shared face between 2 adjacent rooms | **2 coincident wall lines** (should be 1) |
| `buildDrawing()` with 12 rooms | **≈ 372 µs/call** on the CI VM (not a phone) |
| Stroke storage precision | rounded to 0.1 cm on save (`Offset(1.23,4.56)` → `(1.2,4.6)`) |

### 2.4 🔴 Signing key changes on every build (verified)

The v2 signing-block certificate of each release APK was hashed:

| Release | Certificate (SHA-256, first 32 hex) | Subject |
|---|---|---|
| build-3 | `768b047705dc4d03ca231e3473de5126` | CN=Android Debug |
| build-4 | `b448fb3626ca8758061dc05638d3786f` | CN=Android Debug |

**Cause:** `flutter create` + a fresh GitHub runner → Gradle generates a new `~/.android/debug.keystore` on every run, and the Flutter template signs `release` with the debug config.
**Effect:** Android rejects the update ("package conflicts with an existing package"). The user must uninstall first, and an uninstall removes `<appDocuments>/projects/*.json`. The app has **no export or backup of project files**, so the data is lost.
**Fix (Sprint 0, before anything else):** a fixed upload keystore stored as GitHub secrets, a signing config injected by `tool/patch_android.py`, and `versionCode` derived from the run number.
**Note:** the user's existing devices already run one of these random keys. Moving to the fixed key will need **one** last uninstall, so a project export (backup) must ship first, or in the same release.

---

## 3. Findings

Severity: 🔴 critical (data loss / build break) · 🟠 high · 🟡 medium · ⚪ low.

### 3.1 Data and storage

| ID | Sev | Finding | Location | Recommendation |
|---|---|---|---|---|
| **A1** | 🟠 | **Saves are not serialized.** Every call writes the same `<id>.json.tmp`, then renames it. `RoomEditorScreen.dispose()` (`Storage.save(p)`) and `PlanScreen._editRoom()` (`await _save()`) run within milliseconds of each other when the editor closes. A debounced save (`Timer` 600 ms) can overlap them too. Two writers on one temp file can interleave, or the second `rename` can throw. The calls are fire-and-forget, so errors are lost. | `storage.dart:32-38`; callers `room_editor_screen.dart:61,82`, `plan_screen.dart:70,451-461` | A per-project **save queue** (one writer at a time, coalescing), unique temp names, `flush: true`, keep a `.bak` of the last good file, and surface errors |
| **A2** | 🟠 | **Unreadable project files are silently hidden** (`catch (_) {}`). A corrupted file makes the project vanish with no message and no recovery. | `storage.dart:25` | Move it to `projects/_corrupt/`, show a banner, try the `.bak` |
| **A3** | 🟠 | **Removing zero-length walls does not re-index openings.** If an empty wall sits *before* a wall that has openings, those openings shift to the wrong wall. `_removeWall()` re-indexes correctly; these two cleanup paths don't. | `room_editor_screen.dart:59`, `plan_screen.dart:454` | Share one `RoomOps.removeWall(room, i)` function. Longer term: give walls stable ids (see the proposal) |
| A4 | 🟡 | **No `schemaVersion`** (asserted by a test). Future migrations can't tell old files from new ones. | `models.dart` `Project.toJson` | Add `schemaVersion: 2`. Missing means 1 |
| A5 | 🟡 | Openings refer to walls **by index**. Every insert or delete has to re-index them by hand (done in 2 of 4 places). | `models.dart` `Opening.wall` | Add an optional `wallId`, keep `wall` for compatibility |
| A6 | 🟡 | No project export, import or backup. This is a direct cause of the A2 and §2.4 data-loss risk. | – | Share a `.json` (or `.mplan`) file; import it from the projects screen |
| A7 | ⚪ | Duplicating a project keeps the room and opening ids. That's harmless today (ids are only used within a project), but document it. | `projects_screen.dart` (`_menu` dup) | Keep, document |
| A8 | ⚪ | `Project.updated` is set inside `Storage.save()`, so an export also counts as an "edit". | `storage.dart:33` | Fine. Note it for the revision feature |

### 3.2 Geometry (`models.dart` `RoomGeom`, `drawing.dart`)

| ID | Sev | Finding | Location | Recommendation |
|---|---|---|---|---|
| **G1** | 🟠 (for 2.0) | **No shared-wall concept.** Each closed room draws its own full wall band outwards. Adjacent rooms produce: duplicate DXF lines on the shared face (**measured: 2**); a door in room A's shared wall that is not cut out of room B's DXF inner line; and, when thicknesses differ, a band from one room that overlaps the neighbour's interior on screen and in the PDF. Net areas are unaffected. | `drawing.dart:95-200` | The `ApartmentGeometry` layer in the proposal: detect shared edges, render each physical wall once, and keep each room's own polygon untouched |
| G2 | 🟡 | Wall labels show the **measured** length (`room.walls[i].length`) while the drawn edge can differ (compass rule, or the last edge when `adjustClosure == false`: 300.01 vs 300). This is intentional (survey convention), but it isn't formalized anywhere. | `drawing.dart:187-191` | Keep it. Make it explicit: `MeasuredGeometry` vs `DisplayGeometry` (PRD §10.4). Show a "≠" marker when the difference exceeds the display precision |
| G3 | 🟡 | Snapping: axis-aligned edges only, no check for overlapping ranges, O(R²·E²) on every drag end. There is no overlap or gap detection. | `plan_screen.dart:415-450` | Move it to `SnappingEngine` (pure, tested); add segment-overlap checks and rotated edges |
| G4 | ⚪ | Labels use the polygon centroid, which can fall outside a concave (L/U) room. | `models.dart:410` | Pole of inaccessibility (polylabel), or the centroid of the largest triangle |
| G5 | ⚪ | Very sharp corners fall back to a notch (`maxT*4`). | `models.dart:403` | Proper miter limit + bevel |
| G6 | ⚪ | The UI rotates rooms only in 90° steps (the model supports any angle). | `plan_screen.dart` `_rotate` | Pro mode: free angle + 15° snap |
| G7 | ⚪ | Notes and strokes are in world coordinates, not attached to rooms, so moving a room leaves its markup behind. | `models.dart` `Stroke/Note` | Optional `roomId` + room-local coordinates for room notes (PRD FR-07) |
| G8 | ⚪ | Room geometry is recomputed many times per frame (`totalArea`, hit test, selection, snap). | `models.dart:282`, `plan_screen.dart:88,144,416,522,564` | Geometry cache keyed by a room revision counter |

### 3.3 Rendering and performance

| ID | Sev | Finding | Location | Recommendation |
|---|---|---|---|---|
| R1 | 🟡 | `buildDrawing(p)` runs on **every** `build()`. During a drag that is every pointer move. Geometry is cheap (≈ 372 µs for 12 rooms on CI). | `plan_screen.dart:560` | Cache the `Drawing` and invalidate it on model change only |
| R2 | 🟡 | `shouldRepaint` always returns `true`, and a new `TextPainter` is laid out for **every text on every paint** (dims, labels, notes). This is the most likely jank source on mid-range phones. | `plan_painter.dart:203,166,177,186` | A `TextPainter` cache keyed by (text, size, style); a `RepaintBoundary`; a static layer + a dynamic overlay (selection, live stroke) |
| R3 | ⚪ | `noteSize()` builds a `TextPainter` on every hit test. | `plan_painter.dart:177` | Same cache |
| R4 | ⚪ | Pan and zoom rebuild the whole widget tree (`setState` in `_onUpdate`). | `plan_screen.dart` | A `ValueNotifier<Matrix4>` + `CustomPaint(repaint:)` |

> Per PRD §10.7: **measure on a real device (DevTools timeline) before optimizing.** R2 is the expected hotspot.

### 3.4 Export

| ID | Sev | Finding | Location | Recommendation |
|---|---|---|---|---|
| E1 | 🟡 | When nothing fits, the scale falls back to 1:1000 **without checking** that the drawing fits, so it overflows silently. | `pdf_export.dart:40` | Warn and offer A3 or "fit to page (not to scale)" |
| E2 | 🟡 | Room labels sit in a fixed 200 pt box with `maxLines: 1`, so long names get truncated. | `pdf_export.dart:153-156` | Measure the text; wrap to 2 lines |
| E3 | 🟡 | DXF: no units header (`$INSUNITS` absent, asserted), no `DIMENSION` entities, strokes written as many `LINE`s, no `HATCH`, and not yet validated in AutoCAD or LibreCAD. | `dxf_export.dart` | Move to AC1015 (R2000) for units, LWPOLYLINE, DIMENSION and HATCH (see the proposal). Add an import check in CI (ezdxf) |
| E4 | ⚪ | Overall dimensions use only the bounding box. There are no chained or opening dimensions. | `drawing.dart:204-228` | `DimensionEngine` |
| E5 | ⚪ | The title block has no drawing number, revision, logo or sheet count. | `pdf_export.dart` `_titleBlock` | ARCHMIX title block (DESIGN_SYSTEM §9) |
| E6 | ⚪ | Two text paths: Helvetica `drawString` (numbers) and a widget overlay (Arabic-capable). It works, but it's easy to misuse. | `pdf_export.dart:110-170` | A single `PdfTextRenderer` helper |

### 3.5 UI / UX

| ID | Sev | Finding | Location |
|---|---|---|---|
| U1 | 🟡 | Generic Material 3 theme seeded blue; no brand, no Simple/Pro modes, strings hard-coded (English), no l10n | `main.dart:15`, all screens |
| U2 | 🟡 | Undo covers only strokes and notes **added in this session**; erasing and note edits can't be undone; nothing for rooms, walls or openings | `plan_screen.dart:221-245` |
| U3 | ⚪ | The room editor silently adds an empty wall to every room that has none | `room_editor_screen.dart:52` |
| U4 | ⚪ | `plan_screen.dart` is 786 lines, mixing gestures, tools, snapping, dialogs and export | – |

### 3.6 Native / AR

| ID | Sev | Finding | Location | Recommendation |
|---|---|---|---|---|
| N1 | 🟡 | The AR distance is the **3D slant distance**. Two corner points at different heights give a wall length that is too long. There is no quality info and no repeat. | `ArMeasureActivity.kt:261` | Return both 3D and horizontal values + metadata; the Smart Survey phases |
| N2 | ⚪ | If the process dies while `ArMeasureActivity` is open, the pending `MethodChannel.Result` is never completed. | `MainActivity.kt:29-40` | Activity Result API; complete with `null` in `onDestroy` |
| N3 | ⚪ | `ArMeasure._supported` caches the first answer forever, including a transient failure. | `ar.dart:6-12` | Cache only definitive answers |
| N4 | ⚪ | The channel returns one `double`. The Smart Survey addendum needs structured results. | `MainActivity.kt`, `ar.dart` | Add `measureV2` returning a map; keep `measure` |

### 3.7 Build / CI

| ID | Sev | Finding | Location | Recommendation |
|---|---|---|---|---|
| **C1** | 🔴 | Random debug key per build (§2.4) | `build-apk.yml`, Flutter template | Fixed keystore via secrets |
| **C2** | 🔴 | Flutter not pinned (`channel: stable`); `android/` regenerated by the *current* template; `pubspec.lock` git-ignored. **Non-reproducible builds**, with Material already deprecated in 3.50 | `build-apk.yml`, `.gitignore` | Pin `flutter-version: 3.50.4`; commit `pubspec.lock`; review template drift when upgrading |
| C3 | 🟠 | No `analyze` or `test` step; `test/` is git-ignored | `build-apk.yml`, `.gitignore` | Use the audit-branch `baseline.yml` as the PR gate |
| C4 | 🟡 | Every push to **any** branch published a public release marked *latest* | `build-apk.yml` (main) | Release only from `main` or tags (done on the audit branch) |
| C5 | 🟡 | `versionCode` is always 1 (`version: 1.0.0+1`) | `pubspec.yaml` | `--build-number=${{ github.run_number }}` |
| C6 | ⚪ | Universal APK 59.5 MB | – | `--split-per-abi` (≈ 20 MB arm64), or an AAB for Play |
| C7 | ⚪ | Actions on Node 20 (`checkout@v4`, `setup-java@v4`, `upload-artifact@v4`); `share_plus` KGP warning | build log | Bump the action majors |
| C8 | ⚪ | The minimum Flutter version is undeclared, but the code needs ≥ 3.35 (`DropdownButtonFormField.initialValue`, `Color.withValues`) | `pubspec.yaml` | `environment: flutter: ">=3.35.0"` |

---

## 4. Architecture as it is

```
             ┌──────────────── screens/ (UI + gestures + some logic) ───────────────┐
             │ projects_screen  project_info  plan_screen  room_editor  opening_ed. │
             └───────┬──────────────────────────────┬────────────────────┬──────────┘
                     │ mutate in place               │ read               │ save (fire & forget)
                     ▼                               ▼                    ▼
   models.dart  Project ─ Room ─ Wall/Opening    RoomGeom.of()       storage.dart
                Stroke, Note                     (single source        JSON per project
                                                  of room geometry)
                     │                               ▲
                     ▼                               │
   drawing.dart  buildDrawing(Project) ──────────────┘
                     │  List<Prim> + bounds
        ┌────────────┼──────────────────┐
        ▼            ▼                  ▼
  plan_painter   pdf_export         dxf_export
  (Canvas)       (pdf pkg)          (R12 text)

   ar.dart ── MethodChannel 'measureplan/ar' ── MainActivity.kt ── ArMeasureActivity.kt (ARCore)
```

**Strengths to keep:** one geometry source (`RoomGeom`); one primitive list feeding three renderers; backward-tolerant `fromJson`; a native layer kept outside the generated `android/`; the patch script is idempotent.

**Structural limits for 2.0:**
- **No apartment level.** Rooms only know their own polygon (G1, G3).
- **No command layer.** Screens mutate the model directly, so global undo/redo and change notification are impossible (U2, R1).
- **No change tracking.** Everything is rebuilt and re-saved on every change (R1, A1).
- **UI owns logic.** Snapping, erasing, hit testing and wall cleanup all live in `plan_screen.dart` and `room_editor_screen.dart` (A3, U4).

## 5. Data dependencies

| Object | Created in | Mutated in | Persisted by |
|---|---|---|---|
| `Project` | `projects_screen._new` | `project_info_screen._save`, `plan_screen` (rooms, strokes, notes), `room_editor` (indirectly) | `Storage.save` from 5 call sites |
| `Room` | `plan_screen._addRoom`, `_duplicate` | `plan_screen` (x, y, rotation), `room_editor` (all fields) | via `Project` |
| `Wall` | `room_editor` | `_WallRow` (length, turn), `_wallMenu` (thickness) | via `Room` |
| `Opening` | `room_editor._editOpening` | `opening_editor._save` (copies back) | via `Room` |
| `Stroke`/`Note` | `plan_screen._pUp/_editNote` | `plan_screen` (drag, erase, edit) | via `Project` |

All screens share **one mutable `Project` instance** passed by reference. This is simple, and it is safe only because there is one isolate and one editor at a time.

## 6. Compatibility risks for 2.0

| Risk | Why | Mitigation |
|---|---|---|
| Old files must open forever | Users have no backup (A6) | `schemaVersion` + migrations + golden fixtures (`test/fixtures/legacy_build1.json` exists) |
| Signing change forces one reinstall | §2.4 | Ship export/import **before or with** the fixed key |
| Geometry refactor changes results | Survey data must not move | Equivalence tests: new engine == `RoomGeom` on fixtures, to within 1e-6 cm |
| Flutter Material → `material_ui` | Deprecated in 3.47+ | Pin the version; migrate in one dedicated PR |
| Shared walls changing room areas | Room polygons are internal faces | Shared walls are a **rendering and topology** layer only; `RoomGeom` areas stay the same |

## 7. What was not verified

- Visual correctness of the PDF and DXF in a viewer, AutoCAD or LibreCAD (generation only).
- AR accuracy and behaviour on real devices.
- UI performance on a real phone (only VM timings).
- Behaviour of the Flutter 3.50 `material_ui` migration.

These are the first manual checks in the roadmap (Sprint 0).
