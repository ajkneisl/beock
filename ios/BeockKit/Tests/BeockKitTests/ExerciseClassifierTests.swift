import Testing
@testable import BeockKit

struct ExerciseClassifierTests {
    @Test func classifiesExercises() {
        #expect(ExerciseClassifier.classify("Cable reverse fly (rear delt)").muscle == .rearDelts)
        #expect(ExerciseClassifier.classify("Cable fly (mid height)").muscle == .chest)
        #expect(ExerciseClassifier.classify("Calf press (on leg press)").muscle == .calves)
        #expect(ExerciseClassifier.classify("Leg press").equipment == .plateLoaded)
        #expect(ExerciseClassifier.classify("Incline DB curl") == .init(equipment: .dumbbell, muscle: .biceps))
        #expect(ExerciseClassifier.classify("Lat pulldown (wide / overhand)") == .init(equipment: .cable, muscle: .back))
        #expect(ExerciseClassifier.classify("Overhead cable triceps ext.").muscle == .triceps)
        #expect(ExerciseClassifier.classify("Seated DB shoulder press") == .init(equipment: .dumbbell, muscle: .shoulders))
        #expect(ExerciseClassifier.classify("DB Romanian deadlift").muscle == .hamstrings)
    }
}
