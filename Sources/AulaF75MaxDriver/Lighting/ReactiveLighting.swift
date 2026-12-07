import AulaCore
import CoreAudio
import Darwin
import Foundation

enum ReactiveLightingMode: String, CaseIterable, Sendable {
    case music
    case cpu

    @MainActor var title: String {
        switch self {
        case .music: L10n.text("Music")
        case .cpu: L10n.text("CPU Load")
        }
    }
}

struct CPULoadSampler {
    private var previous: [UInt32]?

    mutating func sample() -> Double? {
        var stats = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = [stats.cpu_ticks.0, stats.cpu_ticks.1, stats.cpu_ticks.2, stats.cpu_ticks.3]
        defer { previous = ticks }
        guard let previous else { return nil }
        let change = zip(ticks, previous).map { Double($0 &- $1) }
        let total = change.reduce(0, +)
        guard total > 0 else { return nil }
        return 1 - change[Int(CPU_STATE_IDLE)] / total
    }
}

final class SystemAudioCapture {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var callback: AudioDeviceIOProcID?
    private var started = false
    let pcm: MusicPCMBuffer
    let sampleRate: Double

    @available(macOS 14.2, *)
    init() throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var newTap = AudioObjectID(kAudioObjectUnknown)
        try Self.check(AudioHardwareCreateProcessTap(description, &newTap))
        do {
            var formatAddress = AudioObjectPropertyAddress(
                mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            var format = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try Self.check(AudioObjectGetPropertyData(newTap, &formatAddress, 0, nil, &size, &format))
            guard format.mFormatID == kAudioFormatLinearPCM,
                  format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  format.mBitsPerChannel == 32,
                  (1...2).contains(format.mChannelsPerFrame),
                  (8_000...384_000).contains(format.mSampleRate) else {
                throw CaptureError(status: kAudioHardwareUnsupportedOperationError)
            }
            sampleRate = format.mSampleRate
            pcm = MusicPCMBuffer(capacity: Int(sampleRate * 0.12))
        } catch {
            AudioHardwareDestroyProcessTap(newTap)
            throw error
        }
        tap = newTap

        do {
            let properties: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Aula Music Lighting",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
                kAudioAggregateDeviceTapAutoStartKey: true
            ]
            try Self.check(AudioHardwareCreateAggregateDevice(properties as CFDictionary, &device))
            try Self.check(AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { [pcm] _, input, _, _, _ in
                let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
                guard let first = buffers.first, let data = first.mData else { return }
                let left = UnsafePointer(data.assumingMemoryBound(to: Float.self))
                let channels = Int(first.mNumberChannels)
                let samples = Int(first.mDataByteSize) / MemoryLayout<Float>.stride
                if channels == 2 {
                    pcm.append(left: left, right: left + 1, frames: samples / 2, stride: 2)
                } else if channels == 1 {
                    if buffers.count > 1, let data = buffers[1].mData {
                        let right = UnsafePointer(data.assumingMemoryBound(to: Float.self))
                        let frames = min(samples, Int(buffers[1].mDataByteSize) / MemoryLayout<Float>.stride)
                        pcm.append(left: left, right: right, frames: frames, stride: 1)
                    } else {
                        pcm.append(left: left, right: nil, frames: samples, stride: 1)
                    }
                }
            })
            try Self.check(AudioDeviceStart(device, callback))
            started = true
        } catch {
            close()
            throw error
        }
    }

    deinit { close() }

    private func close() {
        if let callback {
            if started { AudioDeviceStop(device, callback) }
            AudioDeviceDestroyIOProcID(device, callback)
            self.callback = nil
        }
        if device != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(device)
            device = kAudioObjectUnknown
        }
        if #available(macOS 14.2, *), tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = kAudioObjectUnknown
        }
    }

    private static func check(_ status: OSStatus) throws {
        if status != noErr { throw CaptureError(status: status) }
    }

    struct CaptureError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            "System audio capture failed (\(status)). Check System Audio Recording permission in System Settings."
        }
    }
}
