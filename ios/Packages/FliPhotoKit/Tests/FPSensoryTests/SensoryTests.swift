import AVFoundation
@testable import FPSensory
import Foundation
import Testing

/// Deterministic generator (SplitMix64).
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("Sound takes")
struct SoundTakeTests {
    @Test func briskFlightsGetTheShortTake() {
        var p = SoundTakePicker()
        var rng = SeededRNG(1)
        for _ in 0..<20 {
            let play = p.lift(flight: 0.2, gain: 1, using: &rng)
            #expect(play.effect == .pageLift(0))
        }
    }

    @Test func longFlightsNeverRepeatATake() {
        var p = SoundTakePicker()
        var rng = SeededRNG(7)
        var last: SoundEffect?
        for _ in 0..<200 {
            let play = p.lift(flight: 0.32, gain: 1, using: &rng)
            #expect(play.effect != last)
            last = play.effect
            #expect(play.rate >= 0.86 && play.rate <= 1.22)
            #expect(play.volume <= 0.9 * 1.08 + 1e-9 && play.volume >= 0.9 * 0.92 - 1e-9)
        }
    }

    @Test func liftRateStretchesTheTakeToTheFlight() {
        var p = SoundTakePicker()
        var rng = SeededRNG(3)
        // Take 0 (150 ms) over a 140 ms flight wants 1.07 ± 4 %.
        let play = p.lift(flight: 0.1, gain: 0.55, using: &rng)
        #expect(play.effect == .pageLift(0))
        #expect(abs(play.rate - 0.150 / 0.140) <= 0.150 / 0.140 * 0.04 + 1e-9)
        #expect(play.volume <= 0.9 * 0.55 * 1.08 + 1e-9)
        // A very long flight is clamped at the slowest rate.
        let slow = p.lift(flight: 2.0, gain: 1, using: &rng)
        #expect(slow.rate == 0.86)
    }

    @Test func landings() {
        var p = SoundTakePicker()
        var rng = SeededRNG(11)
        func land(_ s: Double, _ t: Double) -> SoundEffect { p.land(strength: s, now: t, using: &rng).effect }
        // Firm, isolated landings are the full slap.
        #expect(land(0.8, 10) == .pageLand(0))
        #expect(land(0.8, 11) == .pageLand(0))
        // Gentle ones alternate the two soft settles, never the slap.
        #expect(land(0.2, 12) == .pageLand(1))
        #expect(land(0.2, 13) == .pageLand(2))
        #expect(land(0.2, 14) == .pageLand(1))
        // A riffle (landings < 160 ms apart) rotates through all three.
        #expect(land(0.9, 15) == .pageLand(0))
        #expect(land(0.9, 15.1) == .pageLand(1))
        #expect(land(0.9, 15.2) == .pageLand(2))
        #expect(land(0.9, 15.3) == .pageLand(0))
        #expect(land(0.9, 15.5) == .pageLand(0))
    }

    @Test func landLevelFollowsStrength() {
        var p = SoundTakePicker()
        var rng = SeededRNG(5)
        let soft = p.land(strength: 0, now: 0, using: &rng)
        let hard = p.land(strength: 1, now: 10, using: &rng)
        #expect(soft.volume < 0.42 * 1.08 + 1e-9)
        #expect(hard.volume > 0.92 * 0.92 - 1e-9)
        #expect(abs(hard.rate - 1.05) <= 1.05 * 0.04 + 1e-9)
    }

    @Test func oneShots() {
        var rng = SeededRNG(9)
        let close = SoundTakePicker.bookClose(using: &rng)
        #expect(close.effect == .bookClose && close.volume == 1 && abs(close.rate - 1) <= 0.03)
        let bin = SoundTakePicker.trashWhoosh(using: &rng)
        #expect(bin.volume == 0.8 && abs(bin.rate - 1) <= 0.06)
        #expect(SoundEngine.bookCloseLead == 0.035)
    }

    @Test func everySampleDecodesAndLiftTakesHaveTheTableLengths() throws {
        for effect in SoundEffect.allCases {
            let buffer = try #require(SoundEngine.decode(effect, bundle: SoundEngine.resourceBundle), "\(effect.resourceName)")
            #expect(buffer.format.sampleRate == 44100)
            #expect(buffer.frameLength > 0)
        }
        for take in 0..<3 {
            let b = try #require(SoundEngine.decode(.pageLift(take), bundle: SoundEngine.resourceBundle))
            let seconds = Double(b.frameLength) / b.format.sampleRate
            #expect(abs(seconds - SoundTakePicker.liftTakeDurations[take]) < 0.002)
        }
    }
}

@Suite("Haptics")
struct HapticTests {
    @Test func plans() {
        #expect(HapticPlan.wheelDetent() == .selection)
        #expect(HapticPlan.wheelDetent(intensity: 0.7) == .impact(.rigid, intensity: 0.7))
        #expect(HapticPlan.pageLand(strength: 1) == .impact(.soft, intensity: 0.75))
        #expect(HapticPlan.pageLand(strength: -3) == .impact(.soft, intensity: 0.3))
        #expect(HapticPlan.bookThud(heavy: true) == .impact(.heavy, intensity: 0.88))
        #expect(HapticPlan.bookThud() == .impact(.heavy, intensity: 0.62))
        #expect(HapticPlan.tapClick() == .impact(.light, intensity: 0.55))
    }

    @Test func detentThrottle() {
        var t = DetentThrottle()
        let results = [1, 1.01, 1.03].map { t.allow(at: $0) }
        #expect(results == [true, false, true])
    }

    @MainActor @Test func sensoryReportsEventsEvenWhenSilent() {
        let s = Sensory.silent()
        var events: [SensoryEvent] = []
        s.onEvent = { events.append($0) }
        s.haptics.tapClick()
        s.sound.playBookOpen()
        #expect(events.count == 2)
        #expect(events[0] == .haptic(.impact(.light, intensity: 0.55), played: false))
        if case let .sound(play, played) = events[1] {
            #expect(play.effect == .bookOpen)
            #expect(!played)
        } else {
            Issue.record("expected a sound event")
        }
        s.apply(soundEnabled: true, hapticsEnabled: true)
        #expect(s.sound.isEnabled && s.haptics.isEnabled)
    }
}
