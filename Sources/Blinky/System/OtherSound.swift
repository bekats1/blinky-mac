import AppKit
import AudioToolbox
import CoreAudio
import BlinkyCore
import os

/// Whether other apps are making sound, and how loud the Mac is. Reads only whether an app's sound is on, never the
/// sound itself, so macOS asks for no permission.
enum OtherSound {
    /// The other processes that have their sound on.
    static func sources() -> Set<pid_t> {
        let own = ProcessInfo.processInfo.processIdentifier
        return Set(objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).compactMap { process in
            guard value(process, kAudioProcessPropertyIsRunningOutput, or: UInt32(0)) == 1 else { return nil }
            let pid = value(process, kAudioProcessPropertyPID, or: pid_t(0))
            return pid == own || pid == 0 || !SoundGuard.canPlayMusic(executable(of: pid)) ? nil : pid
        })
    }

    /// Those that play music or a film, and not just any sound: a player, or a browser with such a site.
    /// Looks at the browser's tabs, so not for the main thread.
    static func entertainment(among sources: Set<pid_t>) -> Set<pid_t> {
        verdicts.withLock { known in known = known.filter { sources.contains($0.key) } }
        return sources.filter { source in
            let now = ProcessInfo.processInfo.systemUptime
            let before = verdicts.withLock { $0[source] }
            if let before, now - before.at < 1 { return before.plays }
            let plays = isEntertainment(source) ?? before?.plays ?? false
            verdicts.withLock { $0[source] = (plays, now) }
            return plays
        }
    }

    /// What each source was found to play, and when. Looked at again every second, as long as its sound is on.
    private static let verdicts = OSAllocatedUnfairLock<[pid_t: (plays: Bool, at: TimeInterval)]>(initialState: [:])

    /// nil when it can't be told now: the browser is on another desktop.
    private static func isEntertainment(_ source: pid_t) -> Bool? {
        let path = executable(of: source)
        let running = NSWorkspace.shared.runningApplications
        var apps: [NSRunningApplication] = []
        if let end = path.range(of: ".app/") {
            let bundle = path[..<end.lowerBound] + ".app"
            apps = running.filter { $0.bundleURL?.path == String(bundle) }
        } else if path.contains("com.apple.WebKit") { // Safari's sound comes from a process of the system's.
            apps = running.filter { ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.kagi.kagimacOS", "com.duckduckgo.macos.browser"].contains($0.bundleIdentifier ?? "") }
        }
        var isUnknown = false
        for app in apps {
            guard let id = app.bundleIdentifier else { continue }
            if Entertainment.isPlayer(bundleID: id) { return true }
            guard KnownApps.browserBundleIDs.contains(id) else { continue }
            switch OpenWindows.playsEntertainment(app.processIdentifier, marksTabs: KnownApps.soundMarkingBundleIDs.contains(id)) {
            case true?: return true
            case false?: break
            case nil: isUnknown = true
            }
            // A website kept in the Dock as an app of its own plays through its browser.
            if running.contains(where: { $0.bundleIdentifier?.hasPrefix(id + ".") == true && Entertainment.isSite(title: $0.localizedName ?? "") }) { return true }
        }
        return isUnknown ? nil : false
    }

    /// For the log: which programs he takes for music.
    static func names(_ sources: Set<pid_t>) -> String {
        sources.map { (executable(of: $0) as NSString).lastPathComponent }.sorted().joined(separator: ", ")
    }

    private static func executable(of pid: pid_t) -> String {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &path, UInt32(path.count)) > 0 ? String(cString: path) : ""
    }

    /// The microphone can't hear what plays in headphones.
    static func usesHeadphones() -> Bool {
        guard let device = output() else { return false }
        if value(device, kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput, or: UInt32(0)) == 0x6864_706E { return true } // 'hdpn'
        // USB's numbers for headphones, a head-mounted display's sound and the two kinds of headset, and Core Audio's own.
        let worn: Set<UInt32> = [0x302, 0x402, 0x404, kAudioStreamTerminalTypeHeadphones, kAudioStreamTerminalTypeHeadsetMicrophone]
        if objects(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
            .contains(where: { worn.contains(value($0, kAudioStreamPropertyTerminalType, or: UInt32(0))) }) { return true }
        let wireless: Set<UInt32> = [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE]
        guard wireless.contains(value(device, kAudioDevicePropertyTransportType, or: UInt32(0))) else { return false }
        // Bluetooth doesn't say what it is; a speaker rarely has one of these names.
        let name = (value(device, kAudioObjectPropertyName, or: "" as CFString) as String).lowercased()
        return ["airpods", "buds", "headphone", "headset", "earphone", "wh-", "wf-", "quietcomfort", "beats studio", "beats solo", "beats fit"].contains(where: name.contains)
    }

    static func output() -> AudioObjectID? {
        let device = value(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, or: AudioObjectID(0))
        return device == 0 ? nil : device
    }

    /// 0…1, nil for a device without a volume of its own (many displays).
    static func volume(of device: AudioObjectID) -> Float? {
        let volume = value(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioObjectPropertyScopeOutput, or: Float32(-1))
        return volume < 0 ? nil : volume
    }

    static func setVolume(_ volume: Float, of device: AudioObjectID) {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                 mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var volume = Float32(volume)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume)
    }

    private static func value<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, or fallback: T) -> T {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        var result = fallback
        let status = withUnsafeMutablePointer(to: &result) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        return status == noErr ? result : fallback
    }

    private static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &all) == noErr else { return [] }
        return Array(all.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }
}

