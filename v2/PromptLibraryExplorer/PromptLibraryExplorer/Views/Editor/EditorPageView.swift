import SwiftUI

/// Edit ▸ Edit Image… (context menu, details panel, the lightbox's Edit button): a full
/// page over the content browser and the details panel, like Compare and Similar
/// Images — the sidebar stays and the browser keeps running underneath.
///
/// Non-destructive: Done saves a recipe (one undoable step in the app's history);
/// the file on disk is never changed. Esc / Cancel discards the session's changes
/// (asking first when there are any). ⌘Z / ⇧⌘Z undo inside the session.
/// On the ground, as in the design: the header (Compare, Revert, Undo / Redo), the
/// stage, and the inspector panel (the tool pill, the tool's sections, Cancel / Done). The title bar's one button shows / hides the inspector
/// (`EditorSession.isInspectorVisible`).
struct EditorPageView: View {
    @Environment(ExplorerViewModel.self) private var vm
    let session: EditorSession

    var body: some View {
        VStack(spacing: 12) {
            TaskPageHeader(systemImage: "slider.horizontal.3", title: "Edit Image", subtitle: subtitle) {
                HStack(spacing: AppSpacing.sm) {
                    HoldToCompareButton(session: session)
                    Button { session.revertToOriginal() } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.appIcon(14, weight: .medium))
                    }
                    .buttonStyle(InspectorRoundButtonStyle(diameter: 34))
                    .disabled(session.recipe.isIdentity || session.baseImage == nil)
                    .help("Revert to Original: remove every edit (crop, rotation, adjustments). Undoable until you close the editor.")
                    .accessibilityLabel("Revert to original")
                    Rectangle().fill(Color.appLine).frame(width: 1, height: 20)
                        .padding(.horizontal, AppSpacing.xxs)
                        .accessibilityHidden(true)
                    // ⌘Z / ⇧⌘Z are owned by the key monitor (no key equivalents here).
                    Button { session.undo() } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.appIcon(14, weight: .medium))
                    }
                    .buttonStyle(InspectorRoundButtonStyle(diameter: 34))
                    .disabled(!session.canUndo)
                    .help("Undo (⌘Z)")
                    .accessibilityLabel("Undo")
                    Button { session.redo() } label: {
                        Image(systemName: "arrow.uturn.forward")
                            .font(.appIcon(14, weight: .medium))
                    }
                    .buttonStyle(InspectorRoundButtonStyle(diameter: 34))
                    .disabled(!session.canRedo)
                    .help("Redo (⇧⌘Z)")
                    .accessibilityLabel("Redo")
                }
            }
            HStack(spacing: 12) {
                EditorCanvasView(session: session)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .taskStage()
                if session.isInspectorVisible {
                    EditorInspectorView(session: session)
                        .frame(width: 270)
                        .frame(maxHeight: .infinity)
                        .v2Panel()
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: session.isInspectorVisible)
        }
        .padding(.top, 4)
        .background(Color.appGround)
        .task(id: session.id) {
            if session.baseImage == nil { await session.load() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Edit Image")
    }

    private var subtitle: String {
        var parts = [session.name]
        if session.isDirty { parts.append("Unsaved changes") }
        return parts.joined(separator: " · ")
    }
}

/// Press and hold to see the original; release to see the edit.
struct HoldToCompareButton: View {
    @Bindable var session: EditorSession
    @State private var isPressed = false

    var body: some View {
        Image(systemName: "square.split.2x1")
            .font(.appIcon(14, weight: .medium))
            .foregroundStyle(session.isComparing ? Color.appChosenInk : Color.appPrimaryText)
            .frame(width: 34, height: 34)
            .background(Circle().fill(session.isComparing ? Color.appChosen : Color.appPill))
            .overlay(Circle().strokeBorder(session.isComparing ? Color.clear : Color.appLine, lineWidth: 1))
            .contentShape(Circle())
            .opacity(session.baseImage == nil ? 0.35 : 1)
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
