import Geometry
import SceneCore
import StageEngine

private func head(_ l: inout Limits, _ turn: ClosedRange<Double>) {
    l.focal = 70...105
    l.eye = -2...8
    l.turn = turn
    l.aspects = [0.75]
    l.fill = 0.82
    l.lightSide = 35...75
    l.lampSize = 0.04...0.08
    l.kelvin = 2900...4000
}

private let everyone = ["woman", "man", "athlete", "runner", "heavy", "elder", "short", "curvy"]
private func heads(_ poses: [String], _ bodies: [String] = everyone, _ row: Cast.Row = .bodies) -> Setup { .figures(Cast(part: .head, poses: poses, bodies: bodies, row: row)) }

extension Course {
    static let portrait = topic("portrait", "Portrait", "person.crop.square", "The head as a solid form: ball and jaw, the lines of the face, tilt, and light.", [
        concept("ball", "Ball and jaw", "The skull is a ball that is deeper than it is wide, with its sides pressed flat. The jaw hangs from it as a wedge. Seen from the front the head is an egg; seen from the side it is almost as deep as it is high. Get this block right and the features have a place to go.",
                look: ["The depth from forehead to the back of the skull", "The flat side plane, with the ear on its back half", "The corner of the jaw, below the ear"],
                mistakes: ["No room behind the ear", "A round balloon with a face on it", "The jaw as wide as the skull"], needs: ["form.sphere", "form.cylinder"], explore: [.crossContours],
                drill("Head from the front", heads(["level"]), [.gesture, .bigMasses, .contour], 6, 10, goal: "Egg, ball and jaw on one centre line", task: "Swing a ball, cut off its sides, hang the jaw under it. Check the width against the height.") { head(&$0, 0...15) },
                drill("Three-quarter head", heads(["level"]), [.gesture, .bigMasses, .contour], 6, 14, goal: "Show the front and the side plane together", task: "Move the centre line towards the far side and let it curve over the form. The far half of the face becomes narrow.") { head(&$0, 28...55) },
                drill("Profile and beyond", heads(["level", "turned"]), [.gesture, .bigMasses, .contour], 4, 15, goal: "The full depth of the skull", task: "Compare depth and height: in profile they are almost equal. Put the ear just behind the middle.") { head(&$0, 75...125) }),

        concept("guides", "Eyes at the middle", "The eyes lie halfway down the head, not at a third. From the hairline, equal steps take you to the brow, the base of the nose and the chin. An eye's width fits between the eyes. These are averages: use them to notice how a real face differs.",
                look: ["As much head above the eyes as below them", "Brow and base of the nose level with the top and bottom of the ear", "The mouth about a third of the way from nose to chin"],
                mistakes: ["Eyes placed too high, so that the forehead disappears", "Features drawn before the guides are right", "Ears placed too low or too far forward"], needs: ["ball"], explore: [],
                drill("Steps down the face", heads(["level"]), [.bigMasses, .limbs, .contour], 5, 10, goal: "Place the features before drawing them", task: "Halve the head for the eyes. Then step off brow, nose and chin, and compare with the picture.") { head(&$0, 0...18) },
                drill("Guides on a turned head", heads(["level"]), [.gesture, .bigMasses, .limbs, .contour], 5, 15, goal: "Guides that wrap around the form", task: "Keep the steps, but bend every line around the head. Beyond the centre line all distances shorten.") { head(&$0, 25...55) },
                drill("Guides from the side", heads(["level", "turned"]), [.gesture, .bigMasses, .limbs, .contour], 4, 18, goal: "Link the ear to the brow and the nose", task: "Carry the brow line and the nose line round to the side plane. The ear hangs between them.") { head(&$0, 60...95) }),

        concept("tilt", "Looking up and down", "When a head tips forward its level lines bend down in the middle, like a smile, and more of the skull shows. When it tips back they bend up, the underside of the jaw appears and the forehead shortens. The ears go the other way from the face.",
                look: ["Whether the brow line bends up or down", "The ear above or below the line of the eyes", "How much of the skull or the underside of the jaw you see"],
                mistakes: ["Straight guides on a tilted head", "Features moved down without shortening the face", "Ears left where they are in a level head"], needs: ["guides"], explore: [.crossContours],
                drill("Reading and thinking", heads(["tipped"]), [.gesture, .bigMasses, .limbs, .contour], 5, 14, goal: "Lines that bend like a smile", task: "Draw brow, eye and nose lines as curves before any feature. The top of the head takes up more than half.") { head(&$0, 5...45) },
                drill("Looking up", heads(["raised"]), [.gesture, .bigMasses, .limbs, .contour], 5, 16, goal: "The underside of the jaw, nose and brow", task: "Give the underside of the jaw a clear shape. The distances between the features become shorter towards the forehead.") { head(&$0, 5...45) },
                drill("Any direction", heads(["tipped", "raised", "turned"]), [.gesture, .bigMasses, .limbs, .connection, .contour], 4, 22, goal: "Turn and tilt together", task: "First the centre line, then the brow line. Where they cross, the root of the nose begins.") { head(&$0, 25...80); $0.eye = -10...18 }),

        concept("neck", "Neck and shoulders", "The neck is a cylinder that leans forward: it starts high at the back of the skull and ends low at the pit of the neck. A strong muscle runs from behind each ear to the collarbone and shows as soon as the head turns.",
                look: ["The neck leaning forward, also in an upright pose", "The back of the neck higher than the front", "The V of the two neck muscles at the pit"],
                mistakes: ["A straight post in the middle of the shoulders", "The head set on top of the neck like a ball on a stick", "Shoulders that follow every turn of the head"], needs: ["ball"], explore: [],
                drill("Upright", heads(["level"]), [.gesture, .bigMasses, .connection, .contour], 5, 12, goal: "A leaning cylinder between two masses", task: "Draw the line of the shoulders first. Lean the neck forward from it and set the head on its end.") { head(&$0, 20...80) },
                drill("Over the shoulder", heads(["turned"]), [.gesture, .bigMasses, .connection, .contour, .anatomy], 4, 18, goal: "The muscle from ear to collarbone", task: "The shoulders stay behind when the head turns. Follow the long muscle from behind the ear to the pit of the neck.") { head(&$0, 10...60) },
                drill("From behind", heads(["turned", "level", "tipped"]), [.gesture, .bigMasses, .connection, .contour, .anatomy], 3, 20, goal: "Neck and shoulders without a face", task: "Let the shoulder muscle rise into the neck on both sides. The skull overhangs the neck at the back.") { head(&$0, 120...170) }),

        concept("features", "Features are forms", "An eye is a ball with two lids wrapped around it. A nose is a wedge with four planes. The mouth lies on the curve of the teeth. Draw the form first and the lines on it afterwards, and the features will sit in the face instead of on it.",
                look: ["The thickness of the lids", "The front, side and underplanes of the nose", "The line between the lips, usually darker than their edges"],
                mistakes: ["Eyes as flat almonds", "Outlined nostrils without a nose around them", "Every hair and lash before the form is right"], needs: ["guides", "tilt"], explore: [.edges],
                drill("Features from the front", heads(["level"], ["woman", "man", "runner", "elder"]), [.bigMasses, .limbs, .contour, .anatomy], 4, 18, goal: "Every feature on its guide", task: "Put a small block where each feature goes. Carve the feature out of the block.") { head(&$0, 0...20) },
                drill("Features in three-quarter view", heads(["level"], ["woman", "man", "runner", "elder"]), [.bigMasses, .limbs, .contour, .anatomy], 4, 22, goal: "The far side seen edge on", task: "The far eye is narrower and partly hidden by the nose. Draw the side plane of the nose first.") { head(&$0, 28...50) },
                drill("Features on a tilted head", heads(["tipped", "raised"], ["woman", "man", "runner", "elder"]), [.gesture, .bigMasses, .limbs, .contour, .anatomy], 3, 26, goal: "Features that follow the tilt", task: "From below you see the underside of the nose and the upper lids; from above, the top of the nose and the lower lids.") { head(&$0, 10...50) }),

        concept("light", "Light on the head", "Light from above and to one side explains a head best: eye sockets, the side of the nose, the underside of the lips and the jaw join into one shadow shape. Keep it one shape. A likeness depends more on that shape than on the eyes.",
                look: ["The shadow from the brow through the cheek to the jaw", "The small light triangle on the shadow side of the cheek", "Soft edges on the cheek, sharp ones under the nose"],
                mistakes: ["Eye whites left white in the shadow", "Each feature shaded on its own", "An even grey over the whole face"], needs: ["features", "light.shadows"], explore: [.zones],
                drill("One shadow shape", heads(["level"]), [.bigMasses, .contour, .shadowShapes], 4, 18, goal: "Join the shadows of the features", task: "Squint until the eyes disappear. Outline what is left of the dark and fill it with one tone.") { head(&$0, 10...45); $0.lightSide = 50...80 },
                drill("Light and halftone", heads(["level", "turned"]), [.bigMasses, .limbs, .contour, .shadowShapes, .fullValue], 2, 30, goal: "Turn the form without losing the shapes", task: "Add halftones only on the light side. Let the strokes follow the ball of the skull and the cylinder of the neck.") { head(&$0, 20...55) },
                drill("Light from an unusual side", heads(["tipped", "raised", "level"]), [.bigMasses, .contour, .shadowShapes, .fullValue], 2, 35, goal: "Trust shapes when the light is strange", task: "A light from behind or far to the side leaves a narrow strip of light. Draw its shape exactly.") { head(&$0, 10...60); $0.lightSide = 95...130; $0.lightHeight = 25...50 }),

        concept("people", "Different heads", "All heads have the same construction, and no two have the same measurements. Look at the ratio of skull to jaw, the width of the jaw, the length of the face and the weight of the neck. These large relations carry the likeness, long before the eyes do.",
                look: ["The width of the jaw against the width of the skull", "The length from nose to chin", "The width of the neck against the width of the face"],
                mistakes: ["The same egg for everyone", "Looking for the likeness in the eyes alone", "Age shown with wrinkles instead of with the larger forms"], needs: ["tilt"], explore: [],
                drill("Two people", heads(["level"]), [.bigMasses, .limbs, .contour], 3, 15, goal: "Name three differences between two heads", task: "Draw both at the same size. Say aloud what is wider, longer or lower before you draw it.") { head(&$0, 0...30); $0.forms = 2...2; $0.aspects = [1.25]; $0.fill = 0.9 },
                drill("Three people in the same light", heads(["level", "tipped"]), [.bigMasses, .limbs, .contour, .shadowShapes], 2, 24, goal: "Likeness from the big relations", task: "Push each difference a little too far. That is closer to a likeness than a careful average.") { head(&$0, 15...45); $0.forms = 3...3; $0.aspects = [1.6]; $0.fill = 0.92 },
                drill("One person, three views", heads(["level", "tipped", "raised", "turned"], everyone, .poses), [.gesture, .bigMasses, .limbs, .contour], 2, 28, goal: "Keep the likeness when the head turns", task: "Use the same ball and the same jaw three times. Only the direction may change.") { head(&$0, 10...50); $0.forms = 3...3; $0.aspects = [1.6]; $0.fill = 0.92 }),
    ])
}
