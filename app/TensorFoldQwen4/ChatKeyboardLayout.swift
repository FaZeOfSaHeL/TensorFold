import SwiftUI

/// The bottom inset belongs to the flexible chat viewport. SwiftUI accounts for
/// the docked keyboard, including changes to the prediction and emoji rows.
struct ChatKeyboardLayout<Composer: View>: ViewModifier {
    let focused: Bool
    let isDualPane: Bool
    let composer: Composer

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                composer
                    .frame(maxWidth: .infinity)
                    .background(Color(uiColor: .systemBackground))
            }
            .toolbarVisibility(focused && !isDualPane ? .hidden : .automatic, for: .tabBar)
    }
}

/// Keep the text field stable as it grows so that selection and marked text survive.
struct ChatInputPanel<Controls: View>: View {
    let placeholder: String
    @Binding var text: String
    let focus: FocusState<Bool>.Binding
    let disabled: Bool
    let onCommandReturn: () -> Bool
    let controls: Controls
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var typeSize

    private var compact: Bool { verticalSize == .compact && focus.wrappedValue }
    private var lines: Int {
        if compact { return typeSize.isAccessibilitySize ? 1 : 2 }
        if typeSize.isAccessibilitySize { return 2 }
        return focus.wrappedValue ? 3 : 5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 1 : 5) {
            TextField(placeholder, text: $text, axis: .vertical)
                .focused(focus)
                .textFieldStyle(.plain)
                .lineLimit(1...lines)
                .padding(.horizontal, 10).padding(.top, compact ? 2 : 6)
                .disabled(disabled)
                .accessibilityIdentifier("chat.draft")
                .onKeyPress(keys: [.return]) { key in
                    guard key.modifiers.contains(.command) else { return .ignored }
                    return onCommandReturn() ? .handled : .ignored
                }
            controls.font(.title3).buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, compact ? 4 : 10)
        .modifier(FoldGlass())
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(Color.secondary.opacity(0.14)))
        .padding(.horizontal, 12).padding(.bottom, compact ? 3 : 6)
    }
}

private struct FoldGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) var opaque
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        if opaque {
            content.background(Color(uiColor: .secondarySystemBackground), in: shape)
        } else if #available(iOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}
