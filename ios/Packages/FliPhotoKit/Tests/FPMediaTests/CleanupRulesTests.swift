import CoreGraphics
import FPCore
@testable import FPMedia
import Foundation
import Testing

private func shot(_ id: String, daysAgo: Double, now: Date, fav: Bool = false) -> Photo {
    Photo(id: id, date: now.addingTimeInterval(-daysAgo * 86_400), pixelWidth: 1170, pixelHeight: 2532,
          isScreenshot: true, isFavorite: fav)
}

@Suite("Keep suggestion")
struct KeepSuggestionTests {
    @Test func bestShotStaysWhenNothingElseApplies() {
        let s = CleanupRules.suggestGroup(ids: ["a", "b", "c"], bestID: "b", favorites: [], covers: [])
        #expect(s.keep == ["b": .best])
        #expect(s.delete == ["a", "c"])
    }

    @Test func everyFavouriteStaysAndTheBestShotIsNotAddedToThem() {
        let s = CleanupRules.suggestGroup(ids: ["a", "b", "c"], bestID: "b", favorites: ["a", "c"], covers: [])
        #expect(s.keep == ["a": .favorite, "c": .favorite])
        #expect(s.delete == ["b"])
    }

    @Test func coversStay() {
        let s = CleanupRules.suggestGroup(ids: ["a", "b", "c"], bestID: "a", favorites: [], covers: ["c"])
        #expect(s.keep == ["c": .cover])
        #expect(s.delete == ["a", "b"])
    }

    @Test func aFavouriteCoverCountsAsFavourite() {
        let s = CleanupRules.suggestGroup(ids: ["a", "b", "c"], bestID: "c", favorites: ["a"], covers: ["a", "b"])
        #expect(s.keep == ["a": .favorite, "b": .cover])
        #expect(s.delete == ["c"])
    }

    @Test func aBestShotOutsideTheGroupFallsBackToTheFirstPhotoWithoutCallingItSharpest() {
        #expect(CleanupRules.suggestGroup(ids: ["a", "b"], bestID: "z", favorites: [], covers: []).keep == ["a": .suggested])
        #expect(CleanupRules.suggestGroup(ids: ["a", "b"], bestID: nil, favorites: [], covers: []).keep == ["a": .suggested])
        let unscored = CleanupRules.suggestGroup(ids: ["a", "b", "c"], bestID: "b", favorites: [], covers: [], bestReason: .suggested)
        #expect(unscored.keep == ["b": .suggested])
    }

    @Test func singleAndEmptyGroups() {
        let single = CleanupRules.suggestGroup(ids: ["a"], bestID: "a", favorites: [], covers: [])
        #expect(single.keep == ["a": .best])
        #expect(single.delete.isEmpty)
        let empty = CleanupRules.suggestGroup(ids: [], bestID: nil, favorites: [], covers: [])
        #expect(empty.keep.isEmpty)
        #expect(empty.delete.isEmpty)
    }

    @Test func pickBestTakesTheHighestScoreAndTheEarliestOfEquals() {
        let scores: [String: Float] = ["a": 3, "b": 7, "c": 7]
        #expect(CleanupRules.pickBest(["a", "b", "c"]) { scores[$0] } == "b")
        #expect(CleanupRules.pickBest(["x", "y"]) { _ in nil } == "x")
        #expect(CleanupRules.pickBest([]) { _ in 1 } == nil)
    }

    @Test func shotScoreAddsUpTo18ForResolution() {
        #expect(CleanupRules.shotScore(sharpness: 10, megapixels: 12) == 19)
        #expect(CleanupRules.shotScore(sharpness: 0, megapixels: 48) == 18)
        #expect(CleanupRules.shotScore(sharpness: 2, megapixels: -1) == 2)
    }

    @Test func suggestionsForEveryGroupListTheDeletableOnesInPageOrder() {
        let g1 = PhotoGroup(photos: [p("a"), p("b", minutes: 1)], bestID: "a")
        let g2 = PhotoGroup(photos: [p("c"), p("d", minutes: 1, fav: true), p("e", minutes: 2)], bestID: "c")
        let grouped = CleanupRules.suggestGroups([g1, g2], favorites: ["d"], covers: [])
        #expect(grouped.photoCount == 5)
        #expect(grouped.suggested.map(\.id) == ["b", "c", "e"])
        #expect(grouped.groups[1].suggestion.keep == ["d": .favorite])
    }
}

