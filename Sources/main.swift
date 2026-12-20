import Cocoa
import SwiftUI
import CoreAudio
import AudioToolbox

struct BTOutputDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let name: String
    let uid: String
    var volume: Float
    var isMuted: Bool
    var preMuteVolume: Float
}

let kMultiOutputUID = "com.local.bt-volume-mixer.multi-output"
let kMultiOutputName = "Bluetooth Multi-Output"

func getStringProperty(_ deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
    var addr = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var cfStr: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &cfStr)
    guard status == noErr, let str = cfStr?.takeRetainedValue() else { return nil }
    return str as String
}

func getOutputChannelCount(_ deviceID: AudioDeviceID) -> Int {
    var addr = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreamConfiguration,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
    let ptr = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { ptr.deallocate() }
    guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, ptr) == noErr else { return 0 }
    let abl = UnsafeMutableAudioBufferListPointer(ptr.assumingMemoryBound(to: AudioBufferList.self))
    return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
}

func getTransportType(_ deviceID: AudioDeviceID) -> UInt32 {
    var addr = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyTransportType,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var transport: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &transport)
    return transport
}

func getAllDeviceIDs() -> [AudioDeviceID] {
    var addr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var propSize: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &propSize) == noErr else {
        return []
    }
    let count = Int(propSize) / MemoryLayout<AudioDeviceID>.size
    var ids = [AudioDeviceID](repeating: 0, count: count)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &propSize, &ids) == noErr else {
        return []
    }
    return ids
}

func getVolume(_ deviceID: AudioDeviceID) -> Float {
    var vol: Float32 = 0.5
    var size = UInt32(MemoryLayout<Float32>.size)

    var vAddr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )
    if AudioObjectHasProperty(deviceID, &vAddr) {
        if AudioObjectGetPropertyData(deviceID, &vAddr, 0, nil, &size, &vol) == noErr {
            return vol
        }
    }

    for elem: UInt32 in [0, 1, 2] {
        var sAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: elem
        )
        if AudioObjectHasProperty(deviceID, &sAddr) {
            if AudioObjectGetPropertyData(deviceID, &sAddr, 0, nil, &size, &vol) == noErr {
                return vol
            }
        }
    }
    return 0.5
}

func setVolume(_ deviceID: AudioDeviceID, volume: Float) {
    var vol: Float32 = max(0.0, min(1.0, volume))
    let size = UInt32(MemoryLayout<Float32>.size)

    var vAddr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )
    if AudioObjectHasProperty(deviceID, &vAddr) {
        if AudioObjectSetPropertyData(deviceID, &vAddr, 0, nil, size, &vol) == noErr {
            return
        }
    }

    for elem: UInt32 in [0, 1, 2] {
        var sAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: elem
        )
        if AudioObjectHasProperty(deviceID, &sAddr) {
            AudioObjectSetPropertyData(deviceID, &sAddr, 0, nil, size, &vol)
        }
    }
}

func listBluetoothOutputDevices() -> [BTOutputDevice] {
    var result: [BTOutputDevice] = []
    for id in getAllDeviceIDs() {
        guard getOutputChannelCount(id) > 0 else { continue }
        let transport = getTransportType(id)
        if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE {
            if let name = getStringProperty(id, selector: kAudioDevicePropertyDeviceNameCFString),
               let uid = getStringProperty(id, selector: kAudioDevicePropertyDeviceUID) {
                let vol = getVolume(id)
                result.append(BTOutputDevice(
                    id: id,
                    name: name,
                    uid: uid,
                    volume: vol,
                    isMuted: vol <= 0.001,
                    preMuteVolume: vol > 0.05 ? vol : 0.5
                ))
            }
        }
    }
    return result
}

func getDefaultOutputDeviceUID() -> String? {
    var addr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var devID: AudioDeviceID = 0
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID) == noErr else {
        return nil
    }
    return getStringProperty(devID, selector: kAudioDevicePropertyDeviceUID)
}

