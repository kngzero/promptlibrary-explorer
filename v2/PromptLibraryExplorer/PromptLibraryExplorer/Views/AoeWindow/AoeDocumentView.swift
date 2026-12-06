import SwiftUI

/// The title bar's centred identity: an AOE file badge, the file name and
/// "Art Official Element · from Stack".
struct AoeTitleIdentity: View {
    let fileName: String

    var body: some View {
        HStack(spacing: 10) {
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
            VStack(alignment: .leading, spacing: 1) {
                Text(fileName)
                    .font(.appSans(13, .bold))
                    .foregroundStyle(Color.appPrimaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("Art Official Element · from Stack")
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: 420)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// The .aoe window's content: the picture on black, and an inspector with the
/// prompt, Stack's analysis, the source fields and the raw JSON.
struct AoeDocumentView: View {
    let document: AoeDocument
    let actions: AoeDocumentActions

    @State private var copied = false

    var body: some View {
        HStack(spacing: 0) {
            picture
            inspector
        }
        .frame(minWidth: 900, minHeight: 560)
        .background(Color.appGround)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.appLine).frame(height: 1).accessibilityHidden(true)
        }
    }

    // MARK: Picture

    private var picture: some View {
        VStack(spacing: 16) {
            if let image = document.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(document.analysisRows.first?.value ?? "The element's picture")
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "photo")
                        .font(.system(size: 34, weight: .light))
                    Text("No picture in this file")
                        .font(.appBody)
                }
                .foregroundStyle(Color.appMuted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !document.factsLine.isEmpty {
                Text(document.factsLine)
                    .font(.appCallout)
                    .foregroundStyle(Color.appMuted)
                    .textSelection(.enabled)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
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
        .padding(.horizontal, 20)
        .padding(.top, 2)
        .padding(.bottom, 18)
        .frame(width: 420)
        .frame(maxHeight: .infinity)
        .background(Color.appBackground)
        .overlay(alignment: .leading) {
            Rectangle().fill(Color.appLine).frame(width: 1).accessibilityHidden(true)
        }
    }

    private var fullPromptSection: some View {
        InspectorSection("Full Prompt", showsRule: false, displayHeader: true) {
            ScrollView {
                Text(document.fullPrompt.isEmpty ? "No prompt in this file." : document.fullPrompt)
                    .font(.appBody)
                    .lineSpacing(3)
                    .foregroundStyle(document.fullPrompt.isEmpty ? Color.appMuted : Color.appSecondaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .frame(height: 150)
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
            .padding(.top, 10)
        }
    }

    private var analysisSection: some View {
        InspectorSection("Analysis", displayHeader: true) {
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
                        .frame(width: 86, alignment: .leading)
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
        InspectorSection("Source", displayHeader: true) {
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
                .frame(width: 86, alignment: .leading)
            Text(value)
                .font(.appCallout)
                .foregroundStyle(secondary ? Color.appSecondaryText : Color.appPrimaryText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var rawJSONSection: some View {
        InspectorSection("Raw JSON", displayHeader: true, initiallyExpanded: false) {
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
                .font(.appFootnote)
                .foregroundStyle(Color.appMuted)
            HStack(spacing: AppSpacing.sm) {
                Button("Compare…", action: actions.compare)
                    .buttonStyle(InspectorChipButtonStyle(height: 38, fullWidth: true))
                    .disabled(!actions.canCompare)
                    .help("Compare with another .aoe")
                Button("Save Image…", action: actions.saveImage)
                    .buttonStyle(InspectorChipButtonStyle(height: 38, fullWidth: true))
                    .disabled(!actions.canSaveImage)
                    .help("Save the picture as a PNG")
                Button("Open in Stack", action: actions.openInStack)
                    .buttonStyle(InspectorChipButtonStyle(filled: true, height: 38, fullWidth: true))
                    .help("Opens Stack on the web and shows this file in Finder: open it there with Analyze ▸ Open, or drop it in")
            }
        }
    }
}