@Suite("Group page button")
struct SuggestionButtonTests {
    @Test func undoingSuggestionsTakesBackOnlyWhatTheButtonPicked() {
        // "1" was picked by hand before; the button adds 2, 3 and 4.
        var pending: Set<String> = ["1"]
        let (batch, picks) = SuggestionBatch().adopt(["1", "2", "3", "4"], pending: pending)
        #expect(picks == ["2", "3", "4"])
        pending.formUnion(picks)
        #expect(batch.undoable(pending: pending))
        #expect(batch.undo(pending: pending) == ["2", "3", "4"])
    }

    @Test func photosTouchedByHandKeepTheUsersChoice() {
        var pending: Set<String> = []
        var (batch, picks) = SuggestionBatch().adopt(["2", "3", "4"], pending: pending)
        pending.formUnion(picks)
        // The user unpicks 3, unpicks then re-picks 4, and picks 9 (not suggested) by hand.
        batch = batch.touched("3"); pending.remove("3")
        batch = batch.touched("4"); pending.remove("4")
        batch = batch.touched("4"); pending.insert("4")
        batch = batch.touched("9"); pending.insert("9")
        let undone = batch.undo(pending: pending)
        #expect(undone == ["2"])
        pending.subtract(undone)
        #expect(pending == ["4", "9"])
    }

    @Test func nothingToUndoOnceEveryButtonPickIsGone() {
        let (batch, _) = SuggestionBatch().adopt(["5", "6"], pending: [])
        #expect(batch.undo(pending: []).isEmpty)
        #expect(!batch.undoable(pending: []))
    }

    @Test func selectSuggestedSkipsWhatIsAFavouriteOrCoverAtTheTap() {
        let picks = CleanupRules.pickSuggested(groupIDs: ["1", "2", "3", "4", "5"], suggestedDelete: ["2", "3", "4", "5"],
                                               pending: [], favorites: ["3"], covers: ["4"])
        #expect(picks == ["2", "5"])
        #expect(CleanupRules.pickSuggested(groupIDs: ["1", "2", "5"], suggestedDelete: ["2", "5"], pending: ["2"],
                                           favorites: [], covers: []) == ["5"])
    }

    @Test func selectSuggestedAlwaysLeavesOnePhotoInTheGroup() {
        let sharpness: [String: Float] = ["2": 4, "3": 9, "4": 1]
        let spared = CleanupRules.pickSuggested(groupIDs: ["1", "2", "3", "4"], suggestedDelete: ["2", "3", "4"],
                                                pending: ["1"], favorites: [], covers: []) { sharpness[$0] }
        #expect(spared == ["2", "4"])
        #expect(CleanupRules.pickSuggested(groupIDs: ["1", "2", "3"], suggestedDelete: ["2", "3"], pending: ["1"],
                                           favorites: [], covers: []) == ["3"])
        #expect(CleanupRules.pickSuggested(groupIDs: ["1", "2", "3"], suggestedDelete: ["2", "3"], pending: [],
                                           favorites: [], covers: []) == ["2", "3"])
        #expect(CleanupRules.pickSuggested(groupIDs: ["1", "2"], suggestedDelete: ["2"], pending: ["1"],
                                           favorites: [], covers: []).isEmpty)
    }

    @Test func pagePicksFollowEveryGroup() {
        let g1 = PhotoGroup(photos: [p("a"), p("b", minutes: 1)], bestID: "a")
        let g2 = PhotoGroup(photos: [p("c"), p("d", minutes: 1), p("e", minutes: 2)], bestID: "d")
        let grouped = CleanupRules.suggestGroups([g1, g2], favorites: [], covers: [])
        let picks = CleanupRules.suggestedPicks(grouped, pending: ["b"], favorites: ["e"], covers: [])
        #expect(picks.map(\.id) == ["c"])
    }
}