func combineAndActivateBluetoothOutputs() -> Bool {
    let btDevices = listBluetoothOutputDevices()
    guard btDevices.count >= 2 else { return false }

    for id in getAllDeviceIDs() {
        if let uid = getStringProperty(id, selector: kAudioDevicePropertyDeviceUID),
           uid == kMultiOutputUID || uid == "com.local.movie-multi-output-3bt" {
            AudioHardwareDestroyAggregateDevice(id)
        }
    }

    var subList: [[String: Any]] = []
    for (idx, dev) in btDevices.enumerated() {
        subList.append([
            kAudioSubDeviceUIDKey as String: dev.uid,
            kAudioSubDeviceDriftCompensationKey as String: idx == 0 ? 0 : 1
        ])
    }

    let desc: [String: Any] = [
        kAudioAggregateDeviceNameKey as String: kMultiOutputName,
        kAudioAggregateDeviceUIDKey as String: kMultiOutputUID,
        kAudioAggregateDeviceIsStackedKey as String: 1,
        kAudioAggregateDeviceIsPrivateKey as String: 0,
        kAudioAggregateDeviceMainSubDeviceKey as String: btDevices[0].uid,
        kAudioAggregateDeviceSubDeviceListKey as String: subList
    ]

    var aggID: AudioObjectID = 0
    let status = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &aggID)
    guard status == noErr, aggID != 0 else { return false }

    Thread.sleep(forTimeInterval: 0.25)

    var devID = aggID
    let propSize = UInt32(MemoryLayout<AudioDeviceID>.size)

    var outAddr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &outAddr, 0, nil, propSize, &devID)

    var sysAddr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &sysAddr, 0, nil, propSize, &devID)
    return true
}

class AudioMixerViewModel: ObservableObject {
    @Published var devices: [BTOutputDevice] = []
    @Published var masterVolume: Double = 0.5
    @Published var isMultiOutputActive: Bool = false

    func refresh() {
        let fetched = listBluetoothOutputDevices()
        self.devices = fetched
        if !fetched.isEmpty {
            let avg = fetched.map { Double($0.volume) }.reduce(0, +) / Double(fetched.count)
            self.masterVolume = avg
        } else {
            self.masterVolume = 0.5
        }
        let defUID = getDefaultOutputDeviceUID() ?? ""
        self.isMultiOutputActive = (defUID == kMultiOutputUID || defUID == "com.local.movie-multi-output-3bt")
    }

    func updateMaster(_ newVal: Double) {
        masterVolume = newVal
        let f = Float(newVal)
        for i in devices.indices {
            devices[i].volume = f
            devices[i].isMuted = f <= 0.001
            if f > 0.05 { devices[i].preMuteVolume = f }
            setVolume(devices[i].id, volume: f)
        }
    }

    func updateDeviceVolume(id: AudioDeviceID, volume: Double) {
        guard let idx = devices.firstIndex(where: { $0.id == id }) else { return }
        let f = Float(volume)
        devices[idx].volume = f
        devices[idx].isMuted = f <= 0.001
        if f > 0.05 { devices[idx].preMuteVolume = f }
        setVolume(id, volume: f)
        if !devices.isEmpty {
            masterVolume = devices.map { Double($0.volume) }.reduce(0, +) / Double(devices.count)
        }
    }

    func toggleMute(id: AudioDeviceID) {
        guard let idx = devices.firstIndex(where: { $0.id == id }) else { return }
        if devices[idx].isMuted {
            let restore = devices[idx].preMuteVolume > 0.05 ? devices[idx].preMuteVolume : 0.5
            devices[idx].isMuted = false
            devices[idx].volume = restore
            setVolume(id, volume: restore)
        } else {
            devices[idx].preMuteVolume = devices[idx].volume > 0.05 ? devices[idx].volume : 0.5
            devices[idx].isMuted = true
            devices[idx].volume = 0
            setVolume(id, volume: 0)
        }
        if !devices.isEmpty {
            masterVolume = devices.map { Double($0.volume) }.reduce(0, +) / Double(devices.count)
        }
    }

    func combineAll() {
        _ = combineAndActivateBluetoothOutputs()
        refresh()
    }
}

