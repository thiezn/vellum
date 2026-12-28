# Vellum: plan

Vellum teaches drawing. It shows what to draw; the learner draws it on paper. Pencil first, other media later.
A new session can resume from this file plus `PROGRESS.md`. The full brief is summarised in "Milestones" below.

## Working rules
- Milestones in order, each a working vertical slice: build iOS + macOS, run tests, look at the UI, commit, push to `main`.
- Never push a broken build. No stubs, fake data or dead buttons presented as done. Log what is incomplete in `PROGRESS.md`.
- SDK 27 only, Swift 6 language mode, complete strict concurrency, zero warnings (warnings are errors), no third-party dependencies.
- Look up SDK 27 APIs through the Xcode MCP server (`Tools/xcode-mcp.py doc "query"` when the tools are not registered natively).
- `Tools/check.sh` runs the macOS build, the iOS build and the tests side by side, each in its own build folder.

## Layout
| Path | Purpose |
|---|---|
| `src/vellum/vellum.xcodeproj` | App target `vellum` (iOS, iPadOS, macOS). Sources in `src/vellum/vellum`, a synchronised folder |
| `src/vellum/VellumKit` | Local Swift package with all modules, tests and the headless `vellum-render` tool |
| `Tools/` | Check script, MCP client, asset conversion, Anny export |
| `assets/` | Source models (CC0), described by `assets/manifest.json` |
| `docs/` | Plan, progress, asset licences |

## Modules (`VellumKit`)
| Module | Owns | Depends on |
|---|---|---|
| `Geometry` | Vectors, transforms, meshes, topology | none |
| `SceneCore` | `SceneSpec`, camera and projection, vanishing points, procedural forms, meshes, BVH, CPU light solver, colour, seeded RNG | Geometry, Figure |
| `StageEngine` | `Stroke`, `Plate`, contour extraction, visibility, hatching, staged construction, vector drawing in Core Graphics | SceneCore |
| `Renderer` | Metal path tracer, overlays, stroke renderer (media + paper) | SceneCore, StageEngine |
| `Figure` | Body data, blendshapes, skinning, IK, joint limits, balance, annotation, construction forms (the stages are in `StageEngine`) | Geometry |
| `Exercises` | Curriculum data, drill generator, practice sets | SceneCore, StageEngine, Figure |
| `Journal` | SwiftData models, places, time-lapse | SceneCore, Analysis |
| `Analysis` | Finding the page and its marks, its pose in space, alignment to the reference plate, measurements | SceneCore, StageEngine |
| `Export` | PDF construction guide, USDZ scene | SceneCore, StageEngine |
| app | SwiftUI, navigation, design system, AR | all |

## Key decisions
1. **`SceneSpec` is the single source of truth.** Codable, seedable, plain values. Rendering, stages, snapshots, AR and export are all functions of it.
2. **Units and axes:** metres, right-handed, Y up. **Plate coordinates:** height is 1, width is the aspect ratio, origin top left. Every stroke lives in plate coordinates.
3. **Lens model:** focal length in mm on a constant 43.27 mm film diagonal, so a focal length means the same at any aspect ratio. Dolly moves the camera; focal length does not. Lens shift gives true 1- and 2-point views with the subject off the horizon, as a view camera does.
4. **Two intersection back ends, one integrator.** Metal acceleration structures where `supportsRaytracing`; a buffer BVH for the simulator. The same shader source is compiled for both.
5. **Stages come from geometry, not pixels.** Contours come from the mesh and are tested for visibility against a BVH on the CPU, so they are deterministic, testable and run headless.
6. **Media are data.** A `Medium` describes tip, grain, opacity build-up and pressure response. Pencil, ballpoint and charcoal are values of one type, so ink and paint can be added.
7. **Curriculum is data:** topic > concept > drill, with prerequisites, levels, a teaching goal and the parameter limits that protect it.

## Milestones and acceptance
- **M1 Foundation and perspective lab.** Forms, direct manipulation, 1/2/3-point perspective, live vanishing points, focal length separate from dolly, orthographic, frozen plates. *Accept:* drawn vanishing points match projected parallel edges in unit tests.
- **M2 Light and shadow lab.** Lamps, sun and time of day, soft shadows, bounce, progressive path tracing, coloured materials, teaching overlays, stroke media. *Accept:* shadow direction and penumbra respond correctly to light position and size.
- **M3 Fundamentals.** Shapes, perspective, light, composition. Data-driven course, stage engine, generator, practice, editable drills, props. *Accept:* each topic has 6+ concepts with drills at 3 levels; every stage of 5+ varied drills per topic rendered and looked at.
- **M4 Figure, hand, head.** Anny body data at build time, blendshapes and skinning (max 1 mm error on 10+ reference combinations), IK, joint limits, self-collision, balance, annotation, seven stages. *Accept:* 8 poses, 4 hands, 3 heads rendered and corrected; 3 poses on 4 body types.
- **M5 Journal.** Capture, straighten, store, browse by time, type, place; time-lapse video.
- **M6 AR overlay.** Page-corner tracking, printed or drawn marks, manual four-corner fallback, stage stepping. iPhone and iPad only.
- **M7 Feedback.** Align photo to plate, measure convergence, proportion, angle, value; the on-device model only phrases. One strength, at most two fixes, states low confidence.
- **M8 Drapery and export.** GPU cloth that settles and freezes; PDF guide; RealityKit-compatible scene. Done.
- **M9 Polish.** Accessibility, performance, empty and error states, icon, pass against the brief. Done.

## Core AI (checked against the SDK 27 docs)
Core AI runs bundled `.aimodel` files on device (`AIModel`, `AIModelAsset`), converted from PyTorch. It ships no ready-made models, so it only helps if we bring one. Vision covers page detection and Foundation Models covers phrasing, so neither needs it. M7 did not need a learned line detector either: measuring against the known exercise was enough. Core AI is therefore not used.
