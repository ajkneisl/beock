import Foundation

public enum Equipment: String, Codable, CaseIterable, Sendable, Identifiable {
    case machine, cable, dumbbell, barbell, plateLoaded, bodyweight, other

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .machine: "Machine (stack)"
        case .cable: "Cable"
        case .dumbbell: "Dumbbell"
        case .barbell: "Barbell"
        case .plateLoaded: "Plate-loaded"
        case .bodyweight: "Bodyweight"
        case .other: "Other"
        }
    }

    /// Reasonable starting increment in lb; every exercise can override it.
    public var defaultIncrement: Double {
        switch self {
        case .machine, .cable, .dumbbell, .barbell, .bodyweight, .other: 5
        case .plateLoaded: 10
        }
    }
}

public enum MovementCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case push, pull, legs, core

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public enum Muscle: String, Codable, CaseIterable, Sendable, Identifiable {
    case chest, back, shoulders, rearDelts, biceps, triceps, quads, hamstrings, glutes, calves, core

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .rearDelts: "Rear delts"
        default: rawValue.capitalized
        }
    }

    public var category: MovementCategory {
        switch self {
        case .chest, .shoulders, .triceps: .push
        case .back, .rearDelts, .biceps: .pull
        case .quads, .hamstrings, .glutes, .calves: .legs
        case .core: .core
        }
    }
}

/// Health metrics summarized per day and synced to the backend.
public enum HealthMetric: String, Codable, CaseIterable, Sendable, Identifiable {
    case bodyMass, restingHeartRate, heartRateVariability, steps, activeEnergy, vo2Max

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .bodyMass: "Weight"
        case .restingHeartRate: "Resting Heart Rate"
        case .heartRateVariability: "Heart Rate Variability"
        case .steps: "Steps"
        case .activeEnergy: "Active Energy"
        case .vo2Max: "Cardio Fitness"
        }
    }

    public var unit: String {
        switch self {
        case .bodyMass: "lb"
        case .restingHeartRate: "bpm"
        case .heartRateVariability: "ms"
        case .steps: "steps"
        case .activeEnergy: "kcal"
        case .vo2Max: "VO₂ max"
        }
    }

    public var symbol: String {
        switch self {
        case .bodyMass: "figure"
        case .restingHeartRate: "heart.fill"
        case .heartRateVariability: "waveform.path.ecg"
        case .steps: "flame.fill"
        case .activeEnergy: "bolt.heart.fill"
        case .vo2Max: "lungs.fill"
        }
    }

    /// Whether the daily value is a sum (steps) or a representative sample (weight).
    public var isCumulative: Bool {
        switch self {
        case .steps, .activeEnergy: true
        default: false
        }
    }
}