@Suite("Cleanup picking rules")
struct CleanupPickRulesTests {
    @Test func oldScreenshotsAreStrictlyOlderThan30DaysAndNeverFavourites() {
        let now = demoNow
        let items = [
            shot("31", daysAgo: 31, now: now), shot("30", daysAgo: 30, now: now), shot("29", daysAgo: 29, now: now),
            shot("400", daysAgo: 400, now: now), shot("fav", daysAgo: 90, now: now, fav: true),
            Photo(id: "undated", date: Date(timeIntervalSince1970: 0), pixelWidth: 10, pixelHeight: 10, isScreenshot: true),
        ]
        #expect(CleanupRules.oldScreenshots(items, now: now).map(\.id) == ["31", "400"])
    }

    @Test func recommendedOrderKeepsASimilarGroupTogetherWithItsBestShotFirst() {
        // (id, score, date): 10, 11 and 12 form one group with 11 as the best shot.
        let items: [(String, Int, Double)] = [("10", 8, 50), ("20", 4, 60), ("11", 0, 40), ("30", 0, 70), ("12", 8, 30), ("40", 2, 80)]
        let group = SimilarGroup(ids: ["10", "11", "12"], bestID: "11")
        let ordered = CleanupRules.recommendedOrder(
            items, id: { $0.0 }, group: { ["10", "11", "12"].contains($0) ? group : nil },
            score: { $0.1 }, newerFirst: { $0.2 > $1.2 }
        )
        #expect(ordered.map(\.0) == ["11", "10", "12", "20", "40", "30"])
    }

    @Test func aGroupMemberAloneInTheScopeIsRankedOnItsOwn() {
        let items: [(String, Int, Double)] = [("10", 8, 50), ("20", 4, 60)]
        let group = SimilarGroup(ids: ["10", "99"], bestID: "99")
        let ordered = CleanupRules.recommendedOrder(
            items, id: { $0.0 }, group: { $0 == "10" || $0 == "99" ? group : nil },
            score: { $0.1 }, newerFirst: { $0.2 > $1.2 }
        )
        #expect(ordered.map(\.0) == ["10", "20"])
    }

    @Test func dragPickSelectsTheRangeAndRestoresWhatItLeaves() {
        let original: Set<Int> = [6]
        let forward = CleanupRules.dragPickStates(anchor: 3, current: 6, visited: 3...6, select: true) { original.contains($0) }
        #expect(forward == [3: true, 4: true, 5: true, 6: true])
        let back = CleanupRules.dragPickStates(anchor: 3, current: 4, visited: 3...6, select: true) { original.contains($0) }
        #expect(back == [3: true, 4: true, 5: false, 6: true])
        let upward = CleanupRules.dragPickStates(anchor: 5, current: 2, visited: 2...5, select: false) { _ in true }
        #expect(upward == [2: false, 3: false, 4: false, 5: false])
    }

    @Test func groupPagesShowThreeColumnsOnAPhoneAndMoreOnWiderScreens() {
        let gap: CGFloat = 4
        #expect(CleanupRules.columns(width: 379, gap: gap) == 3)
        #expect(CleanupRules.columns(width: 320, gap: gap) == 3)
        #expect(CleanupRules.columns(width: 800, gap: gap) == 6)
        for width in [500, 700, 900, 1200] as [CGFloat] {
            let columns = CleanupRules.columns(width: width, gap: gap)
            let cell = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
            #expect((100...150).contains(cell), "cell \(cell) at \(width)")
        }
        #expect(CleanupRules.columns(width: 358, gap: gap, target: CleanupRules.denseCellTarget, minimum: 4) == 4)
        #expect(CleanupRules.thumbScale(80) == 1)
        #expect(CleanupRules.thumbScale(200) == 1.3)
    }

