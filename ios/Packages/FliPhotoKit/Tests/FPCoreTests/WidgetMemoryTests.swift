import Foundation
import Testing
@testable import FPCore

@Suite("WidgetMemory: selection, rotation, manifest JSON, and deep links")
struct WidgetMemoryTests {
    private let utc = PhotoCalendar(timeZone: TimeZone(identifier: "UTC")!)

    private func makeDate(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12, minute: Int = 0) -> Date {
        utc.date(year: y, month: m, day: d, hour: hour, minute: minute)!
    }

    private func makePhoto(
        _ id: String,
        _ y: Int,
        _ m: Int,
        _ d: Int,
        hour: Int = 12,
        video: Bool = false,
        screenshot: Bool = false
    ) -> Photo {
        Photo(
            id: id,
            date: makeDate(y, m, d, hour: hour),
            pixelWidth: 4032,
            pixelHeight: 3024,
            kind: video ? .video : .image,
            duration: video ? 15 : 0,
            isScreenshot: screenshot
        )
    }

    // MARK: Selection Rules

    @Test func exactDayHitPrioritizedOverMonthAndIgnoresCurrentYear() {
        let photos = [
            makePhoto("today-same-year", 2026, 12, 8),
            makePhoto("other-day-2024", 2024, 12, 15),
            makePhoto("exact-2023", 2023, 12, 8),
            makePhoto("other-month-2022", 2022, 11, 8),
        ]
        let result = MemoryWidgetSelector.select(photos: photos, on: makeDate(2026, 12, 8), calendar: utc)
        #expect(result.kind == .onThisDay)
        #expect(result.items.map(\.photo.id) == ["exact-2023"])
        #expect(result.items.first?.yearsAgo == 3)
        #expect(result.items.first?.takenDate == MemoryCalendarDate(year: 2023, month: 12, day: 8))
    }

    @Test func multiYearSelectionPicksOnePerYearStablyAndRotatesAcrossYears() {
        let photos = [
            makePhoto("y2025-a", 2025, 12, 8, hour: 9),
            makePhoto("y2025-b", 2025, 12, 8, hour: 18),
            makePhoto("y2024-a", 2024, 12, 8, hour: 10),
            makePhoto("y2023-a", 2023, 12, 8, hour: 14),
            makePhoto("y2022-a", 2022, 12, 8, hour: 11),
        ]

        // Same calendar day at different times and shuffled input order -> identical output.
        let morning = MemoryWidgetSelector.select(photos: photos, on: makeDate(2026, 12, 8, hour: 1), calendar: utc)
        let evening = MemoryWidgetSelector.select(photos: Array(photos.reversed()), on: makeDate(2026, 12, 8, hour: 23, minute: 59), calendar: utc)

        #expect(morning.kind == .onThisDay)
        #expect(morning == evening)
        #expect(morning.items.count == 4)
        // Every slot is from a distinct year.
        #expect(Set(morning.items.map(\.takenDate.year)).count == 4)

        // Next year on the same month/day rotates the leading year cleanly.
        let nextYear = MemoryWidgetSelector.select(photos: photos, on: makeDate(2027, 12, 8), calendar: utc)
        #expect(nextYear.kind == .onThisDay)
        #expect(nextYear.items.first?.takenDate.year != morning.items.first?.takenDate.year)
    }

    @Test func fallsBackToPastYearsSameMonthAndMarksFallback() {
        let photos = [
            makePhoto("same-year-dec", 2026, 12, 2),
            makePhoto("past-2025-dec", 2025, 12, 3),
            makePhoto("past-2023-dec", 2023, 12, 21),
            makePhoto("past-2024-nov", 2024, 11, 8),
        ]

        let day1 = MemoryWidgetSelector.select(photos: photos, on: makeDate(2026, 12, 8), calendar: utc)
        let day2 = MemoryWidgetSelector.select(photos: photos, on: makeDate(2026, 12, 9), calendar: utc)

        #expect(day1.kind == .monthFallback)
        #expect(day1.items.count == 2)
        #expect(Set(day1.items.map(\.photo.id)) == Set(["past-2025-dec", "past-2023-dec"]))
        // Consecutive days rotate leading year cleanly in month fallback.
        #expect(day2.kind == .monthFallback)
        #expect(day1.items.first?.takenDate.year != day2.items.first?.takenDate.year)
    }

