import SwiftUI

/// The AOE file badge: a white page with "AOE" at its foot.
struct AoeFileBadge: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.appPrimaryText)
            Text("AOE")
                .font(.appDisplay(8))
                .foregroundStyle(Color.appChosenInk)
                .padding(.bottom, 3)
        }
        .frame(width: 22, height: 26)
        .accessibilityHidden(true)
    }
}

/// An .aoe file (Art Official Element, written by Stack) opened from the browser
/// or Finder: a page over the browser and the details panel, like Edit Image and
/// Compare (the sidebar stays; the browser keeps running underneath). The
/// header has Back, the file's name, Show in Finder and Done; the picture sits on
/// the stage, and the inspector holds the prompt, Stack's analysis, the source
/// fields, the raw JSON and the actions. Esc, ⌘[, Back or Done return to the
/// browser; navigating in the sidebar does too.
struct AoePageView: View {
    @Environment(ExplorerViewModel.self) private var vm
    let document: AoeDocument
    let actions: AoeDocumentActions

    @State private var copied = false

    init(document: AoeDocument, viewModel: ExplorerViewModel) {
        self.document = document
        self.actions = AoeDocumentActions(document: document, viewModel: viewModel)
    }

    /// Another page or the sidebar took over: this one makes way.
    private var isCoveredByAnotherPage: Bool {
        vm.isEditorPageActive || vm.isTrimPageActive || vm.isComparePageActive
            || vm.isMapTimelinePageActive || vm.isSimilarImagesPageActive || OnlineLibraryStore.shared.isPageOpen
    }

    var body: some View {
        VStack(spacing: 12) {
            header
            HStack(spacing: 12) {
                VStack(spacing: 14) {
                    picture
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .taskStage()
                    if !document.factsLine.isEmpty {
                        Text(document.factsLine)
                            .font(.appCaption)
                            .foregroundStyle(Color.appMuted)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity)
                    }
                }
                inspector
                    .frame(width: 340)
                    .frame(maxHeight: .infinity)
                    .v2Panel()
            }
        }
        .padding(.top, 4)
        .background(Color.appGround)
        .onChange(of: vm.comparePageNavigationKey) { _, _ in vm.closeAoePage() }
        .onChange(of: isCoveredByAnotherPage) { _, covered in
            if covered { vm.closeAoePage() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(document.fileName)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Button { vm.closeAoePage() } label: {
                Image(systemName: "chevron.left")
                    .font(.appIcon(13, weight: .semibold))
            }
            .buttonStyle(InspectorRoundButtonStyle(diameter: 34))
            .help("Back (⌘[)")
            .accessibilityLabel("Back to the browser")
            AoeFileBadge()
                .padding(.leading, 4)
            Text(document.fileName.uppercased())
                .font(.appDisplay(22))
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            Text("Art Official Element · from Stack")
                .font(.appSans(12))
                .foregroundStyle(Color.appMuted)
                .lineLimit(1)
                .layoutPriority(-1)
            Spacer(minLength: AppSpacing.lg)
            Button(action: actions.showInFinder) {
                Image(systemName: "folder")
                    .font(.appIcon(14, weight: .medium))
            }
            .buttonStyle(InspectorRoundButtonStyle(diameter: 34))
            .help("Show in Finder")
            .accessibilityLabel("Show in Finder")
            // Esc is owned by the key monitor (no key equivalent here).
            Button("Done") { vm.closeAoePage() }
                .buttonStyle(InspectorChipButtonStyle(filled: true, height: 38))
                .help("Back to the browser (Esc)")
        }
        .frame(minHeight: 34)
    }

    // MARK: Picture

