import SwiftUI

struct VoiceCircle: View {
    let level: Double
    let phase: Conversation.Phase
    var mini = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            let diameter = min(space.size.width, space.size.height)
            let resting = mini ? 0.66 : 0.56
            Circle()
                .fill(Color(.sRGB, red: 65 / 255, green: 105 / 255, blue: 225 / 255))
                .frame(width: diameter, height: diameter)
                .scaleEffect(resting * (1 + level * (reduceMotion ? 0.04 : 0.28)))
                .animation(.smooth(duration: reduceMotion ? 0.25 : 0.18), value: level)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement()
        .accessibilityLabel(phase == .playing ? "Bionic volume" : "Microphone level")
        .accessibilityValue(level.formatted(.percent.precision(.fractionLength(0))))
    }
}

struct ContentView: View {
    @State private var chat = Conversation()
    @State private var miniPanel = MiniPanel()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "cpu")
                Text(chat.modelName.isEmpty ? "Select a Bionic chat" : chat.modelName)
                    .lineLimit(1).truncationMode(.middle).help([chat.modelName, chat.target].filter { !$0.isEmpty }.joined(separator: " · "))
            }
            .font(.callout.weight(.medium)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 18)

            VoiceCircle(level: chat.level, phase: chat.phase)

            if !chat.permission {
                Button("Allow Accessibility…") { Bionic.requestAccess() }
            }
            if let error = chat.error {
                Text(error).foregroundStyle(.orange).textSelection(.enabled)
            } else if chat.meterUnavailable {
                Text("No playback level detected. Check Voxie’s system audio permission.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if [.waiting, .decoding, .checking].contains(chat.phase) {
                    ProgressView().controlSize(.small)
                }
                Text(chat.phase.rawValue).font(.headline)
            }.frame(height: 32)

            VoiceControls(chat: chat).padding(.vertical, 16)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 22).padding(.bottom, 18)
        .frame(width: 320, height: 400)
        .background(Color(red: 0.035, green: 0.019, blue: 0.041).ignoresSafeArea())
        .overlay(alignment: .bottomTrailing) {
            Button { miniPanel.show(chat) } label: {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("Enter Mini Mode").help("Enter Mini Mode")
                .padding(12)
        }
        .preferredColorScheme(.dark)
        .task {
            while !Task.isCancelled {
                chat.refresh()
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in chat.stop() }
        .background(WindowReader { miniPanel.attach($0, chat: chat) })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window = note.object as? NSWindow, window === miniPanel.standard { chat.stop() }
        }
    }
}

struct VoiceControls: View {
    let chat: Conversation
    var mini = false
    private var idle: Bool { chat.phase == .idle }

    var body: some View {
        HStack(spacing: mini ? 10 : 24) {
            if chat.phase == .listening {
                Button("Send now", systemImage: "arrow.up", action: chat.submit)
                    .labelStyle(.iconOnly).help("Send now")
                    .frame(width: mini ? 26 : 40, height: mini ? 26 : 40).background(.white.opacity(0.14), in: Circle())
            }
            Button {
                if idle { chat.start() } else { chat.stop() }
            } label: {
                Image(systemName: idle ? "mic.fill" : "xmark")
                    .font(.system(size: mini ? 13 : 22, weight: .semibold))
                    .foregroundStyle(idle ? Color.black : .white)
                    .frame(width: mini ? 32 : 58, height: mini ? 32 : 58)
                    .background(idle ? Color.white : Color(red: 1, green: 0.37, blue: 0.34), in: Circle())
                    .contentShape(Circle())
            }.help(idle ? "Start voice chat" : "Stop")
                .accessibilityLabel(idle ? "Start voice chat" : "Stop")
        }.font(mini ? .callout : .title2).buttonStyle(.plain)
    }
}
