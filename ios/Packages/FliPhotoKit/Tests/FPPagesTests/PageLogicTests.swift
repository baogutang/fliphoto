import FPCore
import Foundation
import Testing
@testable import FPPages

@Suite struct PageLogicTests {
    private let calendar = PhotoCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)

    private func photo(_ id: String, month: Int = 1, day: Int = 15, video: Bool = false,
                       screenshot: Bool = false, favorite: Bool = false) -> Photo {
        Photo(id: id, date: calendar.date(year: 2026, month: month, day: day)!,
              pixelWidth: 4000, pixelHeight: 3000, kind: video ? .video : .image,
              isScreenshot: screenshot, isFavorite: favorite)
    }

    private func book(_ photos: [Photo], defaultCover: Photo) -> BookCollection {
        BookCollection(id: "year:2026", kind: .year, title: "2026", wheelLabel: "2026",
                       subtitle: "", year: 2026, photos: photos, months: [], defaultCover: defaultCover)
    }

    @Test func testFiveCoverCandidatesPreferStillPhotosFromDifferentMonths() {
        let automatic = photo("default")
        let choices = (1...6).flatMap { month in
            [photo("favorite-\(month)", month: month, favorite: true),
             photo("ordinary-\(month)", month: month)]
        }
        let photos = [automatic, photo("video", video: true), photo("screenshot", screenshot: true)] + choices
        let draft = CoverDraft(book: book(photos, defaultCover: automatic), config: BookCoverConfig())
        #expect(draft.pinned.id == automatic.id)
        #expect(draft.candidates.count == 5)
        #expect(draft.candidates.allSatisfy { $0.isFavorite })
        #expect(Set(draft.candidates.map { calendar.month($0.date) }).count == 5)
    }

    @Test func testRefreshFindsUnseenCoversEvenInASingleMonth() {
        let automatic = photo("default")
        let choices = (1...12).map { photo("still-\($0)", favorite: $0 <= 5) }
        let photos = [automatic] + choices
        var draft = CoverDraft(book: book(photos, defaultCover: automatic), config: BookCoverConfig())
        let first = Set(draft.candidates.map(\.id))
        let chosen = draft.candidates[0]
        draft.select(chosen, from: photos)
        draft.refresh(from: photos)
        #expect(draft.pinned == chosen)
        #expect(draft.selected == chosen)
        #expect(draft.candidates.count == 5)
        #expect(first.isDisjoint(with: draft.candidates.map(\.id)))
        let second = draft.candidates
        draft.refresh(from: photos)
        #expect((second + draft.candidates).contains(automatic))
    }

    @Test func testCoverConfirmRetainsTitleAndStoresDefaultAsAutomatic() {
        let automatic = photo("default")
        let custom = photo("custom", video: true)
        let photos = [automatic, custom]
        let config = BookCoverConfig(spineColor: .rose, customPhotoID: custom.id, customTitle: "Special Book")
        var draft = CoverDraft(book: book(photos, defaultCover: automatic), config: config)
        #expect(draft.selected == custom)
        draft.select(automatic, custom: true, from: photos)
        draft.spine = .cobalt
        #expect(draft.configuration(defaultCover: automatic) == BookCoverConfig(spineColor: .cobalt, customTitle: "Special Book"))
        draft.select(custom, custom: true, from: photos)
        #expect(draft.configuration(defaultCover: automatic).customPhotoID == custom.id)
    }

    @Test func testAutomaticCoverFollowsLibraryChanges() {
        let original = photo("original")
        let replacement = photo("replacement")
        let photos = [original, replacement]
        var draft = CoverDraft(book: book(photos, defaultCover: original), config: BookCoverConfig())
        draft.updateBook(book(photos, defaultCover: replacement))
        #expect(draft.selected == replacement)
        #expect(draft.configuration(defaultCover: replacement).customPhotoID == nil)
    }

    @Test func testDeletionRequiresATapWithinFourSeconds() {
        let start = ContinuousClock.now
        var confirmation = BookDeletionConfirmation()
        let firstTap = confirmation.tap(at: start)
        let inTime = confirmation.tap(at: start.advanced(by: .seconds(4)))
        #expect(!firstTap)
        #expect(inTime)
        #expect(confirmation.deadline == nil)
        let rearm = confirmation.tap(at: start.advanced(by: .seconds(5)))
        let tooLate = confirmation.tap(at: start.advanced(by: .seconds(10)))
        #expect(!rearm)
        #expect(!tooLate)
        confirmation.expire(at: start.advanced(by: .seconds(13)))
        #expect(confirmation.deadline != nil)
        confirmation.expire(at: start.advanced(by: .seconds(14)))
        #expect(confirmation.deadline == nil)
    }

    @Test func testTimelineKeepsNewestMonthsAndFirstOccurrenceOfEachID() {
        let april = photo("april", month: 4)
        let january = photo("january", month: 1)
        let laterApril = photo("later", month: 4, day: 20)
        let duplicate = photo("april", month: 12)
        let album = TimelineAlbum([april, january, laterApril, duplicate], calendar: calendar)
        #expect(album.sections.map { $0.month.month } == [4, 1])
        #expect(album.sections[0].photos == [laterApril, april])
        #expect(album.indices[album.sections[1].month] == 1)
    }

    @Test func testFastSeekUsesHeightWithUnevenMonthsAndWidthChanges() {
        let narrow = TimelineGeometry(width: 398, columns: 4, headerHeight: 40, counts: [1, 9, 4_800])
        #expect(narrow.cellSide == 98)
        #expect(narrow.monthStarts == [0, 138, 476])
        #expect(narrow.monthIndex(at: -5) == 0)
        #expect(narrow.monthIndex(at: 137.9) == 0)
        #expect(narrow.monthIndex(at: 138) == 1)
        #expect(narrow.monthIndex(at: 475.9) == 1)
        #expect(narrow.monthIndex(at: 476) == 2)
        #expect(narrow.monthIndex(at: narrow.contentHeight) == 2)

        let wide = TimelineGeometry(width: 760, columns: TimelineGeometry.columns(for: 760),
                                    headerHeight: 40, counts: [1, 9, 4_800])
        #expect(wide.columns > narrow.columns)
        #expect((100...170).contains(wide.cellSide))
        #expect(wide.contentHeight < narrow.contentHeight)
        for width: CGFloat in [393, 744, 1024, 1366] {
            let cols = TimelineGeometry.columns(for: width)
            let side = TimelineGeometry(width: width, columns: cols, headerHeight: 40, counts: [1]).cellSide
            if width > 400 { #expect(cols > 4 && (100...170).contains(side)) }
        }
        #expect(TimelineGeometry(width: 320, columns: 4, headerHeight: 40, counts: []).monthIndex(at: 0) == nil)
    }
}
