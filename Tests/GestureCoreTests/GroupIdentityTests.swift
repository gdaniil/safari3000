import GestureCore
import XCTest

final class GroupIdentityTests: XCTestCase {
    private let names = ["Work", "Work Archive", "Home", "A - B", "A"]

    func testExactTitleMatches() {
        XCTAssertEqual(matchGroup(title: "Home", names: names), 2)
    }

    func testEverySeparatorMatches() {
        for separator in [" — ", " – ", " - ", ": "] {
            XCTAssertEqual(matchGroup(title: "Home\(separator)Page", names: names), 2, separator)
        }
    }

    func testPrefixWithoutSeparatorDoesNotMatch() {
        XCTAssertNil(matchGroup(title: "Homework", names: names))
        XCTAssertNil(matchGroup(title: "Home page", names: names))
        XCTAssertNil(matchGroup(title: "Home—Page", names: names))
    }

    func testLongestNameWins() {
        XCTAssertEqual(matchGroup(title: "Work Archive — Notes", names: names), 1)
        XCTAssertEqual(matchGroup(title: "Work — Archive", names: names), 0)
        XCTAssertEqual(matchGroup(title: "A - B — Page", names: names), 3)
        XCTAssertEqual(matchGroup(title: "A - C", names: names), 4)
    }

    func testEqualLengthMatchesAreAmbiguous() {
        XCTAssertNil(matchGroup(title: "Work — Page", names: ["Work", "Work"]))
        // A longer match resolves the ambiguity of shorter ones.
        XCTAssertEqual(matchGroup(title: "Work Archive", names: ["Work", "Work", "Work Archive"]), 2)
    }

    func testNoMatchAndDegenerateInput() {
        XCTAssertNil(matchGroup(title: "Personal — Page", names: names))
        XCTAssertNil(matchGroup(title: "", names: names))
        XCTAssertNil(matchGroup(title: "Home", names: []))
        XCTAssertNil(matchGroup(title: "Home", names: [""]))
    }

    func testCacheUpdateAndLookup() {
        var cache = GroupOrderCache()
        XCTAssertEqual(cache.lookup(title: "Home"), .empty)
        cache.update(names: ["Work", "Home"])
        XCTAssertEqual(cache.lookup(title: "Home — Page"), .match(1))
        XCTAssertEqual(cache.lookup(title: "Personal"), .noMatch)
        XCTAssertEqual(cache.lookup(title: nil), .noMatch)
    }

    func testStaleCacheIsNotUsedUntilFullListArrives() {
        var cache = GroupOrderCache(names: ["Work", "Home"])
        cache.markStale()
        XCTAssertEqual(cache.lookup(title: "Home"), .stale)
        cache.update(names: ["Home", "Work"])
        XCTAssertFalse(cache.isStale)
        XCTAssertEqual(cache.lookup(title: "Home"), .match(0))
    }

    func testMarkStaleOnEmptyCacheStaysEmpty() {
        var cache = GroupOrderCache()
        cache.markStale()
        XCTAssertFalse(cache.isStale)
        XCTAssertEqual(cache.lookup(title: "x"), .empty)
    }

    func testInvalidListsClearTheCache() {
        var cache = GroupOrderCache(names: ["Work", "Home"])
        cache.update(names: ["Work", "Work"])
        XCTAssertEqual(cache, GroupOrderCache())
        cache.update(names: ["Work"])
        cache.update(names: [])
        XCTAssertTrue(cache.names.isEmpty)
        cache.update(names: ["Work", ""])
        XCTAssertTrue(cache.names.isEmpty)
    }

    func testPressOutcome() {
        let names = ["Work", "Home", "Play"]
        XCTAssertEqual(pressOutcome(title: "Play — x", names: names, origin: 1, target: 2), .reached)
        XCTAssertEqual(pressOutcome(title: "Home — x", names: names, origin: 1, target: 2), .pending)
        XCTAssertEqual(pressOutcome(title: "Work — x", names: names, origin: 1, target: 2), .inconsistent)
        XCTAssertEqual(pressOutcome(title: "Personal", names: names, origin: 1, target: 2), .inconsistent)
        XCTAssertEqual(pressOutcome(title: nil, names: names, origin: 1, target: 2), .inconsistent)
    }

    func testPressOutcomeFromUngroupedTabs() {
        let names = ["Work", "Home", "Play"]
        XCTAssertEqual(pressOutcome(title: "Work — x", names: names, origin: nil, target: 0), .reached)
        XCTAssertEqual(pressOutcome(title: "Start Page", names: names, origin: nil, target: 0), .pending)
        XCTAssertEqual(pressOutcome(title: "Home — x", names: names, origin: nil, target: 0), .inconsistent)
    }