struct MixerPopoverView: View {
    @ObservedObject var vm: AudioMixerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "headphones")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text("Bluetooth Mixer")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                if vm.isMultiOutputActive {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("Multi-Output")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(Capsule())
                }
                Button(action: { vm.refresh() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)
                .help("Refresh devices")
            }

            if vm.devices.isEmpty {
                // Clean empty state
                VStack(spacing: 8) {
                    Image(systemName: "headphones.circle")
                        .font(.system(size: 32))
                        .foregroundColor(.secondary.opacity(0.7))
                    Text("No Bluetooth Audio Connected")
                        .font(.system(size: 13, weight: .medium))
                    Text("Connect earbuds or headphones via Bluetooth to control their volumes here.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .padding(.horizontal, 12)
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                // Master Volume Card
                if vm.devices.count >= 2 {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("All Devices")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            Text("\(Int(round(vm.masterVolume * 100)))%")
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { vm.masterVolume },
                                set: { vm.updateMaster($0) }
                            ),
                            in: 0...1
                        )
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Individual Devices
                VStack(spacing: 10) {
                    ForEach(vm.devices) { dev in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(dev.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer()
                                Text("\(Int(round(dev.volume * 100)))%")
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .foregroundColor(.secondary)
                                    .frame(width: 36, alignment: .trailing)
                            }
                            HStack(spacing: 8) {
                                Button(action: { vm.toggleMute(id: dev.id) }) {
                                    Image(systemName: dev.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                        .font(.system(size: 12))
                                        .foregroundColor(dev.isMuted ? .secondary : .primary)
                                        .frame(width: 22, height: 22)
                                        .background(Color.primary.opacity(0.07))
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)

                                Slider(
                                    value: Binding(
                                        get: { Double(dev.volume) },
                                        set: { vm.updateDeviceVolume(id: dev.id, volume: $0) }
                                    ),
                                    in: 0...1
                                )
                                .controlSize(.small)
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                // Combine Button
                if vm.devices.count >= 2 {
                    Button(action: { vm.combineAll() }) {
                        HStack(spacing: 6) {
                            Image(systemName: vm.isMultiOutputActive ? "checkmark.circle.fill" : "airplayaudio")
                                .font(.system(size: 12, weight: .semibold))
                            Text(vm.isMultiOutputActive ? "Multi-Output Active (Rebuild)" : "Play on All \(vm.devices.count) Devices")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                }
            }

            Divider()

            // Footer
            HStack {
                Button(action: {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Audio MIDI Setup.app"))
                }) {
                    Label("Audio MIDI Setup", systemImage: "slider.horizontal.3")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)

                Spacer()

                Button(action: { NSApp.terminate(nil) }) {
                    Text("Quit")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)
            }
            .padding(.top, 2)
        }
        .padding(16)
        .frame(width: 310)
    }
}

func isBluetoothPoweredOn() -> Bool {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
    task.arguments = ["SPBluetoothDataType"]
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    do {
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        if let output = String(data: data, encoding: .utf8) {
            return output.contains("State: On")
        }
    } catch {}
    return true
}

class AppDelegate: NSObject, NSApplicationDelegate {
    let statusAutosaveName = "BTVolumeMixerStatusItem"
    let prefPosKey = "NSStatusItem Preferred Position BTVolumeMixerStatusItem"
    let defaultPos: Float = 360.0

    var statusItem: NSStatusItem?
    var popover: NSPopover!
    var btPollTimer: Timer?
    var savedPosition: Float = 360.0
    let btCheckQueue = DispatchQueue(label: "com.local.BluetoothVolumeMixer.btCheck", qos: .utility)
    let viewModel = AudioMixerViewModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let existing = UserDefaults.standard.object(forKey: prefPosKey) as? NSNumber,
           existing.floatValue > 0 && existing.floatValue < 450 {
            savedPosition = existing.floatValue
        }

        let hostingController = NSHostingController(rootView: MixerPopoverView(vm: viewModel))
        if #available(macOS 13.0, *) {
            hostingController.sizingOptions = .preferredContentSize
        }

        popover = NSPopover()
        popover.contentViewController = hostingController
        popover.behavior = .transient
        popover.animates = true

        checkBluetoothState()
        btPollTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.checkBluetoothState()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    func showStatusItem() {
        guard statusItem == nil else { return }
        UserDefaults.standard.set(savedPosition, forKey: prefPosKey)
        UserDefaults.standard.set(true, forKey: "NSStatusItem Visible \(statusAutosaveName)")
        UserDefaults.standard.synchronize()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = statusAutosaveName
        item.isVisible = true

        if let btn = item.button {
            if let img = NSImage(systemSymbolName: "headphones", accessibilityDescription: "Bluetooth Volume Mixer") {
                img.isTemplate = true
                btn.image = img
            } else {
                btn.title = "🎧"
            }
            btn.toolTip = "Bluetooth Volume Mixer"
            btn.action = #selector(togglePopover(_:))
            btn.target = self
        }
        statusItem = item
    }

    func hideStatusItem() {
        if popover.isShown {
            popover.performClose(nil)
        }
        guard let item = statusItem else { return }
        if let current = UserDefaults.standard.object(forKey: prefPosKey) as? NSNumber,
           current.floatValue > 0 && current.floatValue < 450 {
            savedPosition = current.floatValue
        }
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
    }

    @objc func handleWake() {
        checkBluetoothState()
    }

    func checkBluetoothState() {
        btCheckQueue.async { [weak self] in
            let isOn = isBluetoothPoweredOn()
            DispatchQueue.main.async {
                guard let self = self else { return }
                if isOn {
                    self.showStatusItem()
                } else {
                    self.hideStatusItem()
                }
            }
        }
    }

    @objc func togglePopover(_ sender: AnyObject?) {
        guard let btn = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            viewModel.refresh()
            popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
