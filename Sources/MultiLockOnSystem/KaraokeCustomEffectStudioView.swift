import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

private typealias Recipe = KaraokeCustomEffectRecipe

extension KaraokeChoiceSteps {
    func addRecipe(_ recipe: KaraokeCustomEffectRecipe) {
        guard now.animation.customRecipes.count < Recipe.maxRecipes else { return }
        change { $0.animation.customRecipes.append(recipe) }
    }

    func duplicateRecipe(_ recipe: KaraokeCustomEffectRecipe) {
        var copy = recipe
        copy.id = UUID()
        copy.name = String(copy.name.prefix(59)) + " Copy"
        addRecipe(copy)
    }

    func removeRecipe(_ id: UUID) {
        change { $0.animation.customRecipes.removeAll { $0.id == id } }
    }

    /// Sliders and shade wells settle their own continuous changes. Other controls settle immediately.
    func recipeBinding(_ recipe: KaraokeCustomEffectRecipe, continuous: Bool = false) -> Binding<KaraokeCustomEffectRecipe> {
        Binding(get: { now.animation.customRecipes.first { $0.id == recipe.id } ?? recipe }, set: { value in
            guard let index = now.animation.customRecipes.firstIndex(where: { $0.id == recipe.id }) else { return }
            if continuous { choice.wrappedValue.animation.customRecipes[index] = value }
            else { change { $0.animation.customRecipes[index] = value } }
        })
    }
}

struct KaraokeCustomEffectStudioView: View {
    @Environment(AppModel.self) private var model
    let steps: KaraokeChoiceSteps
    let events: Int

    @State private var pickingFile = false
    @State private var source: Import?
    @State private var feedback = ""
    @State private var failed = false

    private enum Import: Equatable, Sendable {
        case file(URL), clipboard(Data)

        @concurrent nonisolated func read() async throws -> (recipe: Recipe, changes: [String]) {
            try Task.checkCancellation()
            switch self {
            case .file(let url):
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return try Recipe.readJSON(url)
            case .clipboard(let data): return try Recipe.decodeJSON(data)
            }
        }
    }

    var body: some View {
        let recipes = steps.now.animation.customRecipes
        let full = recipes.count >= Recipe.maxRecipes
        VStack(alignment: .leading, spacing: Space.md) {
            WrappingRow(spacing: Space.sm) {
                Label("\(recipes.count) / \(Recipe.maxRecipes)", systemImage: "wand.and.rays")
                    .foregroundStyle(Palette.accentText).monospacedDigit().accessibilityLabel("\(recipes.count) of four recipes")
                Button("Add Recipe", systemImage: "plus") { steps.addRecipe(Recipe()) }
                    .disabled(full).help("Start with a blank recipe")
                Menu("Start from Template") {
                    ForEach(Recipe.starterTemplates) { recipe in
                        Button(recipe.name) { steps.addRecipe(recipe) }
                    }
                }
                .fixedSize().disabled(full).help("Add an editable example")
                KaraokePackButton(slot: .recipe, steps: steps).disabled(full)
                KaraokePackExportButton(shelf: model.subReviewTools.animations.packShelf, recipes: recipes, title: "Export Pack…")
                Button("Import JSON…") { pickingFile = true }
                    .disabled(full).help("Add a recipe from a JSON file up to 256 KB")
                Button("Paste JSON") {
                    guard let data = NSPasteboard.general.data(forType: .string) else {
                        report("Copy a JSON recipe first.", error: true)
                        return
                    }
                    source = .clipboard(data)
                }
                .disabled(full).help("Import a recipe from the clipboard")
                if recipes.count > 1 {
                    Menu("Copy JSON") {
                        ForEach(Array(recipes.enumerated()), id: \.element.id) { index, recipe in
                            Button("\(index + 1). \(recipe.name)") { copy(recipe) }
                        }
                    }.fixedSize()
                } else {
                    Button("Copy JSON") { if let recipe = recipes.first { copy(recipe) } }
                        .disabled(recipes.isEmpty).help("Copy this recipe for sharing")
                }
            }
            if let message = model.subReviewTools.animations.packShelf.message {
                KaraokeSongNote(message, isWarning: true)
            }
            if !feedback.isEmpty {
                Label(feedback, systemImage: failed ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(failed ? Surface.danger : Surface.success)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if recipes.isEmpty {
                KaraokeSlotNote("Add a recipe to move the text or draw particles. Design Preview follows your edits. Save the design with Presets or copy one recipe as JSON.")
            } else {
                KaraokeSlotNote("\(events.formatted()) / \(KaraokeEventBudget.hardEventCeiling.formatted()) events on a usual line. Emitters share up to 12 particles per syllable.")
            }
            ForEach(recipes) { recipe in
                RecipeCard(steps: steps, recipe: recipe, full: full)
            }
        }
        .controlSize(.small)
        .font(.callout)
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.json]) { result in
            do { source = .file(try result.get()) }
            catch { report(error.localizedDescription, error: true) }
        }
        .task(id: source) {
            guard let source else { return }
            defer { if !Task.isCancelled { self.source = nil } }
            do {
                let imported = try await source.read()
                try Task.checkCancellation()
                guard steps.now.animation.customRecipes.count < Recipe.maxRecipes else {
                    report("Remove a recipe before importing another.", error: true)
                    return
                }
                steps.addRecipe(imported.recipe)
                report((["Imported “\(imported.recipe.name)”."] + imported.changes).joined(separator: " "))
            } catch {
                if !Task.isCancelled { report(error.localizedDescription, error: true) }
            }
        }
    }

