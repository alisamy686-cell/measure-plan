# IMPLEMENTATION ROADMAP – ARCHMIX MeasurePlan 2.0

Companion to `TECHNICAL_AUDIT.md` (findings A1…C8) and `ARCHITECTURE_PROPOSAL.md` (§ references).
Every sprint ends with a **signed release APK** from `main`, the green CI gate (analyze + test), and the manual checklist (§5).

---

## 1. Working rules

- **Branches:** `main` is always releasable. Work happens on `feature/<sprint>-<topic>`, merged by PR. **Small PRs**, each reversible on its own.
- **CI gate per PR:** `flutter analyze` (0 errors, 0 warnings), `flutter test`, APK build. Releases are published **only** from `main` (audit finding C4).
- **Equivalence rule:** any PR that touches geometry must leave the golden geometry tests unchanged (to within 1e-6 cm). If a number changes, the PR has to explain why.
- **Compatibility rule:** every model change comes with a migration test on `test/fixtures/legacy_*.json`.
- **No feature removal** without a replacement that is already merged.
- **Estimates** are in developer-days (d) for one Flutter developer working with AI assistance. They are planning figures, not commitments.

---

## 2. Sprint plan

### Sprint 0 – Stability and safety net → **v1.0.1**   (≈ 5 d)   *PRD Phase 0*

| # | Task | Files | Fixes |
|---|---|---|---|
| 0.1 | Merge the baseline tests + `baseline.yml` as the PR gate; un-ignore `test/` | `test/`, `.github/workflows/`, `.gitignore` | C3 |
| 0.2 | Pin Flutter `3.50.4` in both workflows; commit `pubspec.lock`; declare `flutter: ">=3.35.0"` | workflows, `pubspec.yaml`, `.gitignore` | C2, C8 |
| 0.3 | **Fixed release keystore** (GitHub secrets) injected by `tool/patch_android.py`; `--build-number=${{github.run_number}}`; releases from `main` only | `tool/patch_android.py`, `build-apk.yml` | C1, C4, C5 |
| 0.4 | **Project export / import** (`.mplan` = the JSON, shared with `share_plus`, imported by file path) | `storage.dart`, `projects_screen.dart` | A6 |
| 0.5 | **SaveQueue** + `.bak` + `_corrupt/` quarantine + banner + flush on pause | `storage.dart` → `core/storage/project_repository.dart` | A1, A2 |
| 0.6 | Fix the empty-wall cleanup re-indexing (one shared `removeWall`) + a regression test | `room_editor_screen.dart:59`, `plan_screen.dart:454` | A3 |
| 0.7 | Manual verification: print the PDF at 1:50/1:100 and measure it with a ruler; open the DXF in LibreCAD + AutoCAD; AR on 2 devices; DevTools timeline on a mid-range phone | – | audit §7 |

**Acceptance:** two consecutive builds install over each other; an exported project re-imports identically (JSON equal); 50 rapid save calls produce a valid file; an empty middle wall no longer moves openings; all baseline tests green.
**User note:** existing installs are signed with a random key that no longer exists, so v1.0.1 needs **one** last uninstall. Version 1.0.0 has no project export, and no build can be installed over it to add one. Until 1.0.1 is installed, a device with important projects should **keep its current build**, and those projects should be exported to PDF/DXF as a record. After 1.0.1, updates install normally, and projects can be backed up with export.

---

### Sprint 1 – ARCHMIX brand and foundations → **v1.1.0**   (≈ 7 d)   *PRD Phase 1, part 1*

| # | Task | Files |
|---|---|---|
| 1.1 | `material.dart` → `material_ui` migration (no visual change; 9 imports) + `Matrix4` deprecations | all screens, `plan_painter.dart`, `pdf_export.dart` |
| 1.2 | Design tokens + `ThemeData` (DESIGN_SYSTEM §2–7) | `core/theme/*`, `main.dart` |
| 1.3 | Bundle fonts offline: Marcellus, Jost, Alexandria (+ keep Amiri for the PDF) via `patch_android.py` | `tool/patch_android.py`, `pubspec.yaml` |
| 1.4 | App icon + splash from `archmix-monogram-gold` on `#121212`; app label "ARCHMIX MeasurePlan" | `patch_android.py`, `assets/brand/` |
| 1.5 | `AppSettings` (mode, last engineer, units) + the Simple/Pro switch in settings (UI scaffolding only) | `core/storage/app_settings.dart` |
| 1.6 | New projects dashboard: cards with a plan thumbnail (rendered with `PlanPainter` to a `Picture`), search, recent; empty state | `screens/projects_screen.dart` → `features/projects/` |
| 1.7 | Restyle: project info, room editor, opening editor, plan toolbars (same behaviour) | existing screens |

