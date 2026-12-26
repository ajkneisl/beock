import BeockKit
import SwiftData
import SwiftUI

/// Starting values for a new slot (e.g. the replacement when swapping an exercise).
struct SlotTemplate: Identifiable {
    let id = UUID()
    var order: Int
    var sets: Int = 3
    var repMin: Int = 8
    var repMax: Int = 12
    var restSeconds: Int = 90
    var supersetGroup: String?
}

enum SlotEditorTarget: Identifiable {
    case edit(PlanSlot)
    case new(SlotTemplate)

    var id: String {
        switch self {
        case let .edit(slot): "edit-\(slot.id.uuidString)"
        case let .new(template): "new-\(template.id.uuidString)"
        }
    }
}

/// Edit a slot's targets and its exercise's settings, or create a new slot on a day.
struct SlotEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(PhoneWatchBridge.self) private var watch

    let day: PlanDay
    let slot: PlanSlot?
    let template: SlotTemplate?

    @State private var exercise: Exercise?
    @State private var creatingExercise = false
    @State private var newExerciseName = ""

    @State private var sets = 3
    @State private var repMin = 8
    @State private var repMax = 12
    @State private var restSeconds = 90
    @State private var notes = ""
    @State private var supersetGroup: String?
    @State private var hasTargetWeight = false
    @State private var targetWeight: Double = 0

    @State private var equipment: Equipment = .machine
    @State private var increment: Double = 5
    @State private var perSide = false
    @State private var muscle: Muscle = .chest
    @State private var baseWeight: Double = 0
    /// Rename for a chosen existing exercise (applies on every day that uses it).
    @State private var renamedName = ""
    @State private var loaded = false

    @Query private var allExercises: [Exercise]

    static let supersetGroups = ["A", "B", "C", "D"]

    init(day: PlanDay, slot: PlanSlot? = nil, template: SlotTemplate? = nil) {
        self.day = day
        self.slot = slot
        self.template = template
    }

    private var exerciseName: String? {
        creatingExercise ? newExerciseName.trimmingCharacters(in: .whitespacesAndNewlines) : exercise?.name
    }

    private var canSave: Bool {
        guard let name = exerciseName, !name.isEmpty else { return false }
        return repMin <= repMax && renameProblem == nil
    }

    /// "25, 40, 55..." for the footer.
    private var stepsPreview: String {
        WeightSteps(start: baseWeight, step: increment).values(through: baseWeight + increment * 2)
            .map(\.weightString).joined(separator: ", ") + "..."
    }

    private var trimmedRename: String { renamedName.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Why the new name can't be used, if it can't: empty, or another exercise already has it.
    private var renameProblem: String? {
        guard !creatingExercise, let exercise else { return nil }
        if trimmedRename.isEmpty { return "Enter a name." }
        let taken = allExercises.contains {
            $0.id != exercise.id && $0.name.caseInsensitiveCompare(trimmedRename) == .orderedSame
        }
        return taken ? "Another exercise is already called \(trimmedRename)." : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    exerciseSection
                    targetSection
                    weightSection
                    exerciseSettingsSection
                    notesSection
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .navigationTitle(slot == nil ? "Add Exercise" : "Edit Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave)
                }
            }
            .onAppear(perform: load)
            .onChange(of: exercise) { _, new in
                guard let new else { return }
                renamedName = new.name
                baseWeight = new.baseWeight
                equipment = new.equipment
                increment = new.increment
                perSide = new.perSide
                muscle = new.muscle
            }
            .onChange(of: newExerciseName) { _, name in
                guard creatingExercise else { return }
                let guess = ExerciseClassifier.classify(name)
                equipment = guess.equipment
                increment = guess.equipment.defaultIncrement
                muscle = guess.muscle
            }
            .onChange(of: repMin) { _, value in if repMax < value { repMax = value } }
            .onChange(of: repMax) { _, value in if repMin > value { repMin = value } }
        }
    }

    // MARK: Sections

    private var unit: String { perSide ? "lb/side" : "lb" }

    private var exerciseSection: some View {
        Section {
            if creatingExercise {
                TextField("Name", text: $newExerciseName)
                    .textInputAutocapitalization(.sentences)
                    .font(.headline)
                Button("Pick Existing") {
                    creatingExercise = false
                }
                .foregroundStyle(Theme.accent)
            } else {
                NavigationLink {
                    ExercisePickerView(selection: $exercise) { name in
                        newExerciseName = name
                        creatingExercise = true
                        exercise = nil
                    }
                } label: {
                    Text(exercise?.name ?? "Choose Exercise")
                        .font(.headline)
                        .foregroundStyle(exercise == nil ? .secondary : .primary)
                }
                Button("New Exercise") {
                    newExerciseName = ""
                    creatingExercise = true
                }
                .foregroundStyle(Theme.accent)
            }
        } footer: {
            if let slot, !slot.logs.isEmpty {
                Text("History stays with this slot.")
            }
        }
    }

    private var targetSection: some View {
        Section("Target") {
            Stepper(value: $sets, in: 1...10) {
                EditorValue(label: "Sets", value: "\(sets)")
            }
            Stepper(value: $repMin, in: 1...50) {
                EditorValue(label: "Min reps", value: "\(repMin)")
            }
            Stepper(value: $repMax, in: 1...50) {
                EditorValue(label: "Max reps", value: "\(repMax)")
            }
            Stepper(value: $restSeconds, in: 0...600, step: 15) {
                EditorValue(label: "Rest", value: restSeconds.clockString)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Superset").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker("Superset", selection: $supersetGroup) {
                    Text("None").tag(String?.none)
                    ForEach(Self.supersetGroups, id: \.self) { group in
                        Text(group).tag(Optional(group))
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.vertical, 4)
        }
    }

    private var weightSection: some View {
        Section("Weight") {
            Toggle("Target weight", isOn: $hasTargetWeight)
                .tint(Theme.accent)
            if hasTargetWeight {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    TextField("0", value: $targetWeight, format: .number)
                        .keyboardType(.decimalPad)
                        .font(.system(size: 34, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.accent)
                        .fixedSize()
                    Text(unit.uppercased())
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Spacer()
                    Stepper("Weight", value: Binding(
                        get: { targetWeight },
                        set: { targetWeight = WeightSteps(start: baseWeight, step: increment).snap($0) }
                    ), in: baseWeight...2000, step: max(increment, 0.5))
                        .labelsHidden()
                }
            }
        }
    }

    private var exerciseSettingsSection: some View {
        Section {
            if !creatingExercise, exercise != nil {
                LabeledContent("Name") {
                    TextField("Name", text: $renamedName)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.done)
                }
            }
            Stepper(value: $increment, in: 0...100, step: 2.5) {
                EditorValue(label: "Increment", value: increment.weightString, unit: "lb")
            }
            Stepper(value: $baseWeight, in: 0...500, step: 2.5) {
                EditorValue(label: "Starting weight", value: baseWeight.weightString, unit: "lb")
            }
            Picker("Equipment", selection: $equipment) {
                ForEach(Equipment.allCases) { Text($0.label).tag($0) }
            }
            Picker("Muscle", selection: $muscle) {
                ForEach(Muscle.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Per side", isOn: $perSide)
                .tint(Theme.accent)
        } header: {
            Text("Exercise")
        } footer: {
            if let renameProblem {
                Text(renameProblem).foregroundStyle(.red)
            } else if baseWeight > 0 {
                Text("Weights go \(stepsPreview). Shared by every day with this exercise.")
            } else {
                Text("Starting weight is the machine's lowest setting, if it isn't 0. Shared by every day with this exercise.")
            }
        }
    }

    private var notesSection: some View {
        Section {
            TextField("Notes", text: $notes, axis: .vertical)
                .lineLimit(1...4)
        }
    }

    // MARK: Load / save

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let slot {
            exercise = slot.exercise
            sets = slot.sets
            repMin = slot.repMin
            repMax = slot.repMax
            restSeconds = slot.restSeconds
            notes = slot.notes
            supersetGroup = slot.supersetGroup
            hasTargetWeight = slot.targetWeight != nil
            targetWeight = slot.targetWeight ?? slot.currentWeight ?? 0
            if let exercise = slot.exercise {
                renamedName = exercise.name
                baseWeight = exercise.baseWeight
                equipment = exercise.equipment
                increment = exercise.increment
                perSide = exercise.perSide
                muscle = exercise.muscle
            }
        } else if let template {
            sets = template.sets
            repMin = template.repMin
            repMax = template.repMax
            restSeconds = template.restSeconds
            supersetGroup = template.supersetGroup
        }
    }

    private func save() {
        guard let resolved = resolveExercise() else { return }

        // Renaming applies to the exercise itself, so every day that uses it shows the new name.
        let rename = !creatingExercise && !trimmedRename.isEmpty && trimmedRename != resolved.name
        if rename || resolved.equipment != equipment || resolved.increment != increment
            || resolved.perSide != perSide || resolved.muscle != muscle || resolved.baseWeight != baseWeight {
            if rename { resolved.name = trimmedRename }
            resolved.baseWeight = baseWeight
            resolved.equipment = equipment
            resolved.increment = increment
            resolved.perSide = perSide
            resolved.muscle = muscle
            resolved.touch()
        }

        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let target: PlanSlot
        if let slot {
            target = slot
            let changed = slot.exercise?.id != resolved.id || slot.sets != sets || slot.repMin != repMin
                || slot.repMax != repMax || slot.restSeconds != restSeconds || slot.notes != trimmedNotes
                || slot.supersetGroup != supersetGroup
            slot.exercise = resolved
            slot.sets = sets
            slot.repMin = repMin
            slot.repMax = repMax
            slot.restSeconds = restSeconds
            slot.notes = trimmedNotes
            slot.supersetGroup = supersetGroup
            if changed { slot.touch() }
        } else {
            target = PlanSlot(
                day: day, exercise: resolved, order: template?.order ?? (day.slots.map(\.order).max() ?? 0) + 1,
                sets: sets, repMin: repMin, repMax: repMax, notes: trimmedNotes, restSeconds: restSeconds,
                supersetGroup: supersetGroup
            )
            context.insert(target)
        }

        if hasTargetWeight {
            if target.targetWeight != targetWeight { target.setTargetWeight(targetWeight) }
        } else if target.targetWeight != nil {
            target.setTargetWeight(nil)
        }

        try? context.save()
        watch.sendPlan(context: context)
        dismiss()
    }

    /// The chosen exercise, or a new one (reusing an existing exercise with the same name).
    private func resolveExercise() -> Exercise? {
        guard creatingExercise else { return exercise }
        let name = newExerciseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let existing = (try? context.fetch(FetchDescriptor<Exercise>()))?
            .first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return existing
        }
        let created = Exercise(name: name, equipment: equipment, increment: increment, perSide: perSide, muscle: muscle,
                               baseWeight: baseWeight)
        context.insert(created)
        return created
    }
}

/// Searchable list of exercises; offers to create one from the search text.
private struct ExercisePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @Binding var selection: Exercise?
    var onCreate: (String) -> Void
    @State private var search = ""

    private var filtered: [Exercise] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return exercises }
        return exercises.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            let query = search.trimmingCharacters(in: .whitespaces)
            if !query.isEmpty, !exercises.contains(where: { $0.name.caseInsensitiveCompare(query) == .orderedSame }) {
                Button {
                    onCreate(query)
                    dismiss()
                } label: {
                    Label("Add “\(query)”", systemImage: "plus.circle.fill")
                        .foregroundStyle(Theme.accent)
                }
                .listRowBackground(Theme.card)
            }
            ForEach(filtered) { exercise in
                Button {
                    selection = exercise
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exercise.name).foregroundStyle(.primary)
                            Text("\(exercise.muscle.label) · \(exercise.equipment.label)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selection?.id == exercise.id {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .searchable(text: $search, prompt: "Search")
        .navigationTitle("Exercise")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Stepper label: small caption, big value.
private struct EditorValue: View {
    var label: String
    var value: String
    var unit: String = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            ValueUnit(value: value, unit: unit, size: 24, tint: .primary)
        }
    }
}
