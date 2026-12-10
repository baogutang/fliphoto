import FPCore
import Foundation
import Observation

/// How far the one-by-one wheel has got (Android `CleanupProgress`): the photos decided on it
/// ([SeenLedger]), kept in the app's own storage, ids only. Photos that left the library are
/// dropped ([retain]).
@MainActor
@Observable
public final class CleanupProgress {
    public private(set) var ledger: SeenLedger

    @ObservationIgnored private let url: URL?
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// [url] nil: kept in memory only (demo, tests).
    public init(url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
           let stored = try? JSONDecoder().decode(SeenLedger.self, from: data) {
            ledger = stored
        } else {
            ledger = SeenLedger()
        }
    }

    /// `Application Support/FliPhoto/cleanup-progress.json`.
    public static func live() -> CleanupProgress {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent("FliPhoto", isDirectory: true)
            .appendingPathComponent("cleanup-progress.json")
        return CleanupProgress(url: url)
    }

    public static func inMemory() -> CleanupProgress { CleanupProgress(url: nil) }

    /// [photo] was kept or picked on a one-by-one wheel of [key].
    public func record(_ key: String, photo: Photo, calendar: PhotoCalendar = .current) {
        update(ledger.recording(key, month: CleaningMonth(photo.date, calendar: calendar), id: photo.id))
    }

    /// The decision on [photo] was taken back (undo).
    public func forget(_ key: String, photo: Photo, calendar: PhotoCalendar = .current) {
        update(ledger.forgetting(key, month: CleaningMonth(photo.date, calendar: calendar), id: photo.id))
    }

    /// Keeps only photos still in the library.
    public func retain(_ ids: Set<String>) { update(ledger.retaining(ids)) }

    private func update(_ next: SeenLedger) {
        guard next != ledger else { return }
        ledger = next
        scheduleSave()
    }

    /// Written a moment after the last change, off the main thread (a wheel decides quickly).
    private func scheduleSave() {
        guard let url else { return }
        saving?.cancel()
        let snapshot = ledger
        saving = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                guard let data = try? JSONEncoder().encode(snapshot) else { return }
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try? data.write(to: url, options: [.atomic])
            }.value
        }
    }
}
