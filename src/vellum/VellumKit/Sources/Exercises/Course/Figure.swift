import Geometry
import SceneCore
import StageEngine

/// Framing and light that suit one body: an upright sheet, a lens from far enough away, one lamp from the side.
private func body(_ l: inout Limits, _ turn: ClosedRange<Double> = 10...55) {
    l.focal = 55...85
    l.eye = 2...10
    l.turn = turn
    l.aspects = [0.75]
    l.fill = 0.84
    l.lightSide = 40...80
    l.lampSize = 0.04...0.08
    l.kelvin = 3000...4200
}

/// Several figures on a wide sheet.
private func row(_ l: inout Limits, _ n: Int, _ turn: ClosedRange<Double> = 0...45) {
    body(&l, turn)
    l.forms = n...n
    l.aspects = [n == 2 ? 1 : 4.0 / 3]
    l.fill = 0.9
    // From the front and high up, so that nobody stands in the shadow of the next one.
    l.lightSide = 18...38
    l.lightHeight = 42...58
}

private let everyone = ["woman", "man", "athlete", "runner", "heavy", "elder", "short", "curvy"]
private func cast(_ poses: [String], _ bodies: [String] = everyone, _ row: Cast.Row = .bodies) -> Setup { .figures(Cast(part: .body, poses: poses, bodies: bodies, row: row)) }

