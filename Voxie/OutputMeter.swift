import CoreAudio
import Foundation
import Accelerate
import Synchronization

// Keep the audio callback independent of SwiftUI and the main actor.
nonisolated final class Envelope: Sendable {
    let peak = Atomic<UInt32>(0)

    func measure(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        for buffer in buffers {
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride
            guard count > 0, let data = buffer.mData else { continue }
            var rms: Float = 0
            vDSP_rmsqv(data.assumingMemoryBound(to: Float.self), 1, &rms, vDSP_Length(count))
            if rms.isFinite { peak.max(rms.bitPattern, ordering: .relaxed) }
        }
    }

    func takeDecibels() -> Double {
        let rms = Float(bitPattern: peak.exchange(0, ordering: .relaxed))
        return 20 * log10(max(0.00001, Double(rms)))
    }

    func callback() -> AudioDeviceIOBlock {
        { [self] _, input, _, _, _ in measure(input) }
    }
}

@MainActor final class OutputMeter {
    private var tap = AudioObjectID(0)
    private var device = AudioObjectID(0)
    private var proc: AudioDeviceIOProcID?
    private var polling: Task<Void, Never>?

    func start(update: @escaping @MainActor (Double) -> Void) -> Bool {
        stop()
        let description = CATapDescription(stereoMixdownOfProcesses: [])
        description.name = "Voxie · Bionic playback"
        description.isPrivate = true
        description.isExclusive = false
        description.isProcessRestoreEnabled = true
        description.bundleIDs = ["ai.elementlabs.bionic", "ai.elementlabs.bionic.helper",
                                 "ai.elementlabs.bionic.helper.Renderer", "ai.elementlabs.bionic.helper.GPU"]
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return false }
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Voxie playback meter",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]]
        ]
        let envelope = Envelope()
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &device) == noErr,
              AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil, envelope.callback()) == noErr,
              let proc, AudioDeviceStart(device, proc) == noErr else {
            stop()
            return false
        }
        polling = Task {
            while !Task.isCancelled {
                let db = envelope.takeDecibels()
                update(min(1, max(0, (db + 52) / 44)))
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        return true
    }

    func stop() {
        polling?.cancel()
        polling = nil
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
            self.proc = nil
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
}
