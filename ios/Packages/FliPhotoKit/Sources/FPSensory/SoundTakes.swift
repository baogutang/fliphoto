import Foundation

/// The recorded sounds (Kenney "RPG Audio", CC0, cut by `scripts/dev/make_real_sfx.py`; the bin
/// whoosh is synthesised by `scripts/dev/synth_sfx.py`). Same files as Android `res/raw`.
public enum SoundEffect: Hashable, Sendable, CaseIterable {
    case pageLift(Int)  // take 0...2
    case pageLand(Int)  // take 0...2
    case bookOpen
    case bookClose
    case trashWhoosh

    public static let allCases: [SoundEffect] =
        (0..<3).map { .pageLift($0) } + (0..<3).map { .pageLand($0) } + [.bookOpen, .bookClose, .trashWhoosh]

    /// Resource name (without `.wav`).
    public var resourceName: String {
        switch self {
        case .pageLift(let i): "sfx_page_lift_\(i + 1)"
        case .pageLand(let i): "sfx_page_land_\(i + 1)"
        case .bookOpen: "sfx_book_open"
        case .bookClose: "sfx_book_close"
        case .trashWhoosh: "sfx_trash_whoosh"
        }
    }
}

/// One playback decision: which sound, how loud (0...1), how fast (1 = recorded speed and pitch).
public struct SoundPlay: Hashable, Sendable {
    public var effect: SoundEffect
    public var volume: Double
    public var rate: Double

    public init(effect: SoundEffect, volume: Double, rate: Double) {
        self.effect = effect
        self.volume = min(max(volume, 0), 1)
        self.rate = min(max(rate, 0.5), 2)
    }
}

/// Which take to play, and how, so repeated turns do not sound stamped. A straight port of the
/// choices in Android `BookSoundEngine`; pure, with the randomness injected (tests).
public struct SoundTakePicker: Sendable {
    /// Lengths of the three lift takes at rate 1, seconds.
    public static let liftTakeDurations: [Double] = [0.150, 0.308, 0.295]
    /// Flights shorter than this get the brisk take (take 0).
    public static let briskBelow: Double = 0.230
    /// Landings closer together than this are a riffle: the takes rotate.
    public static let riffleWindow: Double = 0.160

    public private(set) var lastLift = -1
    public private(set) var lastLand = -1
    public private(set) var lastLandAt: Double?

    public init() {}

    /// A page leaves the stack. [flight]: seconds the page will be in the air; [gain] 0...1
    /// (about 0.55 for the pages of a riffle after the first).
    public mutating func lift(flight: Double, gain: Double, using rng: inout some RandomNumberGenerator) -> SoundPlay {
        lastLift = flight < Self.briskBelow ? 0 : Self.nextTake(3, after: lastLift, using: &rng)
        // Recordings only stretch a little before they stop sounding like paper; a take that is
        // shorter than the flight simply ends early, as a real page goes quiet before it lands.
        let fit = Self.liftTakeDurations[lastLift] / min(max(flight, 0.140), 0.700)
        let rate = min(max(fit * Self.jitter(0.04, &rng), 0.86), 1.22)
        let volume = 0.9 * min(max(gain, 0), 1) * Self.jitter(0.08, &rng)
        return SoundPlay(effect: .pageLift(lastLift), volume: volume, rate: rate)
    }

    /// A page lands at time [now] (seconds, any monotonic clock). [strength] 0...1 from the
    /// landing speed: a page let down gently is quieter and duller than a flicked one.
    public mutating func land(strength: Double, now: Double, using rng: inout some RandomNumberGenerator) -> SoundPlay {
        let s = min(max(strength, 0), 1)
        let riffle = lastLandAt.map { now - $0 < Self.riffleWindow } ?? false
        lastLandAt = now
        // Take 0 is the full slap, takes 1 and 2 are soft settles. A gentle landing never slaps;
        // in a riffle the takes alternate so it does not stutter.
        if s < 0.4 {
            lastLand = lastLand == 1 ? 2 : 1
        } else if riffle {
            lastLand = (lastLand + 1 + 3) % 3
        } else {
            lastLand = 0
        }
        let rate = (0.95 + 0.1 * s) * Self.jitter(0.04, &rng)
        let volume = (0.42 + 0.5 * s) * Self.jitter(0.08, &rng)
        return SoundPlay(effect: .pageLand(lastLand), volume: volume, rate: rate)
    }

    public static func bookOpen(using rng: inout some RandomNumberGenerator) -> SoundPlay {
        SoundPlay(effect: .bookOpen, volume: 1, rate: jitter(0.03, &rng))
    }

    public static func bookClose(using rng: inout some RandomNumberGenerator) -> SoundPlay {
        SoundPlay(effect: .bookClose, volume: 1, rate: jitter(0.03, &rng))
    }

    public static func trashWhoosh(using rng: inout some RandomNumberGenerator) -> SoundPlay {
        SoundPlay(effect: .trashWhoosh, volume: 0.8, rate: jitter(0.06, &rng))
    }

    static func nextTake(_ count: Int, after last: Int, using rng: inout some RandomNumberGenerator) -> Int {
        let i = Int.random(in: 0..<count, using: &rng)
        return i == last ? (i + 1) % count : i
    }

    /// 1 ± amount, uniform.
    static func jitter(_ amount: Double, _ rng: inout some RandomNumberGenerator) -> Double {
        1 + (Double.random(in: 0..<1, using: &rng) * 2 - 1) * amount
    }
}
