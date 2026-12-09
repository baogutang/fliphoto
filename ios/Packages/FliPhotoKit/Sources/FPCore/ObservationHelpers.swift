import Foundation
import Observation

/// Lets UIKit code follow an `@Observable` model without SwiftUI.
///
///     let watch = ObservationWatch { store.revision } onChange: { _ in self.redrawCovers() }
///
/// [read] runs once now and again after every change of anything it read; [onChange] gets the
/// new value on the main actor, one main-queue turn after the change (several changes in one turn
/// coalesce into one call). Keep the watch alive as long as you want updates; `cancel()` or
/// releasing it stops them.
@MainActor
public final class ObservationWatch<Value> {
    private let read: @MainActor () -> Value
    private let onChange: @MainActor (Value) -> Void
    private var active = true

    /// The value [read] returned most recently.
    public private(set) var value: Value

    public init(_ read: @escaping @MainActor () -> Value, onChange: @escaping @MainActor (Value) -> Void) {
        self.read = read
        self.onChange = onChange
        // Placeholder until track() below records the first read.
        self.value = read()
        track()
    }

    public func cancel() { active = false }

    private func track() {
        guard active else { return }
        value = withObservationTracking {
            read()
        } onChange: { [weak self] in
            // Called before the new value is stored; look again on the next main-queue turn.
            Task { @MainActor [weak self] in self?.fire() }
        }
    }

    private func fire() {
        guard active else { return }
        track()
        onChange(value)
    }
}
