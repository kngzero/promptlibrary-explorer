import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings ▸ Generators: the ComfyUI server behind Re-run in ComfyUI and
/// Send to ComfyUI, and the workflow Send to ComfyUI queues.
struct GeneratorsSettingsPage: View {
    @Bindable private var settings = GeneratorSettings.shared

    var body: some View {
        ComfyServerCard(baseURL: $settings.comfyBaseURL)
        ComfyPromptWorkflowCard(settings: settings)

        SettingsFootnote("The app only connects to this address, only when you send, queue or test, and never in the background. Use http://127.0.0.1 for ComfyUI on this Mac, or the address of a machine on your network (start ComfyUI with --listen).")
    }
}

// MARK: - Server

private struct ComfyServerCard: View {
    @Binding var baseURL: String

    @State private var isTesting = false
    @State private var result: (message: String, tone: ToastType)?

    private var defaultURL: String { GeneratorSettings.defaultComfyBaseURL }

    var body: some View {
        SettingsCard(title: "ComfyUI", icon: "point.3.connected.trianglepath.dotted") {
            Text("Re-run in ComfyUI queues a file's embedded API graph again. Send to ComfyUI queues a text-to-image workflow with any file's prompt and saves the images it makes.")
                .font(.appCallout)
                .foregroundStyle(Color.appMuted)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text("Base URL")
                    .font(.appCaptionEmphasis)
                    .foregroundStyle(Color.appMuted)
                HStack(spacing: AppSpacing.sm) {
                    TextField("Base URL", text: $baseURL, prompt: Text(defaultURL))
                        .textFieldStyle(.roundedBorder)
                        .font(.appMono)
                        .labelsHidden()
                        .onChange(of: baseURL) { _, _ in result = nil }
                    if baseURL != defaultURL {
                        Button {
                            baseURL = defaultURL
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.appCallout)
                        }
                        .buttonStyle(AppIconButtonStyle(width: 24, height: 24, cornerRadius: AppRadius.sm))
                        .help("Reset to \(defaultURL)")
                        .accessibilityLabel("Reset to default address")
                    }
                }
            }

            HStack(spacing: AppSpacing.md) {
                SettingsFilledButton(title: "Test Connection", isBusy: isTesting, isEnabled: !baseURL.isEmpty) {
                    await test()
                }
                if let result {
                    Label(result.message, systemImage: result.tone == .success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.appCallout)
                        .foregroundStyle(result.tone == .success ? Color.labelGreenText : Color.labelRedText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func test() async {
        isTesting = true
        defer { isTesting = false }
        do {
            let message = try await PromptWorkflowController.shared.testConnection()
            result = (message, .success)
        } catch {
            result = ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription, .error)
        }
    }
}

// MARK: - Prompt workflow

private struct ComfyPromptWorkflowCard: View {
    @Bindable var settings: GeneratorSettings
    @State private var importError: String?

    var body: some View {
        SettingsCard(title: "Prompt Workflow", icon: "paperplane") {
            SettingsChoiceRow(
                options: ComfyPromptWorkflowChoice.allCases,
                title: \.title,
                explanation: explanation(for:),
                selection: Binding(
                    get: { settings.promptWorkflow },
                    set: { choice in
                        importError = nil
                        if choice == .custom, settings.customWorkflowName == nil {
                            chooseWorkflow()
                        } else {
                            settings.promptWorkflow = choice
                        }
                    }
                )
            )

            if settings.promptWorkflow == .custom || settings.customWorkflowName != nil {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: "doc.text")
                        .foregroundStyle(Color.appMuted)
                    Text(settings.customWorkflowName ?? "No workflow chosen")
                        .font(.appCallout)
                        .foregroundStyle(settings.customWorkflowName == nil ? Color.appMuted : Color.appPrimaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(settings.customWorkflowName == nil ? "Choose File…" : "Replace…", action: chooseWorkflow)
                        .buttonStyle(AppLabeledButtonStyle(height: 26, horizontalPadding: AppSpacing.md))
                    if settings.customWorkflowName != nil {
                        Button("Remove") {
                            importError = nil
                            settings.removeCustomWorkflow()
                        }
                        .buttonStyle(AppLabeledButtonStyle(height: 26, horizontalPadding: AppSpacing.md))
                    }
                }
            }

            if let importError {
                SettingsResultBanner(message: importError, tone: .error)
            }

            Text("To get an API-format file: open your workflow in ComfyUI and use Workflow ▸ Export (API) (older versions: enable Dev mode, then Save (API Format)).")
                .font(.appFootnote)
                .foregroundStyle(Color.appMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func explanation(for choice: ComfyPromptWorkflowChoice) -> String {
        switch choice {
        case .builtIn:
            return "Checkpoint → KSampler → Save Image. You pick the checkpoint when you send."
        case .custom:
            return "Your own workflow. The prompt goes into the text encoders feeding the sampler; size, seed, steps and CFG are set when the file has them. A copy is kept by the app."
        }
    }

    private func chooseWorkflow() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        panel.prompt = "Use Workflow"
        panel.message = "Choose a ComfyUI workflow saved with Export (API)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try settings.importCustomWorkflow(from: url)
            importError = nil
        } catch {
            importError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
