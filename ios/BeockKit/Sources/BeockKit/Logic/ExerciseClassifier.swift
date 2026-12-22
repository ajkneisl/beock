import Foundation

/// Guesses an exercise's equipment and muscle from its name, to prefill a new exercise.
public enum ExerciseClassifier {
    public struct Classification: Sendable, Equatable {
        public var equipment: Equipment
        public var muscle: Muscle
    }

    /// Best guess from the exercise name; editable in the app.
    public static func classify(_ name: String) -> Classification {
        let n = name.lowercased()
        let has = { (words: [String]) in words.contains { n.contains($0) } }

        let muscle: Muscle =
            if has(["calf"]) { .calves }
            else if has(["leg press", "squat", "lunge", "leg extension"]) { .quads }
            else if has(["romanian", "rdl", "deadlift", "leg curl", "hamstring"]) { .hamstrings }
            else if has(["hip thrust", "glute"]) { .glutes }
            else if has(["crunch", "plank", "ab "]) { .core }
            else if has(["reverse fly", "rear delt", "face pull"]) { .rearDelts }
            else if has(["curl"]) { .biceps }
            else if has(["tricep", "pushdown", "skull", "dip"]) { .triceps }
            else if has(["shoulder press", "lateral raise", "overhead press", "military"]) { .shoulders }
            else if has(["pulldown", "row", "pull-up", "pullup", "chin"]) { .back }
            else if has(["chest", "fly", "bench", "press", "push-up"]) { .chest }
            else { .chest }

        let equipment: Equipment =
            if has(["calf press", "leg press"]) { .plateLoaded }
            else if has(["cable", "pulldown", "pushdown", "face pull"]) { .cable }
            else if n.hasPrefix("db ") || has([" db ", "dumbbell"]) { .dumbbell }
            else if has(["barbell", "bb "]) { .barbell }
            else if has(["machine"]) { .machine }
            else if has(["split squat", "push-up", "pull-up", "dip"]) { .bodyweight }
            else { .other }

        return Classification(equipment: equipment, muscle: muscle)
    }
}
