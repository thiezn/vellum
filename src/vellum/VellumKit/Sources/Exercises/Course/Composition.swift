import Geometry
import SceneCore
import StageEngine

extension Course {
    private static let still: [PropKind] = [.jug, .mug, .bowl, .bottle, .clock, .books, .vase]
    private static func table(_ l: inout Limits, _ n: ClosedRange<Int>) { l.forms = n; l.overlap = 0.05...0.5; l.framesShadows = true; l.materials = [.plaster, .terracotta, .slate, .ochre]; l.fill = 0.72; l.lightHeight = 40...58 }

    static let composition = topic("composition", "Composition", "rectangle.dashed", "Arranging shapes on the sheet so that they say what you mean.", [
        concept("framing", "Framing", "The edge of the picture is its first shape. Where you put it decides what the drawing is about: closer brings an object near, more room tells where it is. Move the frame before you move the pencil.",
                look: ["The four margins around the group", "Shapes that touch or nearly touch the edge", "What happens when you cut something off on purpose"],
                mistakes: ["Starting to draw and running out of paper", "Everything small and in the middle", "Objects that just kiss the edge"], explore: [],
                drill("One object, one sheet", .objects(still), [.framing, .contour], 4, 8, goal: "Choose the margins on purpose", task: "Draw the frame, then a box for the object. Try it once centred and once with room on one side.") { table(&$0, 1...1); $0.overlap = 0...0; $0.aspects = [4.0 / 3, 1, 0.75]; $0.fill = 0.6 },
                drill("A group in the frame", .objects(still), [.framing, .placement, .contour], 3, 14, goal: "Treat several objects as one shape", task: "Draw the envelope of the whole group first. Judge its margins before you divide it.") { table(&$0, 3...3); $0.aspects = [4.0 / 3, 1, 0.75] },
                drill("Tight crop", .objects(still), [.framing, .contour, .masses], 2, 20, goal: "Cut objects off with intent", task: "The group is larger than the sheet leaves room for. Keep what matters whole, and cut the rest clearly, not by a sliver.") { table(&$0, 3...4); $0.fill = 0.94; $0.aspects = [1, 0.75, 1.5]; $0.framesShadows = false }),

        concept("focus", "Focal point", "The eye goes to the strongest contrast: of value, of edge, of size, of direction. Decide where you want it and spend your contrast there. Everywhere else, hold back.",
                look: ["The place where the lightest light meets the darkest dark", "Lines that lead towards or away from the subject", "Details that compete with each other"],
                mistakes: ["The same finish everywhere", "Darkest dark in a corner that does not matter", "Two places of equal strength"], needs: ["framing", "light.values"], explore: [.values],
                drill("One odd one", .solids([.sphere, .box, .box]), [.placement, .contour, .focus], 4, 10, goal: "Difference attracts", task: "One form differs from the others. Draw it with the strongest line and the others quieter.") { $0.forms = 3...3; $0.overlap = 0...0.25; $0.materials = [.plaster, .slate, .slate]; $0.framesShadows = true; $0.fill = 0.72 },
                drill("Light picks the subject", .objects(still), [.placement, .contour, .focus, .masses], 2, 18, goal: "Contrast of value as a pointer", task: "Find the circle of strongest contrast. Is that your subject? If not, simplify the values there.") { table(&$0, 2...3) },
                drill("Lead the eye", .objects(still), [.framing, .contour, .focus, .masses, .fullValue], 1, 30, goal: "Finish one place, suggest the rest", task: "Work out the focal area fully. Let lines and tone fade towards the edges of the sheet.") { table(&$0, 3...4) }),

        concept("balance", "Balance", "A picture has weight. Large, dark and sharp things weigh more, and anything far from the middle has a longer lever. Balance does not need symmetry: a small dark shape near the edge can hold a large pale one near the middle.",
                look: ["The centre of all that is dark or large", "What answers the heaviest shape", "Empty space, which counts too"],
                mistakes: ["Everything heavy on one side with nothing to answer it", "Perfect symmetry by default", "Adding an object where moving one would do"], needs: ["framing"], explore: [.values],
                drill("Two weights", .solids([.box, .sphere, .cylinder]), [.framing, .contour, .balance], 4, 10, goal: "Large against small", task: "Draw the two forms as flat dark shapes. Move the frame until the picture sits still.") { $0.forms = 2...2; $0.materials = [.slate, .plaster]; $0.framesShadows = true; $0.fill = 0.7 },
                drill("Three objects", .objects(still), [.framing, .contour, .balance], 3, 15, goal: "Uneven groups that hold together", task: "Two objects together, one apart. Find the distance at which the single one balances the pair.") { table(&$0, 3...3) },
                drill("Shift the weight", .objects(still), [.framing, .contour, .masses, .balance, .thumbnails], 1, 25, goal: "Change balance with value alone", task: "Keep every outline where it is. Make one object darker, or the ground, and see how the weight moves.") { table(&$0, 3...4) }),

        concept("depth", "Overlap and depth", "Overlap is the strongest sign of depth: what covers is in front. Size, height on the sheet and contrast support it. Avoid tangents, where two outlines just touch: they glue near and far together.",
                look: ["Clear overlaps, neither a sliver nor almost all", "Outlines that run into each other by accident", "Feet of objects: the higher on the sheet, the further away"],
                mistakes: ["Objects in a row like a line-up", "Tangents", "A far object with stronger contrast than a near one"], needs: ["framing", "form.objects"], explore: [.hidden],
                drill("Front and back", .solids([.box, .sphere, .cylinder, .cone]), [.placement, .forms, .depthOrder], 4, 10, goal: "One clear overlap", task: "Draw both forms through. Then press on the front one and lighten the one behind.") { $0.forms = 2...2; $0.overlap = 0.15...0.45 },
                drill("Three layers", .objects(still), [.placement, .forms, .depthOrder], 3, 15, goal: "Front, middle and back", task: "Give each layer its own line weight. Check every place where outlines cross.") { table(&$0, 3...3); $0.overlap = 0.12...0.5 },
                drill("Deep table", .objects(still), [.framing, .depthOrder, .contour, .masses, .fullValue], 1, 28, goal: "Depth from overlap, size and value together", task: "Strongest contrast in front, quieter further back. Leave air between the layers.") { table(&$0, 4...5); $0.overlap = 0.15...0.55; $0.focal = 32...45 }),

        concept("negative", "Negative space", "The shapes between and around objects are as real on the sheet as the objects themselves. You have no fixed idea of how they should look, so you draw them as they are. They are the best check on proportion.",
                look: ["The gap inside a handle, between legs, under a seat", "The outer shape between group and frame", "Angles of the gaps, not of the objects"],
                mistakes: ["Drawing the object and filling in the rest", "Gaps that come out too wide", "Ignoring the empty part of the sheet"], needs: ["framing"], explore: [],
                drill("Inside the handle", .objects([.mug, .jug]), [.placement, .negativeSpace, .contour], 4, 8, goal: "See a gap as a shape", task: "Draw only what is not object. Start with the gap inside the handle."),
                drill("The chair", .objects([.chair]), [.placement, .negativeSpace, .contour], 3, 15, goal: "Complex gaps instead of a complex object", task: "Forget the chair. Draw the holes between legs, rungs and back one by one, and it appears.") { $0.turn = 20...60; $0.eye = 14...24 },
                drill("Between objects", .objects([.jug, .bottle, .mug, .clock, .vase]), [.framing, .negativeSpace, .contour], 2, 20, goal: "Gaps that connect a group", task: "Look at the shape of the space between two objects. Make it interesting, not a plain strip.") { table(&$0, 3...4); $0.overlap = 0...0.35; $0.framesShadows = false }),

        concept("grouping", "Value grouping", "A strong picture is built from three or four large value shapes. Let shadows run together, let a dark object merge with a dark background. What is one shape when you squint should be one shape on paper.",
                look: ["Shadows that join across objects", "One value that clearly covers most of the sheet", "Small lights and darks as accents"],
                mistakes: ["Each object shaded by itself", "Equal parts of light, middle and dark", "Outlines between areas of the same value"], needs: ["focus", "light.shadows"], explore: [.values],
                drill("Two values", .solids([.box, .cylinder, .sphere]), [.placement, .contour, .shadowShapes, .masses], 3, 12, goal: "Light and shadow as two shapes", task: "Fill everything in shadow with one tone, without lines between forms.") { $0.forms = 3...3; $0.overlap = 0.05...0.4; $0.framesShadows = true; $0.fill = 0.74; $0.lightSide = 80...115 },
                drill("Three values", .objects(still), [.placement, .contour, .masses], 3, 16, goal: "Give each area one of three values", task: "Decide which value gets the most room. Then keep every area in its group.") { table(&$0, 3...3) },
                drill("Full picture from three", .objects(still), [.framing, .contour, .masses, .fullValue], 1, 30, goal: "Detail that stays inside its group", task: "Add halftones and accents, but squint often: the three large shapes must still be there.") { table(&$0, 4...4) }),

        concept("thumbnails", "Thumbnails", "Decide small. A thumbnail the size of a stamp takes a minute and shows whether a design works, before you spend an hour on it. Make several, and change one thing at a time.",
                look: ["Three values, no detail", "Differences between versions that you can name", "The one that still reads from across the room"],
                mistakes: ["One thumbnail, then the real drawing", "Thumbnails with detail", "Four versions that are all the same"], needs: ["grouping"], explore: [.values],
                drill("Four of one", .objects(still), [.thumbnails], 4, 8, goal: "Compare distance, eye level and room", task: "Draw four frames and fill them in three values. Name what changed in each.") { table(&$0, 2...2); $0.overlap = 0...0.4 },
                drill("Upright or wide", .objects(still), [.formats, .framing, .contour], 3, 15, goal: "Let the subject choose the format", task: "Try the same group on an upright, a square and a wide sheet.") { table(&$0, 3...3); $0.aspects = [1.5] },
                drill("From thumbnail to drawing", .objects(still), [.thumbnails, .placement, .contour, .fullValue], 1, 35, goal: "Carry a small design over to a large sheet", task: "Choose the best thumbnail. Copy its large shapes first and keep it beside you while you work.") { table(&$0, 3...4) }),

        concept("guides", "Guides, not laws", "Thirds, diagonals and centre lines help you notice where things sit. They describe many good pictures and just as many dull ones. Use them to ask questions: what if it stood a little further to the left?",
                look: ["Whether the subject sits on, near or far from a line", "The level of the table edge or horizon", "How a diagonal carries the eye"],
                mistakes: ["Placing the subject on a third and calling it done", "Being afraid of the middle", "Changing a picture that works because a guide disagrees"], needs: ["balance"], explore: [],
                drill("Notice the thirds", .solids([.tower, .sphere, .cone]), [.framing, .guides, .contour], 4, 8, goal: "Use guides to describe a picture", task: "Lay the thirds over your sketch. Say where each form sits, then move one and compare.") { $0.forms = 2...2; $0.framesShadows = true; $0.fill = 0.72 },
                drill("On the diagonal", .objects(still), [.framing, .guides, .contour, .masses], 3, 15, goal: "Direction through a picture", task: "See whether light, shadows and objects follow a diagonal together. Strengthen or break it.") { table(&$0, 3...3); $0.lightSide = 70...110 },
                drill("Break the guide", .objects(still), [.thumbnails, .guides, .contour], 2, 22, goal: "Judge by eye, not by rule", task: "Make one version that follows the guides and one that ignores them. Keep the better one.") { table(&$0, 3...4); $0.aspects = [4.0 / 3, 1] }),
    ])

