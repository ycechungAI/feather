import Foundation
import Testing
@testable import Feather

struct BookmarksTests {
    private func tempStore() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
    }

    private func makeBookmarks() -> Bookmarks {
        Bookmarks(storeURL: tempStore())
    }

    private func url(_ string: String) -> URL { URL(string: string)! }

    // MARK: - Basic CRUD

    @Test func testAddBookmark() {
        let b = makeBookmarks()
        b.add(title: "Example", url: url("https://example.com"))
        #expect(b.items.count == 1)
        #expect(b.items.first?.bookmark?.title == "Example")
        #expect(b.items.first?.bookmark?.url == url("https://example.com"))
    }

    @Test func testAddUsesHostWhenTitleEmpty() {
        let b = makeBookmarks()
        b.add(title: "", url: url("https://example.com/page"))
        #expect(b.items.first?.title == "example.com")
    }

    @Test func testAddDuplicateURLIgnored() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://example.com"))
        b.add(title: "B", url: url("https://example.com"))
        #expect(b.items.count == 1)
        #expect(b.items.first?.title == "A")
    }

    @Test func testContains() {
        let b = makeBookmarks()
        #expect(!b.contains(url("https://example.com")))
        #expect(!b.contains(nil))
        b.add(title: "A", url: url("https://example.com"))
        #expect(b.contains(url("https://example.com")))
    }

    @Test func testRemoveByURL() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://a.com"))
        b.add(title: "B", url: url("https://b.com"))
        b.remove(url("https://a.com"))
        #expect(b.flattenedBookmarks.map { $0.url } == [url("https://b.com")])
    }

    @Test func testRemoveByURLFindsNestedBookmarks() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://a.com"))
        let fi = b.addFolder(title: "F")
        b.moveNode(from: IndexPath(index: 0), to: IndexPath(indexes: [fi, 0]))
        b.remove(url("https://a.com"))
        #expect(b.flattenedBookmarks.isEmpty)
        // The folder itself remains, now empty.
        #expect(b.items.count == 1)
        #expect(b.items.first?.folder != nil)
    }

    @Test func testRemoveAtRoot() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://a.com"))
        b.add(title: "B", url: url("https://b.com"))
        b.remove(at: 0)
        #expect(b.items.count == 1)
        #expect(b.items.first?.title == "B")
    }

    @Test func testRemoveAtInvalidIndexDoesNothing() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://a.com"))
        b.remove(at: 5)
        b.remove(at: -1)
        #expect(b.items.count == 1)
    }

    @Test func testRenameBookmark() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://a.com"))
        b.rename(at: 0, to: "Renamed")
        #expect(b.items.first?.title == "Renamed")
    }

    @Test func testRenameIgnoresEmptyTitle() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://a.com"))
        b.rename(at: 0, to: "   ")
        #expect(b.items.first?.title == "A")
    }

    // MARK: - Reordering

    @Test func testMoveRootForward() {
        let b = makeBookmarks()
        ["a", "b", "c", "d"].forEach { b.add(title: $0, url: url("https://\($0).com")) }
        b.move(from: 0, to: 3)
        #expect(b.items.map { $0.title } == ["b", "c", "a", "d"])
    }

    @Test func testMoveRootBackward() {
        let b = makeBookmarks()
        ["a", "b", "c", "d"].forEach { b.add(title: $0, url: url("https://\($0).com")) }
        b.move(from: 3, to: 0)
        #expect(b.items.map { $0.title } == ["d", "a", "b", "c"])
    }

    @Test func testMoveToSameIndexIsNoOp() {
        let b = makeBookmarks()
        ["a", "b"].forEach { b.add(title: $0, url: url("https://\($0).com")) }
        b.move(from: 1, to: 1)
        #expect(b.items.map { $0.title } == ["a", "b"])
    }

    @Test func testMoveWithInvalidSourceDoesNothing() {
        let b = makeBookmarks()
        b.add(title: "a", url: url("https://a.com"))
        b.move(from: 9, to: 0)
        #expect(b.items.map { $0.title } == ["a"])
    }

    // MARK: - Folders

    @Test func testAddFolder() {
        let b = makeBookmarks()
        let index = b.addFolder(title: "Dev")
        #expect(index == 0)
        #expect(b.items.first?.folder?.title == "Dev")
        #expect(b.items.first?.folder?.children.count == 0)
    }

    @Test func testAddFolderBlankTitleGetsDefault() {
        let b = makeBookmarks()
        b.addFolder(title: "   ")
        #expect(b.items.first?.folder?.title == "New Folder")
    }

    @Test func testRenameFolder() {
        let b = makeBookmarks()
        b.addFolder(title: "Dev")
        b.renameFolder(at: 0, to: "Work")
        #expect(b.items.first?.folder?.title == "Work")
    }

    @Test func testRenameFolderIgnoresNonFolders() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://a.com"))
        b.renameFolder(at: 0, to: "Nope")
        #expect(b.items.first?.title == "A")
        #expect(b.items.first?.folder == nil)
    }

    @Test func testDeleteFolderDeletesContents() {
        let b = makeBookmarks()
        let fi = b.addFolder(title: "F")
        b.add(title: "A", url: url("https://a.com"))
        b.moveNode(from: IndexPath(index: 1), to: IndexPath(indexes: [fi, 0]))
        #expect(b.flattenedBookmarks.count == 1)
        b.removeNode(at: IndexPath(index: fi))
        #expect(b.items.isEmpty)
        #expect(b.flattenedBookmarks.isEmpty)
    }

    @Test func testMoveNodeIntoFolder() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://a.com"))
        let fi = b.addFolder(title: "F")
        b.moveNode(from: IndexPath(index: 0), to: IndexPath(indexes: [fi, 0]))
        #expect(b.items.count == 1)
        #expect(b.items.first?.folder?.children.map { $0.title } == ["A"])
    }

    @Test func testMoveNodeOutOfFolder() {
        let b = makeBookmarks()
        let fi = b.addFolder(title: "F")
        b.add(title: "A", url: url("https://a.com"))
        b.moveNode(from: IndexPath(index: 1), to: IndexPath(indexes: [fi, 0]))
        b.moveNode(from: IndexPath(indexes: [fi, 0]), to: IndexPath(index: 1))
        #expect(b.items.map { $0.title } == ["F", "A"])
        #expect(b.items.first?.folder?.children.count == 0)
    }

    @Test func testMoveFolderIntoItselfIsRefused() {
        let b = makeBookmarks()
        let fi = b.addFolder(title: "F")
        b.moveNode(from: IndexPath(index: fi), to: IndexPath(indexes: [fi, 0]))
        #expect(b.items.count == 1)
        #expect(b.items.first?.folder?.children.count == 0)
    }

    @Test func testMoveNodeBetweenFolders() {
        let b = makeBookmarks()
        let f1 = b.addFolder(title: "One")
        let f2 = b.addFolder(title: "Two")
        b.add(title: "A", url: url("https://a.com"))
        b.moveNode(from: IndexPath(index: 2), to: IndexPath(indexes: [f1, 0]))
        b.moveNode(from: IndexPath(indexes: [f1, 0]), to: IndexPath(indexes: [f2, 0]))
        #expect(b.node(at: IndexPath(indexes: [f1, 0])) == nil)
        #expect(b.node(at: IndexPath(indexes: [f2, 0]))?.title == "A")
    }

    @Test func testNodeAtInvalidPathReturnsNil() {
        let b = makeBookmarks()
        #expect(b.node(at: IndexPath(index: 0)) == nil)
        b.addFolder(title: "F")
        #expect(b.node(at: IndexPath(indexes: [0, 5])) == nil)
        #expect(b.node(at: IndexPath()) == nil)
    }

    @Test func testFlattenedBookmarks() {
        let b = makeBookmarks()
        b.add(title: "Root", url: url("https://root.com"))
        let fi = b.addFolder(title: "F")
        b.add(title: "A", url: url("https://a.com"))
        b.moveNode(from: IndexPath(index: 2), to: IndexPath(indexes: [fi, 0]))
        #expect(b.flattenedBookmarks.map { $0.title } == ["Root", "A"])
    }

    // MARK: - Reordering within a folder

    @Test func testMoveUpAndDownAtRoot() {
        let b = makeBookmarks()
        ["a", "b", "c"].forEach { b.add(title: $0, url: url("https://\($0).com")) }
        #expect(b.moveDown(at: IndexPath(index: 0)))
        #expect(b.items.map { $0.title } == ["b", "a", "c"])
        #expect(b.moveUp(at: IndexPath(index: 1)))
        #expect(b.items.map { $0.title } == ["a", "b", "c"])
        #expect(!b.moveUp(at: IndexPath(index: 0)))
        #expect(!b.moveDown(at: IndexPath(index: 2)))
    }

    @Test func testMoveUpAndDownWithinFolder() {
        let b = makeBookmarks()
        let fi = b.addFolder(title: "F")
        ["x", "y", "z"].forEach { b.add(title: $0, url: url("https://\($0).com")) }
        for i in 0..<3 {
            b.moveNode(from: IndexPath(index: 1), to: IndexPath(indexes: [fi, i]))
        }
        #expect(b.items[fi].folder?.children.map { $0.title } == ["x", "y", "z"])
        #expect(b.moveDown(at: IndexPath(indexes: [fi, 0])))
        #expect(b.items[fi].folder?.children.map { $0.title } == ["y", "x", "z"])
        #expect(b.moveUp(at: IndexPath(indexes: [fi, 1])))
        #expect(b.items[fi].folder?.children.map { $0.title } == ["x", "y", "z"])
        #expect(!b.moveUp(at: IndexPath(indexes: [fi, 0])))
        #expect(!b.moveDown(at: IndexPath(indexes: [fi, 2])))
    }

    @Test func testAddFolderInsideFolder() {
        let b = makeBookmarks()
        let fi = b.addFolder(title: "F")
        let sub = b.addFolder(title: "Sub", in: IndexPath(index: fi))
        #expect(sub == IndexPath(indexes: [fi, 0]))
        #expect(b.items[fi].folder?.children.first?.folder?.title == "Sub")
    }

    @Test func testAddFolderInsideBookmarkIsNoOp() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://a.com"))
        #expect(b.addFolder(title: "Sub", in: IndexPath(index: 0)) == nil)
        #expect(b.items.count == 1)
    }

    @Test func testMoveFolderIntoFolder() {
        let b = makeBookmarks()
        b.addFolder(title: "One")
        let two = b.addFolder(title: "Two")
        b.moveNode(from: IndexPath(index: 0), to: IndexPath(indexes: [two, 0]))
        #expect(b.items.map { $0.title } == ["Two"])
        #expect(b.items[0].folder?.children.first?.folder?.title == "One")
    }

    @Test func testMoveFolderIntoDescendantIsRefused() {
        let b = makeBookmarks()
        let fi = b.addFolder(title: "F")
        b.addFolder(title: "Sub", in: IndexPath(index: fi))
        // F must not be movable into its own child.
        b.moveNode(from: IndexPath(index: fi), to: IndexPath(indexes: [fi, 0, 0]))
        #expect(b.items.count == 1)
        #expect(b.items[0].folder?.children.first?.folder?.title == "Sub")
        #expect(b.items[0].folder?.children.first?.folder?.children.count == 0)
    }

    // MARK: - Persistence

    @Test func testPersistenceRoundTrip() {
        let store = tempStore()
        let b = Bookmarks(storeURL: store)
        b.add(title: "A", url: url("https://a.com"))
        let fi = b.addFolder(title: "F")
        b.add(title: "B", url: url("https://b.com"))
        b.moveNode(from: IndexPath(index: 2), to: IndexPath(indexes: [fi, 0]))

        let reloaded = Bookmarks(storeURL: store)
        #expect(reloaded.items == b.items)
    }

    @Test func testMigrationFromFlatJSON() throws {
        let store = tempStore()
        let old = #"[{"title":"A","url":"https://a.com"},{"title":"B","url":"https://b.com"}]"#
        try old.write(to: store, atomically: true, encoding: .utf8)

        let b = Bookmarks(storeURL: store)
        #expect(b.items.count == 2)
        #expect(b.items.map { $0.title } == ["A", "B"])
        #expect(b.items.allSatisfy { $0.bookmark != nil })

        // The migrated file is rewritten in the new format.
        let json = try String(contentsOf: store, encoding: .utf8)
        #expect(json.contains("\"kind\""))
    }

    // MARK: - Import / export

    private var nestedHTML: String {
        """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <TITLE>Bookmarks</TITLE>
        <H1>Bookmarks</H1>
        <DL><p>
        <DT><H3>Dev</H3>
        <DL><p>
        <DT><A HREF="https://a.com">A</A>
        <DT><H3>Sub</H3>
        <DL><p>
        <DT><A HREF="https://b.com">B</A>
        </DL><p>
        </DL><p>
        <DT><A HREF="https://c.com">C</A>
        </DL><p>
        """
    }

    @Test func testImportHTMLPreservesNestedFolders() {
        let b = makeBookmarks()
        #expect(b.importHTML(nestedHTML) == 3)
        #expect(b.items.count == 2)
        let folder = b.items.first?.folder
        #expect(folder?.title == "Dev")
        #expect(folder?.children.count == 2)
        #expect(folder?.children.first?.title == "A")
        #expect(folder?.children.last?.folder?.title == "Sub")
        #expect(folder?.children.last?.folder?.children.first?.title == "B")
        #expect(b.items.last?.title == "C")
    }

    @Test func testImportHTMLSkipsDuplicates() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://a.com"))
        // B and C are new; A is already present.
        #expect(b.importHTML(nestedHTML) == 2)
    }

    @Test func testImportHTMLTreatsBookmarksBarAsTransparent() {
        let b = makeBookmarks()
        let html = """
        <DL><p>
        <DT><H3 PERSONAL_TOOLBAR_FOLDER="true">Bookmarks Bar</H3>
        <DL><p>
        <DT><A HREF="https://a.com">A</A>
        </DL><p>
        </DL><p>
        """
        #expect(b.importHTML(html) == 1)
        #expect(b.items.count == 1)
        #expect(b.items.first?.title == "A")
    }

    @Test func testExportHTMLContainsFolderStructure() throws {
        let b = makeBookmarks()
        let fi = b.addFolder(title: "Dev")
        b.add(title: "A", url: url("https://a.com"))
        b.moveNode(from: IndexPath(index: 1), to: IndexPath(indexes: [fi, 0]))

        let html = b.exportHTML()
        #expect(html.contains(">Dev</H3>"))
        #expect(html.contains("https://a.com"))
        // The folder's heading comes before its children.
        let h3 = try #require(html.range(of: ">Dev</H3>")?.lowerBound)
        let link = try #require(html.range(of: "https://a.com")?.lowerBound)
        #expect(h3 < link)
    }

    @Test func testExportImportRoundTrip() {
        let b = makeBookmarks()
        let fi = b.addFolder(title: "Dev")
        b.add(title: "A", url: url("https://a.com"))
        b.moveNode(from: IndexPath(index: 1), to: IndexPath(indexes: [fi, 0]))
        b.add(title: "C", url: url("https://c.com"))

        let b2 = makeBookmarks()
        #expect(b2.importHTML(b.exportHTML()) == 2)
        #expect(b2.flattenedBookmarks.map { $0.title } == ["A", "C"])
        #expect(b2.items.first?.folder?.title == "Dev")
    }

    // MARK: - Bookmark Manager helpers

    @Test func testUpdateBookmarkEditsTitleAndURL() {
        let b = makeBookmarks()
        b.add(title: "Old", url: url("https://old.example.com"))
        let ok = b.updateBookmark(at: IndexPath(index: 0), title: "New", url: url("https://new.example.com/path"))
        #expect(ok)
        #expect(b.items.first?.bookmark?.title == "New")
        #expect(b.items.first?.bookmark?.url == url("https://new.example.com/path"))
        // Rejects non-http(s) URLs.
        #expect(!b.updateBookmark(at: IndexPath(index: 0), title: "Bad", url: url("javascript:alert(1)")))
    }

    @Test func testDuplicateDetectionAndRemoval() {
        let b = makeBookmarks()
        b.add(title: "First", url: url("https://Example.com/"))
        let fi = b.addFolder(title: "Dupes")
        b.insertNode(.bookmark(Bookmark(title: "Second", url: url("https://example.com"))), at: IndexPath(indexes: [fi, 0]))
        b.insertNode(.bookmark(Bookmark(title: "Unique", url: url("https://other.com"))), at: IndexPath(indexes: [fi, 1]))

        #expect(b.duplicateBookmarkPaths() == [IndexPath(indexes: [fi, 0])])
        #expect(b.removeDuplicates() == 1)
        #expect(b.flattenedBookmarks.map(\.title) == ["First", "Unique"])
    }

    @Test func testBulkMoveAndBulkRemove() {
        let b = makeBookmarks()
        b.add(title: "A", url: url("https://a.com"))
        b.add(title: "B", url: url("https://b.com"))
        b.add(title: "C", url: url("https://c.com"))
        let fi = b.addFolder(title: "Target")

        let moved = b.moveNodes(at: [IndexPath(index: 0), IndexPath(index: 2)], into: IndexPath(index: fi))
        #expect(moved == 2)
        #expect(b.items.map(\.title) == ["B", "Target"])
        #expect(b.items[1].folder?.children.map(\.title) == ["A", "C"])

        let removed = b.removeNodes(at: [IndexPath(indexes: [1, 0]), IndexPath(indexes: [1, 1])])
        #expect(removed == 2)
        #expect(b.items[1].folder?.children.isEmpty == true)
    }
}
