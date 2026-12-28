# Vellum: progress

## Now
All nine milestones and the first review round are done. What is left needs a real iPhone or iPad, see "Next".

## Done
- Gate: Xcode MCP server read, built and searched docs; git push verified (2026-12-28).

- **M1 Foundation and perspective lab** (2026-12-28). `SceneCore` (spec, lens model, vanishing points, 11 procedural forms with cuts, BVH, colour), `StageEngine` (contours, creases, slices, intersections, hidden lines, vector drawing), `Renderer` (path tracer with two intersection back ends, filter, progressive refinement), `Interaction` (gestures, undo), `Journal` (saved plates), and the app: studio, lab, plates, menu commands.
  - Accepted: `PerspectiveTests.vanishingPointsMatchProjectedEdges` compares drawn vanishing points with the meeting point of projected parallel edges (5 lenses, 2 picture planes, 40 random views each, error under 1e-6).
  - Already in place for M2: lamps, sun, soft shadows, bounce light, gloss, exposure and white balance, each tested against closed-form answers.

- **M2 Light and shadow lab** (2026-12-28). Lamps and a sun with clear-sky daylight (`Sky`), a light panel with a dome pad, materials, and a study panel: form lines, 2 to 5 values, edge kinds, light rays with their plan on the ground, and names for the five zones of light. `LightField` works out light per pixel on the CPU for drawing and analysis. Shadow edges are plotted exactly from geometry. `Hatcher` builds tone along the form, and `MediaRenderer` draws pencil, ballpoint and charcoal in Metal with paper grain and pressure.
  - Accepted: `LightingTests` (shadow direction from 6 angles, penumbra size against the closed form, inverse square, colour bleeding) and `ToneTests` (the sun's shadow of a ball is the exact ellipse, the terminator lies where light grazes, ink rises with darkness).
  - The CPU light field and the path tracer agree within 2.5 of 100 lightness steps, also when the picture is shifted.

- **M3 Fundamentals** (2026-12-28). A course as data in `Exercises`: 4 topics, 41 concepts, 123 drills at three levels and 4 combined exercises. `Generator` makes a scene from a drill and a seed and rejects candidates that break the drill's teaching goal. `StageBuilder` turns any scene into ordered construction steps; M4, M6 and M8 use the same one. The app has a studio by topic with a suggested next drill, concept pages with a live scene, drills with a step scrubber, playback, check overlay and timed sets, a daily mix, own drills, a movable viewfinder, versions side by side, and credits.
  - Accepted: every stage of every concept's drill was rendered at all three levels and looked at (well over 5 per topic), and faults were fixed. `CourseTests` checks all drills with 6 seeds each against their limits; `ProgressTests` follows the suggestions through the whole course in order.
  - Looked at on iPhone, iPad (portrait) and Mac.

- **M4 Figure, hand and head** (2026-12-28). `Tools/anny/export.py` turns Anny 0.6.2 into `body.vbody` (13,718 vertices, 104 bones, blendshapes). `Figure` blends, places joints and skins it, and holds joint limits, the posing solver, self-collision, balance, body measures, presets, the annotation (`anatomy.json`) and the construction forms, which refit to every body. `StageEngine/FigureStages` draws gesture, masses, limbs, connection, contour, anatomy and two light steps, plus a head-unit chart. The course has 3 new topics, 24 concepts, 72 drills. The lab has a figure panel (poses, body, local proportions, finger and head joints), pose handles, a balance overlay, and a tap names any part, also on drill sheets.
  - Accepted: `BodyModelTests` compares 14 shape and pose combinations with meshes from Anny (under 1 mm). 11 body poses, 5 hands and 4 heads were rendered at every step and looked at; 3 poses were repeated on 4 body types. `PosingTests`, `BodyTests`, `FigureStageTests` and `LabFigureTests` guard it.
  - Looked at on iPhone, iPad (portrait) and Mac. Dragging was tested through `LabInteraction`, not by hand.
  - Measured on an M1 Max: a drag step 5 ms, skinning 1.4 ms, a body slider step about 22 ms, the first figure scene after launch about 0.1 s.

- **M5 Journal** (2026-12-28). `Journal` finds the page in a photo (Vision's document and rectangle detectors and an own one, judged by whether the paper is lighter than its surroundings, then every edge is snapped to the real paper edge), straightens it to its true proportions, evens out the lamp light and stores page, photo, corners, exercise snapshot, date, note and, only when asked, the place. The app has a capture sheet (camera, Photos, files, drop, Import from iPhone on the Mac) with a corner editor and loupe, a journal by time, exercise and place, a page beside its exercise, crop again, draw again, and time-lapse videos to share. A drill or timed set can go straight to the camera.
  - Accepted: `JournalTests` (11): corners within 0.25% of the picture at four camera angles, proportions of A4 within 1.2% from five, paper even within 5% and a mid tone in its place after evening the light, places, video length, size and content, storage.
  - Looked at on iPhone, iPad and Mac with made-up photos (`-sampleJournal YES`, in memory only).

- **M6 AR overlay** (2026-12-28). "On my paper" lays any step of a drill or plate over real paper: strength, size, move, turn, ink colour, earlier steps, lock, step by step. The page is found by its edges, by four marks (a ring and three dots, drawn by hand or printed from the app), or by four corners set by hand. New module `Analysis`: `PagePose` (sheet from four corners), `PageTracker` (joins sightings, ignores glitches, follows a moved page), `Marks`, and the page finder that was in `Journal`.
  - Accepted: `AnalysisTests` (16): the sheet is found within 0.01 mm from exact corners, within 1 mm after 30 looks that are each 1.5 pixels off; marks within 4 pixels from four sides; the right paper size with the table 3% off. In the simulator, with a made-up photo in place of the camera, the outline lies on the page's corners on iPhone and iPad.
  - **Not tested with a real camera:** ARKit does not run in the simulator. Room tracking, the table's height, hiding under the hand, screen rotation, and dragging the corners need a device.

- **M7 Drawing feedback** (2026-12-28). `Critic.review` lays the exercise over the page (whole, then part by part), finds every straight edge, and measures convergence, angles, width against height, sizes and places of parts, direction of limbs, and light against shadow. One strength, at most two things to fix, shown as lines on the drawing; all measurements can be opened. When the outline does not match the exercise it says so and judges nothing. It opens after a photo is kept and from every journal entry.
  - Accepted: `AnalysisTests` (27) draw exercises with known mistakes and get them back: width within 4%, size within 5%, place within 1% of the height, a leg turned by 12° within 3°, weak convergence, tones in the wrong place; 16 careful drawings get nothing to fix; 5 wrong drawings and an empty page are not judged.
  - Not tested on real pencil drawings. The limits (`allowed`, `match`) come from made-up ones and may need tuning.

- **M8 Drapery and export** (2026-12-28). A cloth falls on the GPU (`Renderer/ClothSolver`, `Cloth.metal`: position-based, 14 small steps per frame, coloured threads for stretch, shear and bending, friction, cloth against cloth, and bodies as a `DistanceField`), comes to rest and is frozen as `FormShape.cloth`. From then on it is a form like any other, so drawing, light, overlay, journal and export need nothing special. `Draping` holds the ways to hang it: over a form, from one point, between two points, skirt, cape, lap. The lab has a Drape panel. New topic Drapery: 6 concepts, 18 drills and a new step, Folds, which traces crests and hollows and marks what holds the cloth. New module `Export`: a PDF guide (subject, a page per step, a page to compare) and a USDZ (forms, materials, lights and the same camera).
  - Accepted: `ClothSolverTests` (rests on a box, a skirt stays outside the body, stretch under 3%, same seed gives the same folds, can be stopped), `ClothTests` (closed solid, folds of a known wave are found), `ExportTests` (RealityKit loads the file and every form is in its place; the camera in the file sees what the drawing shows; a page for every step). All 18 drills were rendered at every step and looked at with several seeds, and so were the PDF pages.
  - Looked at on iPhone, iPad (portrait) and Mac. Measured on an M1 Max with a free GPU: 0.6 to 4 s for a cloth.
  - Not seen: the save panel on the Mac. The file behind it was made and checked. The share sheet opens for both kinds of file (iPad simulator, M9).

- **M9 Polish** (2026-12-28).
  - Accessibility: Apple's accessibility audit ran on the main screens in the iPhone simulator. Secondary text is darker (`Theme.quiet`, at least 4.8:1 where it was measured on screenshots); the audit still reports some text on glass that measures 5.5:1 or more. Cards, panels and slider rows adapt to the accessibility text sizes; panels scroll when they run out of room. Dark mode with increased contrast was looked at. Reduce Motion is respected in the journal, feedback and overlay too.
  - Speed: a slow refining frame goes to the GPU in bands of about 8 ms, frames no longer queue behind each other, and the picture rests while a cloth falls. `BandTests` proves that the picture stays the same, pixel by pixel. Before the bands, the live view held up the cloth and the rest of the screen on a large iPad.
  - Error states: a journal that cannot be opened no longer stops the app (`-brokenJournal YES`), and a refused camera is explained with a way to Settings.
  - App icon (`Tools/icon.py` writes `AppIcon.icon`), the full Apache licence in the credits, and `Tools/check.sh` now also makes the Release build for real devices, which had an error of its own.
  - Tried with simulated touches: orbit, pinch, drape, export to the share sheet, and photo to feedback. iPad landscape was looked at on six screens.
  - Measured on an M1 Max (`vellum-render bench`): one moving frame at 2560 x 1600 takes the GPU 9 to 12 ms (60 fps allows 16.7), one still sample 43 to 57 ms, a camera move costs no scene work, a new scene 5 to 21 ms. The app uses about 62 MB in the studio (simulator, Release).

- **Review 1** (2026-12-28), in six slices, see `docs/PLAN.md`:
  - R1 Marks: four hatching styles, broad nib and red and white chalk instead of charcoal, construction lines of a plate that fit what is on it, clear switches.
  - R2 Exercise screen: one view with rendered, hatched and construction; forms can be set back; zoom with a lock and true paper sizes; key moments inside a step that the slider snaps to and playback pauses at; a choice of what comes next, and the history of the exercise.
  - R3 Feedback: a "what you drew" line is only shown where a pencil line was found, parallel edges are judged as parallel, one finding at a time over a large drawing with the list behind a switch.
  - R4 Mac camera: "Import from iPhone" had no receiver in the app and therefore stayed empty; `PhoneReceiver` is one now. Also a live camera, with an iPhone as Continuity Camera.
  - R5 Pages: exercises to fill a sheet with (`PageTask`: 12 of them in 4 new lessons, on strokes, ellipses, hatching and boxes). `PageReader` finds every block, line, ellipse or box without knowing the example. Tap one and the rest steps back, with its own guide lines.
  - R6 Lab: any point of a figure can be locked in space; a cloth of its own colour for every form, and a skirt under a cape; hips, breasts and definition as body controls.
  - Accepted: all suites (170 tests) and the three builds pass. `PageReaderTests` reads all 12 example pages at 3 seeds through a made-up photo, and finds faults that were put in on purpose. `PosingTests`: a locked hand moves 2 mm while the elbow goes 13 cm; without the lock the hand moves 24 cm. `BodyModelTests` compares 16 bodies with Anny.
  - Looked at on Mac, iPhone and iPad (portrait).

- **App Store preview for the Mac** (2026-12-28). `docs/app-store/vellum-preview-mac.mp4`: 29.4 s, 1920 x 1080, 30 pictures a second, H.264 High 4.0 at 11.5 Mbps, stereo AAC of 256 kbps, 43 MB. Seven scenes from the app, acted out by `Debug/Demo.swift` (debug builds only). The music is made by `Tools/app-preview/pieces.swift`, so there are no rights to clear.
  - The lab scenes are acted out four times slower than they play, and moving pictures get the quality of still ones (`-demoPace`). In the app a moving scene is coarser until it stops.
  - The page in the feedback scene is an example page, not a real drawing. Not uploaded to App Store Connect yet.

## How to look at things
- App Store preview: `Tools/check.sh mac`, make a copy with its own bundle identifier (see "Mac screenshots"), then `Tools/app-preview/shoot.sh <copy.app> <folder> [scenes]` and `Tools/app-preview/edit.sh <folder> docs/app-store/vellum-preview-mac.mp4`. The terminal needs permission to record the screen, and the window has to stay in front for about two minutes.
- Pages: `-open drill:light.hatching.2`, `-sampleJournal YES -open entry -entryShows Feedback -samplePage perspective.boxes.1 -item 5`. Lab: `-open lab:figure -panel figure -lock YES`, `-open lab:solids -panel drape -drapeAll YES`, `-open concept:perspective.horizon -explorerFull YES`. `vellum-render body-look <folder> <yaw> <name> <sex=1,build=0.3,tone=1,...>` renders any body. `-checkImport YES` prints who receives pictures from an iPhone.
- Exercise screen: `-open drill:x -look rendered | hatched | construction -zoom fit | paper.a4 -after YES`; feedback: `-feedbackIsList YES -feedbackGoesCloser NO`.
- Cloth: `-open lab:figure -panel drape -drape skirt | cape`, `-open lab:solids -panel drape -drape cover`; Mac: `-open drill:drapery.cover.1 -export pdf | usdz`. `vellum-render drape <folder> <style> [size] [fabric] [seed] [pose]`, `vellum-render export <folder> <seed> <drills>`.
- `vellum-render bake-drapes <Sources/Exercises/Resources/Drapes> [ids]` settles the cloths of the course again. Needed after a change to the solver, the recipes or the body.
- Feedback: `-sampleJournal YES -open entry -entryShows Feedback -flaw 1.2`.
- Overlay: `-open drill:form.box.2 -overlayPhoto page | marks -finder marks | hand`, `-panelOpen YES`, `-thenHand YES`.
- Journal: `-sampleJournal YES -open journal:x -order exercises | places`, `-film YES -play YES`, `-open entry -entryShows Both`; capture: `-open drill:form.box.2 -capture corners | page`.
- Figures: `-open lab:figure | lab:hand | lab:head -panel figure -body YES`, `-open drill:figure.anatomy.1 -mode steps -stage 3.99 -tapX 0.37 -tapY 0.35`. `vellum-render figure-stages <folder> <bodies|hands|heads> <body> <yaw> <pose>` renders all steps.
- `Tools/kit.sh run vellum-render drill <folder> <seed> form.box.2 light.shadows.1` renders every step of a drill.
- Course launch arguments: `-open topic:form | concept:form.box | drill:form.box.2 | mix | compare:solids`, `-seed 4 -mode <subject|steps> -stage 1.99 -play YES -set YES -finish YES`, and `-open lab:solids -panel frame -keep YES`.
- Mac screenshots: copy the app from the check build, give the copy another bundle identifier (`PlistBuddy`), sign it ad hoc again with the same entitlements, and run that. It gets its own container and does not touch your data.
- Launch arguments for screenshots (debug builds): `-open lab:solids -panel study -select 2 -show zones,rays,edges,contours -look lines -medium chalks -values 3 -day YES -plain YES -freeze YES`.
- `Tools/check.sh` builds both platforms and runs all suites (about 10 s when warm).
- `Tools/kit.sh run vellum-render lines|shade <folder>` renders without the app.
- `Tools/shoot.sh <simulator id> out.png -open lab:solids -panel forms` for screenshots; `Tools/preview.sh <Xcode window id> Lab/LabView.swift out.png` for the Mac.

## Next
On a Mac that is not managed by a company: "Import from iPhone" and the live iPhone camera. With real pencil: the pages of practice, whose limits come from made-up photos.

On a real iPhone and iPad: the overlay (tracking, lock, hiding under the hand, rotation), the journal camera, the location prompt, frame rate and heat, pose handles with a finger, draping time, launch time. Then tune the feedback limits (`allowed`, `match`) with real pencil drawings.

## Known issues
- The tip of a cone comes a little through a cloth, because the threads are wider apart than the tip is sharp.
- Large paper sizes on screen rely on the size that the display reports. The bank card in the zoom menu shows whether it is right.
- In the first session the Xcode MCP tools were not registered with Claude Code although the server was healthy. `Tools/xcode-mcp.py` talks to the same server (`xcrun mcpbridge`).
- `swift build` cannot find the Metal compiler unless `TOOLCHAINS` names the Metal toolchain. `Tools/check.sh` uses `xcodebuild`, which does not have this problem.

- The camera, location prompt, and Import from iPhone have not been tried on real devices. Page finding was tested with made-up photos only.
- Frame rate and touch gestures have not been tried on a real iPhone or iPad yet, only in the simulator, in unit tests and on an M1 Max. Launch takes 2.5 s in the simulator, most of it in the simulator's loader; the time on a device is unknown.

- Mac: Xcode's preview host stopped launching the app on this Mac (launch timeout), probably because of an earlier ad hoc signed copy that shared its container, or a system prompt that waits on screen. Do not launch the `Tools/check.sh` build by hand; use a copy with its own bundle identifier (see above).
- The cast shadow line on a round form stops just short of the terminator.

- Figures: the thigh and lower leg cylinders meet in a small step at the knee, and a short stray tick can stay at the cut edge of a bust.
- The pose handles have not been tried with a finger on a device yet.
- Tiny stray lines can remain near the corner of a seam in `form.joined` drawings.

- Cloth: the hem of a cloth over a round form can lie in small, sharp tucks on the ground. A cape or skirt does not know about the arms that rest on it, so a hand pressed against the hip can dip into the cloth.
- Draping takes longer while other apps use the GPU, and has not been timed on an iPhone.

## Decisions
- 2026-12-28: a locked point is kept as a choice, and its place is taken when a drag begins. So locks survive a new pose, another body and moving the figure.
- 2026-12-28: a tap on a point of a figure locks it. Parts are named by a tap beside the points, or with the Move and Turn tools.
- 2026-12-28: no body-fat percentage. The body data has weight and muscle but no fat, and an estimate from waist and neck gave 3% for an average man. "Definition" goes from soft to toned instead: the muscle and fat shapes of the limbs and trunk, plus the relief of the strong, lean body without its bulk.
- 2026-12-28: the body does not use a neural network in the app. It is a weighted sum of stored shapes, so a control can be added in `Tools/anny/export.py`.
- 2026-12-28: a new cloth falls over the cloths that are there. Only a skirt goes under the cape of the same figure, which then falls again.
- 2026-12-28: a page of practice has no score. The best ones are marked first, then what could be better.
- 2026-12-28: the tool bar of the lab keeps its size at large text sizes, like a system tab bar; a long press shows the name large.
- 2026-12-28: the course uses cloths that were settled beforehand (500 KB), so that an exercise looks the same on every device and nobody waits. The lab settles its own.
- 2026-12-28: a cloth does not follow when its form or figure changes. The panel says that it no longer fits and offers to drape it again.
- 2026-12-28: the scene is exported as USDZ, written by our own code, and not as `.reality`: Quick Look, Reality Composer Pro and Blender open it too. Model I/O cannot write USDZ and drops lights.
- 2026-12-28: the model on the device may only reword the advice, and each answer is checked (no new numbers, sides or praise). In a test it turned "close by 3°" into "draw the edges 3° to the right", so the measured sentence is always shown as it is.
- 2026-12-28: no score anywhere. Errors are compared with what a careful hand can do, which is looser for short edges.
- 2026-12-28: feedback is computed when it is opened (well under a second) and not stored, so better measuring also helps old drawings.
- 2026-12-28: the overlay uses `ARView` and not `RealityView`, because it needs camera frames, ray casts and people occlusion in one place. Exactly one `OverlayStage` per screen: made in a view's `init` it exists several times and draws nothing.
- 2026-12-28: when the table is known, the sheet is measured and snapped to a paper size within 9%; before that, A4 is assumed.
- 2026-12-28: the place of a drawing is off until the learner switches it on. The journal and its photos stay on the device; the map and the first name of a place come from Apple Maps, which then sees the coordinates of that place.
- 2026-12-28: the Mac app may now open network connections (for that map) and write files that the user picks (for exports).
- 2026-12-28: evening the light fits one smooth surface to the bare paper instead of a local threshold, so large shaded areas keep their value.
- 2026-12-28: the original photo is kept beside the page, so that it can be cropped again.
- 2026-12-28: bodies are skinned on the CPU for drawing and tracing, because the drawing needs the vertices there. `BodySkinner` does the same in Metal for the cloth in M8; a test compares the two.
- 2026-12-28: a figure uses a coarse mesh while it moves and the smooth one when it is still.
- 2026-12-28: children appear only as `Mannequin`, a jointed doll with head-unit proportions. The detailed body starts at a young adult.
- 2026-12-28: head units are measured from the crown, and left out where the head is foreshortened, because a short head is no unit.
- 2026-12-28: the daily mix takes two topics from the fundamentals and two from figure, portrait and hands, as far as these are open.
- 2026-12-28: `SceneCore` depends on `Figure`, because a figure is a form in a scene. Shared math and meshes moved to a `Geometry` module.
- 2026-12-28: a drill's level is done when it did not feel hard. The learner judges, the app does not score.
- 2026-12-28: nothing in the course is locked. Cards only say which concept helps first.
- 2026-12-28: drawings always lie on light paper, also in dark mode, because inverted values would teach light wrongly.
- 2026-12-28: mug, bottle and bowl are made in code; jug, vase, chair, clock and books come from `assets/props`. The desk lamp and camera models have too many small parts for clean line drawings.
- 2026-12-28: value steps are natural breaks of the picture's own lightness (`ValueGroups`), not even steps, which merged backdrop and shadow.
- 2026-12-28: the picture slides out from under an open panel by moving the crop (`FrameSpec.offset`), which leaves perspective alone. Frozen plates are trimmed to paper proportions, 3:4 to 1.6:1.
- 2026-12-28: widths and spacings of marks follow the narrow side of the sheet (`FrameSpec.markScale`).
- 2026-12-28: daylight and lamps are separate modes, because true sunlight makes any lamp invisible.
- 2026-12-28: gloss counts as matte after a matte bounce (no caustics); focused light only showed as specks.
- 2026-12-28: exposure follows the light falling on the camera target, with 72% adaptation to the main light's colour, so shadows show their hue shift without a colour cast over everything.
- 2026-12-28: the project signs with the team that Xcode set when the project was created.
- 2026-12-28: visionOS removed from the target; the brief covers iPhone, iPad and Mac.
- 2026-12-28: added a `StageEngine` module to the ones in the brief, because fundamentals, figure, export and feedback all share it.
