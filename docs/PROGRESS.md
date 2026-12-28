# Vellum: progress

## Now
M3 Fundamentals.

## Done
- Gate: Xcode MCP server read, built and searched docs; git push verified (2026-12-28).

- **M1 Foundation and perspective lab** (2026-12-28). `SceneCore` (spec, lens model, vanishing points, 11 procedural forms with cuts, BVH, colour), `StageEngine` (contours, creases, slices, intersections, hidden lines, vector drawing), `Renderer` (path tracer with two intersection back ends, filter, progressive refinement), `Interaction` (gestures, undo), `Journal` (saved plates), and the app: studio, lab, plates, menu commands.
  - Accepted: `PerspectiveTests.vanishingPointsMatchProjectedEdges` compares drawn vanishing points with the meeting point of projected parallel edges (5 lenses, 2 picture planes, 40 random views each, error under 1e-6).
  - Already in place for M2: lamps, sun, soft shadows, bounce light, gloss, exposure and white balance, each tested against closed-form answers.

- **M2 Light and shadow lab** (2026-12-28). Lamps and a sun with clear-sky daylight (`Sky`), a light panel with a dome pad, materials, and a study panel: form lines, 2 to 5 values, edge kinds, light rays with their plan on the ground, and names for the five zones of light. `LightField` works out light per pixel on the CPU for drawing and analysis. Shadow edges are plotted exactly from geometry. `Hatcher` builds tone along the form, and `MediaRenderer` draws pencil, ballpoint and charcoal in Metal with paper grain and pressure.
  - Accepted: `LightingTests` (shadow direction from 6 angles, penumbra size against the closed form, inverse square, colour bleeding) and `ToneTests` (the sun's shadow of a ball is the exact ellipse, the terminator lies where light grazes, ink rises with darkness).
  - The CPU light field and the path tracer agree within 2.5 of 100 lightness steps, also when the picture is shifted.

## How to look at things
- Launch arguments for screenshots (debug builds): `-open lab:solids -panel study -select 2 -show zones,rays,edges,contours -look lines -medium charcoal -values 3 -day YES -plain YES -freeze YES`.
- `Tools/check.sh` builds both platforms and runs all suites (about 10 s when warm).
- `Tools/kit.sh run vellum-render lines|shade <folder>` renders without the app.
- `Tools/shoot.sh <simulator id> out.png -open lab:solids -panel forms` for screenshots; `Tools/preview.sh <Xcode window id> Lab/LabView.swift out.png` for the Mac.

## Next
See the milestones in `PLAN.md`.

## Known issues
- In the first session the Xcode MCP tools were not registered with Claude Code although the server was healthy. `Tools/xcode-mcp.py` talks to the same server (`xcrun mcpbridge`).
- `swift build` cannot find the Metal compiler unless `TOOLCHAINS` names the Metal toolchain. `Tools/check.sh` uses `xcodebuild`, which does not have this problem.

- Frame rate and touch gestures have not been measured on a real iPhone or iPad yet, only in the simulator, in unit tests and on an M1 Max.

- Mac: checked in Xcode previews (lab with the view panel). The light and study panels have been looked at on iPhone and iPad only. The build from `Tools/check.sh` is signed ad hoc, so do not launch it by hand: macOS holds it at start because the app's data container belongs to the Xcode-signed build. Afterwards the preview host also stopped launching, probably behind a system prompt. Run from Xcode instead.
- The cast shadow line on a round form stops just short of the terminator.

## Decisions
- 2026-12-28: value steps are natural breaks of the picture's own lightness (`ValueGroups`), not even steps, which merged backdrop and shadow.
- 2026-12-28: the picture slides out from under an open panel by moving the crop (`FrameSpec.offset`), which leaves perspective alone. Frozen plates are trimmed to paper proportions, 3:4 to 1.6:1.
- 2026-12-28: widths and spacings of marks follow the narrow side of the sheet (`FrameSpec.markScale`).
- 2026-12-28: daylight and lamps are separate modes, because true sunlight makes any lamp invisible.
- 2026-12-28: gloss counts as matte after a matte bounce (no caustics); focused light only showed as specks.
- 2026-12-28: exposure follows the light falling on the camera target, with 72% adaptation to the main light's colour, so shadows show their hue shift without a colour cast over everything.
- 2026-12-28: signing team left unset in the project; choose yours in Xcode to run on a device.
- 2026-12-28: visionOS removed from the target; the brief covers iPhone, iPad and Mac.
- 2026-12-28: added a `StageEngine` module to the ones in the brief, because fundamentals, figure, export and feedback all share it.
