import SwiftUI

// A short confirmation shown over everything, including the player.
@MainActor
final class Toast: ObservableObject {
    static let shared = Toast()

    @Published private(set) var message: String? = nil
    private var hide: Task<Void, Never>? = nil

    func show(_ text: String) {
        message = text
        UIAccessibility.post(notification: .announcement, argument: text)
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled { message = nil }
        }
    }
}

struct ToastView: View {
    @ObservedObject private var toast = Toast.shared

    var body: some View {
        ZStack {
            if let message = toast.message {
                Text(message)
                    .font(.inter(13, .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 40)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.1)))
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.top, 8)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: toast.message)
        .allowsHitTesting(false)
    }
}
