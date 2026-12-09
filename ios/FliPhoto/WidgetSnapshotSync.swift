import FPMedia
import Foundation

extension AppModel {
    var widgetBookSettings: WidgetBookSettings {
        WidgetBookSettings(customBooks: store.customBooks, coverConfigs: store.coverConfigs, dayCovers: store.dayCovers)
    }

    func observeWidgetDayChanges() -> WidgetDayObservation {
        WidgetDayObservation { [weak self] in
            self?.scheduleWidgetSnapshotSync()
        }
    }
}

final class WidgetDayObservation {
    private let token: any NSObjectProtocol

    init(_ change: @escaping @MainActor @Sendable () -> Void) {
        token = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in change() }
        }
    }

    deinit { NotificationCenter.default.removeObserver(token) }
}