    private var picture: some View {
        Group {
            if let image = document.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 20)
                    .padding(28)
                    .accessibilityLabel(document.analysisRows.first?.value ?? "The element's picture")
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "photo")
                        .font(.system(size: 34, weight: .light))
                    Text("No picture in this file")
                        .font(.appBody)
                }
                .foregroundStyle(Color.appMuted)
            }
        }
    }

    // MARK: Inspector

    private var inspector: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    fullPromptSection
                    if !document.analysisRows.isEmpty { analysisSection }
                    sourceSection
                    rawJSONSection
                }
            }
            .scrollIndicators(.automatic)
            footer
                .padding(.top, 2)
        }
        .padding(18)
    }

    private var fullPromptSection: some View {
        InspectorSection("Full Prompt", showsRule: false) {
            ScrollView {
                Text(document.fullPrompt.isEmpty ? "No prompt in this file." : document.fullPrompt)
                    .font(.appBody)
                    .lineSpacing(3)
                    .foregroundStyle(document.fullPrompt.isEmpty ? Color.appMuted : Color.appSecondaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .frame(height: 130)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.appGround))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.appLine, lineWidth: 1))
        }
        // The copy button sits on the header row (a button can't live inside
        // the header's own fold button).
        .overlay(alignment: .topTrailing) {
            Button {
                actions.copyPrompt()
                withAnimation(.easeOut(duration: 0.15)) { copied = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    withAnimation(.easeOut(duration: 0.2)) { copied = false }
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.appIcon(11, weight: .semibold))
            }
            .buttonStyle(InspectorRoundButtonStyle(diameter: 28))
            .disabled(document.fullPrompt.isEmpty)
            .help(copied ? "Copied" : "Copy Prompt")
            .accessibilityLabel(copied ? "Copied" : "Copy Prompt")
        }
    }

    private var analysisSection: some View {
        InspectorSection("Analysis") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                ForEach(document.analysisRows, id: \.key) { row in
                    let colour = Color.segmentText(forAnalysisKey: row.key) ?? .appMuted
                    GridRow {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Circle()
                                .fill(colour)
                                .frame(width: 7, height: 7)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                            Text(row.label)
                                .font(.appSans(12, .bold))
                                .foregroundStyle(colour)
                        }
                        .frame(width: 76, alignment: .leading)
                        .gridColumnAlignment(.leading)

                        Text(row.value)
                            .font(.appCallout)
                            .lineSpacing(2)
                            .foregroundStyle(Color.appSecondaryText)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private var sourceSection: some View {
        InspectorSection("Source") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                sourceRow("Model", document.modelName ?? "Not recorded")
                sourceRow("Mode", document.mode.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Not recorded")
                sourceRow("Hint", document.hint.map { "“\($0)”" } ?? "None", secondary: true)
            }
        }
    }

    private func sourceRow(_ label: String, _ value: String, secondary: Bool = false) -> some View {
        GridRow {
            Text(label)
                .font(.appCallout)
                .foregroundStyle(Color.appMuted)
                .frame(width: 76, alignment: .leading)
            Text(value)
                .font(.appCallout)
                .foregroundStyle(secondary ? Color.appSecondaryText : Color.appPrimaryText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var rawJSONSection: some View {
        InspectorSection("Raw JSON", initiallyExpanded: false) {
            ScrollView([.vertical, .horizontal]) {
                Text(document.rawJSON)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.appSecondaryText)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 220)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.appGround))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.appLine, lineWidth: 1))
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().fill(Color.appLine).frame(height: 1)
            Text("Stack wrote this file. Explorer only reads it.")
                .font(.appCaption)
                .foregroundStyle(Color.appMuted)
            // The two lesser actions, then Open in Stack as the large main button.
            HStack(spacing: 10) {
                Button("Compare…", action: actions.compare)
                    .buttonStyle(InspectorChipButtonStyle(height: 44, fullWidth: true, horizontalPadding: 8))
                    .disabled(!actions.canCompare)
                    .help("Compare with another .aoe")
                Button("Save Image…", action: actions.saveImage)
                    .buttonStyle(InspectorChipButtonStyle(height: 44, fullWidth: true, horizontalPadding: 8))
                    .disabled(!actions.canSaveImage)
                    .help("Save the picture as a PNG")
            }
            Button("Open in Stack", action: actions.openInStack)
                .buttonStyle(InspectorChipButtonStyle(filled: true, height: 52, fullWidth: true, prominent: true))
                .help("Opens Stack on the web and shows this file in Finder: open it there with Analyze ▸ Open, or drop it in")
        }
    }
}