extension Course {
    static let figure = topic("figure", "Figure", "figure.stand", "Gesture, proportion and the simple masses that make any body, in any pose, buildable.", [
        concept("gesture", "Gesture", "A pose is one action before it is a body. One long line from the head through the trunk into a leg carries that action. Shoulders and hips tilt across it, usually against each other. Everything else hangs from these three lines.",
                look: ["One sweep, a C or a gentle S, without corners", "The tilt of the shoulders against the tilt of the hips", "Which leg carries the weight"],
                mistakes: ["Starting with the outline of the head and working down", "A straight, upright spine in every pose", "Shoulders and hips drawn level out of habit"], needs: ["form.lines"], explore: [],
                drill("Standing at ease", cast(["contrapposto", "standing"]), [.gesture, .bigMasses], 10, 10, goal: "Line of action and the two tilts in a minute", task: "One line for the action, two for the tilts, an oval for the head. Stop after a minute, even if it feels unfinished.") { body(&$0, 0...40) },
                drill("Moving figures", cast(["walking", "twist", "reaching", "lunge"]), [.gesture, .bigMasses], 10, 10, goal: "Lines that carry movement", task: "Exaggerate the main line a little. Limbs flow out of it; they are not attached to it afterwards.") { body(&$0, 10...60) },
                drill("Closed and seated poses", cast(["crouch", "floor", "seated"]), [.gesture, .bigMasses, .contour], 6, 12, goal: "Find the action when the body folds up", task: "Look for the curve of the back. Place the head, the knees and the hands against it before you draw any limb.") { body(&$0, 20...70) }),

        concept("units", "Head units", "The head is the ruler of the figure. A standing adult measures about seven and a half heads; drawing models are often eight. The middle of the body lies near the crotch, not at the waist, and the knees sit about two heads above the soles. Measure in the picture, because a body that leans or sits shortens.",
                look: ["The crotch near half the height", "Nipples about two heads down, the navel about three", "Fingertips halfway down the thigh"],
                mistakes: ["A head that is too large, with short legs under it", "The middle of the body at the waist", "Head units used on a foreshortened pose without measuring again"], needs: ["gesture"], explore: [],
                drill("Eight steps down", cast(["standing"]), [.proportions, .bigMasses, .contour], 4, 8, goal: "Halve the figure, then step off heads", task: "Mark crown and soles, then the middle. Only then divide each half into heads and place the masses.") { body(&$0, 0...30) },
                drill("Different builds, same ruler", cast(["standing"]), [.proportions, .bigMasses, .contour], 3, 15, goal: "Compare proportions with the person's own head", task: "Use each person's own head as the unit. Note where hips and knees fall for each of them.") { row(&$0, 3, 0...20) },
                drill("Measure what you see", cast(["seated", "crouch", "lunge"]), [.gesture, .bigMasses, .limbs, .contour], 3, 18, goal: "Head units in a pose that shortens", task: "Hold up your pencil and measure the head in the picture. Compare the thigh, the trunk and the shin with it before you draw them.") { body(&$0, 15...60) }),

        concept("masses", "Three big masses", "Head, ribcage and pelvis hardly change their own shape. The neck and the waist between them do all the bending. Draw the ribcage as an egg, the pelvis as a box and the head as a ball with a jaw, each with its own tilt and turn, and the pose is already there.",
                look: ["The centre line of the ribs against the centre line of the pelvis", "The space between ribs and pelvis: short on one side, long on the other", "Which mass turns towards you"],
                mistakes: ["One long sack from the shoulders to the hips", "Ribcage and pelvis facing the same way in a twisted pose", "The head drawn without its jaw, so that its direction is lost"], needs: ["gesture", "form.box", "form.sphere"], explore: [.crossContours],
                drill("Calm masses", cast(["standing", "contrapposto"]), [.gesture, .bigMasses, .contour], 6, 10, goal: "Egg, box and ball in the right place", task: "Set the three masses on the line of action. Tilt the ribs one way and the pelvis the other.") { body(&$0, 10...45) },
                drill("Against each other", cast(["twist", "reaching", "walking"]), [.gesture, .bigMasses, .contour], 6, 14, goal: "Masses that turn away from each other", task: "Draw the centre line on each mass first. In a twist these lines point in different directions.") { body(&$0, 10...60) },
                drill("Masses in depth", cast(["lying", "crouch", "floor"]), [.gesture, .bigMasses, .limbs, .contour], 4, 18, goal: "Masses that overlap and shorten", task: "Decide which mass is nearest. Draw it whole and let it cover the next one.") { body(&$0, 20...55); $0.aspects = [1]; $0.eye = 8...22 }),

        concept("limbs", "Limbs in space", "An arm or a leg is a row of tapered cylinders. Seen from the side they show their length, pointed at you they show their ends. The slices around them tell which: they open up as a limb comes towards you.",
                look: ["Slices that curve one way when a limb comes forward and the other way when it goes back", "Joints as the places where the direction changes", "The nearer end larger than the farther one"],
                mistakes: ["Limbs drawn as two parallel lines", "The same slices on every limb", "A foreshortened limb stretched to the length you know it has"], needs: ["masses", "form.cylinder"], explore: [.crossContours],
                drill("Limbs from the side", cast(["walking", "contrapposto"]), [.gesture, .bigMasses, .limbs, .contour], 5, 12, goal: "Cylinders that taper and bend at the joints", task: "Draw each limb through, as if it were glass. Put a slice near both ends.") { body(&$0, 30...75) },
                drill("Seated: thighs towards you", cast(["seated"]), [.gesture, .bigMasses, .limbs, .contour], 4, 15, goal: "Short thighs that still look long", task: "Draw the knee first, large and near. The thigh behind it is hardly longer than it is wide.") { body(&$0, 5...45) },
                drill("The pointing arm", cast(["pointing", "lunge"]), [.gesture, .bigMasses, .limbs, .contour], 4, 18, goal: "Strong foreshortening from overlaps and slices", task: "Begin with the nearest form and work backwards. Each form covers part of the next.") { body(&$0, 0...30); $0.focal = 45...60 }),

        concept("bodies", "One pose, many bodies", "Give the same pose to different people and most of the drawing stays: the action, the tilts, the order of the masses and the joints. What changes is the size of the masses, the softness between them and the distance from bone to outline. Seeing which is which is how you draw a person instead of a type.",
                look: ["The same line of action in each body", "How far the outline lies from the bones", "Widths of shoulders and hips against the height of the head"],
                mistakes: ["Scaling one body up or down to make another", "Adding weight only to the belly", "Changing the pose together with the body"], needs: ["limbs", "units"], explore: [],
                drill("Two people standing", cast(["standing", "contrapposto"]), [.gesture, .bigMasses, .limbs, .contour], 2, 14, goal: "Name three things that change and three that stay", task: "Draw both at once, step by step, never one figure to the end. Compare after every step.") { row(&$0, 2, 0...35) },
                drill("Three bodies in balance", cast(["contrapposto", "walking"]), [.gesture, .bigMasses, .limbs, .connection, .contour], 1, 22, goal: "Masses refitted to each body", task: "Keep the tilts equal. Change the size of egg and box, then let the limbs follow.") { row(&$0, 3, 10...45) },
                drill("Three bodies seated", cast(["seated"]), [.gesture, .bigMasses, .limbs, .contour], 1, 25, goal: "How soft forms spread and overlap", task: "Look at where thighs, belly and chair press together. The bones do not change place, the outline does.") { row(&$0, 3, 20...55) }),

        concept("poses", "One body, many poses", "A body keeps its measurements when it moves. The upper arm is as long as before, the head is still the same size. Drawing one person in several poses teaches you to trust these constants and to see the rest as foreshortening.",
                look: ["A head of the same size in every pose", "Upper leg and lower leg of equal length, seen or foreshortened", "How the space between ribs and pelvis opens and closes"],
                mistakes: ["Legs that shrink because the pose is difficult", "Another body type in every sketch", "Copying the outline instead of rebuilding the masses"], needs: ["limbs", "units"], explore: [],
                drill("Two poses of one person", cast(["standing", "contrapposto", "walking"], everyone, .poses), [.gesture, .bigMasses, .limbs, .contour], 2, 14, goal: "Constant lengths in two poses", task: "Measure the head once and use it for both. Check the lengths of thigh and shin against it.") { row(&$0, 2, 10...45) },
                drill("Three poses in a row", cast(["twist", "reaching", "lunge", "walking"], everyone, .poses), [.gesture, .bigMasses, .limbs, .contour], 1, 22, goal: "The same person in action", task: "Draw the three gestures first, then all the masses, then all the limbs.") { row(&$0, 3, 10...50) },
                drill("Standing, seated, folded", cast(["contrapposto", "crouch", "floor", "seated"], everyone, .poses), [.gesture, .bigMasses, .limbs, .connection, .contour], 1, 28, goal: "Recognise one body however it folds", task: "The masses do not change their size when the body closes. Only what covers what does.") { row(&$0, 3, 20...60) }),

        concept("ages", "Children and adults", "Children are not small adults. The head is already large at birth and grows little; the legs grow most. A child of one year measures about four heads, one of four years five, one of eight years six, an adult seven and a half. The middle of the body moves down from the navel to the crotch.",
                look: ["The head almost as wide as the shoulders in a small child", "The middle of the body going down with age", "Hands that reach the hips in a toddler and the middle of the thigh in an adult"],
                mistakes: ["An adult drawn smaller to make a child", "A child's face placed too high on its large skull", "Long legs under a young child"], needs: ["units"], explore: [],
                drill("Child and adult", .ages(["four", "eight", "adult"]), [.proportions, .contour], 3, 8, goal: "The same height divided differently", task: "Draw a ladder of heads for each, then fill it in. Compare where the middle falls.") { row(&$0, 2, 0...25) },
                drill("Growing up", .ages(["one", "four", "eight", "twelve", "adult"]), [.proportions, .contour, .shadowShapes], 2, 15, goal: "Four, five, six, seven and a half", task: "Put the ages in order. Notice how little the head changes while the legs become longer.") { row(&$0, 4, 0...30) },
                drill("The whole row", .ages(["one", "four", "eight", "twelve", "adult"]), [.proportions, .contour, .fullValue], 1, 22, goal: "Judge an age from proportions alone", task: "Draw all five on one ground line. Cover the ladders afterwards and check whether each age still reads.") { row(&$0, 5, 15...45); $0.aspects = [1.5]; $0.eye = 6...16 }),

        concept("connect", "From blocks to a body", "Separate masses are a plan, not a person. Join them: the neck grows out of the ribcage like a branch, the shoulder caps the arm, the buttock joins pelvis and thigh. Then draw the outline, which is a chain of overlaps and not one closed line.",
                look: ["Which form passes in front at each joint", "Outlines that start inside the body and run out to the edge", "Bulges that are never exactly opposite each other"],
                mistakes: ["Tracing around the blocks", "The same bulge on both sides of a leg, like a balustrade", "A closed outline without a single overlap"], needs: ["limbs"], explore: [.edges],
                drill("Joining the masses", cast(["standing", "contrapposto"]), [.gesture, .bigMasses, .limbs, .connection, .contour], 3, 18, goal: "Smooth passages between solid forms", task: "Keep the construction light. Bridge neck, shoulders and hips, then choose the outline from the outside of the forms.") { body(&$0, 15...50) },
                drill("Overlaps in action", cast(["walking", "twist", "reaching"]), [.gesture, .bigMasses, .limbs, .connection, .contour], 3, 22, goal: "Lines that show what lies in front", task: "At every joint, ask which form covers the other. Let that line run on and stop the other one.") { body(&$0, 20...60) },
                drill("A folded figure", cast(["floor", "crouch", "seated"]), [.gesture, .bigMasses, .limbs, .connection, .contour], 2, 28, goal: "Many overlaps in a small space", task: "Build from the nearest form to the farthest. Use thicker lines where forms press together.") { body(&$0, 25...65); $0.aspects = [0.75, 1] }),

        concept("anatomy", "What shows under the skin", "Bones that lie under the skin, such as the collarbones, the rim of the pelvis and the kneecap, are fixed points in every body. Muscles change with the action. Learn the landmarks first and add only the muscles that this pose shows.",
                look: ["Landmarks at the same place in lean and heavy people", "Muscles that bulge when they shorten", "The lower leg: high outside, low inside"],
                mistakes: ["All muscles equally sharp", "Anatomy added to a pose whose masses are wrong", "Muscle lines on a soft or relaxed body"], needs: ["connect"], explore: [],
                drill("Landmarks at rest", cast(["standing"], ["woman", "man", "athlete", "runner"]), [.bigMasses, .limbs, .contour, .anatomy], 3, 18, goal: "Find the bones you can touch", task: "Locate the pit of the neck, the collarbones, the rim of the pelvis and the kneecaps. Feel them on yourself.") { body(&$0, 0...35) },
                drill("Muscles at work", cast(["lunge", "reaching", "pointing"], ["man", "athlete", "runner", "short"]), [.bigMasses, .limbs, .contour, .anatomy], 2, 24, goal: "Only the muscles that this action needs", task: "Ask which muscle pulls. Give that one a clear line and leave the others soft.") { body(&$0, 15...55) },
                drill("From the back and side", cast(["twist", "contrapposto", "walking"], ["man", "athlete", "runner", "woman"]), [.bigMasses, .limbs, .contour, .anatomy], 2, 28, goal: "Shoulder blades and spine as guides", task: "Follow the spine from the neck to the pelvis. The shoulder blades slide along the ribs with the arms.") { body(&$0, 100...165) }),

        concept("light", "Light on the figure", "Treat the body as its simple masses under one lamp. First join all shadows into one flat shape. The edge of that shape describes the form: soft over the ribs, firm at the shin, sharp where one form casts a shadow on another. Halftones come last and stay lighter than you think.",
                look: ["One connected shadow shape, from the head to the feet", "Cast shadows that wrap around the form they fall on", "The core shadow, darkest just inside the edge"],
                mistakes: ["Shading each muscle on its own", "Halftones as dark as the shadow", "An outline around the light side as heavy as around the shadow side"], needs: ["connect", "light.shadows"], explore: [.zones],
                drill("Two values", cast(["contrapposto", "standing"]), [.bigMasses, .contour, .shadowShapes], 4, 16, goal: "One shadow shape for the whole body", task: "Squint. Outline the shadow as a map of an island and fill it with one even tone.") { body(&$0, 15...50); $0.lightSide = 60...95 },
                drill("Halftones that turn", cast(["twist", "seated", "reaching"]), [.bigMasses, .contour, .shadowShapes, .fullValue], 2, 28, goal: "Hatching that follows the form", task: "Let the strokes run around the limbs, like the slices you drew before. Press harder only at the core shadow.") { body(&$0, 15...55) },
                drill("The full figure", cast(["floor", "lunge", "crouch", "contrapposto"]), StageKind.figure, 1, 50, goal: "All steps in one drawing", task: "Take a third of your time for gesture and masses. If those are right, the light almost draws itself.") { body(&$0, 20...60) }),
    ])
}
