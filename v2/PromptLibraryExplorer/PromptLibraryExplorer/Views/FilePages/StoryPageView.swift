import ArtOfficialFormats
import SwiftUI
import UniformTypeIdentifiers

/// The Story page's state: the project shown, the selected shot, Shots or
/// Script, and the animatic.
@MainActor
@Observable
final class StoryPageModel {
    let url: URL
    let document: StoryDocument
    var projectID: String? {
        didSet {
            guard projectID != oldValue else { return }
            stopAnimatic()
            selectedShotID = steps.first?.shot.id
            scriptID = project?.scripts.first?.id
        }
    }
    var selectedShotID: String?
    var showsScript = false
    var scriptID: String?
    private(set) var isPlaying = false
    @ObservationIgnored private var animaticTask: Task<Void, Never>?

    init(url: URL, document: StoryDocument) {
        self.url = url
        self.document = document
        projectID = document.defaultProject?.id
        selectedShotID = document.defaultProject?.storyboardSteps.first?.shot.id
        scriptID = document.defaultProject?.scripts.first?.id
    }

    var project: StoryProject? {
        document.projects.first(where: { $0.id == projectID }) ?? document.defaultProject
    }

    var steps: [StoryboardStep] { project?.storyboardSteps ?? [] }

    var selectedIndex: Int? { steps.firstIndex(where: { $0.shot.id == selectedShotID }) }

    var selectedStep: StoryboardStep? { selectedIndex.map { steps[$0] } }

    var script: StoryScript? {
        project?.scripts.first(where: { $0.id == scriptID }) ?? project?.scripts.first
    }

    /// "Story · 2 scenes · 7 shots · 0:42"
    var subtitle: String {
        guard let project else { return "Story Project · from Story" }
        let scenes = project.scenes.filter { !$0.isUnassigned }.count
        var parts = ["Story"]
        parts.append("\(scenes) scene\(scenes == 1 ? "" : "s")")
        parts.append("\(project.shotCount) shot\(project.shotCount == 1 ? "" : "s")")
        if project.estimatedDurationSec > 0 { parts.append(Self.clock(project.estimatedDurationSec)) }
        return parts.joined(separator: " · ")
    }

    /// "1A", "1B" … (scene number and a letter per shot).
    nonisolated static func shotLabel(_ step: StoryboardStep) -> String {
        if step.scene.isUnassigned { return "\(step.shotNumber)" }
        let index = step.shotNumber - 1
        let letter = index < 26 ? String(UnicodeScalar(UInt8(65 + index))) : "·\(step.shotNumber)"
        return "\(step.sceneNumber)\(letter)"
    }

    nonisolated static func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    func select(_ shotID: String) {
        stopAnimatic()
        selectedShotID = shotID
    }

    func step(_ delta: Int) {
        guard !steps.isEmpty else { return }
        let current = selectedIndex ?? -1
        let next = min(max(current + delta, 0), steps.count - 1)
        selectedShotID = steps[next].shot.id
    }

    func handleKey(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case KeyCode.leftArrow.rawValue, KeyCode.upArrow.rawValue:
            guard !showsScript else { return false }
            stopAnimatic()
            step(-1)
            return true
        case KeyCode.rightArrow.rawValue, KeyCode.downArrow.rawValue:
            guard !showsScript else { return false }
            stopAnimatic()
            step(1)
            return true
        case KeyCode.space.rawValue:
            toggleAnimatic()
            return true
        default:
            return false
        }
    }

    // MARK: Animatic

    /// Plays every shot in order from the selected one, each for its length.
    func toggleAnimatic() {
        if isPlaying { stopAnimatic(); return }
        guard !steps.isEmpty else { return }
        showsScript = false
        isPlaying = true
        let start = selectedIndex.flatMap { $0 < steps.count - 1 ? $0 : nil } ?? 0
        animaticTask = Task { [weak self] in
            guard let self else { return }
            var index = start
            while !Task.isCancelled, index < self.steps.count {
                let step = self.steps[index]
                self.selectedShotID = step.shot.id
                let seconds = step.shot.estDurationSec > 0 ? Double(step.shot.estDurationSec) : 3
                try? await Task.sleep(for: .seconds(seconds))
                index += 1
            }
            if !Task.isCancelled { self.isPlaying = false }
        }
    }

    func stopAnimatic() {
        animaticTask?.cancel()
        animaticTask = nil
        isPlaying = false
    }

    // MARK: Actions

    func saveShotList() {
        guard let project else { return }
        let base = url.deletingPathExtension().lastPathComponent
        FilePageIO.save(
            suggestedName: "\(base) Shot List.csv",
            next: url,
            contentTypes: [.commaSeparatedText, .plainText]
        ) {
            ArtOfficialTextExport.shotList(project, as: .csv).data(using: .utf8)
        }
    }
}