    /// Exercises that use several topics at once.
    public static let combined: [Drill] = {
        var all = [
            drill("Lit still life in two-point perspective", .objects([.books, .jug, .mug, .clock]), [.placement, .perspective, .forms, .contour, .shadowShapes, .fullValue], 1, 45, goal: "Perspective, form and light in one drawing", task: "Set the horizon and the envelopes, build the forms, then place the shadows as shapes before any shading.") { table(&$0, 3...3); $0.plane = .vertical; $0.focal = 35...50; $0.eye = 14...24 },
            drill("Solids at the window", .solids([.box, .cylinder, .cone, .sphere, .wedge]), [.placement, .perspective, .forms, .contour, .shadowPlot, .fullValue], 1, 45, goal: "Plot sun shadows in a two-point scene", task: "Construct everything first. Then plot the shadows of the tallest corners and join them.") { shade(&$0); $0.forms = 3...3; $0.overlap = 0...0.3; $0.plane = .vertical; $0.focal = 32...45; $0.eye = 14...24; $0.hours = 9...16 },
            drill("Composed table", .objects(still), [.thumbnails, .framing, .forms, .contour, .masses, .fullValue], 1, 60, goal: "From thumbnail to finished drawing", task: "Choose a design first, then build it. Let the focal point have the strongest contrast.") { table(&$0, 4...4) },
            drill("Room with a lamp", .room, [.perspective, .contour, .shadowShapes, .masses, .fullValue], 1, 60, goal: "An interior held together by value", task: "Construct the room, then join the shadows into two or three large shapes.") { $0.plane = .vertical; $0.focal = 22...27; $0.lampSize = 0.03...0.08; $0.kelvin = 2600...3000 },
        ]
        for i in all.indices { all[i].id = "combined.mixed.\(i + 1)"; all[i].level = 3 }
        return all
    }()
}