    private func report(_ message: String, error: Bool = false) {
        feedback = message
        failed = error
    }

    private func copy(_ recipe: Recipe) {
        do {
            let text = String(decoding: try recipe.encodeJSON(), as: UTF8.self)
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(text, forType: .string) else {
                report("The clipboard is unavailable. Try again.", error: true)
                return
            }
            report("Copied “\(recipe.name)” as JSON.")
        } catch { report(error.localizedDescription, error: true) }
    }
}

private struct RecipeCard: View {
    let steps: KaraokeChoiceSteps
    let recipe: Recipe
    let full: Bool
    @State private var draft: String?
    @FocusState private var naming: Bool

    private var edit: Binding<Recipe> { steps.recipeBinding(recipe) }
    private var live: Binding<Recipe> { steps.recipeBinding(recipe, continuous: true) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm)
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                TextField("Recipe Name", text: Binding(get: { draft ?? recipe.name }, set: { draft = $0 }))
                    .focused($naming).onSubmit(commitName)
                    .onChange(of: naming) { _, focused in if !focused { commitName() } }
                    .help("Up to 64 characters. The name also sets the particle pattern.")
                Button("Duplicate", systemImage: "plus.square.on.square") { steps.duplicateRecipe(recipe) }
                    .disabled(full).help("Add an independent copy")
                Button("Delete", systemImage: "trash", role: .destructive) { steps.removeRecipe(recipe.id) }
                    .labelStyle(.iconOnly).help("Delete this recipe")
            }
            WrappingRow(spacing: Space.md) {
                Picker("Target", selection: edit.target) {
                    Text("Syllable").tag(Recipe.Target.syllable)
                    Text("Line").tag(Recipe.Target.line)
                }.pickerStyle(.segmented).fixedSize().help("Fire on each sung syllable or once for the line")
                Picker("Layer", selection: edit.layer) {
                    Text("Behind Text").tag(Recipe.LayerPlacement.behindText)
                    Text("In Front").tag(Recipe.LayerPlacement.inFrontOfText)
                }.fixedSize().help("Only Orbit and Wave Across can cross the text. Loose particles stay behind it.")
            }
            Divider()
            Toggle("Text Transform", isOn: Binding(get: { recipe.textTransform != nil }, set: {
                edit.wrappedValue.textTransform = $0 ? .init(scaleXPercent: 115, scaleYPercent: 115) : nil
            })).fontWeight(.medium).help("Animate the letters during the selected target")
            if let transform = Binding(edit.textTransform), let continuous = Binding(live.textTransform) {
                TransformEditor(steps: steps, edit: transform, live: continuous)
            }
            Divider()
            HStack(spacing: Space.sm) {
                Text("Particle Emitters").fontWeight(.medium)
                Spacer(minLength: 0)
                Button("Add Emitter", systemImage: "plus") { edit.wrappedValue.emitters.append(.init()) }
                    .disabled(recipe.emitters.count >= Recipe.maxEmitters).help("Add up to three emitters per recipe")
            }
            ForEach(recipe.emitters) { emitter in
                EmitterEditor(steps: steps, target: recipe.target, edit: binding(for: emitter, in: edit), live: binding(for: emitter, in: live)) {
                    edit.wrappedValue.emitters.removeAll { $0.id == emitter.id }
                }
            }
        }
        .padding(Space.lg)
        .background(Surface.card, in: shape)
        .overlay { shape.strokeBorder(Surface.hairline) }
    }

    private func commitName() {
        guard let draft else { return }
        edit.wrappedValue.name = draft
        self.draft = nil
    }

    private func binding(for emitter: Recipe.ParticleEmitter, in recipe: Binding<Recipe>) -> Binding<Recipe.ParticleEmitter> {
        Binding(get: { recipe.wrappedValue.emitters.first { $0.id == emitter.id } ?? emitter }, set: { value in
            if let index = recipe.wrappedValue.emitters.firstIndex(where: { $0.id == emitter.id }) {
                recipe.wrappedValue.emitters[index] = value
            }
        })
    }
}

private struct TransformEditor: View {
    let steps: KaraokeChoiceSteps
    let edit, live: Binding<Recipe.TextTransform>

