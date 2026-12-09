# MeasurePlan – site measurement → floor plan PDF / DXF

Android app (Flutter) for finishing engineers and contractors: measure an apartment
wall by wall, place the rooms, and export a dimensioned floor plan.

## Features
- **Projects** stored offline on the phone (no internet needed), with search, duplicate and delete.
- **Wall-by-wall rooms**: type each wall length in cm, tap the corner button to switch
  between right 90° / left 90°, or set any custom angle and per-wall thickness.
  Keyboard "Next" jumps to the next wall and adds a new one at the end.
- **Quick rectangle** for simple rooms.
- **Closing error check**: shows how far the last wall misses the start point
  (green ≤ 2 cm, orange ≤ 5 cm, red > 5 cm). Error can be distributed over all walls
  (compass rule), or **Auto-close** adds the missing wall.
- **AR camera measuring** (ARCore phones): the cube icon next to any length opens a
  point-to-point tape measure. Typical accuracy is ±1–3 cm, so for final dimensions use a tape or laser.
- **Doors, windows, openings** on any wall: distance from the green or red corner, width,
  height, sill, hinge side and swing direction – with a live preview.
- **Plan canvas**: tap a room to select it, drag it to move, rotate it 90°, duplicate it,
  pinch to zoom. Rooms snap wall-to-wall (gap = wall thickness) or in line.
- **PDF** (A3 or A4 landscape): plan with walls, doors with swing arcs, windows, every
  wall length, room names and areas, overall dimensions, north arrow, scale bar, and an
  automatic standard scale (1:50, 1:75, 1:100 …). The title block shows project, client,
  address, engineer, date, scale and net area. Sheet 2 has the room schedule (area,
  perimeter, ceiling, net wall area) and the door and window schedule.
- **DXF** (AutoCAD R12, units = cm) with layers A-WALL, A-DOOR, A-GLAZ, A-ANNO-DIMS, A-AREA-IDEN.

## Build the APK

### Option A – GitHub (no PC setup)
1. Create a new GitHub repository and upload everything in this folder.
2. GitHub Actions runs **Build APK** automatically (about 8 minutes).
3. Open the run → *Artifacts* → download **MeasurePlan-apk** → install it on the phone.

### Option B – on your PC (Flutter installed)
```bash
flutter create --platforms=android --org com.measureplan --project-name measure_plan .
python3 tool/patch_android.py
flutter run            # or: flutter build apk --release
```

## Measuring workflow
1. Stand in a corner and start with the wall on your left or right. Measure each
   wall at skirting level, then go around the room in one direction.
2. After each wall, set the corner: **R 90°** for a normal corner, **L 90°** for an inside
   (re-entrant) corner, or use ⋮ → custom angle.
3. Check the closing error. If it is red, re-measure the longest walls.
4. Add doors and windows. Measure the distance from the corner to the edge of the opening.
5. Go back to the plan, drag the rooms into place (snap helps), then export the PDF or DXF.

## Project layout
```
lib/models.dart             data model + room geometry (closure, offsets, area)
lib/drawing.dart            shared drawing primitives (screen / PDF / DXF)
lib/screens/…               projects, plan canvas, room editor, opening editor, PDF preview
lib/export/pdf_export.dart  PDF sheets
lib/export/dxf_export.dart  DXF writer
android_src/*.kt            native ARCore measuring screen + Flutter channel
tool/patch_android.py       wires the AR screen into the generated Android project
```
