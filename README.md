# ARCHMIX MeasurePlan

Measure your apartment. Draw your floor plan. Export a professional drawing.

An Android app by **ARCHMIX – For Finishing**, for both homeowners (Simple mode) and finishing engineers (Professional mode).

## What it does
- **Rooms, many ways:** pick a shape (rectangle, square, L, U) and type its measurements; **draw it** with your finger; measure **wall by wall**, guided step by step; **tap the corners on the plan**; or **survey it with the AR camera** (ARCore phones). Any shape: triangles, irregular and concave rooms.
- **Edit on the plan:** tap a length and type the real value (cm or m), drag corners, add or delete corners, place doors and windows on a wall and slide them into place, add columns and dimensions, set room types, select several rooms and align them.
- **Measured values are kept:** every wall remembers its first value and where it came from (AR, typed, corrected), so corrections never erase the survey.
- **Doors, windows, openings:** width, height, sill, hinge side and opening direction, with a live preview.
- **Whole apartment:** place rooms, snap them together. A wall shared by two rooms is drawn once; near matches are suggested and you decide (join or keep separate), and a joined wall stays joined when one side changes. Overlaps, gaps and invalid shapes are flagged, never fixed silently. Rooms can be rotated, duplicated and locked.
- **Undo / redo** for every change.
- **Markup:** draw and write notes (Arabic or English) on the plan, with finger or stylus.
- **Camera measuring (ARCore phones):** a single distance, or a whole room survey with a quality mark per wall (Good / Check with a tape / Measure again) and a review before use. AR accuracy has not been field-tested yet: treat it as a check and use a tape or laser for final figures (see `AR_FIELD_TEST.md`).
- **PDF:** survey plan or architectural plan, A4/A3, automatic standard scale, chained dimensions, ARCHMIX title block (drawing no., revision, sheet), room, door/window and revision schedules.
- **DXF** for AutoCAD (cm, layered, with columns and wall centre lines), and **.mplan** project files to back up or move projects between phones.
- Works fully **offline**.

## Install
Download `MeasurePlan.apk` from the latest [release](https://github.com/alisamy686-cell/measure-plan/releases) and open it on the phone. Later releases install over it and keep your projects.

## Develop
See [DEVELOPMENT.md](DEVELOPMENT.md). The design documents are `TECHNICAL_AUDIT.md`, `ARCHITECTURE_PROPOSAL.md`, `IMPLEMENTATION_ROADMAP.md` and `DESIGN_SYSTEM.md`.