    var body: some View {
        WrappingRow(spacing: Space.md) {
            AdaptiveOptionPicker("Easing", options: Recipe.RecipeEasing.allCases, selection: edit.easing, help: "How the text reaches its peak and returns") {
                switch $0 {
                case .linear: "Linear"
                case .easeOut: "Ease Out"
                case .easeInOut: "Ease In & Out"
                case .popReturn: "Pop & Return"
                }
            }.fixedSize()
            OptionalShade(name: "Flash Color", steps: steps, edit: edit.flashHex, live: live.flashHex)
        }
        Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
            steps.dial("Scale X", live.scaleXPercent, 50...220, .percent)
            steps.dial("Scale Y", live.scaleYPercent, 50...220, .percent)
            steps.dial("Offset X", live.offsetX, -120...120)
            steps.dial("Offset Y", live.offsetY, -120...120)
            steps.dial("Rotation", live.rotationDeg, -180...180, .degrees)
            steps.dial("Blur", live.blur, 0...10, step: 0.1)
            steps.dial("Outline Delta", live.outlineDelta, -2...8, step: 0.1)
        }.font(.caption)
    }
}

private struct EmitterEditor: View {
    let steps: KaraokeChoiceSteps
    let target: Recipe.Target
    let edit, live: Binding<Recipe.ParticleEmitter>
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            WrappingRow(spacing: Space.md) {
                AdaptiveOptionPicker("Shape", options: Recipe.RecipeShape.allCases, selection: edit.shape, help: "Choose a vector drawing") {
                    switch $0 {
                    case .star4: "Four-Point Star"
                    case .star5: "Five-Point Star"
                    default: $0.rawValue.capitalized
                    }
                }.fixedSize()
                AdaptiveOptionPicker("Motion", options: Recipe.EmitterMotion.allCases, selection: edit.motion, help: "How particles travel") {
                    switch $0 {
                    case .burstOut: "Burst Out"
                    case .riseDrift: "Rise & Drift"
                    case .fallDrift: "Fall & Drift"
                    case .orbit: "Orbit"
                    case .swirlUp: "Swirl Up"
                    case .waveAcross: "Wave Across"
                    }
                }.fixedSize()
                Stepper("Count \(edit.wrappedValue.count)", value: edit.count, in: 1...(target == .line ? 24 : 12))
                    .fixedSize().monospacedDigit().help("How many particles this emitter requests")
                Button("Remove Emitter", systemImage: "minus.circle", action: remove)
                    .buttonStyle(.borderless).help("Remove this emitter")
            }
            WrappingRow(spacing: Space.md) {
                HStack(spacing: Space.xs) {
                    Text("Primary")
                    KaraokeShadeWell(title: "Primary", help: "Starting color", hex: edit.wrappedValue.colorHex, steps: steps) {
                        live.wrappedValue.colorHex = $0
                    }
                }
                OptionalShade(name: "Secondary", steps: steps, edit: edit.secondaryColorHex, live: live.secondaryColorHex)
                Toggle("Fade Out", isOn: edit.fadeOut).help("Fade particles as they travel")
            }
            Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                steps.dial("Size", live.sizePx, 4...64)
                steps.dial("Spread", live.spreadPx, 8...240)
                KaraokeSliderRow(name: "Duration", title: "Emitter", value: Double(edit.wrappedValue.durationMs), range: 150...2_000,
                                 help: "Particle lifetime, up to the end of the line", format: .milliseconds(step: 10), steps: steps) {
                    live.wrappedValue.durationMs = Int($0)
                }
                steps.dial("Spin", live.spinDeg, -360...360, .degrees)
                steps.dial("Blur", live.blur, 0...10, step: 0.1)
            }
        }
        .font(.caption)
        .padding(Space.sm)
        .background(Surface.control, in: RoundedRectangle(cornerRadius: Radius.xs))
    }
}

private struct OptionalShade: View {
    let name: String
    let steps: KaraokeChoiceSteps
    let edit, live: Binding<String?>

    var body: some View {
        HStack(spacing: Space.xs) {
            Toggle(name, isOn: Binding(get: { edit.wrappedValue != nil }, set: { edit.wrappedValue = $0 ? "#FFFFFF" : nil }))
            if let hex = edit.wrappedValue {
                KaraokeShadeWell(title: name, help: "Choose \(name)", hex: hex, steps: steps) { live.wrappedValue = $0 }
            }
        }
    }
}

private extension KaraokeChoiceSteps {
    func dial(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ unit: KaraokeSignatureDial.Unit = .pixels, step: Double = 1) -> some View {
        KaraokeSliderRow(name: name, title: "Custom Studio", value: value.wrappedValue, range: range, help: "Adjust \(name.lowercased()) in Design Preview",
                         format: .amount(unit, step: step), steps: self) { value.wrappedValue = $0 }
    }
}
