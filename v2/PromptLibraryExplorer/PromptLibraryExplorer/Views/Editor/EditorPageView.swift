import SwiftUI

/// Edit ▸ Edit Image… (context menu, details panel, the lightbox's Edit button): a full
/// page over the content browser and the details panel, like Compare and Similar
/// Images — the sidebar stays and the browser keeps running underneath.
///
/// Non-destructive: Done saves a recipe (one undoable step in the app's history);
/// the file on disk is never changed. Esc / Cancel discards the session's changes
/// (asking first when there are any). ⌘Z / ⇧⌘Z undo inside the session.
/// The header holds Undo / Redo; the inspector holds the tool pill, the tool's
/// sections and Cancel / Done. The title bar's one button shows / hides the inspector
/// (`EditorSession.isInspectorVisible`).
struct EditorPageView: View {
    @Environment(ExplorerViewModel.self) private var vm
    let session: EditorSession

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().background(Color.appBorder)
            HStack(spacing: 0) {
                EditorCanvasView(session: session)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if session.isInspectorVisible {
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.appBorder).frame(width: 1)
                        EditorInspectorView(session: session)
                            .frame(width: 280)
                            .background(Color.appSurface.opacity(0.6))
                    }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: session.isInspectorVisible)
        }
        .background(Color.appBackground)
        .task(id: session.id) {
            if session.baseImage == nil { await session.load() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Edit Image")
    }

    private var header: some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: "slider.horizontal.below.rectangle")
                .font(.appIcon(15, weight: .semibold))
                .foregroundStyle(Color.appAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text("Edit Image")
                    .font(.appTitle)
                    .foregroundStyle(Color.appPrimaryText)
                Text(subtitle)
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: AppSpacing.lg)
            // ⌘Z / ⇧⌘Z are owned by the key monitor (no key equivalents here).
            Button { session.undo() } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.appIcon(13, weight: .medium))
            }
            .buttonStyle(InspectorRoundButtonStyle())
            .disabled(!session.canUndo)
            .help("Undo (⌘Z)")
            .accessibilityLabel("Undo")
            Button { session.redo() } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.appIcon(13, weight: .medium))
            }
            .buttonStyle(InspectorRoundButtonStyle())
            .disabled(!session.canRedo)
            .help("Redo (⇧⌘Z)")
            .accessibilityLabel("Redo")
        }
        .padding(.horizontal, AppSpacing.xl)
        .padding(.vertical, AppSpacing.md)
        .background(Color.appSurface)
    }

    private var subtitle: String {
        var parts = [session.name]
        let size = session.outputSize
        if size.width > 0 { parts.append("\(Int(size.width)) × \(Int(size.height)) px") }
        parts.append(session.isDirty ? "Unsaved changes" : "Non-destructive: the original file is never changed")
        return parts.joined(separator: " · ")
    }
}

/// Tool picker, undo / redo, hold-to-compare and Revert to Original in one row.
/// No longer shown by the page (its pieces moved to the header and the inspector).
struct EditorToolbar: View {
    @Environment(ExplorerViewModel.self) private var vm
    @Bindable var session: EditorSession

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            Picker("Tool", selection: $session.tool) {
                ForEach(EditorTool.allCases) { tool in
                    Label(tool.title, systemImage: tool.systemImage).tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel("Editing tool")

            Divider().frame(height: 18)

            Button { session.undo() } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.appIcon(13, weight: .medium))
            }
            .buttonStyle(AppIconButtonStyle())
            .disabled(!session.canUndo)
            .help("Undo (⌘Z)")
            .accessibilityLabel("Undo")

            Button { session.redo() } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.appIcon(13, weight: .medium))
            }
            .buttonStyle(AppIconButtonStyle())
            .disabled(!session.canRedo)
            .help("Redo (⇧⌘Z)")
            .accessibilityLabel("Redo")

            Spacer(minLength: AppSpacing.lg)

            HoldToCompareButton(session: session)

            Button {
                session.revertToOriginal()
            } label: {
                Label("Revert to Original", systemImage: "arrow.counterclockwise")
                    .font(.appCaption)
            }
            .buttonStyle(AppLabeledButtonStyle(height: 26, horizontalPadding: AppSpacing.md))
            .disabled(session.recipe.isIdentity)
            .help("Remove every edit (crop, rotation, adjustments). Undoable until you close the editor.")
        }
    }
}

/// Press and hold to see the original; release to see the edit.
struct HoldToCompareButton: View {
    @Bindable var session: EditorSession
    @State private var isPressed = false

    var body: some View {
        Label("Compare", systemImage: "square.split.2x1")
            .font(.appSans(12, .semibold))
            .lineLimit(1)
            .foregroundStyle(session.isComparing ? Color.appChosenInk : Color.appPrimaryText)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Capsule().fill(session.isComparing ? Color.appChosen : Color.clear))
            .overlay(Capsule().strokeBorder(session.isComparing ? Color.clear : Color.appBorder, lineWidth: 1))
            .contentShape(Capsule())
            .fixedSize()
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !session.isComparing { session.isComparing = true } }
                    .onEnded { _ in session.isComparing = false }
            )
            .help("Hold to see the original")
            .accessibilityLabel("Compare with original")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { session.isComparing.toggle() }
            .disabled(session.baseImage == nil)
    }
}
