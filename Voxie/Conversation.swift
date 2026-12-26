import Foundation
import AVFoundation
import Observation

struct Problem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

@MainActor @Observable final class Conversation {
    enum Phase: String {
        case idle = "Ready", checking = "Connecting", listening = "Listening", decoding = "Transcribing", waiting = "Thinking", playing = "Speaking"
    }
    var phase = Phase.idle
    private var control: Bionic.VoiceControl?
    var target = ""
    var modelName = ""
    var permission = false
    private let output = OutputMeter()
    var meterUnavailable = false

    func refresh() {
        permission = Bionic.trusted
        guard permission, let selected = try? Bionic.selected() else {
            if phase == .idle { target = ""; modelName = "" }
            return
        }
        if phase == .idle { target = selected.title }
        if let model = selected.modelName { modelName = model }
        else if phase == .idle { modelName = "Model unavailable" }
    }
    var error: String?
    var level = 0.0
    private var task: Task<Void, Never>?
    private var microphone: AVAudioEngine?
    private var finish = false

    func stop() {
        task?.cancel()
        task = nil
        output.stop()
        control?.stop()
        control = nil
        if let microphone { stopMeter(microphone) }
        phase = .idle
        level = 0
    }

    func submit() { finish = true }

    func start() {
        guard phase == .idle else { return }
        meterUnavailable = false
        error = nil
        phase = .checking
        task = Task {
            do {
                try Task.checkCancellation()
                var destination = try Bionic.selected()
                target = destination.title
                modelName = destination.modelName ?? "Model unavailable"
                try destination.ensureReady()
                let speech = Bionic.VoiceControl()
                control = speech
                guard await AVCaptureDevice.requestAccess(for: .audio) else {
                    throw Problem("Allow Voxie in System Settings → Privacy & Security → Microphone.")
                }
                while !Task.isCancelled {
                    phase = .checking
                    let question = try await destination.dictate(speech) {
                        try await self.monitorPause(in: destination)
                        self.phase = .decoding
                    }
                    try Task.checkCancellation()
                    phase = .waiting
                    destination = try await destination.submitDraft(question)
                    target = destination.title
                    let response = try await destination.completedReply(to: question)
                    target = destination.title
                    try Task.checkCancellation()
                    phase = .playing
                    var detected = false
                    let started = output.start { value in
                        if value > 0 { detected = true }
                        self.level = value
                    }
                    try await destination.read(response, control:speech)
                    output.stop()
                    level = 0
                    meterUnavailable = !started || !detected
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            if !Task.isCancelled { stop() }
        }
    }

    // Stop and cancellation may both run cleanup. Only the owning turn
    // can remove its tap, even if another turn has already started.
    private func stopMeter(_ engine: AVAudioEngine) {
        guard microphone === engine else { return }
        microphone = nil
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        level = 0
    }

    private func monitorPause(in destination: Bionic) async throws {
        try Task.checkCancellation()
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, format.commonFormat == .pcmFormatFloat32 else {
            throw Problem("Check the selected microphone in Sound settings.")
        }
        let envelope = Envelope()
        try node.installAudioTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            buffer.withUnsafeAudioBufferList { envelope.measure($0) }
        }
        microphone = engine
        defer { stopMeter(engine) }
        try engine.start()
        finish = false
        phase = .listening
        var lastSpeech = ContinuousClock.now
        var voiced = 0
        var check = ContinuousClock.now
        let started = ContinuousClock.now
        while !finish {
            try await Task.sleep(for:.milliseconds(50))
            try Task.checkCancellation()
            let now = ContinuousClock.now
            if now >= check {
                try destination.confirm()
                check = now + .milliseconds(500)
            }
            if (voiced < 4 && now - started >= .seconds(15)) || now - started >= .seconds(60) {
                throw Problem("Microphone timed out. Nothing sent.")
            }
            guard engine.isRunning else { throw Problem("The microphone disconnected.") }
            let power = envelope.takeDecibels()
            level = min(1,max(0,(power+48)/34))
            if power > -42 {
                voiced += 1
                lastSpeech = now
            }
            if voiced >= 4 && now - lastSpeech > .milliseconds(1250) { break }
        }
    }
}
