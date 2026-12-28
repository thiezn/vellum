import Geometry
import SceneCore
import StageEngine

private func cloth(_ l: inout Limits, _ turn: ClosedRange<Double> = 0...40, tall: Bool = true) {
    l.focal = 60...85
    l.eye = 4...16
    l.turn = turn
    l.aspects = [tall ? 0.75 : 1.25]
    l.fill = 0.82
    l.lightSide = 50...85
    l.lampSize = 0.03...0.06
    l.kelvin = 3000...4400
    l.materials = [.paper, .ochre, .sage]
}

extension Course {
    static let drapery = topic("drapery", "Drapery", "tshirt", "Cloth that hangs, swings and covers. Folds are not random: they start where the cloth is held.", [
        concept("hang", "Hanging from one point", "Cloth that is held at one point falls in pipes. Each pipe is a long cone: narrow where it is held, wide at the hem. Find the point, draw the pipes from it, and only then look at the hem, which shows how every pipe is curved.",
                look: ["The point where all folds begin", "Pipes that widen as they fall", "The hem as a row of open curves, like cylinders seen from below or above"],
                mistakes: ["Folds as loose parallel lines", "Starting with the hem", "All pipes equally wide"], needs: ["form.cylinder"], explore: [],
                drill("Pipes from a hook", .drapery(["point.linen", "point.wool"]), [.placement, .folds, .contour], 5, 12, goal: "Every fold traced back to its point", task: "Mark the hook. Draw three or four long lines from it for the largest pipes, then the outline.") { cloth(&$0) },
                drill("The hem", .drapery(["point.linen", "point.silk"]), [.placement, .folds, .contour, .shadowShapes], 4, 16, goal: "A hem that explains the pipes", task: "Follow the hem slowly. It goes behind a pipe, comes out and turns. Show which part lies in front.") { cloth(&$0, 0...90) },
                drill("Pipes in the light", .drapery(["point.wool", "point.silk", "point.linen"]), [.folds, .contour, .shadowShapes, .fullValue], 3, 24, goal: "Each pipe shaded as a cylinder", task: "Give every pipe a light side, a core shadow and a cast shadow on its neighbour. Keep the hollows darkest.") { cloth(&$0, 0...180) }),

        concept("swing", "Between two points", "With two points and slack between them, cloth swings in U-shaped folds. Every fold pulls towards both points, and where the two directions meet in the middle, the fold breaks or softens. The further down, the wider and looser the U.",
                look: ["Two points that both pull", "U-shapes that get wider and flatter lower down", "The turn at the bottom, off the middle more often than not"],
                mistakes: ["Perfect half circles", "Folds that do not reach a point", "The same U repeated"], needs: ["hang"], explore: [],
                drill("The swing", .drapery(["two.linen", "two.wool"]), [.placement, .folds, .contour], 5, 12, goal: "Folds that hang between two points", task: "Mark both points. Draw the top edge as one swing, then the folds below it, each a little wider.") { cloth(&$0, 0...25, tall: false) },
                drill("Seen from the side", .drapery(["two.linen", "two.silk"]), [.placement, .folds, .contour, .shadowShapes], 4, 16, goal: "The same swing, foreshortened", task: "One point is nearer now. The folds on that side open, the others close.") { cloth(&$0, 35...60, tall: false) },
                drill("Hollows and crests", .drapery(["two.wool", "two.linen", "two.silk"]), [.folds, .contour, .masses, .fullValue], 3, 24, goal: "Values that turn with each fold", task: "Three values first. Every fold has a top that catches light, a soft turn and a dark hollow below it.") { cloth(&$0, 0...45, tall: false) }),

        concept("cover", "Cloth over a form", "Cloth shows what lies under it. Where it rests, it takes the shape of the form and has no folds. Where the form ends, it falls, and folds begin at corners and edges. So draw the form first, as if the cloth were glass, and hang the folds on it.",
                look: ["Resting places, smooth and tight", "Corners as points that hold the cloth", "Cloth that breaks and spreads on the ground"],
                mistakes: ["Folds across a resting place", "The form below forgotten", "A hem that floats above the ground"], needs: ["hang", "form.box"], explore: [],
                drill("Over a box", .drapery(["over.box"]), [.placement, .folds, .contour], 5, 14, goal: "Folds that start at the corners", task: "Draw the box lightly first. A fold falls from each corner; between the corners the cloth hangs nearly flat.") { cloth(&$0, 15...75, tall: false) },
                drill("Over round forms", .drapery(["over.ball", "over.drum", "over.cone"]), [.placement, .folds, .contour, .shadowShapes], 4, 18, goal: "Where cloth leaves a round form", task: "Find the line where the cloth stops touching. Folds begin there and are shallow at first.") { cloth(&$0, 0...180, tall: false) },
                drill("What is under it", .drapery(["over.box", "over.drum", "over.ball", "over.cone"]), [.folds, .contour, .masses, .fullValue], 3, 25, goal: "The hidden form readable through the cloth", task: "Shade the hidden form as one simple solid. Then add only the folds that help to explain it.") { cloth(&$0, 0...180, tall: false) }),

        concept("worn", "Cloth on the body", "On a body the points that hold the cloth are parts of the body: shoulders, waist, hips, knees. Draw the figure first. Cloth lies tight on the side it hangs from and falls free on the other, and when the body moves, folds point from one pressure point to the next.",
                look: ["The waist or the shoulders as the line that holds", "A knee or hip that pushes the cloth out", "The hem as an ellipse around the legs"],
                mistakes: ["Clothes drawn without a body", "A straight hem", "Folds that hide the pose"], needs: ["cover", "figure.gesture"], explore: [],
                drill("Skirt and cape", .drapery(["skirt.standing", "cape.standing"]), [.gesture, .bigMasses, .folds, .contour], 4, 18, goal: "Cloth that hangs from a line around the body", task: "Draw the waist or the neck as an ellipse. Folds start on it and widen to the hem, which is an ellipse too.") { cloth(&$0, 0...50) },
                drill("Cloth in motion", .drapery(["skirt.walking", "skirt.lunge", "cape.walking"]), [.gesture, .bigMasses, .folds, .contour], 4, 22, goal: "Legs that show through the cloth", task: "Find the leg that pushes against the cloth. Folds run from there to the other leg or to the waist.") { cloth(&$0, 10...80) },
                drill("Over the lap", .drapery(["lap.seated", "lap.wool"]), [.gesture, .bigMasses, .folds, .contour, .shadowShapes], 3, 26, goal: "Knees as the points that hold", task: "The knees are two corners. Cloth sags between them and drops from their edges.") { cloth(&$0, 20...65) }),

        concept("fabric", "Thin and heavy cloth", "The same fold looks different in silk and in wool. Thin cloth makes many small, sharp folds. Heavy cloth makes few, wide, round ones. Decide what the cloth is before you draw: the number of folds and the softness of the edges say it, not the pattern.",
                look: ["How many folds fit in the same width", "Sharp or round turns", "How far the cloth stands off the form"],
                mistakes: ["Every cloth drawn like a bed sheet", "Sharp creases in wool", "Too many folds of the same size"], needs: ["hang"], explore: [],
                drill("Heavy cloth", .drapery(["two.wool", "point.wool"]), [.placement, .folds, .contour], 4, 12, goal: "A few large folds", task: "Allow yourself five folds. Draw them wide and round, and leave everything else out.") { cloth(&$0) },
                drill("Thin cloth", .drapery(["two.silk", "point.silk"]), [.placement, .folds, .contour, .shadowShapes], 4, 16, goal: "Many folds, still in order", task: "Group the small folds into three or four families. Draw a family as one mass, then divide it.") { cloth(&$0, 0...60) },
                drill("Tell them apart", .drapery(["over.drum", "over.cone", "two.wool", "two.silk"]), [.folds, .contour, .shadowShapes, .fullValue], 3, 24, goal: "Weight that you can feel", task: "Say first whether the cloth is thin or heavy. Match your edges: hard for thin, soft for heavy.") { cloth(&$0, 0...50, tall: false) }),

        concept("light", "Light on folds", "A fold is a cylinder that changes its mind. It has a light side, a halftone, a core shadow, and light that bounces into it from the next fold. The deep hollow between two folds gets almost no light. Group all shadows first, or the drawing falls into stripes.",
                look: ["One light for all folds", "Cast shadows of folds on their neighbours", "The darkest accents deep in the hollows"],
                mistakes: ["Every fold with the same stripe", "Outlines instead of values", "Black everywhere"], needs: ["hang", "light.shadows"], explore: [],
                drill("Shadow shapes", .drapery(["two.linen", "over.box"]), [.folds, .contour, .shadowShapes], 4, 14, goal: "All shadows as one connected shape", task: "Squint. Outline the shadow as one shape that runs through the folds, and fill it with one even tone.") { cloth(&$0, 0...40, tall: false) },
                drill("Three values", .drapery(["point.linen", "over.ball", "two.wool"]), [.contour, .shadowShapes, .masses], 4, 18, goal: "Folds with paper, one tone and a dark", task: "Light, middle, dark: no more. The dark goes only into the hollows.") { cloth(&$0, 0...90, tall: false) },
                drill("The whole cloth", .drapery(["skirt.standing", "cape.standing", "lap.seated"]), [.folds, .contour, .shadowShapes, .fullValue], 2, 35, goal: "Large light first, folds second", task: "Shade the figure and the cloth as one large form. Then let the folds change that value a little, never more.") { cloth(&$0, 10...60) }),
    ])
}
