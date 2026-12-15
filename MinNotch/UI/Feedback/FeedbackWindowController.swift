import AppKit
import SwiftUI

/// The Send Feedback window, from the menu bar icon's menu and Settings > About. A plain window,
/// brought forward explicitly because this accessory app is never active on its own.
@MainActor
final class FeedbackWindowController: NSObject, NSWindowDelegate {
    private let service: FeedbackService
    private var window: NSWindow?

    init(service: FeedbackService) {
        self.service = service
    }

    func show() {
        service.reset()
        if window == nil { window = makeWindow() }
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 440, height: 380),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Send Feedback"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: FeedbackView(service: service) { [weak window] in window?.close() })
        window.center()
        return window
    }
}

struct FeedbackView: View {
    @Bindable var service: FeedbackService
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if service.state == .sent {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.green)
                    Text("Thanks, it's sent.")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Every message is read.")
                        .foregroundStyle(.secondary)
                    Button("Close", action: close)
                        .keyboardShortcut(.defaultAction)
                        .padding(.top, 6)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                Text("What's working, what isn't, or what you'd like MiniNotch to do.")
                    .foregroundStyle(.secondary)

                TextEditor(text: $service.message)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
                    .frame(minHeight: 150)

                TextField("Email, only if you'd like a reply", text: $service.email)
                    .textFieldStyle(.roundedBorder)

                Toggle(isOn: $service.includesVersions) {
                    Text("Include MiniNotch \(FeedbackService.appVersion) and \(FeedbackService.macOSVersion)")
                }
                .toggleStyle(.checkbox)

                HStack {
                    if service.state == .failed {
                        Label("Couldn't send. Check your connection and try again.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .font(.system(size: 12))
                    }
                    Spacer()
                    if service.state == .sending { ProgressView().controlSize(.small) }
                    Button("Cancel", action: close)
                        .keyboardShortcut(.cancelAction)
                    Button("Send") { service.send() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!service.canSend)
                }
            }
        }
        .padding(20)
        .frame(width: 440, height: 380)
    }
}
