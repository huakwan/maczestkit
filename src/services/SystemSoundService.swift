import AudioToolbox
import Foundation

private final class SystemSoundCache: @unchecked Sendable {
    private let queue = DispatchQueue(
        label: "com.huakwan.maczestkit.system-sound",
        qos: .userInteractive
    )
    private var soundID: SystemSoundID = 0

    func play(url: URL) {
        queue.async { [self] in
            if soundID == 0 {
                var newID: SystemSoundID = 0
                let status = AudioServicesCreateSystemSoundID(url as CFURL, &newID)
                guard status == kAudioServicesNoError, newID != 0 else { return }
                soundID = newID
            }
            AudioServicesPlaySystemSound(soundID)
        }
    }

    deinit {
        if soundID != 0 {
            AudioServicesDisposeSystemSoundID(soundID)
        }
    }
}

@MainActor
final class SystemSoundService {
    static let shared = SystemSoundService()
    nonisolated static let emptyTrashSoundURL = URL(
        fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/finder/empty trash.aif"
    )

    private let soundURL: URL
    private let isUIAudioEnabled: () -> Bool
    private let playSoundFile: ((URL) -> Bool)?
    private let soundCache = SystemSoundCache()

    init(
        soundURL: URL = SystemSoundService.emptyTrashSoundURL,
        isUIAudioEnabled: @escaping () -> Bool = SystemSoundService.defaultIsUIAudioEnabled,
        playSoundFile: ((URL) -> Bool)? = nil
    ) {
        self.soundURL = soundURL
        self.isUIAudioEnabled = isUIAudioEnabled
        self.playSoundFile = playSoundFile
    }

    @discardableResult
    func playEmptyTrash() -> Bool {
        guard isUIAudioEnabled(),
              FileManager.default.fileExists(atPath: soundURL.path) else {
            return false
        }

        if let playSoundFile {
            return playSoundFile(soundURL)
        }

        soundCache.play(url: soundURL)
        return true
    }

    nonisolated static func defaultIsUIAudioEnabled() -> Bool {
        let value = CFPreferencesCopyAppValue(
            "com.apple.sound.uiaudio.enabled" as CFString,
            kCFPreferencesAnyApplication
        )
        return (value as? NSNumber)?.boolValue ?? true
    }
}