    @Test func burstsGroupByBurstIDNewestFirstWithTheBestShotByScore() {
        func b(_ id: String, burst: String?, minutes: Double, w: Int = 4000, video: Bool = false) -> Photo {
            Photo(id: id, date: Date(timeIntervalSince1970: 1_000_000 + minutes * 60), pixelWidth: w, pixelHeight: 3000,
                  kind: video ? .video : .image, duration: video ? 5 : 0, burstID: burst)
        }
        let items = [
            b("a1", burst: "A", minutes: 0), b("a2", burst: "A", minutes: 1, w: 6000), b("a3", burst: "A", minutes: 2),
            b("b1", burst: "B", minutes: 10), b("b2", burst: "B", minutes: 11),
            b("lone", burst: "C", minutes: 20), b("v", burst: "C", minutes: 21, video: true), b("x", burst: nil, minutes: 30),
        ]
        let groups = CleanupRules.burstPhotoGroups(items, sharpness: ["b1": 1, "b2": 9])
        #expect(groups.map { $0.photos.map(\.id) } == [["b1", "b2"], ["a1", "a2", "a3"]])
        #expect(groups.map(\.bestID) == ["b2", "a2"])
        #expect(groups.map(\.bestIsSharpest) == [true, false])
    }

    @Test func similarGroupsAreInCaptureOrderAndDropGroupsThatShrankBelowTwo() {
        let items = [p("a", minutes: 5), p("b", minutes: 1), p("c", minutes: 9), p("d", minutes: 20)]
        let groups = CleanupRules.similarPhotoGroups(items, groups: [
            SimilarGroup(ids: ["a", "b"], bestID: "a"),
            SimilarGroup(ids: ["c", "gone"], bestID: "c"),
            SimilarGroup(ids: ["d", "c"], bestID: "missing"),
        ])
        #expect(groups.map { $0.photos.map(\.id) } == [["c", "d"], ["b", "a"]])
        #expect(groups.map(\.bestID) == ["c", "a"])
    }

    @Test func gridSectionsGoByMonthForScreenshotsAndBySizeOtherwise() {
        let calendar = utc
        let jan = calendar.date(year: 2026, month: 1, day: 5)!
        let mar = calendar.date(year: 2026, month: 3, day: 2)!
        let items = [
            Photo(id: "j", date: jan, pixelWidth: 1, pixelHeight: 1, isScreenshot: true),
            Photo(id: "m1", date: mar, pixelWidth: 1, pixelHeight: 1, isScreenshot: true),
            Photo(id: "m2", date: mar.addingTimeInterval(60), pixelWidth: 1, pixelHeight: 1, isScreenshot: true),
        ]
        let months = CleanupRules.gridSections(.screenshots, items: items, sizes: [:], calendar: calendar)
        #expect(months.map(\.month) == [CleaningMonth(year: 2026, month: 3), CleaningMonth(year: 2026, month: 1)])
        #expect(months.map { $0.photos.map(\.id) } == [["m2", "m1"], ["j"]])

        let bySize = CleanupRules.gridSections(.largeFiles, items: items, sizes: ["j": 5, "m1": 9], calendar: calendar)
        #expect(bySize.count == 1)
        #expect(bySize[0].month == nil)
        #expect(bySize[0].photos.map(\.id) == ["m1", "j", "m2"])
    }
}

@Suite("Review page rules")
struct BasketRulesTests {
    @Test func totalsIgnoreNegativesAndCountUnknownSizes() {
        let totals = CleanupRules.basketTotals([100, nil, 50, -5])
        #expect(totals == BasketTotals(count: 4, bytes: 150, unknown: 1))
    }

    @Test func sectionsFollowTheSourceOrderAndDropEmptyOnes() {
        let items: [(String, CleanupSource)] = [("1", .oneByOne), ("2", .screenshots), ("3", .similar), ("4", .screenshots)]
        let sections = CleanupRules.basketSections(items) { $0.1 }
        #expect(sections.map(\.source) == [.similar, .screenshots, .oneByOne])
        #expect(sections[1].items.map(\.0) == ["2", "4"])
    }

    @Test func batchCountAndSources() {
        #expect(CleanupRules.trashBatchCount(0) == 0)
        #expect(CleanupRules.trashBatchCount(1) == 1)
        #expect(CleanupRules.trashBatchCount(2_000) == 1)
        #expect(CleanupRules.trashBatchCount(2_001) == 2)
        #expect(CleanupRules.trashBatchCount(4_500) == 3)
        #expect(CleanupSource(.all) == .oneByOne)
        #expect(CleanupSource(.bursts) == .bursts)
        #expect(CleanupSource(.largeFiles) == .largeFiles)
    }
}

