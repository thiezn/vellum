import Geometry
import SceneCore
import StageEngine

private func hand(_ l: inout Limits, _ turn: ClosedRange<Double> = 0...60) {
    l.focal = 65...95
    l.eye = 0...14
    l.turn = turn
    l.tilt = 0...18
    l.aspects = [0.75]
    l.fill = 0.8
    l.lightSide = 40...80
    l.lampSize = 0.04...0.08
    l.kelvin = 3000...4200
}

private let everyone = ["woman", "man", "runner", "heavy", "elder", "curvy"]
private func holding(_ poses: [String], _ bodies: [String] = everyone, _ row: Cast.Row = .bodies) -> Setup { .figures(Cast(part: .hand, poses: poses, bodies: bodies, row: row)) }

extension Course {
    static let hands = topic("hands", "Hands", "hand.raised", "Palm, thumb and fingers as simple blocks that can take any gesture.", [
        concept("block", "Palm, thumb, mitten", "A hand is a flat wedge with two things attached: the thumb on its side and the fingers at its end. Draw the four fingers as one block first, like a mitten. The palm is about as long as the middle finger, and the whole hand is as long as the face from chin to hairline.",
                look: ["The palm as a wedge, thicker at the wrist", "The thumb set at an angle to the palm, not in its plane", "The fingers as one mass before you separate them"],
                mistakes: ["Five separate sausages on a circle", "The thumb in the same plane as the fingers", "Hands drawn too small"], needs: ["form.box"], explore: [.crossContours],
                drill("Relaxed hand", holding(["relaxed"]), [.gesture, .bigMasses, .contour], 8, 10, goal: "Palm and finger mass in the right proportion", task: "One line through the forearm and the middle finger. Then the wedge of the palm and the block of the fingers.") { hand(&$0, 0...50) },
                drill("Open hand", holding(["open", "relaxed"]), [.gesture, .bigMasses, .contour], 6, 14, goal: "The thumb on its own axis", task: "Draw the ball of the thumb as a separate egg on the palm. Its nail faces another way than the other nails.") { hand(&$0, 0...80) },
                drill("From any side", holding(["relaxed", "open", "grip"]), [.gesture, .bigMasses, .limbs, .contour], 5, 18, goal: "The wedge seen from the edge and from behind", task: "Decide first which side of the wedge you see: palm, back or edge.") { hand(&$0, 60...175) }),

        concept("arcs", "Arcs", "Knuckles never lie on a straight line. They form an arc, the finger joints form a second and a third, and the fingertips a fourth, all rising to the middle finger. The palm is hollow and bends with them. These arcs make a hand look alive.",
                look: ["An arc through the knuckles, steeper on the side of the little finger", "The arcs opening like a fan", "The hollow of the palm"],
                mistakes: ["Knuckles on a ruler line", "All fingers ending at the same height", "A flat palm"], needs: ["block", "form.lines"], explore: [],
                drill("Fan of an open hand", holding(["open"]), [.gesture, .bigMasses, .contour], 6, 10, goal: "Arcs through knuckles and tips", task: "Draw the arcs before the fingers. Each finger then only has to run from one arc to the next.") { hand(&$0, 0...35) },
                drill("Arcs that curl", holding(["relaxed", "pinch"]), [.gesture, .bigMasses, .limbs, .contour], 5, 15, goal: "Arcs in space", task: "The fingers curl more towards the little finger. Let the arcs tilt and turn with them.") { hand(&$0, 10...70) },
                drill("Arcs around a grip", holding(["grip", "fist"]), [.gesture, .bigMasses, .limbs, .contour], 5, 18, goal: "Arcs wrapped around a cylinder", task: "Imagine the bar that the hand holds. The rows of joints run around it.") { hand(&$0, 20...110) }),

        concept("fingers", "Fingers as cylinders", "Each finger is three short cylinders that get smaller, with a soft pad on one side and a firm, straight back on the other. The last two joints bend together. Draw slices at the joints and you will know which way every part points.",
                look: ["Straight on the back, round on the palm side", "Slices that open as a finger points at you", "The first part about as long as the other two together"],
                mistakes: ["Fingers that bend like rubber tubes", "Joints without any widening", "Three parts of equal length"], needs: ["block", "form.cylinder"], explore: [.crossContours],
                drill("Slices on each finger", holding(["open", "relaxed"]), [.bigMasses, .limbs, .contour], 4, 14, goal: "Three tapered cylinders per finger", task: "Draw the cylinders through, then a slice at each joint. Only then soften the outline.") { hand(&$0, 0...50) },
                drill("Bent fingers", holding(["pinch", "grip"]), [.bigMasses, .limbs, .connection, .contour], 4, 18, goal: "Corners at the joints, no rubber", task: "Find the corner on the back of each bent joint and the fold on its inside.") { hand(&$0, 20...80) },
                drill("Fingers towards you", holding(["point", "relaxed"]), [.gesture, .bigMasses, .limbs, .contour], 4, 22, goal: "Foreshortened cylinders", task: "Start at the nearest fingertip. Stack each part behind the one before it.") { hand(&$0, 0...30); $0.eye = 45...70 }),

        concept("closed", "The closed hand", "A fist is a box. The knuckles make its top edge, the first finger parts its front, and the thumb locks across. It has clear planes, which makes it easier to light than an open hand and a good way to learn how the parts fold.",
                look: ["The box: top, front and side", "The thumb across the first two fingers", "Knuckles that step down to the little finger"],
                mistakes: ["A round ball with lines on it", "The thumb hidden inside", "All four fingers equally wide"], needs: ["fingers"], explore: [.edges],
                drill("The fist as a box", holding(["fist"]), [.gesture, .bigMasses, .contour], 6, 12, goal: "Three planes and a thumb", task: "Draw the box first and turn it in space. Divide its front into four and lay the thumb across.") { hand(&$0, 0...60) },
                drill("Around the fist", holding(["fist", "grip"]), [.bigMasses, .limbs, .connection, .contour], 4, 18, goal: "Recognise the box from the side and the back", task: "From behind you see the knuckles and the back of the hand; from the side the spiral of the little finger.") { hand(&$0, 60...170) },
                drill("Fist and light", holding(["fist"]), [.bigMasses, .limbs, .contour, .shadowShapes], 3, 22, goal: "Planes in light and shadow", task: "Give the top, the front and the side each their own value, then add the shadows between the fingers.") { hand(&$0, 15...75); $0.lightSide = 55...95 }),

        concept("action", "Hands at work", "A hand that does something is easier to draw than one that does nothing: the action tells you where the forces go. Look for the place where thumb and fingers meet, draw that first and build the hand behind it.",
                look: ["The point where thumb and fingertips meet", "The wrist, bent against the action", "Fingers that work and fingers that only follow"],
                mistakes: ["Drawing the object after the hand", "All fingers with the same tension", "A straight wrist in every action"], needs: ["arcs", "fingers"], explore: [],
                drill("Pointing", holding(["point"]), [.gesture, .bigMasses, .limbs, .contour], 5, 12, goal: "One line of force through the arm and finger", task: "Draw the long line from the forearm to the fingertip. The closed fingers are one block beside it.") { hand(&$0, 20...90) },
                drill("Holding a pencil", holding(["pinch"]), [.gesture, .bigMasses, .limbs, .contour], 4, 18, goal: "Three fingers that meet in a point", task: "Mark the meeting point first. Bring thumb, index and middle finger to it, then add the two that support.") { hand(&$0, 20...80) },
                drill("Gripping", holding(["grip", "pinch", "point"]), [.gesture, .bigMasses, .limbs, .connection, .contour], 4, 22, goal: "Tension you can see in the outline", task: "Angular outlines for the fingers that press, softer ones for the rest.") { hand(&$0, 10...120) }),

        concept("anatomy", "Bones, tendons and pads", "The back of the hand is bone and tendon: firm, flat, with knuckles as corners. The palm is flesh: three pads around a hollow. Lines on the back are straight, lines on the palm are round. Use both and the two sides will never be confused.",
                look: ["Tendons that fan out from the wrist to the knuckles", "The large pad of the thumb and the long pad opposite it", "The wrist bone on the side of the little finger"],
                mistakes: ["Tendons on a relaxed, soft hand", "Creases drawn as dark as outlines", "The palm drawn as a flat square"], needs: ["fingers"], explore: [],
                drill("Back of the hand", holding(["relaxed", "open"], ["man", "runner", "elder", "woman"]), [.bigMasses, .limbs, .contour, .anatomy], 3, 16, goal: "Knuckles as landmarks", task: "Feel your own knuckles and tendons first. Mark only those that this pose stretches.") { hand(&$0, 130...180) },
                drill("The palm", holding(["open", "relaxed"]), [.bigMasses, .limbs, .connection, .contour, .anatomy], 3, 18, goal: "Three pads around a hollow", task: "Draw the pads as eggs that press against each other. Put the creases where they meet.") { hand(&$0, 0...30) },
                drill("Inside the action", holding(["grip", "pinch", "point"], ["man", "runner", "elder", "woman"]), [.bigMasses, .limbs, .connection, .contour, .anatomy], 3, 24, goal: "Firm outside, soft inside", task: "Give the stretched side straight, firm lines and the pressed side short, round ones.") { hand(&$0, 20...160) }),

        concept("light", "Light on the hand", "A hand has many small forms and only one light. Join the shadows between the fingers with the shadow of the palm. Light the block first; a finger is only a detail of it.",
                look: ["One shadow shape across several fingers", "Cast shadows that bend over the finger they fall on", "Lost edges between fingers in shadow"],
                mistakes: ["Dark outlines around every finger", "Each finger lit as if it were alone", "Nails brighter than the light side"], needs: ["arcs", "fingers", "light.shadows"], explore: [.zones],
                drill("Block in light", holding(["relaxed", "fist"]), [.bigMasses, .contour, .shadowShapes], 4, 16, goal: "Two values for the whole hand", task: "Squint until the fingers join. Fill all of the shadow with one tone and lose the lines inside it.") { hand(&$0, 10...60); $0.lightSide = 55...90 },
                drill("Fingers over fingers", holding(["grip", "pinch"]), [.bigMasses, .limbs, .contour, .shadowShapes, .fullValue], 2, 26, goal: "Cast shadows that describe the form below", task: "Follow each cast shadow around the finger it falls on. It is a free slice.") { hand(&$0, 15...80) },
                drill("The finished hand", holding(["open", "point", "pinch", "relaxed"]), StageKind.figure, 1, 40, goal: "From gesture to full value", task: "Work on the whole hand in every step. No finger may be finished before the others are placed.") { hand(&$0, 15...80) }),
    ])
}