**Acceptance:** no geometry test changes; every screen uses tokens only (a lint check: no `Color(0x…)` in `features/`); the app works offline with all fonts; contrast pairs are as listed in DESIGN_SYSTEM.

---

### Sprint 2 – Shape builder and Simple mode → **v1.2.0**   (≈ 8 d)   *PRD Phase 1, part 2 + FR-02 A*

| # | Task | Files |
|---|---|---|
| 2.1 | Extract `polygon_utils.dart` from the `RoomGeom` privates (**equivalence tests first**) | `models.dart`, `core/geometry/polygon_utils.dart` |
| 2.2 | `shape_presets.dart`: rectangle, square, L, U → `List<Wall>`; `Room.shape` | `core/geometry/`, `models.dart` |
| 2.3 | "New room" flow: shape cards → dimension fields drawn on the shape → preview with area → create | `features/room_builder/` |
| 2.4 | Guided wall-by-wall (Simple): one wall per step, big keypad, "corner turns right/left" pictograms, live preview | `features/room_builder/` (reuses `RoomGeom`) |
| 2.5 | Plain-language warnings in Simple mode ("The room doesn't close by 2 cm – re-measure wall 3?") | `features/room_builder/` |
| 2.6 | Mode-aware toolbars on the plan (Simple shows 8 tools) | `features/plan_editor/` |

**Acceptance (PRD):** a first-time user creates a 500×400 rectangle with no tutorial in < 60 s (hallway test with 3 people); the Pro wall list is still available; presets produce walls identical to hand-entered ones (test).

---

### Sprint 3 – Commands, undo/redo, schema v2 → **v1.3.0-beta**   (≈ 8 d)   *PRD §10.5, §10.8*

| # | Task | Files |
|---|---|---|
| 3.1 | `schema.dart`: v1→v2 (wall ids, `opening.wallId`), backup-before-migrate, `extra` passthrough | `core/model/`, `models.dart` |
| 3.2 | `ProjectStore`, `PatchCommand`, `CompositeCommand`, `History` (coalescing) | `core/commands/` |
| 3.3 | Named commands for rooms, walls (insert/remove **re-index openings**), openings, notes, strokes, erase, presets | `core/commands/project_commands.dart` |
| 3.4 | Convert the screens one by one to `store.execute`: plan editor → room editor → opening editor → project info | screens/features |
| 3.5 | Undo/Redo buttons globally (toolbar + Ctrl/stylus button) | `features/plan_editor/` |

**Acceptance:** every editing action is undoable and redoable (a widget test per command); legacy fixtures migrate with identical geometry; a 1,000-step random edit/undo fuzz returns the original JSON.

---

### Sprint 4 – Apartment builder → **v1.3.0**   (≈ 10 d)   *PRD Phase 2, FR-03*

| # | Task | Files |
|---|---|---|
| 4.1 | `ApartmentGeometry`: shared-wall detection, intervals, exterior boundary | `core/geometry/apartment_geometry.dart` |
| 4.2 | Render shared walls once (screen/PDF/DXF); openings cut both faces | `drawing.dart`, renderers |
| 4.3 | `WallLink` overrides (force / separate) in a wall properties sheet | `models.dart`, `features/plan_editor/` |
| 4.4 | `SnappingEngine` (move the current logic, then extend: range overlap, rotated edges, endpoints) + snap indicators | `core/geometry/snapping_engine.dart`, `overlay.dart` |
| 4.5 | `ValidationEngine`: overlaps, gaps, bad joins → issue badges + list | `core/geometry/validation_engine.dart` |
| 4.6 | Multi-select, align (left/right/top/bottom), lock, free rotation (Pro), fit selection | `features/plan_editor/` |
| 4.7 | Apartment total (net) + per-room schedule in a Rooms panel | `features/plan_editor/` |

**Acceptance (PRD):** the baseline test "shared face x=412" changes from **2 lines → 1** (an intended, documented change); room areas are unchanged; moving a room keeps its openings; overlap and gap fixtures are detected.

