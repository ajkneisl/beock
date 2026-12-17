import Foundation
import Testing
@testable import BeockKit

struct WeightStepsTests {
    @Test func machineStartingAbove0() {
        let steps = WeightSteps(start: 25, step: 15)
        #expect(steps.values(through: 70) == [25, 40, 55, 70])
        #expect(steps.moved(25, by: 1) == 40)
        #expect(steps.moved(25, by: -1) == 25)   // never below the start
        #expect(steps.moved(0, by: 1) == 40)     // an unset weight snaps to the start first
        #expect(steps.snap(47) == 40)
        #expect(steps.snap(50) == 55)
    }

    @Test func plainPlatesStartAt0() {
        let steps = WeightSteps(start: 0, step: 5)
        #expect(steps.moved(135, by: 2) == 145)
        #expect(steps.moved(5, by: -3) == 0)
    }

    @Test func olderExerciseRowsDecodeWithoutStartingWeight() throws {
        let json = #"{"id":"E1","name":"Press","equipment":"machine","increment":15,"perSide":false,"muscle":"chest","category":"push","updatedAt":1}"#
        let dto = try JSONDecoder().decode(ExerciseDTO.self, from: Data(json.utf8))
        #expect(dto.baseWeight == nil)
    }
}