    func testOnlyInconsistentOutcomeMarksCacheStale() {
        var cache = GroupOrderCache(names: ["Work", "Home"])
        cache.apply(.reached)
        cache.apply(.pending)
        XCTAssertFalse(cache.isStale)
        cache.apply(.inconsistent)
        XCTAssertTrue(cache.isStale)
    }
}

final class PickerClassificationTests: XCTestCase {
    private func item(_ title: String, marked: Bool = false, enabled: Bool = true,
                      submenu: Bool = false, shortcut: Bool = false, separator: Bool = false) -> PickerMenuItem {
        PickerMenuItem(title: title, isMarked: marked, isEnabled: enabled, hasSubmenu: submenu,
                       hasShortcut: shortcut, isSeparator: separator)
    }

    func testNamedGroupsAndSelection() {
        let reading = classifyPickerItems([
            item("16 Tabs"), item(""), item("Work"), item("Home", marked: true), item("Play"),
            item(""), item("New Empty Tab Group"), item("New Tab Group with 16 Tabs"),
        ])
        XCTAssertEqual(reading, PickerGroupReading(names: ["Work", "Home", "Play"], selectedIndex: 1))
    }

    func testMarkOnUngroupedEntryMeansNoNamedSelection() {
        let reading = classifyPickerItems([item("1 Tab", marked: true), item("Work"), item("Home")])
        XCTAssertEqual(reading, PickerGroupReading(names: ["Work", "Home"], selectedIndex: nil))
    }

    func testMissingMarkMeansNoNamedSelection() {
        let reading = classifyPickerItems([item("Start Page"), item("Work"), item("Home")])
        XCTAssertEqual(reading?.selectedIndex, nil)
        XCTAssertEqual(reading?.names, ["Work", "Home"])
    }

    func testProfileNameIsTreatedAsUngroupedEntry() {
        let reading = classifyPickerItems([item("Personal", marked: true), item("Work")], profileNames: ["Personal"])
        XCTAssertEqual(reading, PickerGroupReading(names: ["Work"], selectedIndex: nil))
    }

    func testCommandsDisabledAndSubmenuItemsAreExcluded() {
        let reading = classifyPickerItems([
            item("Start Page"), item("Work", marked: true), item("Rename…"), item("Manage Tab Groups..."),
            item("Locked", enabled: false), item("Move To", submenu: true),
            item("Bookmark", shortcut: true), item("Home"),
        ])
        XCTAssertEqual(reading, PickerGroupReading(names: ["Work", "Home"], selectedIndex: 0))
    }

    func testGroupStartingWithNewIsDropped() {
        // Documented trade-off: every "New …" counts as a command.
        let reading = classifyPickerItems([item("Start Page"), item("New Ideas", marked: true), item("Work")])
        XCTAssertEqual(reading, PickerGroupReading(names: ["Work"], selectedIndex: nil))
    }

    func testAmbiguousInputIsRejected() {
        XCTAssertNil(classifyPickerItems([item("Work", marked: true), item("Home", marked: true)]))
        XCTAssertNil(classifyPickerItems([item("Start Page"), item("Work"), item("Work")]))
        XCTAssertNil(classifyPickerItems([item("3 Tabs", marked: true)]))
        XCTAssertNil(classifyPickerItems([]))
    }

    // A real user cache: the menu returned these items.
    private let realTitles = ["Start Page", "personal", "watch", "buy", "work", "lb",
                              "New Personal Window", "New work Window", "New LB Window"]
    private let realNames = ["personal", "watch", "buy", "work", "lb"]

    private func realMenu(marked: Int?, separators: Bool) -> [PickerMenuItem] {
        var items: [PickerMenuItem] = []
        for (i, title) in realTitles.enumerated() {
            if separators && (i == 1 || i == 6) { items.append(item("", separator: true)) }
            items.append(item(title, marked: i == marked))
        }
        return items
    }

    func testRealUserMenuWithoutSeparators() {
        for marked in [nil, 0, 1, 3, 5, 6] as [Int?] {
            let reading = classifyPickerItems(realMenu(marked: marked, separators: false))
            XCTAssertEqual(reading?.names, realNames, "marked \(String(describing: marked))")
            let expected: Int? = marked.flatMap { (1...5).contains($0) ? $0 - 1 : nil }
            XCTAssertEqual(reading?.selectedIndex, expected)
        }
    }

    func testRealUserMenuWithSeparators() {
        for marked in [nil, 0, 1, 3, 5, 7] as [Int?] {
            let reading = classifyPickerItems(realMenu(marked: marked, separators: true))
            XCTAssertEqual(reading?.names, realNames)
            let expected: Int? = marked.flatMap { (1...5).contains($0) ? $0 - 1 : nil }
            XCTAssertEqual(reading?.selectedIndex, expected)
        }
    }