/// A Story project (.stry, from Story): the shots grouped by scene (or the
/// script) on the left; the selected shot's frame, prompt and details in the
/// inspector. Open in Story is the main action.
struct StoryPageView: View {
    @Environment(ExplorerViewModel.self) private var vm
    let model: StoryPageModel

    private let columns = Array(repeating: GridItem(.flexible(minimum: 80), spacing: 12), count: 4)

    var body: some View {
        FilePageScaffold(
            url: model.url,
            badge: "STORY",
            badgeFontSize: 6,
            subtitle: model.subtitle,
            secondaryActions: [
                FilePageAction(title: "Shot List…", help: "Save the shot list as a CSV", isEnabled: model.project != nil, perform: model.saveShotList),
                FilePageAction(title: "Save Frames…", help: "Save every shot's frame as an image") {
                    vm.extractEmbeddedImages(from: FilePageIO.entry(for: model.url), projectID: model.project?.id)
                },
            ],
            primaryAction: FilePageAction(title: "Open in Story", help: "Open this project in Story") {
                vm.openInOwnerApp(url: model.url, kind: .story)
            }
        ) {
            VStack(spacing: 14) {
                toolbar
                if model.showsScript {
                    scriptView
                } else {
                    shotsView
                }
                StageCaption(text: "← → step through shots · Space plays the animatic · Story wrote this file, Explorer only reads it")
            }
        } inspector: {
            if let step = model.selectedStep {
                shotInspector(step)
            } else {
                Text("No shots in this project yet.")
                    .font(.appCallout)
                    .foregroundStyle(Color.appMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Left side

    private var toolbar: some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            Picker("Show", selection: $model.showsScript) {
                Text("Shots").tag(false)
                Text("Script").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(model.project?.scripts.isEmpty ?? true)
            .help(model.project?.scripts.isEmpty ?? true ? "This project has no script" : "Shots or Script")

            if model.document.projects.count > 1 {
                Picker("Project", selection: $model.projectID) {
                    ForEach(model.document.projects) { project in
                        Text(project.isUnassigned ? "Unassigned" : project.title).tag(Optional(project.id))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            if model.showsScript, let scripts = model.project?.scripts, scripts.count > 1 {
                Picker("Script", selection: $model.scriptID) {
                    ForEach(scripts) { script in
                        Text(script.name.isEmpty ? script.filename : script.name).tag(Optional(script.id))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            Spacer(minLength: 0)
            Button { model.toggleAnimatic() } label: {
                Label(model.isPlaying ? "Stop" : "Play Animatic", systemImage: model.isPlaying ? "stop.fill" : "play.fill")
            }
            .buttonStyle(InspectorChipButtonStyle(height: 36))
            .disabled(model.steps.isEmpty)
            .help("Play every shot in order (Space)")
        }
    }

    private var shotsView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(scenes, id: \.scene.id) { group in
                        sceneSection(group)
                    }
                }
                .padding(.bottom, 6)
            }
            .scrollIndicators(.automatic)
            .onChange(of: model.selectedShotID) { _, id in
                guard let id else { return }
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct SceneGroup {
        let scene: StoryScene
        let number: Int
        let steps: [StoryboardStep]
    }

    private var scenes: [SceneGroup] {
        let steps = model.steps
        return (model.project?.scenes ?? []).enumerated().compactMap { offset, scene in
            let sceneSteps = steps.filter { $0.scene.id == scene.id }
            guard !sceneSteps.isEmpty else { return nil }
            return SceneGroup(scene: scene, number: scene.number > 0 ? scene.number : offset + 1, steps: sceneSteps)
        }
    }

    private func sceneSection(_ group: SceneGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(sceneTitle(group).uppercased())
                    .font(.appDisplay(15))
                    .tracking(0.9)
                    .foregroundStyle(Color.appPrimaryText)
                    .lineLimit(1)
                Text(sceneMeta(group))
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
                    .lineLimit(1)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(group.steps, id: \.shot.id) { step in
                    shotCard(step)
                        .id(step.shot.id)
                }
            }
        }
    }

    private func sceneTitle(_ group: SceneGroup) -> String {
        if group.scene.isUnassigned { return "Unassigned" }
        let name = group.scene.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Scene \(group.number)" : "Scene \(group.number) · \(name)"
    }

    private func sceneMeta(_ group: SceneGroup) -> String {
        var parts: [String] = []
        let slug = group.scene.slugline.trimmingCharacters(in: .whitespacesAndNewlines)
        if !slug.isEmpty, !group.scene.isUnassigned { parts.append(slug) }
        parts.append("\(group.steps.count) shot\(group.steps.count == 1 ? "" : "s")")
        let seconds = group.steps.reduce(0) { $0 + $1.shot.estDurationSec }
        if seconds > 0 { parts.append(StoryPageModel.clock(seconds)) }
        return parts.joined(separator: " · ")
    }

    private func shotCard(_ step: StoryboardStep) -> some View {
        let isSelected = step.shot.id == model.selectedShotID
        return VStack(alignment: .leading, spacing: 7) {
            EmbeddedPicture(image: frameImage(step.shot), maxPixelSize: 480)
                .aspectRatio(model.project?.aspectRatioValue ?? 16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .topLeading) {
                    StageTag(text: StoryPageModel.shotLabel(step), height: 18).padding(6)
                }
                .overlay(alignment: .bottomTrailing) {
                    if step.shot.estDurationSec > 0 {
                        StageTag(text: StoryPageModel.clock(step.shot.estDurationSec), height: 18).padding(6)
                    }
                }
            Text(actionLine(step.shot))
                .font(.appSans(11))
                .lineSpacing(1)
                .foregroundStyle(Color.appSecondaryText)
                .lineLimit(2, reservesSpace: true)
                .padding(.horizontal, 3)
        }
        .padding(EdgeInsets(top: 5, leading: 5, bottom: 9, trailing: 5))
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isSelected ? Color.appSurface : Color.clear))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.appPrimaryText, lineWidth: 2)
                .padding(-3)
                .opacity(isSelected ? 1 : 0)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.select(step.shot.id) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Shot \(StoryPageModel.shotLabel(step)): \(actionLine(step.shot))")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var scriptView: some View {
        ScrollView {
            Text(model.script?.content ?? "")
                .font(.system(size: 13, design: .monospaced))
                .lineSpacing(3)
                .foregroundStyle(Color.appSecondaryText)
                .textSelection(.enabled)
                .frame(maxWidth: 680, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .taskStage()
    }

    // MARK: Inspector

    @ViewBuilder
    private func shotInspector(_ step: StoryboardStep) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            EmbeddedPicture(image: frameImage(step.shot), maxPixelSize: 900)
                .aspectRatio(model.project?.aspectRatioValue ?? 16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .id(step.shot.id)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Shot \(StoryPageModel.shotLabel(step))")
                    .font(.appSans(14, .bold))
                    .foregroundStyle(Color.appPrimaryText)
                Text(shotMeta(step))
                    .font(.appSans(12))
                    .foregroundStyle(Color.appMuted)
            }
        }
        .padding(.bottom, 16)

        InspectorSection("Shot Prompt") {
            InspectorTextBox(text: step.shot.description, placeholder: "No description for this shot.", height: 120)
        }
        .overlay(alignment: .topTrailing) {
            PageCopyButton(text: step.shot.description, help: "Copy Prompt")
                .padding(.top, 16)
        }
        .id("prompt-\(step.shot.id)")

        let notes = step.shot.detailedNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            InspectorSection("Notes") {
                InspectorTextBox(text: notes, height: 100)
            }
        }

        InspectorSection("Shot") {
            VStack(alignment: .leading, spacing: 12) {
                InspectorFactsGrid(rows: shotRows(step))
                let pills = shotPills(step)
                if !pills.isEmpty { InspectorPills(items: pills) }
            }
        }
    }

    private func shotMeta(_ step: StoryboardStep) -> String {
        var parts = [step.scene.isUnassigned ? "Unassigned" : "Scene \(step.sceneNumber)"]
        if step.shot.estDurationSec > 0 { parts.append(StoryPageModel.clock(step.shot.estDurationSec)) }
        return parts.joined(separator: " · ")
    }

    private func shotRows(_ step: StoryboardStep) -> [(label: String, value: String)] {
        let shot = step.shot
        var rows: [(String, String)] = []
        let name = shot.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { rows.append(("Name", name)) }
        if !shot.types.isEmpty { rows.append(("Type", shot.types.joined(separator: " · "))) }
        let status = shot.status.trimmingCharacters(in: .whitespacesAndNewlines)
        rows.append(("Status", status.isEmpty ? "Not set" : status.prefix(1).uppercased() + status.dropFirst()))
        if !shot.takes.isEmpty { rows.append(("Takes", "\(shot.takes.count)")) }
        rows.append(("Render", shot.videoRef?.isEmpty == false ? "Clip linked" : "Not rendered yet"))
        return rows
    }

    private func shotPills(_ step: StoryboardStep) -> [String] {
        var items = step.shot.tags.filter { !$0.isEmpty }
        let location = step.scene.location.trimmingCharacters(in: .whitespacesAndNewlines)
        if !location.isEmpty, !step.scene.isUnassigned { items.append(location) }
        var seen = Set<String>()
        return items.filter { seen.insert($0.lowercased()).inserted }
    }

    private func frameImage(_ shot: StoryShot) -> EmbeddedImage? {
        shot.thumb ?? shot.takes.lazy.compactMap(\.image).first
    }

    private func actionLine(_ shot: StoryShot) -> String {
        let description = shot.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return description.isEmpty ? shot.name : description
    }
}