    @Test func emptyLibraryAndCurrentMonthPicks() {
        let empty = MemoryWidgetSelector.select(photos: [], on: makeDate(2026, 12, 8), calendar: utc)
        #expect(empty.kind == .empty)
        #expect(empty.items.isEmpty)

        let onlyCurrentYear = [makePhoto("cur", 2026, 12, 8), makePhoto("other-month", 2024, 5, 8)]
        let none = MemoryWidgetSelector.select(photos: onlyCurrentYear, on: makeDate(2026, 12, 8), calendar: utc)
        #expect(none.kind == .currentMonth)
        #expect(none.items.map(\.photo.id) == ["cur"])
        #expect(none.items.first?.yearsAgo == 0)
    }

    @Test func weekBeatsMonthAndWrapsAcrossNewYear() {
        let photos = [
            makePhoto("new-year-eve", 2024, 12, 31),
            makePhoto("past-january", 2024, 1, 17),
            makePhoto("current-january", 2026, 1, 1)
        ]
        let selection = MemoryWidgetSelector.select(photos: photos, on: makeDate(2026, 1, 1), calendar: utc)
        #expect(selection.kind == .weekFallback)
        #expect(selection.items.map(\.photo.id) == ["new-year-eve"])
    }

    @Test func localRecentPhotosAreTheFinalFallback() {
        let photos = [
            makePhoto("older", 2024, 11, 1),
            makePhoto("newer", 2026, 11, 9)
        ]
        let selection = MemoryWidgetSelector.select(photos: photos, on: makeDate(2026, 12, 8), calendar: utc, limit: 1)
        #expect(selection.kind == .recent)
        #expect(selection.items.map(\.photo.id) == ["newer"])
    }

    @Test func excludesVideosAndScreenshots() {
        let photos = [
            makePhoto("exact-video", 2024, 12, 8, video: true),
            makePhoto("exact-shot", 2023, 12, 8, screenshot: true),
            makePhoto("month-video", 2024, 12, 10, video: true),
            makePhoto("month-shot", 2024, 12, 11, screenshot: true),
            makePhoto("month-still", 2024, 12, 12),
        ]

        let selection = MemoryWidgetSelector.select(photos: photos, on: makeDate(2026, 12, 8), calendar: utc)
        #expect(selection.kind == .monthFallback)
        #expect(selection.items.map(\.photo.id) == ["month-still"])

        let onlyExcluded = Array(photos.prefix(4))
        let none = MemoryWidgetSelector.select(photos: onlyExcluded, on: makeDate(2026, 12, 8), calendar: utc)
        #expect(none.kind == .empty)
        #expect(none.items.isEmpty)
    }

    @Test func yearRolloverScheduleTransitionsCleanlyIntoNewYear() {
        let photos = [
            makePhoto("dec31-2024", 2024, 12, 31),
            makePhoto("jan03-2026", 2026, 1, 3),
        ]
        let schedule = MemoryWidgetSelector.schedule(
            photos: photos,
            startingOn: makeDate(2026, 12, 28),
            days: 14,
            calendar: utc
        )
        #expect(schedule.count == 14)
        #expect(schedule.first?.targetDate == MemoryCalendarDate(year: 2026, month: 12, day: 28))
        #expect(schedule.last?.targetDate == MemoryCalendarDate(year: 2027, month: 1, day: 10))

        let dec31 = schedule.first { $0.targetDate == MemoryCalendarDate(year: 2026, month: 12, day: 31) }
        #expect(dec31?.kind == .onThisDay)
        #expect(dec31?.items.map(\.photo.id) == ["dec31-2024"])
        #expect(dec31?.items.first?.yearsAgo == 2)

        // Once crossed into 2027, a 2026-01-03 photo becomes 1 year ago!
        let jan03 = schedule.first { $0.targetDate == MemoryCalendarDate(year: 2027, month: 1, day: 3) }
        #expect(jan03?.kind == .onThisDay)
        #expect(jan03?.items.map(\.photo.id) == ["jan03-2026"])
        #expect(jan03?.items.first?.yearsAgo == 1)
    }