    func testSectionAfterUngroupedEntryIsUsedAndOthersIgnored() {
        let reading = classifyPickerItems([
            item("Start Page"), item("", separator: true),
            item("a"), item("b", marked: true), item("", separator: true),
            item("Other"), item("", separator: true), item("New Empty Tab Group"),
        ])
        XCTAssertEqual(reading, PickerGroupReading(names: ["a", "b"], selectedIndex: 1))
    }

    func testEmptyNextSectionFallsBackToFilteredList() {
        let reading = classifyPickerItems([
            item("Start Page"), item("a"), item("b"), item("", separator: true), item("New Empty Tab Group"),
        ])
        XCTAssertEqual(reading?.names, ["a", "b"])
    }

    func testFirstItemIsUngroupedEvenWithOrdinaryName() {
        let reading = classifyPickerItems([item("Work", marked: true), item("Home")])
        XCTAssertEqual(reading, PickerGroupReading(names: ["Home"], selectedIndex: nil))
    }
}

final class GroupOrderSourceTests: XCTestCase {
    private let real = ["personal", "watch", "buy", "work", "lb"]

    func testPickerDoesNotOverwriteSidebarCache() {
        var cache = GroupOrderCache()
        cache.update(names: real, source: .sidebar)
        cache.update(names: ["x", "y"], source: .picker)
        XCTAssertEqual(cache.names, real)
        XCTAssertEqual(cache.source, .sidebar)
        cache.update(names: ["a", "b"], source: .sidebar)
        XCTAssertEqual(cache.names, ["a", "b"])
    }

    func testPickerWithSameListClearsStaleOnSidebarCache() {
        var cache = GroupOrderCache()
        cache.update(names: real, source: .sidebar)
        cache.markStale()
        cache.update(names: real, source: .picker)
        XCTAssertFalse(cache.isStale)
        XCTAssertEqual(cache.source, .sidebar)
    }

    func testPickerWritesWhenNoSidebarCache() {
        var cache = GroupOrderCache()
        cache.update(names: real, source: .picker)
        XCTAssertEqual(cache.source, .picker)
        cache.update(names: ["a", "b"], source: .picker)
        XCTAssertEqual(cache.names, ["a", "b"])
        cache.update(names: real, source: .sidebar)
        XCTAssertEqual(cache.source, .sidebar)
    }

    func testMergeUsesSidebarListAndFindsSelectedTitle() {
        var cache = GroupOrderCache()
        cache.update(names: real, source: .sidebar)
        let reading = PickerGroupReading(names: ["lb", "work"], selectedIndex: 1)
        XCTAssertEqual(mergePickerReading(reading, cache: cache),
                       PickerGroupReading(names: real, selectedIndex: 3))
    }

    func testMergeWithUnknownTitleOrNoMarkOnSidebarCache() {
        var cache = GroupOrderCache()
        cache.update(names: real, source: .sidebar)
        XCTAssertNil(mergePickerReading(PickerGroupReading(names: ["zzz"], selectedIndex: 0), cache: cache))
        XCTAssertEqual(mergePickerReading(PickerGroupReading(names: ["zzz"], selectedIndex: nil), cache: cache),
                       PickerGroupReading(names: real, selectedIndex: nil))
    }

    func testMergePassesThroughWithoutSidebarCache() {
        let reading = PickerGroupReading(names: ["a", "b"], selectedIndex: 1)
        XCTAssertEqual(mergePickerReading(reading, cache: GroupOrderCache()), reading)
        var picked = GroupOrderCache()
        picked.update(names: ["q"], source: .picker)
        XCTAssertEqual(mergePickerReading(reading, cache: picked), reading)
    }

    func testRestoreDropsOldBuggyCache() {
        let bad = ["Start Page", "personal", "watch", "buy", "work", "lb",
                   "New Personal Window", "New work Window", "New LB Window"]
        XCTAssertEqual(GroupOrderCache.restored(names: bad, sourceRawValue: nil), GroupOrderCache())
        XCTAssertEqual(GroupOrderCache.restored(names: bad, sourceRawValue: "picker"), GroupOrderCache())
        XCTAssertEqual(GroupOrderCache.restored(names: real, sourceRawValue: nil), GroupOrderCache())
        XCTAssertEqual(GroupOrderCache.restored(names: real, sourceRawValue: "bogus"), GroupOrderCache())
    }

    func testRestoreKeepsValidCache() {
        let cache = GroupOrderCache.restored(names: real, sourceRawValue: "sidebar")
        XCTAssertEqual(cache.names, real)
        XCTAssertEqual(cache.source, .sidebar)
        XCTAssertFalse(cache.isStale)
        XCTAssertEqual(GroupOrderCache.restored(names: real, sourceRawValue: "picker").source, .picker)
    }
}
