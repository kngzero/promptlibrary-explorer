import AppKit
import SwiftUI

/// Re-run in ComfyUI / Send to ComfyUI: options, then progress and the
/// result. Nothing is sent until the user presses Queue Prompt.
struct GeneratorSendView: View {
    @Environment(ExplorerViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var model: GeneratorJobModel

    init(request: GeneratorSendRequest) {
        _model = State(initialValue: GeneratorJobModel(request: request))
    }

    private var request: GeneratorSendRequest { model.request }
    private var isRerun: Bool { request.action == .rerunGraph }

    var body: some View {
        VStack(spacing: 0) {
            FeatureSheetHeader(
                title: request.action.title,
                subtitle: "\(request.sourceName) → \(model.serverDescription)",
                systemImage: isRerun ? "point.3.connected.trianglepath.dotted" : "paperplane",
                closeTitle: model.phase == .finished ? "Done" : "Close",
                onClose: close
            )

            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    if isRerun {
                        if model.hasOnlyUIWorkflow {
                            uiWorkflowNotice
                        } else {
                            rerunOptions
                        }
                    } else {
                        sendPromptCard
                        sendOptions
                    }
                    statusBlock
                }
                .padding(AppSpacing.xl)
            }
            .frame(maxHeight: .infinity)

            FeatureSheetFooter {
                Button("Server Settings…") { vm.openGeneratorSettings() }
                    .buttonStyle(AppLabeledButtonStyle())
                Spacer()
                if model.phase == .running {
                    Button("Cancel") { model.cancel() }
                        .buttonStyle(AppLabeledButtonStyle())
                }
                if !(isRerun && model.hasOnlyUIWorkflow) {
                    Button(model.phase == .finished ? "Queue Again" : "Queue Prompt") { model.start() }
                        .buttonStyle(AppPrimaryButtonStyle())
                        .disabled(!model.canStart)
                }
            }
        }
        .frame(width: isRerun ? 560 : 600, height: isRerun ? 480 : 700)
        .background(Color.appBackground)
        .onAppear { model.loadCheckpoints() }
        .onChange(of: model.settings.promptWorkflow) { _, _ in model.loadCheckpoints() }
        .onChange(of: model.savedURLs) { _, urls in
            guard !urls.isEmpty else { return }
            vm.refreshAfterExport(folders: Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL.path }))
        }
        .onDisappear { model.tearDown() }
    }

    // MARK: Re-run options

    @ViewBuilder
    private var rerunOptions: some View {
        @Bindable var model = model
        PromptSheetCard(title: "Options", systemImage: "slider.horizontal.3") {
            SettingsToggleRow(
                title: "New random seed",
                detail: "Replaces the sampler's seed (or the RandomNoise / primitive node feeding it).",
                isOn: $model.randomizeSeed
            )
            .disabled(model.phase == .running)

            SettingsToggleRow(
                title: "Edit the positive prompt",
                detail: model.graphPrompt == nil
                    ? "No text encoder feeding the sampler's positive input was found in this graph."
                    : "Replaces the text of the CLIPTextEncode node feeding the sampler's positive input.",
                isOn: $model.editPrompt
            )
            .disabled(model.phase == .running || model.graphPrompt == nil)
            if model.editPrompt {
                PromptTextEditor(placeholder: "Positive prompt", text: $model.editedPrompt, minHeight: 110)
            }
        }
    }

    // MARK: Send options

    @ViewBuilder
    private var sendPromptCard: some View {
        @Bindable var model = model
        PromptSheetCard(title: "Prompt", systemImage: "text.quote") {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                fieldLabel("Prompt")
                PromptTextEditor(placeholder: "Prompt", text: $model.editedPrompt, minHeight: 90)
            }
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                fieldLabel("Negative prompt")
                PromptTextEditor(placeholder: "Negative prompt (optional)", text: $model.editedNegative, minHeight: 50)
                if !model.usesBuiltInWorkflow {
                    footnote("Leave empty to keep your workflow's own negative prompt.")
                }
            }
        }
        .disabled(model.phase == .running)
    }

    @ViewBuilder
    private var sendOptions: some View {
        @Bindable var model = model
        PromptSheetCard(title: "Options", systemImage: "slider.horizontal.3") {
            workflowRow
            if model.usesBuiltInWorkflow {
                checkpointRow
            }

            HStack(alignment: .top, spacing: AppSpacing.lg) {
                numberField("Width", value: $model.width)
                numberField("Height", value: $model.height)
                if model.steps != nil {
                    numberField("Steps", value: Binding(
                        get: { model.steps ?? PromptComfyWorkflow.defaultSteps },
                        set: { model.steps = min(max($0, 1), 200) }
                    ))
                }
                if model.cfg != nil {
                    VStack(alignment: .leading, spacing: AppSpacing.xs) {
                        fieldLabel("CFG")
                        TextField("CFG", value: Binding(
                            get: { model.cfg ?? PromptComfyWorkflow.defaultCFG },
                            set: { model.cfg = min(max($0, 0), 100) }
                        ), format: .number.precision(.fractionLength(0...2)))
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                            .frame(width: 70)
                    }
                }
                Spacer(minLength: 0)
            }
            .disabled(model.phase == .running)
            footnote(model.usesBuiltInWorkflow
                ? "Width and height are rounded to a multiple of 8. Steps and CFG come from the file when it has them (otherwise 20 and 7)."
                : "Width and height go to the workflow's Empty Latent Image node. Steps and CFG are set only when the file has them.")

            SettingsToggleRow(
                title: "Random seed",
                detail: model.fileSeed.map { "Off: the file's seed \($0)." }
                    ?? (model.usesBuiltInWorkflow ? "The file has no seed, so a random one is used either way." : "Off: the workflow's own seed."),
                isOn: $model.randomizeSeed
            )
            .disabled(model.phase == .running)

            outputFolderRow
        }
    }

    private var workflowRow: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            fieldLabel("Workflow")
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: model.usesBuiltInWorkflow ? "square.stack.3d.up" : "doc.text")
                    .foregroundStyle(Color.appMuted)
                Text(workflowDescription)
                    .font(.appCallout)
                    .foregroundStyle(Color.appPrimaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Change…") { vm.openGeneratorSettings() }
                    .buttonStyle(AppLabeledButtonStyle(height: 24, horizontalPadding: AppSpacing.md))
                    .disabled(model.phase == .running)
            }
            if !model.usesBuiltInWorkflow, model.settings.customWorkflowName == nil {
                SettingsResultBanner(message: GeneratorError.noCustomWorkflow.errorDescription ?? "", tone: .error)
            }
        }
    }

    private var workflowDescription: String {
        if model.usesBuiltInWorkflow { return "Built-in (basic text to image)" }
        return model.settings.customWorkflowName.map { "Custom: \($0)" } ?? "Custom (none chosen)"
    }

    @ViewBuilder
    private var checkpointRow: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            fieldLabel("Checkpoint")
            switch model.checkpointState {
            case .idle, .loading:
                HStack(spacing: AppSpacing.sm) {
                    ProgressView().controlSize(.small)
                    Text("Reading checkpoints from ComfyUI…")
                        .font(.appCallout)
                        .foregroundStyle(Color.appMuted)
                }
            case .loaded:
                Picker("Checkpoint", selection: $model.selectedCheckpoint) {
                    ForEach(model.checkpoints, id: \.self) { name in
                        Text(name).tag(Optional(name))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(model.phase == .running)
                if let fileModel = request.parameters.model?.trimmingCharacters(in: .whitespacesAndNewlines), !fileModel.isEmpty {
                    footnote("The file was made with \(fileModel).")
                }
            case let .failed(message):
                SettingsResultBanner(message: message, tone: .error)
                Button("Try Again") { model.loadCheckpoints() }
                    .buttonStyle(AppLabeledButtonStyle(height: 24, horizontalPadding: AppSpacing.md))
            }
        }
    }

    private func numberField(_ title: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            fieldLabel(title)
            TextField(title, value: value, format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .frame(width: 70)
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text).font(.appCaptionEmphasis).foregroundStyle(Color.appMuted)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.appFootnote)
            .foregroundStyle(Color.appMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var outputFolderRow: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Save results to").font(.appCaptionEmphasis).foregroundStyle(Color.appMuted)
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: "folder")
                    .foregroundStyle(Color.appMuted)
                Text(model.outputFolder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "Choose a folder")
                    .font(.appCallout)
                    .foregroundStyle(model.outputFolder == nil ? Color.appMuted : Color.appPrimaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Choose…", action: chooseFolder)
                    .buttonStyle(AppLabeledButtonStyle(height: 24, horizontalPadding: AppSpacing.md))
                    .disabled(model.phase == .running)
            }
            Text("Images are downloaded from ComfyUI into this folder. New files never overwrite existing ones; the folder is created if needed.")
                .font(.appFootnote)
                .foregroundStyle(Color.appMuted)
        }
    }

    private var uiWorkflowNotice: some View {
        PromptSheetCard(title: "Can't queue this file directly", systemImage: "exclamationmark.triangle") {
            Text("This file stores only ComfyUI's UI workflow, not the API graph that ComfyUI's /prompt endpoint queues. Copy the workflow, paste it into ComfyUI (or drop the image there) and queue it from ComfyUI.")
                .font(.appBody)
                .foregroundStyle(Color.appPrimaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if let json = request.comfyWorkflowJSON {
                    ClipboardService.copyString(json)
                    vm.showToast("ComfyUI workflow JSON copied", type: .success)
                }
            } label: {
                Label("Copy Workflow JSON", systemImage: "doc.on.doc")
            }
            .buttonStyle(AppPrimaryButtonStyle())
        }
    }

    // MARK: Status

    @ViewBuilder
    private var statusBlock: some View {
        switch model.phase {
        case .ready:
            if !model.status.isEmpty {
                SettingsResultBanner(message: model.status, tone: .info)
            }
        case .running:
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                if let progress = model.progress {
                    ProgressView(value: progress)
                        .tint(Color.appAccent)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(model.status)
                    .font(.appCallout)
                    .foregroundStyle(Color.appMuted)
            }
        case .finished:
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                SettingsResultBanner(message: model.status, tone: .success)
                if let id = model.queuedPromptID {
                    Button {
                        ClipboardService.copyString(id)
                        vm.showToast("Prompt id copied", type: .success)
                    } label: {
                        Label("Copy Prompt ID", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(AppLabeledButtonStyle())
                }
                if !model.savedURLs.isEmpty {
                    HStack(spacing: AppSpacing.sm) {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting(model.savedURLs)
                        } label: {
                            Label("Reveal in Finder", systemImage: "folder")
                        }
                        .buttonStyle(AppLabeledButtonStyle())
                        Button {
                            let url = model.savedURLs[0]
                            close()
                            Task { await vm.revealFile(at: url) }
                        } label: {
                            Label("Show in Browser", systemImage: "square.grid.2x2")
                        }
                        .buttonStyle(AppLabeledButtonStyle())
                    }
                }
            }
        case .failed:
            SettingsResultBanner(message: model.errorMessage ?? "Something went wrong.", tone: .error)
        }
    }

    // MARK: Actions

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Where should generated images be saved?"
        if let folder = model.outputFolder {
            panel.directoryURL = FileManager.default.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()
        }
        if panel.runModal() == .OK, let url = panel.url {
            model.outputFolder = url
        }
    }

    private func close() {
        model.tearDown()
        if vm.promptWorkflows.generatorRequest?.id == request.id {
            vm.promptWorkflows.generatorRequest = nil
        }
        dismiss()
    }
}