    @Test func leapDayFeb29Behavior() {
        let feb29Photo = makePhoto("leap-2024", 2024, 2, 29)

        // On another leap day (2028-02-29), exact match!
        let onLeapDay = MemoryWidgetSelector.select(photos: [feb29Photo], on: makeDate(2028, 2, 29), calendar: utc)
        #expect(onLeapDay.kind == .onThisDay)
        #expect(onLeapDay.items.map(\.photo.id) == ["leap-2024"])
        #expect(onLeapDay.items.first?.yearsAgo == 4)

        // On a non-leap year, February 29 is a nearby anniversary.
        let nonLeapFeb28 = MemoryWidgetSelector.select(photos: [feb29Photo], on: makeDate(2026, 2, 28), calendar: utc)
        #expect(nonLeapFeb28.kind == .weekFallback)
        #expect(nonLeapFeb28.items.map(\.photo.id) == ["leap-2024"])

        // 14-day schedule includes Feb 29 in leap years and skips it in non-leap years.
        let leapSchedule = MemoryWidgetSelector.schedule(photos: [feb29Photo], startingOn: makeDate(2028, 2, 25), days: 7, calendar: utc)
        #expect(leapSchedule.contains { $0.targetDate == MemoryCalendarDate(year: 2028, month: 2, day: 29) })

        let commonSchedule = MemoryWidgetSelector.schedule(photos: [feb29Photo], startingOn: makeDate(2026, 2, 25), days: 7, calendar: utc)
        #expect(!commonSchedule.contains { $0.targetDate.month == 2 && $0.targetDate.day == 29 })
        #expect(commonSchedule.contains { $0.targetDate == MemoryCalendarDate(year: 2026, month: 3, day: 1) })

        // Strict ISO calendar date validation for leap years.
        #expect(MemoryCalendarDate(isoString: "2024-02-29") == MemoryCalendarDate(year: 2024, month: 2, day: 29))
        #expect(MemoryCalendarDate(isoString: "2026-02-29") == nil)
    }

    // MARK: Manifest JSON

    @Test func manifestJSONRoundTrip() throws {
        let generatedAt = Date(timeIntervalSince1970: 1_796_744_000)
        let manifest = WidgetMemoryManifest(
            generatedAt: generatedAt,
            access: .authorized,
            isDemo: true,
            days: [
                WidgetMemoryDay(
                    date: "2026-12-08",
                    kind: .onThisDay,
                    items: [
                        WidgetMemoryItem(
                            assetID: "A1B2C3D4-E5F6/L0/001",
                            takenDate: "2021-12-08",
                            year: 2021,
                            month: 12,
                            day: 8,
                            yearsAgo: 5,
                            imageFileName: "0123456789abcdef.jpg"
                        ),
                    ]
                ),
                WidgetMemoryDay(date: "2026-12-09", kind: .monthFallback, items: []),
            ]
        )

        let data = try manifest.encoded()
        let decoded = try WidgetMemoryManifest.decoded(from: data)
        #expect(decoded == manifest)

        let laterCopy = WidgetMemoryManifest(
            generatedAt: generatedAt.addingTimeInterval(3600),
            access: manifest.access,
            isDemo: manifest.isDemo,
            days: manifest.days
        )
        #expect(manifest.hasSameContent(as: laterCopy))
    }

    // MARK: Deep Link URLs

    @Test func deepLinkBuildAndParse() {
        let day = MemoryCalendarDate(year: 2021, month: 12, day: 8)
        let photoKitID = "A1B2C3D4-5678-90AB-CDEF/L0/001"
        let url = WidgetDeepLink.url(for: .day(date: day, assetID: photoKitID))

        #expect(url.scheme == "fliphoto")
        #expect(url.host == "day")
        #expect(WidgetDeepLink.parse(url) == .day(date: day, assetID: photoKitID))

        let specialAsset = "id+with=special&chars/01"
        let specialURL = WidgetDeepLink.url(for: .day(date: day, assetID: specialAsset))
        #expect(WidgetDeepLink.parse(specialURL) == .day(date: day, assetID: specialAsset))

        let dayOnlyURL = WidgetDeepLink.url(for: .day(date: day, assetID: nil))
        #expect(WidgetDeepLink.parse(dayOnlyURL) == .day(date: day, assetID: nil))

        let homeURL = WidgetDeepLink.url(for: .home)
        #expect(WidgetDeepLink.parse(homeURL) == .home)

        // Invalid inputs rejected cleanly.
        #expect(WidgetDeepLink.parse(URL(string: "https://example.com/day?date=2021-12-08")!) == nil)
        #expect(WidgetDeepLink.parse(URL(string: "fliphoto://unknown?date=2021-12-08")!) == nil)
        #expect(WidgetDeepLink.parse(URL(string: "fliphoto://day?date=2026-02-29")!) == nil)
        #expect(WidgetDeepLink.parse(URL(string: "fliphoto://day")!) == nil)
    }

    @Test func localizedMemoryDateFormatting() {
        let zh = CalendarText.memoryDate(year: 2021, month: 12, day: 8, locale: Locale(identifier: "zh-Hans"))
        let en = CalendarText.memoryDate(year: 2021, month: 12, day: 8, locale: Locale(identifier: "en"))
        #expect(zh == "2021.12.8")
        #expect(en == "Dec 8, 2021")
    }
}