---

### Sprint 5 – Hybrid drawing + AR v2 → **v1.4.0**   (≈ 10 d)   *PRD Phase 3, FR-02 B, FR-05; addendum Phase A*

| # | Task | Files |
|---|---|---|
| 5.1 | `SketchRecognizer` (RDP, corner detection, orthogonal snap, closing) + "confirm dimensions" flow | `core/geometry/sketch_recognizer.dart`, `features/room_builder/` |
| 5.2 | Grid (display + snap), measure tool, zoom to selection | `overlay.dart`, `features/plan_editor/` |
| 5.3 | Markers, issue pins, room-attached notes (FR-07) | `models.dart`, `features/annotations/` |
| 5.4 | Native: `deviceCapabilities`, `measureV2` (3D / horizontal / vertical, repeated samples, spread), Activity Result API, pending-result completion | `android_src/*.kt`, `ar.dart` |
| 5.5 | `Wall.observations` (SurveyMeasurement) + a "use horizontal / 3D" choice | `models.dart`, room editor |

**Acceptance:** a freehand rectangle drawn with a finger becomes 4 walls at 90° (recognizer tests on recorded strokes); the user corrects lengths after drawing; the old `measure` still works (manual test); low-quality readings are flagged by spread, not by an invented confidence.

---

### Sprint 6 – Professional CAD output → **v1.5.0**   (≈ 10 d)   *PRD Phase 4, FR-06, FR-08*

| # | Task | Files |
|---|---|---|
| 6.1 | `DimensionEngine` + `PDim` (internal, chained overall, opening dims) + `DimensionStyle` | `core/geometry/dimension_engine.dart`, `drawing.dart` |
| 6.2 | Manual dimensions (two taps + offset drag) | `features/dimensions/` |
| 6.3 | Render profiles: Survey vs Architectural; line weights | `core/scene/`, `pdf_export.dart` |
| 6.4 | ARCHMIX title block, drawing no., revisions, sheet n of N, fit check, label wrapping | `pdf_export.dart` |
| 6.5 | DXF AC1015 writer (units, LWPOLYLINE, HATCH, DIMENSION, PRD layer table); R12 kept as an option | `export/dxf_writer_2000.dart` |
| 6.6 | CI: `ezdxf` audit of every generated DXF + PDF page-size/scale tests | workflows, `test/` |

**Acceptance (PRD):** the DXF opens without errors in AutoCAD and LibreCAD with correct units (a 400 cm wall measures 400 units, `$INSUNITS = 5`); a printed PDF at 1:50 matches a ruler within 0.5 mm; Arabic notes render shaped.

---

### Sprint 7 – Quality and release → **v2.0.0**   (≈ 7 d)   *PRD Phase 5*

| # | Task |
|---|---|
| 7.1 | Device profiling → `SceneBuilder` cache, `TextLayoutCache`, static `Picture` layer (only where measured) |
| 7.2 | Device matrix: 3 ARCore + 2 non-ARCore phones, Android 7–15, small/large screens, stylus device |
| 7.3 | Full regression (§5) + bug bash |
| 7.4 | Production signing check, `--split-per-abi` APKs (+ AAB if Play is wanted) |
| 7.5 | Update DEVELOPMENT.md, user help pages, release notes |

**Definition of done:** PRD §15, all items checked.

### After 2.0 – Smart Survey (addendum phases B–E)
Raw depth + multi-frame measurement → room scanning → opening capture → BLE laser (Bosch/Leica) → field accuracy study. These run on `SurveySession`, kept outside the room model until the user accepts a result.

**Total to 2.0:** ≈ 65 developer-days.

---

## 3. Version map

| Version | Content | PRD |
|---|---|---|
| 1.0.1 | Stability, signing, export/import | Phase 0 |
| 1.1.0 | ARCHMIX brand, dashboard, modes scaffold | Phase 1 |
| 1.2.0 | Shape builder, Simple mode | Phase 1 |
| 1.3.0 | Undo/redo everywhere, schema v2, apartment builder | Phase 2 |
| 1.4.0 | Freehand rooms, grid, markers, AR v2 | Phase 3 |
| 1.5.0 | Dimensions, title block, DXF R2000 | Phase 4 |
| 2.0.0 | Performance, device testing, release | Phase 5 |

---

## 4. Testing strategy

