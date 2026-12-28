# AR Room Survey – Field Test Protocol (v2.0)

The AR survey has **not** been measured on real phones. Until this protocol
has been run and its results recorded, nobody (app text, sales material,
reports) may state an AR accuracy figure. The app shows quality as rules
(HIGH / VERIFY / LOW), never as a percentage.

## What you need
- 2–3 Android phones that support ARCore (one mid-range), charged, app v2.0 installed.
- A steel tape or a laser meter (the **reference**), a notebook or the app's tape fields.
- 3 rooms: (A) a plain rectangle about 3 × 4 m with a clear, matt floor;
  (B) an L-shaped or irregular room; (C) a hard case: a shiny or very plain floor,
  low light, or a room longer than 5 m.

## For every room and every phone
1. Measure every wall with the reference at floor level, corner to corner (inner faces). Write it down.
2. In the app: **Add → Survey a room with the AR camera**.
3. Move slowly over the floor until "Floor found", tap **Lock floor**.
4. Aim the reticle at each floor corner, in order around the room, hold still, tap **Add point**.
   Note any "rejected" message and why.
5. Near the first corner the **Close room** button turns gold: tap it, then **Confirm**.
6. In **Review**, type the reference length for each wall in **Tape**. Do not correct anything yet.
7. Tap **Export survey log** and keep the JSON file (it holds the raw points, AR lengths,
   quality and your tape values).
8. Repeat the same room 3 times on the same phone (for repeatability).

## What to record (per wall)
| Field | From |
|---|---|
| AR length (cm), quality | survey log (`arCm`, `quality`) |
| Reference (cm) | survey log (`tapeCm`) |
| Difference AR − reference (cm) | survey log (`differenceCm`) |
| Rejected points, warnings (floor drift, beyond floor) | review screen / log |
| Phone, light, floor type, room size | notes |

## How to judge
- For each phone and each quality level, compute the median and the largest absolute difference,
  and the spread across the 3 repeats.
- A quality rule is **useful** only if HIGH walls are consistently closer to the reference than
  VERIFY walls, and VERIFY closer than LOW. If not, adjust the thresholds in
  `android_src/ArSurveyActivity.kt` (spread 1 / 3 / 5 cm, distance 3 / 6 m, drift 2 cm) and test again.
- Write the results (date, phones, rooms, numbers) in a short report next to this file. Only then
  may a tolerance be stated, and only as measured ("on phone X, HIGH walls were within … cm of the tape
  in our tests").

## Also check
- Areas and perimeters on the review screen against the reference.
- That the room is not mirrored (compare with the real layout).
- Cancel, Reset and Undo point at every step; leaving the app mid-survey; denying the camera permission.
- A survey on a phone without ARCore: the AR option must not appear.
