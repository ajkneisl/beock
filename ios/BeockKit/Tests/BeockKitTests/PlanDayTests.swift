import Foundation
import Testing
@testable import BeockKit

@MainActor
struct PlanDayTests {
    private func syncedDay() -> PlanDay {
        let day = PlanDay(name: "Push", order: 1)
        day.needsSync = false
        return day
    }

    @Test func renameTrimsAndQueuesSync() {
        let day = syncedDay()
        #expect(day.rename(to: "  Upper Body \n"))
        #expect(day.name == "Upper Body")
        #expect(day.needsSync)
    }

    @Test(arguments: ["", "   ", "Push", " Push "])
    func blankOrSameNameChangesNothing(_ name: String) {
        let day = syncedDay()
        #expect(!day.rename(to: name))
        #expect(day.name == "Push")
        #expect(!day.needsSync)
    }
}