| Level | What | Where | When |
|---|---|---|---|
| **Golden geometry** | `RoomGeom` areas, perimeters, offsets, orientation, compass rule on fixtures; **equivalence** for every refactor | `test/geometry/` | every PR |
| Apartment | shared-wall detection, overlaps, gaps, snapping tolerances | `test/apartment/` | S4+ |
| Data | JSON round trip, legacy migration (one fixture per released schema), unknown-key passthrough, duplicate ids, opening re-indexing | `test/data/` | every PR |
| Commands | apply/undo/redo per command; random fuzz (1,000 ops) returns to the start | `test/commands/` | S3+ |
| Drawing | primitive counts per layer, bounds, `PDim` placement | `test/drawing/` | every PR |
| Export | PDF page size and scale (`k = 28.3465/scale`), page count, Arabic font embedded; DXF entity counts, layers, `$INSUNITS`, coordinates; **ezdxf audit** | `test/export/` + CI step | every PR |
| Recognizer | recorded stroke fixtures (JSON point lists) → expected walls | `test/sketch/` | S5+ |
| Widget | Simple-mode rectangle flow, wall editor, undo buttons, mode switch | `test/widget/` | S2+ |
| Integration (device) | `integration_test/` smoke: create → export PDF on an emulator in CI (API 34) | CI (optional) | S7 |
| Manual | §5 checklist, AR accuracy log (reference tape vs AR, 10 readings per case) | release | every release |

Coverage target: **core/ ≥ 85 %**, overall ≥ 60 % by 2.0.

---

## 5. Manual release checklist

- [ ] Install over the previous release (no uninstall needed)
- [ ] Old projects open; export → import gives an identical project
- [ ] Rectangle, L and U rooms; wall-by-wall with 2 cm error → warnings and correction
- [ ] Two rooms snapped → one shared wall in screen, PDF and DXF
- [ ] Doors and windows on shared and exterior walls; invalid placement blocked
- [ ] Undo/redo across room, wall, opening, note and erase actions
- [ ] PDF A4 + A3 printed, scale verified with a ruler; Arabic text correct
- [ ] DXF opened in AutoCAD and LibreCAD: layers, units, dimensions
- [ ] AR: 100 cm reference measured 5× (spread recorded); unsupported phone → button hidden
- [ ] Kill the app during editing → no data lost

---

## 6. Risk assessment

| # | Risk | Prob. | Impact | Mitigation |
|---|---|---|---|---|
| R1 | Users lose projects when updating (random keys) | **High (today)** | **Critical** | Sprint 0 first: export + fixed key + clear release note |
| R2 | A Flutter stable update breaks the build (`material.dart` removal) | Medium | High | Pin the version (0.2); migrate in 1.1 |
| R3 | A geometry refactor silently changes survey results | Medium | High | Golden + equivalence tests; `RoomGeom` stays the authority |
| R4 | Shared-wall detection mis-links walls (false positives/negatives) | Medium | Medium | Conservative tolerances + `WallLink` overrides + visible link markers |
| R5 | Freehand recognition frustrates users | Medium | Medium | Always followed by dimension confirmation; Simple shape cards as the primary path |
| R6 | DXF R2000 entities rejected by some CAD tools | Medium | Medium | ezdxf audit in CI; keep the R12 option; test LibreCAD + AutoCAD + DraftSight |
| R7 | Canvas jank on low-end phones as features grow | Medium | Medium | Profile first; picture cache + text cache (S7) |
| R8 | AR accuracy is overpromised | Low (with these rules) | High (reputation) | Spread-based reporting, "check-only" labels, field study before any claim |
| R9 | Schema migration bug corrupts files | Low | Critical | Backup-before-migrate, write on the next save only, fixtures |
| R10 | Scope creep (BOQ, multi-floor, laser) before 2.0 | High | Medium | PRD §9 out-of-scope list enforced at sprint planning |
| R11 | App-id change later breaks updates | Low | High | Decide D7 before 1.0.1 |
| R12 | One developer / AI context loss across sprints | Medium | Medium | DEVELOPMENT.md + these docs updated each sprint; small PRs |

---

## 7. Approval gate

Nothing in `lib/` or `android_src/` changes until these are approved:
1. The architecture decisions D1–D7 (`ARCHITECTURE_PROPOSAL.md §12`)
2. Sprint 0 scope (it is safety work and is recommended to start immediately)
3. DESIGN_SYSTEM.md tokens and the mode rules
