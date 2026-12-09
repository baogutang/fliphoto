import Foundation
import SwiftUI

/// Something the user heard or felt (or would have, with that channel off). For the debug event
/// log (`-screen sound`) and for tests of the parts.
public enum SensoryEvent: Hashable, Sendable {
    case sound(SoundPlay, played: Bool)
    case haptic(HapticPrimitive, played: Bool)
}

/// Sound and haptics together; the one object the parts are handed.
///
/// The app owns one (``live()``), keeps it in step with the settings
/// (``apply(soundEnabled:hapticsEnabled:)``) and passes it to every screen, either as a parameter
/// or through ``EnvironmentValues/sensory``. Labs and tests use ``silent()``.
@MainActor
public final class Sensory {
    public let sound: SoundEngine
    public let haptics: HapticEngine

    /// Receives every event of both engines.
    public var onEvent: ((SensoryEvent) -> Void)? {
        didSet { wireEvents() }
    }

    public init(sound: SoundEngine, haptics: HapticEngine) {
        self.sound = sound
        self.haptics = haptics
    }

    /// Real engines; samples decoded and the audio engine started.
    public static func live(sessionPolicy: SoundEngine.SessionPolicy = .ambient) -> Sensory {
        let s = Sensory(sound: SoundEngine(sessionPolicy: sessionPolicy), haptics: HapticEngine())
        s.sound.preload()
        return s
    }

    /// Both channels off; events are still reported (handy for labs and tests).
    public static func silent() -> Sensory {
        let s = Sensory(sound: SoundEngine(), haptics: HapticEngine())
        s.apply(soundEnabled: false, hapticsEnabled: false)
        return s
    }

    public func apply(soundEnabled: Bool, hapticsEnabled: Bool) {
        sound.isEnabled = soundEnabled
        haptics.isEnabled = hapticsEnabled
    }

    private func wireEvents() {
        guard let onEvent else {
            sound.onPlay = nil
            haptics.onPlay = nil
            return
        }
        sound.onPlay = { onEvent(.sound($0, played: $1)) }
        haptics.onPlay = { onEvent(.haptic($0, played: $1)) }
    }
}

private struct SensoryKey: EnvironmentKey {
    static let defaultValue: Sensory? = nil
}

extension EnvironmentValues {
    /// The app's ``Sensory`` (nil in previews that did not set one).
    public var sensory: Sensory? {
        get { self[SensoryKey.self] }
        set { self[SensoryKey.self] = newValue }
    }
}