/// Turns the Mac down while Blinky listens over music, and back up.
@MainActor
final class SoundDucker {
    private static let key = "volumeBeforeListening"
    /// How much of the volume stays.
    private static let share: Float = 0.2

    private var ducked: (device: AudioObjectID, before: Float, lowered: Float)?

    /// Blinky was closed by force while he listened: the volume from before comes back.
    func recover() {
        defer { UserDefaults.standard.removeObject(forKey: Self.key) }
        guard let saved = UserDefaults.standard.array(forKey: Self.key) as? [Float], saved.count == 2,
              let device = OtherSound.output(), let now = OtherSound.volume(of: device), abs(now - saved[1]) < 0.02 else { return }
        OtherSound.setVolume(saved[0], of: device)
    }

    func set(_ isQuiet: Bool) {
        if isQuiet {
            guard ducked == nil, let device = OtherSound.output(), let before = OtherSound.volume(of: device), before > 0.01 else { return }
            let lowered = before * Self.share
            OtherSound.setVolume(lowered, of: device)
            ducked = (device, before, OtherSound.volume(of: device) ?? lowered)
            UserDefaults.standard.set([before, ducked?.lowered ?? lowered], forKey: Self.key)
        } else if let ducked {
            self.ducked = nil
            UserDefaults.standard.removeObject(forKey: Self.key)
            // The user has turned it themselves meanwhile: theirs counts.
            guard let now = OtherSound.volume(of: ducked.device), abs(now - ducked.lowered) < 0.02 else { return }
            OtherSound.setVolume(ducked.before, of: ducked.device)
        }
    }
}

/// Presses the media keys.
@MainActor
enum MediaKeys {
    /// Right before one is pressed: the volume has to be the user's own again.
    static var willPress: (MediaKey) -> Void = { _ in }

    static func press(_ key: MediaKey) {
        willPress(key)
        for isDown in [true, false] {
            let state = isDown ? 0xA : 0xB
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state) << 8), timestamp: 0, windowNumber: 0,
                                           context: nil, subtype: 8, data1: key.code << 16 | state << 8, data2: -1)?.cgEvent
            event?.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.eventTag)
            event?.post(tap: .cghidEventTap)
        }
    }
}
