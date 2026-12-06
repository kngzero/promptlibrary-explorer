import SwiftUI

/// An .aoe file (Art Official Element, written by Stack): the picture on the
/// stage; the inspector holds the prompt, Stack's analysis, the source fields
/// and the raw JSON. Open in Stack is the main action.
struct AoePageView: View {
    let document: AoeDocument
    let actions: AoeDocumentActions

    init(document: AoeDocument, viewModel: ExplorerViewModel) {
        self.document = document
        self.actions = AoeDocumentActions(document: document, viewModel: viewModel)
    }

    var body: some View {
        FilePageScaffold(
            url: document.url,
            badge: "AOE",
            subtitle: "Art Official Element · from Stack",
            footerNote: "Stack wrote this file. Explorer only reads it.",
            secondaryActions: [
                FilePageAction(title: "Compare…", help: "Compare with another .aoe", isEnabled: actions.canCompare, perform: actions.compare),
                FilePageAction(title: "Save Image…", help: "Save the picture as a PNG", isEnabled: actions.canSaveImage, perform: actions.saveImage),
            ],
            primaryAction: FilePageAction(
                title: "Open in Stack",
                help: "Opens Stack on the web and shows this file in Finder: open it there with Analyze ▸ Open, or drop it in",
                perform: actions.openInStack
            )
        ) {
            VStack(spacing: 14) {
                picture
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .taskStage()
                if !document.factsLine.isEmpty {
                    StageCaption(text: document.factsLine)
                }
            }
        } inspector: {
            InspectorSection("Full Prompt", showsRule: false) {
                InspectorTextBox(text: document.fullPrompt, placeholder: "No prompt in this file.")
            }
            .overlay(alignment: .topTrailing) {
                PageCopyButton(text: document.fullPrompt, help: "Copy Prompt")
            }
            if !document.analysisRows.isEmpty { analysisSection }
            InspectorSection("Source") {
                InspectorFactsGrid(rows: [
                    ("Model", document.modelName ?? "Not recorded"),
                    ("Mode", document.mode.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Not recorded"),
                    ("Hint", document.hint.map { "“\($0)”" } ?? "None"),
                ], labelWidth: 76)
            }
            RawJSONSection(text: document.rawJSON)
        }
    }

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
}