/// Deletes only what [accept] allows and counts the system requests.
private final class CountingSource: SilentSource, @unchecked Sendable {
    let accept: @Sendable ([String]) -> Bool
    private let lock = NSLock()
    private var _requests: [[String]] = []
    var requests: [[String]] { lock.withLock { _requests } }

    init(accept: @escaping @Sendable ([String]) -> Bool) { self.accept = accept }

    override func byteSize(of id: String) async -> Int64? { 1_000 }
    override func delete(_ ids: [String]) async throws -> Bool {
        lock.withLock { _requests.append(ids) }
        return accept(ids)
    }
}

@MainActor
@Suite("Cleanup basket")
struct CleanupBasketTests {
    @Test func marksRememberTheirSourceAndBulkMarksSkipDuplicates() {
        let media = MediaServices(source: SilentSource(), store: .inMemory())
        let q = media.deleteQueue
        q.mark(p("a"), source: .screenshots)
        q.markAll([p("a"), p("b"), p("c"), p("b")], source: .similar)
        #expect(q.pending.map(\.id) == ["a", "b", "c"])
        #expect(q.source(of: "a") == .screenshots)
        #expect(q.source(of: "b") == .similar)
        q.unmarkAll(["a", "c", "zzz"])
        #expect(q.pending.map(\.id) == ["b"])
        #expect(q.sources == ["b": .similar])
        #expect(q.settledIDs.isEmpty)
    }

    @Test func picksGoInBatchesAndLeaveTheQueueWhenConfirmed() async {
        let source = CountingSource { _ in true }
        let media = MediaServices(source: source, store: .inMemory())
        let photos = (0..<5).map { p("p\($0)", minutes: Double($0)) }
        media.deleteQueue.markAll(photos, source: .largeFiles)
        await media.deleter.commitPicks(batchLimit: 2)
        #expect(source.requests.map(\.count) == [2, 2, 1])
        #expect(media.deleter.report == CommitReport(moved: 5, movedBytes: 5_000, left: 0))
        #expect(media.deleteQueue.isEmpty)
        #expect(media.deleteQueue.settledIDs == Set(photos.map(\.id)))
        #expect(!media.deleter.running)
    }

    @Test func aDeclinedConfirmationKeepsEveryRemainingPick() async {
        // The second request is declined: the first batch is gone, everything else stays picked.
        let source = CountingSource { ids in ids.contains("p0") }
        let media = MediaServices(source: source, store: .inMemory())
        let photos = (0..<5).map { p("p\($0)", minutes: Double($0)) }
        media.deleteQueue.markAll(photos, source: .screenshots)
        await media.deleter.commitPicks(batchLimit: 2)
        #expect(source.requests.count == 2)
        #expect(media.deleter.report == CommitReport(moved: 2, movedBytes: 2_000, left: 3, cancelled: true))
        #expect(media.deleteQueue.pending.map(\.id) == ["p2", "p3", "p4"])
        #expect(media.deleteQueue.source(of: "p3") == .screenshots)
    }

    @Test func picksNoLongerInTheLibraryAreDroppedBeforeTheRequest() async {
        let source = CountingSource { _ in true }
        let media = MediaServices(source: source, store: .inMemory())
        let kept = p("kept")
        await media.library.reload()
        media.library.apply(MediaLibraryChange(items: [kept], inserted: [kept.id]))
        media.deleteQueue.markAll([kept, p("gone")], source: .similar)
        await media.deleter.commitPicks()
        #expect(source.requests == [["kept"]])
        #expect(media.deleter.report == CommitReport(moved: 1, movedBytes: 1_000, left: 0, dropped: 1))
    }

    @Test func timelineDeletesWithoutTouchingThePicks() async throws {
        let source = CountingSource { _ in true }
        let media = MediaServices(source: source, store: .inMemory())
        media.deleteQueue.mark(p("picked"), source: .bursts)
        let result = try await media.deleter.commitNow([p("timeline")])
        #expect(result == DeleteResult(count: 1, bytes: 1_000))
        #expect(media.deleteQueue.pending.map(\.id) == ["picked"])
    }
}
