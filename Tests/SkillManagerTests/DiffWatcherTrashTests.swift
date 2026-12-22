// Created by a

import Foundation
import XCTest
@testable import SkillManager

final class DiffWatcherTrashTests: XCTestCase {
    private var sandbox: URL!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SkillManager-DiffWatcherTrash-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sandbox = root
    }

    override func tearDownWithError() throws {
        if sandbox != nil {
            try? FileManager.default.removeItem(at: sandbox)
        }
        sandbox = nil
    }

    func testDiffLinesNormalizesNewlinesAndShortCircuitsIdenticalText() {
        XCTAssertEqual(SkillDiffService.diffLines(vaultText: "a\r\nb\r", incomingText: "a\nb\n"), .identical)
        XCTAssertEqual(SkillDiffService.diffLines(vaultText: "a\n", incomingText: "a"), .identical)
        let huge = Array(repeating: "same", count: 4_000).joined(separator: "\n")
        XCTAssertEqual(SkillDiffService.diffLines(vaultText: huge, incomingText: huge), .identical)
    }

    func testDiffLinesRejectsEitherSideOverLineLimit() {
        let base = Array(repeating: "x", count: SkillDiffService.maxDiffLines).joined(separator: "\n")
        let changed = Array(repeating: "x", count: SkillDiffService.maxDiffLines - 1).joined(separator: "\n") + "\ny"
        guard case .hunks = SkillDiffService.diffLines(vaultText: base, incomingText: changed) else {
            return XCTFail("3000 行以内应给出 hunk")
        }
        let tooMany = Array(repeating: "x", count: SkillDiffService.maxDiffLines + 1).joined(separator: "\n")
        guard case .binaryOrTooLarge(let reason) = SkillDiffService.diffLines(vaultText: tooMany, incomingText: tooMany + "\n") else {
            return XCTFail("超过行数上限应降级")
        }
        XCTAssertFalse(reason.isEmpty)
    }

    func testDiffLinesHunkHeaderLineNumbersAndContextSplit() {
        let replaced = SkillDiffService.diffLines(vaultText: "alpha\nbeta\ngamma\n", incomingText: "alpha\nBETA\ngamma\n")
        guard case .hunks(let hunks) = replaced else {
            return XCTFail("应产生 hunk，实际 \(replaced)")
        }
        XCTAssertEqual(hunks.count, 1)
        XCTAssertEqual(hunks[0].id, 1)
        XCTAssertEqual(hunks[0].header, "@@ -1,3 +1,3 @@")
        XCTAssertEqual(hunks[0].lines.map(\.kind), [.context, .removed, .added, .context])
        XCTAssertEqual(hunks[0].lines.map(\.vaultLineNumber), [1, 2, nil, 3])
        XCTAssertEqual(hunks[0].lines.map(\.incomingLineNumber), [1, nil, 2, 3])
        XCTAssertEqual(hunks[0].lines.map(\.text), ["alpha", "beta", "BETA", "gamma"])
        XCTAssertEqual(Set(hunks[0].lines.map(\.id)).count, hunks[0].lines.count)

        let prepend = SkillDiffService.diffLines(
            vaultText: "a\nb\n",
            incomingText: "x\na\nb\n",
            contextRadius: 0
        )
        guard case .hunks(let prependHunks) = prepend else {
            return XCTFail("prepend")
        }
        XCTAssertEqual(prependHunks.map(\.header), ["@@ -0,0 +1,1 @@"])
        XCTAssertEqual(prependHunks[0].lines.map(\.kind), [.added])
        XCTAssertEqual(prependHunks[0].lines.map(\.incomingLineNumber), [1])

        let deleted = SkillDiffService.diffLines(vaultText: "a\n", incomingText: "", contextRadius: 0)
        guard case .hunks(let deletedHunks) = deleted else {
            return XCTFail("delete")
        }
        XCTAssertEqual(deletedHunks.map(\.header), ["@@ -1,1 +0,0 @@"])

        let middle = SkillDiffService.diffLines(vaultText: "a\nb\n", incomingText: "a\nX\nb\n", contextRadius: 0)
        guard case .hunks(let middleHunks) = middle else {
            return XCTFail("middle")
        }
        XCTAssertEqual(middleHunks.map(\.header), ["@@ -1,0 +2,1 @@"])

        var vaultLines: [String] = []
        var incomingLines: [String] = []
        for number in 1...20 {
            vaultLines.append("line\(number)")
            if number == 2 {
                incomingLines.append("CHANGED")
            } else if number == 16 {
                incomingLines.append("CHANGED2")
            } else {
                incomingLines.append("line\(number)")
            }
        }
        let split = SkillDiffService.diffLines(
            vaultText: vaultLines.joined(separator: "\n") + "\n",
            incomingText: incomingLines.joined(separator: "\n") + "\n"
        )
        guard case .hunks(let splitHunks) = split else {
            return XCTFail("split \(split)")
        }
        XCTAssertEqual(splitHunks.map(\.header), ["@@ -1,5 +1,5 @@", "@@ -13,7 +13,7 @@"])
        XCTAssertEqual(splitHunks.map(\.id), [1, 2])
        XCTAssertEqual(splitHunks[1].lines.first?.text, "line13")
        XCTAssertEqual(splitHunks[1].lines.last?.text, "line19")
    }

    func testCompareDirectoriesClassifiesSortsAndSkipsHiddenAndSymlinkTargets() throws {
        let vault = try makeDirectory("vault-skill")
        let incoming = try makeDirectory("incoming-skill")
        try write("same", to: "SKILL.md", under: vault)
        try write("same", to: "SKILL.md", under: incoming)
        try write("keep", to: "a.txt", under: vault)
        try write("keep", to: "a.txt", under: incoming)
        try write("old", to: "b.txt", under: vault)
        try write("new", to: "b.txt", under: incoming)
        try write("gone", to: "d.txt", under: vault)
        try write("fresh", to: "c.txt", under: incoming)
        try write("vault-secret", to: ".secret", under: vault)
        try write("incoming-secret", to: ".secret", under: incoming)
        try write("nested-secret", to: ".hidden/secret.txt", under: incoming)
        let outside = sandbox.appendingPathComponent("outside-target")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("do-not-follow".utf8).write(to: outside.appendingPathComponent("secret.txt"))
        try FileManager.default.createSymbolicLink(
            atPath: vault.appendingPathComponent("jump").path,
            withDestinationPath: "local-target"
        )
        try FileManager.default.createSymbolicLink(
            atPath: incoming.appendingPathComponent("jump").path,
            withDestinationPath: outside.path
        )

        let beforeVault = try SkillHashing.directoryContentHash(at: vault)
        let beforeIncoming = try SkillHashing.directoryContentHash(at: incoming)
        let diff = try SkillDiffService.compareDirectories(vaultURL: vault, incomingURL: incoming, folderName: "demo")
        XCTAssertEqual(try SkillHashing.directoryContentHash(at: vault), beforeVault)
        XCTAssertEqual(try SkillHashing.directoryContentHash(at: incoming), beforeIncoming)

        XCTAssertEqual(diff.skillFolderName, "demo")
        XCTAssertEqual(diff.files.map(\.relativePath), ["SKILL.md", "b.txt", "c.txt", "d.txt", "jump", "a.txt"])
        XCTAssertEqual(diff.files.map(\.status), [.unchanged, .modified, .added, .removed, .modified, .unchanged])
        XCTAssertEqual(diff.files.map(\.id), diff.files.map(\.relativePath))
        XCTAssertEqual(diff.addedCount, 1)
        XCTAssertEqual(diff.removedCount, 1)
        XCTAssertEqual(diff.modifiedCount, 2)
        XCTAssertEqual(diff.unchangedCount, 2)
        XCTAssertTrue(diff.hasDifferences)
        XCTAssertEqual(diff.vaultEstimatedTokens, 1)
        XCTAssertEqual(diff.incomingEstimatedTokens, 1)
        XCTAssertEqual(diff.tokenDelta, 0)
        XCTAssertNil(diff.files.first { $0.relativePath == "a.txt" }?.textDiff)
        guard case .hunks = diff.files.first(where: { $0.relativePath == "b.txt" })?.textDiff else {
            return XCTFail("b.txt 应有行级 diff")
        }
        XCTAssertNil(diff.files.first { $0.relativePath == "c.txt" }?.vaultByteCount)
        XCTAssertNil(diff.files.first { $0.relativePath == "d.txt" }?.incomingByteCount)
        XCTAssertFalse(diff.files.contains { $0.relativePath.contains("secret") })
        XCTAssertFalse(diff.files.contains { $0.relativePath.hasPrefix("jump/") })

        try FileManager.default.removeItem(at: incoming.appendingPathComponent("jump"))
        try FileManager.default.createSymbolicLink(
            atPath: incoming.appendingPathComponent("jump").path,
            withDestinationPath: "local-target"
        )
        let aligned = try SkillDiffService.compareDirectories(vaultURL: vault, incomingURL: incoming, folderName: "demo")
        XCTAssertEqual(aligned.files.first { $0.relativePath == "jump" }?.status, .unchanged)
        try Data("changed-behind-link".utf8).write(to: outside.appendingPathComponent("secret.txt"))
        let afterFollow = try SkillDiffService.compareDirectories(vaultURL: vault, incomingURL: incoming, folderName: "demo")
        XCTAssertEqual(afterFollow.files.first { $0.relativePath == "jump" }?.status, .unchanged)
        XCTAssertFalse(afterFollow.files.contains { $0.relativePath == "jump/secret.txt" })
    }

    func testCompareDirectoriesTokensBinaryLargeFilesAndReadOnlySymlinkSkillMarkdown() throws {
        let vault = try makeDirectory("tokens/vault")
        let incoming = try makeDirectory("tokens/incoming")
        try write("你好", to: "SKILL.md", under: vault)
        try write("abcd", to: "SKILL.md", under: incoming)
        try write("plain", to: "note.txt", under: vault)
        var binary = Data("hello".utf8)
        binary.append(0)
        binary.append(contentsOf: Data("world".utf8))
        try binary.write(to: vault.appendingPathComponent("blob.bin"))
        try Data("text".utf8).write(to: incoming.appendingPathComponent("blob.bin"))
        try Data([0xFF, 0xFE]).write(to: incoming.appendingPathComponent("bad.txt"))
        let hugeCount = SkillDiffService.maxTextDiffBytes + 1
        let huge = Data(repeating: 0x61, count: hugeCount)
        try huge.write(to: vault.appendingPathComponent("big.bin"))
        try huge.write(to: incoming.appendingPathComponent("big.bin"))
        var hugeChanged = huge
        hugeChanged[hugeChanged.count - 1] = 0x62
        try hugeChanged.write(to: incoming.appendingPathComponent("big-changed.bin"))
        try huge.write(to: vault.appendingPathComponent("big-changed.bin"))

        let linked = try makeDirectory("tokens/linked-skill")
        try write("abcd", to: "SKILL.md", under: linked)
        let skillLink = vault.appendingPathComponent("linked.md")
        try FileManager.default.createSymbolicLink(atPath: skillLink.path, withDestinationPath: "SKILL.md")

        let diff = try SkillDiffService.compareDirectories(vaultURL: vault, incomingURL: incoming, folderName: "tokens")
        XCTAssertEqual(diff.vaultEstimatedTokens, 1)
        XCTAssertEqual(diff.incomingEstimatedTokens, 1)
        let blob = try XCTUnwrap(diff.files.first { $0.relativePath == "blob.bin" })
        guard case .binaryOrTooLarge = blob.textDiff else {
            return XCTFail("含空字节应降级")
        }
        let bad = try XCTUnwrap(diff.files.first { $0.relativePath == "bad.txt" })
        XCTAssertEqual(bad.status, .added)
        guard case .binaryOrTooLarge = bad.textDiff else {
            return XCTFail("非法 UTF-8 应降级")
        }
        let big = try XCTUnwrap(diff.files.first { $0.relativePath == "big.bin" })
        XCTAssertEqual(big.status, .unchanged)
        XCTAssertNil(big.textDiff)
        XCTAssertEqual(big.vaultByteCount, Int64(hugeCount))
        let bigChanged = try XCTUnwrap(diff.files.first { $0.relativePath == "big-changed.bin" })
        XCTAssertEqual(bigChanged.status, .modified)
        guard case .binaryOrTooLarge(let reason) = bigChanged.textDiff else {
            return XCTFail("超大文件不应做行级 diff")
        }
        XCTAssertTrue(reason.contains("\(SkillDiffService.maxTextDiffBytes)"))

        let symlinkSkill = try makeDirectory("tokens/symlink-skill")
        let realMarkdown = symlinkSkill.appendingPathComponent("real.md")
        try Data("abcd".utf8).write(to: realMarkdown)
        try FileManager.default.createSymbolicLink(
            atPath: symlinkSkill.appendingPathComponent("SKILL.md").path,
            withDestinationPath: "real.md"
        )
        let emptyPeer = try makeDirectory("tokens/symlink-peer")
        try write("abcd", to: "SKILL.md", under: emptyPeer)
        let symlinkDiff = try SkillDiffService.compareDirectories(
            vaultURL: symlinkSkill,
            incomingURL: emptyPeer,
            folderName: "symlink-skill"
        )
        XCTAssertEqual(symlinkDiff.vaultEstimatedTokens, 0)
        XCTAssertEqual(symlinkDiff.incomingEstimatedTokens, 1)
        let skillEntry = try XCTUnwrap(symlinkDiff.files.first { $0.relativePath == "SKILL.md" })
        XCTAssertEqual(skillEntry.status, .modified)
        guard case .binaryOrTooLarge = skillEntry.textDiff else {
            return XCTFail("软链与普通文件类型不同")
        }

        let missing = sandbox.appendingPathComponent("missing-dir")
        XCTAssertThrowsError(try SkillDiffService.compareDirectories(vaultURL: missing, incomingURL: emptyPeer, folderName: "x"))
    }

    func testCompareDirectoriesTreatsNewlineOnlyChangeAsModifiedButIdenticalText() throws {
        let vault = try makeDirectory("crlf/vault")
        let incoming = try makeDirectory("crlf/incoming")
        try Data("a\r\nb".utf8).write(to: vault.appendingPathComponent("SKILL.md"))
        try Data("a\nb".utf8).write(to: incoming.appendingPathComponent("SKILL.md"))
        let diff = try SkillDiffService.compareDirectories(vaultURL: vault, incomingURL: incoming, folderName: "crlf")
        let entry = try XCTUnwrap(diff.files.first { $0.relativePath == "SKILL.md" })
        XCTAssertEqual(entry.status, .modified)
        XCTAssertEqual(entry.textDiff, .identical)
        XCTAssertTrue(diff.hasDifferences)
    }

    func testMockDiffStaysInMemory() {
        let discovery = makeDiscovery(tokens: 18)
        let added = SkillDiffService.mockDiff(for: discovery, existingSkill: nil)
        XCTAssertEqual(added.skillFolderName, "pdf-reader")
        XCTAssertEqual(added.vaultDirectoryPath, "")
        XCTAssertEqual(added.incomingDirectoryPath, "/tmp/incoming/pdf-reader")
        XCTAssertEqual(added.vaultEstimatedTokens, 0)
        XCTAssertEqual(added.incomingEstimatedTokens, 18)
        XCTAssertEqual(added.tokenDelta, 18)
        XCTAssertEqual(added.files.count, 1)
        XCTAssertEqual(added.files[0].status, .added)
        XCTAssertNil(added.files[0].vaultByteCount)
        XCTAssertEqual(added.addedCount, 1)
        XCTAssertTrue(added.hasDifferences)
        guard case .hunks = added.files[0].textDiff else {
            return XCTFail("新增预览应有文本 diff")
        }

        let markdown = "---\nname: \(discovery.nativeName)\ndescription: \(discovery.nativeDescription)\n---\n"
        let existing = SkillItem(
            id: "pdf-reader",
            folderName: "pdf-reader",
            nativeName: "PDF Reader",
            estimatedTokens: 9,
            updatedAt: Date(),
            rawSkillMarkdown: markdown
        )
        let same = SkillDiffService.mockDiff(for: discovery, existingSkill: existing)
        XCTAssertEqual(same.files[0].status, .unchanged)
        XCTAssertNil(same.files[0].textDiff)
        XCTAssertEqual(same.vaultDirectoryPath, "pdf-reader")
        XCTAssertEqual(same.vaultEstimatedTokens, 9)
        XCTAssertFalse(same.hasDifferences)

        let external = DiscoveredSkill(
            id: UUID(),
            folderName: "pdf-reader",
            discoveredPath: "/tmp/link",
            sourceTargetID: "claude-global",
            nativeName: "PDF Reader",
            nativeDescription: "其他",
            directoryContentHash: "hash",
            estimatedTokens: 4,
            conflict: .contentDiffers(existingSkillID: "pdf-reader"),
            resolution: .skip,
            isSelected: true,
            externalSymlinkTargetPath: "/real/pdf-reader"
        )
        let preview = SkillDiffService.mockDiff(for: external, existingSkill: existing)
        XCTAssertEqual(preview.incomingDirectoryPath, "/real/pdf-reader")
        XCTAssertEqual(preview.files[0].status, .modified)
    }

    func testFileWatchEventClassification() {
        let manifest = FileWatchEvent.classify(
            paths: [
                "/vault",
                "/vault/.dat.nosync69E3.9EHojv",
                "/vault/vault-manifest.json"
            ],
            vaultRootPath: "/vault"
        )
        XCTAssertTrue(manifest.isManifestOnly)
        XCTAssertFalse(manifest.isTrashOnly)
        XCTAssertEqual(
            manifest.paths,
            ["/vault", "/vault/.dat.nosync69E3.9EHojv", "/vault/vault-manifest.json"]
        )

        let otherTemps = [
            "/vault/.dat.nosync69E3.Wiz63L",
            "/vault/vault-manifest.json.ABCD12",
            "/vault/.vault-manifest.json.8F3A.tmp"
        ]
        for path in otherTemps {
            let event = FileWatchEvent.classify(paths: ["/vault", path], vaultRootPath: "/vault")
            XCTAssertTrue(event.isManifestOnly, path)
        }

        let trash = FileWatchEvent.classify(
            paths: ["/vault", "/vault/.trash", "/vault/.trash/20200102-030405-demo/SKILL.md"],
            vaultRootPath: "/vault"
        )
        XCTAssertTrue(trash.isTrashOnly)
        XCTAssertFalse(trash.isManifestOnly)

        let mixed = FileWatchEvent.classify(
            paths: ["/vault/vault-manifest.json", "/vault/pdf/SKILL.md"],
            vaultRootPath: "/vault"
        )
        XCTAssertFalse(mixed.isManifestOnly)
        XCTAssertFalse(mixed.isTrashOnly)

        XCTAssertFalse(FileWatchEvent.classify(paths: ["/vault"], vaultRootPath: "/vault").isManifestOnly)
        XCTAssertFalse(FileWatchEvent.classify(paths: ["/vault/.DS_Store"], vaultRootPath: "/vault").isManifestOnly)
        XCTAssertFalse(
            FileWatchEvent.classify(paths: ["/vault/pdf/vault-manifest.json"], vaultRootPath: "/vault").isManifestOnly
        )
        XCTAssertFalse(
            FileWatchEvent.classify(paths: ["/vault/pdf/.dat.nosync69E3.abcdEF"], vaultRootPath: "/vault").isManifestOnly
        )
        XCTAssertFalse(FileWatchEvent.classify(paths: ["/vault/.dat.nosync.XXXXXX"], vaultRootPath: "/vault").isManifestOnly)
        let empty = FileWatchEvent.classify(paths: [], vaultRootPath: "/vault")
        XCTAssertTrue(empty.paths.isEmpty)
        XCTAssertFalse(empty.isTrashOnly)
        XCTAssertFalse(empty.isManifestOnly)

        let sibling = FileWatchEvent.classify(
            paths: ["/vault/.trash/item", "/vault/pdf/SKILL.md"],
            vaultRootPath: "/vault"
        )
        XCTAssertFalse(sibling.isTrashOnly)
    }

    func testFSEventsStartStopFiltersDedupesAndDeinit() throws {
        let first = try makeDirectory("watch/a")
        let second = try makeDirectory("watch/b")
        let file = sandbox.appendingPathComponent("watch/note.txt")
        try Data("n".utf8).write(to: file)
        let watcher = FSEventsFileWatcher()
        let box = EventBox()
        let missing = first.appendingPathComponent("missing").path
        let dotted = (first.deletingLastPathComponent().path as NSString).appendingPathComponent("a/../b")
        watcher.start(
            paths: [second.path, first.path, first.path, missing, file.path, dotted],
            vaultRootPath: sandbox.path
        ) { event in
            box.append(event)
        }
        XCTAssertTrue(watcher.isWatching)
        XCTAssertEqual(watcher.watchedPaths, [canonical(first.path), canonical(second.path)])

        watcher.start(paths: [], vaultRootPath: sandbox.path) { _ in }
        XCTAssertFalse(watcher.isWatching)
        XCTAssertTrue(watcher.watchedPaths.isEmpty)
        watcher.stop()
        XCTAssertFalse(watcher.isWatching)

        for _ in 0..<12 {
            let transient = FSEventsFileWatcher()
            transient.start(paths: [first.path], vaultRootPath: sandbox.path) { _ in }
            XCTAssertTrue(transient.isWatching)
        }
    }

    func testFSEventsEmitsClassifiedEventsAndStopSilencesCallback() throws {
        let vault = try makeDirectory("live-vault")
        try FileManager.default.createDirectory(
            at: vault.appendingPathComponent(".trash/item", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: vault.appendingPathComponent("pdf-reader", isDirectory: true),
            withIntermediateDirectories: true
        )
        let watcher = FSEventsFileWatcher()
        let box = EventBox()
        watcher.start(paths: [vault.path], vaultRootPath: vault.path) { event in
            box.append(event)
        }
        defer { watcher.stop() }
        XCTAssertTrue(watcher.isWatching)
        // 建目录的 FSEvents 可能晚于 SinceNow 才入队，先让它们单独落定，避免和清单写盘粘成一批。
        Thread.sleep(forTimeInterval: 1.0)
        let settled = box.snapshot().count

        try Data("{\"version\":1}".utf8).write(
            to: vault.appendingPathComponent("vault-manifest.json"),
            options: .atomic
        )
        XCTAssertTrue(
            waitUntil(timeout: 4) {
                box.snapshot().dropFirst(settled).contains { $0.isManifestOnly && !$0.isTrashOnly }
            },
            "未收到清单事件：\(box.snapshot())"
        )

        let afterManifest = box.snapshot().count
        try Data("skill".utf8).write(to: vault.appendingPathComponent(".trash/item/SKILL.md"))
        XCTAssertTrue(
            waitUntil(timeout: 4) {
                box.snapshot().dropFirst(afterManifest).contains { $0.isTrashOnly && !$0.isManifestOnly }
            },
            "未收到废纸篓事件：\(box.snapshot())"
        )

        let afterTrash = box.snapshot().count
        try Data("body".utf8).write(to: vault.appendingPathComponent("pdf-reader/SKILL.md"))
        XCTAssertTrue(
            waitUntil(timeout: 4) {
                box.snapshot().dropFirst(afterTrash).contains { event in
                    !event.isManifestOnly && !event.isTrashOnly && event.paths.contains { $0.hasSuffix("pdf-reader/SKILL.md") }
                }
            },
            "未收到技能事件：\(box.snapshot())"
        )

        watcher.stop()
        let countAfterStop = box.snapshot().count
        try Data("later".utf8).write(to: vault.appendingPathComponent("pdf-reader/extra.txt"))
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertEqual(box.snapshot().count, countAfterStop)
        XCTAssertFalse(watcher.isWatching)
    }

    func testNoOpAndMockFileWatcher() {
        let noop = NoOpFileWatcher()
        let noopEvents = EventBox()
        noop.start(paths: ["/tmp/does-not-matter"], vaultRootPath: "/tmp") { event in
            noopEvents.append(event)
        }
        noop.stop()
        XCTAssertTrue(noopEvents.snapshot().isEmpty)
        XCTAssertFalse(noop.isWatching)
        XCTAssertTrue(noop.watchedPaths.isEmpty)

        let mock = MockFileWatcher()
        XCTAssertEqual(mock.startCount, 0)
        XCTAssertEqual(mock.stopCount, 0)
        let box = EventBox()
        mock.start(paths: ["/tmp/b", "/tmp/a/../b", "/tmp/a"], vaultRootPath: "/vault") { event in
            box.append(event)
        }
        XCTAssertEqual(mock.startCount, 1)
        XCTAssertTrue(mock.isWatching)
        XCTAssertEqual(mock.watchedPaths, [canonical("/tmp/a"), canonical("/tmp/b")])
        mock.emit(paths: ["/vault/.trash/20200102-030405-demo"])
        mock.emit(paths: ["/vault", "/vault/.dat.nosync69E3.9EHojv", "/vault/vault-manifest.json"])
        let events = box.snapshot()
        XCTAssertEqual(events.count, 2)
        XCTAssertTrue(events[0].isTrashOnly)
        XCTAssertTrue(events[1].isManifestOnly)
        mock.stop()
        XCTAssertEqual(mock.stopCount, 1)
        XCTAssertFalse(mock.isWatching)
        XCTAssertTrue(mock.watchedPaths.isEmpty)
        mock.emit(paths: ["/vault/pdf/SKILL.md"])
        XCTAssertEqual(box.snapshot().count, 2)
        mock.stop()
        XCTAssertEqual(mock.stopCount, 2)

        let idle = MockFileWatcher()
        idle.emit(paths: ["/vault/vault-manifest.json"])
        XCTAssertEqual(idle.startCount, 0)
    }

    func testTrashListOrderBytesAndRestorableFlag() throws {
        let vault = try makeDirectory("vault")
        let service = TrashService(vaultRootURL: vault)
        XCTAssertEqual(service.trashDirectoryURL.lastPathComponent, ".trash")
        XCTAssertEqual(try service.listItems(), [])

        let older = try makeTrashItem("20200102-030405-pdf-reader", under: vault)
        try write("abcd", to: "SKILL.md", under: older)
        try write("zz", to: "notes/a.txt", under: older)
        let outside = sandbox.appendingPathComponent("big-outside.bin")
        try Data(repeating: 0x41, count: 8_000).write(to: outside)
        try FileManager.default.createSymbolicLink(
            atPath: older.appendingPathComponent("jump").path,
            withDestinationPath: outside.path
        )
        try Data("dot".utf8).write(to: older.appendingPathComponent(".hidden"))

        let newer = try makeTrashItem("20210101-000000-alpha", under: vault)
        try write("n", to: "SKILL.md", under: newer)
        let sameSecond = vault.appendingPathComponent(".trash/20210101-000000-zeta")
        try Data("file".utf8).write(to: sameSecond)
        _ = try makeTrashItem("plain-notes", under: vault)
        _ = try makeTrashItem("20200102-999999-foo", under: vault)
        try Data("ds".utf8).write(to: vault.appendingPathComponent(".trash/.DS_Store"))

        let dangling = try makeTrashItem("20220101-010101-dangling", under: vault)
        try FileManager.default.createDirectory(at: dangling, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: dangling.appendingPathComponent("SKILL.md").path,
            withDestinationPath: "missing.md"
        )

        let items = try service.listItems()
        let ids = items.map(\.id)
        XCTAssertEqual(
            ids.filter { $0.hasPrefix("202") && $0 != "20200102-999999-foo" },
            [
                "20220101-010101-dangling",
                "20210101-000000-zeta",
                "20210101-000000-alpha",
                "20200102-030405-pdf-reader"
            ]
        )
        XCTAssertTrue(ids.contains("plain-notes"))
        XCTAssertTrue(ids.contains("20200102-999999-foo"))
        XCTAssertFalse(ids.contains(".DS_Store"))

        let pdf = try XCTUnwrap(items.first { $0.id == "20200102-030405-pdf-reader" })
        XCTAssertEqual(pdf.originalName, "pdf-reader")
        XCTAssertEqual(pdf.trashedAt, date(year: 2020, month: 1, day: 2, hour: 3, minute: 4, second: 5))
        XCTAssertTrue(pdf.isDirectory)
        XCTAssertTrue(pdf.isRestorableSkill)
        XCTAssertEqual(pdf.byteSize, Int64("abcd".utf8.count + "zz".utf8.count + "dot".utf8.count))
        XCTAssertEqual(pdf.formattedByteSize, ByteCountFormatter.string(fromByteCount: pdf.byteSize, countStyle: .file))

        let zeta = try XCTUnwrap(items.first { $0.id == "20210101-000000-zeta" })
        XCTAssertEqual(zeta.originalName, "zeta")
        XCTAssertFalse(zeta.isDirectory)
        XCTAssertFalse(zeta.isRestorableSkill)
        XCTAssertEqual(zeta.byteSize, Int64("file".utf8.count))

        let plainItem = try XCTUnwrap(items.first { $0.id == "plain-notes" })
        XCTAssertEqual(plainItem.originalName, "plain-notes")
        XCTAssertFalse(plainItem.isRestorableSkill)

        let invalid = try XCTUnwrap(items.first { $0.id == "20200102-999999-foo" })
        XCTAssertEqual(invalid.originalName, "foo")
        XCTAssertLessThan(abs(invalid.trashedAt.timeIntervalSinceNow), 5)

        let danglingItem = try XCTUnwrap(items.first { $0.id == "20220101-010101-dangling" })
        XCTAssertFalse(danglingItem.isRestorableSkill)
    }

    func testTrashRestoreRenamesCollisionsAndRejectsInvalidItems() throws {
        let vault = try makeDirectory("restore-vault")
        let service = TrashService(vaultRootURL: vault)
        try write("old", to: "pdf-reader/SKILL.md", under: vault)
        try write("taken", to: "pdf-reader-restored/SKILL.md", under: vault)
        let trashed = try makeTrashItem("20200102-030405-pdf-reader", under: vault)
        try write("new", to: "SKILL.md", under: trashed)
        try write("body", to: "guide.txt", under: trashed)

        let restoredName = try service.restoreToVault(itemID: "20200102-030405-pdf-reader")
        XCTAssertEqual(restoredName, "pdf-reader-restored-2")
        XCTAssertEqual(try Data(contentsOf: vault.appendingPathComponent("pdf-reader/SKILL.md")), Data("old".utf8))
        XCTAssertEqual(try Data(contentsOf: vault.appendingPathComponent("pdf-reader-restored/SKILL.md")), Data("taken".utf8))
        XCTAssertEqual(try Data(contentsOf: vault.appendingPathComponent("pdf-reader-restored-2/SKILL.md")), Data("new".utf8))
        XCTAssertEqual(try Data(contentsOf: vault.appendingPathComponent("pdf-reader-restored-2/guide.txt")), Data("body".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashed.path))

        let preferred = try makeTrashItem("20200202-010101-other", under: vault)
        try write("pref", to: "SKILL.md", under: preferred)
        try write("busy", to: "custom/SKILL.md", under: vault)
        XCTAssertEqual(
            try service.restoreToVault(itemID: "20200202-010101-other", preferredFolderName: "  custom  "),
            "custom-restored"
        )

        let fallback = try makeTrashItem("20200303-010101-bad", under: vault)
        try write("ok", to: "SKILL.md", under: fallback)
        XCTAssertEqual(
            try service.restoreToVault(itemID: "20200303-010101-bad", preferredFolderName: "../etc"),
            "restored-skill"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.appendingPathComponent("etc").path))

        let notSkill = try makeTrashItem("20200404-010101-notes", under: vault)
        try FileManager.default.createDirectory(at: notSkill, withIntermediateDirectories: true)
        try write("nope", to: "README.md", under: notSkill)
        XCTAssertThrowsError(try service.restoreToVault(itemID: "20200404-010101-notes")) { error in
            guard case TrashServiceError.notAValidSkillDirectory = error else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: notSkill.path))

        let fileItem = vault.appendingPathComponent(".trash/loose.txt")
        try Data("x".utf8).write(to: fileItem)
        XCTAssertThrowsError(try service.restoreToVault(itemID: "loose.txt")) { error in
            guard case TrashServiceError.notAValidSkillDirectory = error else {
                return XCTFail("\(error)")
            }
        }

        let outsideSkill = try makeDirectory("outside-skill")
        try write("outside", to: "SKILL.md", under: outsideSkill)
        let linkName = "link-out"
        try FileManager.default.createSymbolicLink(
            atPath: vault.appendingPathComponent(".trash/\(linkName)").path,
            withDestinationPath: outsideSkill.path
        )
        XCTAssertThrowsError(try service.restoreToVault(itemID: linkName)) { error in
            guard case TrashServiceError.notAValidSkillDirectory = error else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: outsideSkill.appendingPathComponent("SKILL.md")), Data("outside".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appendingPathComponent(".trash/\(linkName)").path))
    }

    func testTrashDeleteEmptyAndPathEscapeGuards() throws {
        let vault = try makeDirectory("guard-vault")
        let service = TrashService(vaultRootURL: vault)
        let outside = sandbox.appendingPathComponent("secret.txt")
        try Data("secret".utf8).write(to: outside)
        let kept = try makeDirectory("guard-vault/kept-skill")
        try write("keep-me", to: "SKILL.md", under: kept)

        let first = try makeTrashItem("20200102-030405-one", under: vault)
        try write("one", to: "SKILL.md", under: first)
        let second = try makeTrashItem("20200102-030406-two", under: vault)
        try write("two", to: "SKILL.md", under: second)
        try Data("ds".utf8).write(to: vault.appendingPathComponent(".trash/.DS_Store"))
        try FileManager.default.createSymbolicLink(
            atPath: vault.appendingPathComponent(".trash/escape-link").path,
            withDestinationPath: outside.path
        )

        try service.deleteItem(id: "escape-link")
        XCTAssertEqual(try Data(contentsOf: outside), Data("secret".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.appendingPathComponent(".trash/escape-link").path))

        let attacks = [
            "",
            ".",
            "..",
            ".hidden",
            "../secret.txt",
            "foo/../../secret.txt",
            "foo/bar",
            "/tmp/secret.txt",
            "foo..bar",
            "a\0b"
        ]
        for id in attacks {
            XCTAssertThrowsError(try service.deleteItem(id: id)) { error in
                guard case TrashServiceError.unsafePath = error else {
                    return XCTFail("\(id) -> \(error)")
                }
            }
            XCTAssertThrowsError(try service.restoreToVault(itemID: id)) { error in
                guard case TrashServiceError.unsafePath = error else {
                    return XCTFail("restore \(id) -> \(error)")
                }
            }
        }
        XCTAssertThrowsError(try service.deleteItem(id: "missing-item")) { error in
            guard case TrashServiceError.itemNotFound("missing-item") = error else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: outside), Data("secret".utf8))
        XCTAssertEqual(try Data(contentsOf: kept.appendingPathComponent("SKILL.md")), Data("keep-me".utf8))

        XCTAssertEqual(try service.emptyTrash(), 2)
        XCTAssertEqual(try service.listItems().map(\.id), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appendingPathComponent(".trash/.DS_Store").path))
        XCTAssertEqual(try Data(contentsOf: kept.appendingPathComponent("SKILL.md")), Data("keep-me".utf8))
        XCTAssertEqual(try service.emptyTrash(), 0)

        let elsewhere = try makeDirectory("elsewhere")
        try Data("stay".utf8).write(to: elsewhere.appendingPathComponent("stay.txt"))
        let trashLink = vault.appendingPathComponent(".trash")
        try FileManager.default.removeItem(at: trashLink)
        try FileManager.default.createSymbolicLink(at: trashLink, withDestinationURL: elsewhere)
        XCTAssertThrowsError(try service.emptyTrash()) { error in
            guard case TrashServiceError.unsafePath = error else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertThrowsError(try service.listItems()) { error in
            guard case TrashServiceError.unsafePath = error else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: elsewhere.appendingPathComponent("stay.txt")), Data("stay".utf8))

        let fresh = try makeDirectory("fresh-vault")
        let freshService = TrashService(vaultRootURL: fresh)
        XCTAssertEqual(try freshService.listItems(), [])
        XCTAssertEqual(try freshService.emptyTrash(), 0)
    }

    @MainActor
    func testAppStateMockAndEmptyDoNotOpenFileWatcher() {
        let mock = AppState.mock()
        XCTAssertNil(mock.vaultService)
        XCTAssertTrue(mock.isFileWatcherEnabled)
        mock.startFileWatcherIfNeeded()
        XCTAssertFalse(mock.isFileWatcherActive)
        XCTAssertEqual(mock.watchedDirectoryCount, 0)
        mock.refreshTrashItems()
        XCTAssertTrue(mock.trashItems.isEmpty)

        let empty = AppState.empty()
        XCTAssertNil(empty.vaultService)
        empty.startFileWatcherIfNeeded()
        XCTAssertFalse(empty.isFileWatcherActive)
        XCTAssertEqual(empty.watchedDirectoryCount, 0)
    }

    @MainActor
    func testAppStateIgnoresManifestOnlyWatcherEvents() async throws {
        let vault = try makeDirectory("manifest-vault")
        let (state, watcher, defaults, suite) = try makeWatchState(vault: vault, debounce: 40_000_000, suppression: 0)
        defer { defaults.removePersistentDomain(forName: suite) }
        _ = try makeTrashItem("20200102-030405-demo", under: vault)
        state.startFileWatcherIfNeeded()

        watcher.emit(paths: [vault.appendingPathComponent("vault-manifest.json").path])
        watcher.emit(paths: [
            vault.path,
            vault.appendingPathComponent(".dat.nosync4242.abcdef").path,
            vault.appendingPathComponent("vault-manifest.json").path,
        ])
        try await Task.sleep(nanoseconds: 180_000_000)

        XCTAssertEqual(state.listRevision, 0)
        XCTAssertFalse(state.isScanning)
        XCTAssertFalse(state.isPresentingScanSheet)
        XCTAssertTrue(state.trashItems.isEmpty)
    }

    @MainActor
    func testAppStateTrashOnlyEventRefreshesTrashWithoutScan() async throws {
        let vault = try makeDirectory("trash-event-vault")
        let (state, watcher, defaults, suite) = try makeWatchState(vault: vault, debounce: 40_000_000, suppression: 0)
        defer { defaults.removePersistentDomain(forName: suite) }
        let trashed = try makeTrashItem("20200102-030405-demo", under: vault)
        try write("body", to: "SKILL.md", under: trashed)
        state.startFileWatcherIfNeeded()
        XCTAssertTrue(state.trashItems.isEmpty)

        watcher.emit(paths: [trashed.path])
        XCTAssertEqual(state.trashItems.map(\.id), ["20200102-030405-demo"])
        XCTAssertTrue(state.trashItems[0].isRestorableSkill)
        try await Task.sleep(nanoseconds: 180_000_000)

        XCTAssertEqual(state.listRevision, 0)
        XCTAssertFalse(state.isScanning)
        XCTAssertFalse(state.isPresentingScanSheet)
        XCTAssertEqual(state.trashItems.map(\.id), ["20200102-030405-demo"])
    }

    @MainActor
    func testAppStateSelfWriteSuppressionDropsEcho() async throws {
        let vault = try makeDirectory("suppress-vault")
        let (state, watcher, defaults, suite) = try makeWatchState(vault: vault, debounce: 40_000_000, suppression: 0.6)
        defer { defaults.removePersistentDomain(forName: suite) }
        state.startFileWatcherIfNeeded()
        state.manifest.skills["demo"] = SkillItem(
            id: "demo",
            folderName: "demo",
            nativeName: "demo",
            nativeDescription: "",
            updatedAt: Date()
        )
        state.updateUserSummary("echo", for: "demo")
        let echo = vault.appendingPathComponent("demo/SKILL.md").path
        watcher.emit(paths: [echo])
        try await Task.sleep(nanoseconds: 160_000_000)
        XCTAssertEqual(state.listRevision, 0)
        XCTAssertFalse(state.isScanning)
        XCTAssertFalse(state.isPresentingScanSheet)

        try await Task.sleep(nanoseconds: 700_000_000)
        watcher.emit(paths: [echo])
        await waitFor("静默期结束后应静默扫描") { state.listRevision >= 1 && !state.isScanning }
        XCTAssertGreaterThanOrEqual(state.listRevision, 1)
        XCTAssertFalse(state.isPresentingScanSheet)
        XCTAssertFalse(state.isScanning)
    }

    @MainActor
    func testAppStateDebouncedExternalChangeScansSilently() async throws {
        let vault = try makeDirectory("silent-vault")
        let tools = try makeDirectory("silent-tools")
        let demo = tools.appendingPathComponent("demo", isDirectory: true)
        try FileManager.default.createDirectory(at: demo, withIntermediateDirectories: true)
        try Data("---\nname: demo\ndescription: hi\n---\nbody\n".utf8).write(to: demo.appendingPathComponent("SKILL.md"))
        let target = MountTarget(id: "tools", name: "Tools", path: tools.path, type: .global, mountMode: .symlink)
        let (state, watcher, defaults, suite) = try makeWatchState(
            vault: vault,
            debounce: 80_000_000,
            suppression: 0,
            targets: [target]
        )
        defer { defaults.removePersistentDomain(forName: suite) }
        state.startFileWatcherIfNeeded()

        let changed = demo.appendingPathComponent("SKILL.md").path
        watcher.emit(paths: [changed])
        try await Task.sleep(nanoseconds: 20_000_000)
        watcher.emit(paths: [changed])
        await waitFor("外部变更应触发一次静默扫描") { state.listRevision >= 1 && !state.isScanning }
        let revision = state.listRevision
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(state.listRevision, revision)
        XCTAssertEqual(revision, 1)
        XCTAssertFalse(state.isPresentingScanSheet)
        XCTAssertFalse(state.isScanning)
        XCTAssertEqual(state.discoveries.map(\.folderName), ["demo"])
        XCTAssertNil(state.pendingErrorMessage)
    }

    @MainActor
    func testAppStateBusyWatcherQueuesRescan() async throws {
        let vault = try makeDirectory("busy-vault")
        let tools = try makeDirectory("busy-tools")
        let demo = tools.appendingPathComponent("demo", isDirectory: true)
        try FileManager.default.createDirectory(at: demo, withIntermediateDirectories: true)
        try Data("---\nname: demo\ndescription: hi\n---\nqueued\n".utf8).write(to: demo.appendingPathComponent("SKILL.md"))
        let target = MountTarget(id: "tools", name: "Tools", path: tools.path, type: .global, mountMode: .symlink)
        let (state, watcher, defaults, suite) = try makeWatchState(
            vault: vault,
            debounce: 40_000_000,
            suppression: 0,
            targets: [target]
        )
        defer { defaults.removePersistentDomain(forName: suite) }
        state.startFileWatcherIfNeeded()
        state.isApplyingProfile = true
        watcher.emit(paths: [demo.appendingPathComponent("SKILL.md").path])
        try await Task.sleep(nanoseconds: 140_000_000)

        XCTAssertEqual(state.listRevision, 0)
        XCTAssertFalse(state.isScanning)
        XCTAssertFalse(state.isPresentingScanSheet)
        state.isApplyingProfile = false
        await waitFor("忙碌结束后应补一次静默扫描") { state.listRevision >= 1 && !state.isScanning }
        XCTAssertEqual(state.listRevision, 1)
        XCTAssertFalse(state.isPresentingScanSheet)
        XCTAssertEqual(state.discoveries.map(\.folderName), ["demo"])
    }

    @MainActor
    func testAppStateRestartsWatcherWhenPathsChange() async throws {
        let vault = try makeDirectory("restart-vault")
        let (state, watcher, defaults, suite) = try makeWatchState(vault: vault, debounce: 30_000_000, suppression: 0)
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(defaults.object(forKey: AppState.fileWatcherEnabledDefaultsKey))
        XCTAssertTrue(state.isFileWatcherEnabled)
        state.startFileWatcherIfNeeded()
        XCTAssertEqual(watcher.startCount, 1)
        XCTAssertEqual(watcher.watchedPaths, [canonical(vault.path)])
        XCTAssertTrue(state.isFileWatcherActive)
        XCTAssertEqual(state.watchedDirectoryCount, 1)
        XCTAssertEqual(state.desiredWatchedPaths(), [canonical(vault.path)])

        let tools = try makeDirectory("restart-tools")
        state.addCustomGlobalTarget(name: "Tools", path: tools.path, mountMode: .symlink)
        XCTAssertGreaterThan(watcher.startCount, 1)
        XCTAssertTrue(watcher.watchedPaths.contains(canonical(vault.path)))
        XCTAssertTrue(watcher.watchedPaths.contains(canonical(tools.path)))
        XCTAssertEqual(state.watchedDirectoryCount, watcher.watchedPaths.count)

        let toolID = try XCTUnwrap(state.manifest.scanTargets.first { $0.name == "Tools" }?.id)
        state.removeTarget(id: toolID)
        XCTAssertFalse(watcher.watchedPaths.contains(canonical(tools.path)))
        XCTAssertEqual(watcher.watchedPaths, [canonical(vault.path)])

        state.setFileWatcherEnabled(false)
        XCTAssertFalse(defaults.bool(forKey: AppState.fileWatcherEnabledDefaultsKey))
        XCTAssertFalse(watcher.isWatching)
        XCTAssertFalse(state.isFileWatcherActive)
        watcher.emit(paths: [vault.appendingPathComponent("x.txt").path])
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(state.listRevision, 0)

        state.setFileWatcherEnabled(true)
        XCTAssertTrue(defaults.bool(forKey: AppState.fileWatcherEnabledDefaultsKey))
        XCTAssertTrue(watcher.isWatching)
        XCTAssertTrue(state.isFileWatcherActive)
    }

    @MainActor
    func testAppStateConflictDiffOpenAndQuickDecision() async throws {
        let memory = AppState.mock()
        let discovery = try XCTUnwrap(memory.discoveries.first { item in
            if case .contentDiffers = item.conflict { return true }
            return false
        })
        XCTAssertEqual(discovery.resolution, .skip)
        XCTAssertFalse(discovery.isSelected)
        memory.openConflictDiff(for: discovery.id)
        XCTAssertFalse(memory.isLoadingConflictDiff)
        XCTAssertEqual(memory.activeConflictDiffDiscoveryID, discovery.id)
        XCTAssertEqual(memory.activeConflictDiff?.files.first?.relativePath, "SKILL.md")
        XCTAssertTrue(memory.activeConflictDiff?.hasDifferences == true)
        memory.applyConflictDecision(.overwriteVault, for: discovery.id)
        var updated = try XCTUnwrap(memory.discoveries.first { $0.id == discovery.id })
        XCTAssertNil(memory.activeConflictDiff)
        XCTAssertNil(memory.activeConflictDiffDiscoveryID)
        XCTAssertEqual(updated.resolution, .overwriteVault)
        XCTAssertTrue(updated.isSelected)
        memory.openConflictDiff(for: discovery.id)
        memory.applyConflictDecision(.renameCoexist(newName: "git-release-notes-v2"), for: discovery.id)
        updated = try XCTUnwrap(memory.discoveries.first { $0.id == discovery.id })
        XCTAssertEqual(updated.resolution, .renameCoexist(newName: "git-release-notes-v2"))
        XCTAssertTrue(updated.isSelected)
        memory.openConflictDiff(for: discovery.id)
        memory.applyConflictDecision(.skip, for: discovery.id)
        updated = try XCTUnwrap(memory.discoveries.first { $0.id == discovery.id })
        XCTAssertEqual(updated.resolution, .skip)
        XCTAssertFalse(updated.isSelected)

        let vault = try makeDirectory("conflict-vault")
        let (state, _, defaults, suite) = try makeWatchState(vault: vault, debounce: 20_000_000, suppression: 0)
        defer { defaults.removePersistentDomain(forName: suite) }
        let vaultSkill = try makeDirectory("conflict-vault/demo")
        try write("old-body", to: "SKILL.md", under: vaultSkill)
        let incoming = try makeDirectory("conflict-incoming")
        try write("new-body", to: "SKILL.md", under: incoming)
        state.scanFromDisk(presentSheetIfDiscoveriesFound: false)
        await waitFor("中心库技能应进入清单") { !state.isScanning && state.manifest.skills["demo"] != nil }
        XCTAssertFalse(state.isPresentingScanSheet)
        let liveDiscovery = DiscoveredSkill(
            id: UUID(),
            folderName: "demo",
            discoveredPath: "/tmp/not-the-real-one",
            sourceTargetID: nil,
            nativeName: "demo",
            nativeDescription: "old",
            directoryContentHash: "abc",
            estimatedTokens: 10,
            conflict: .contentDiffers(existingSkillID: "demo"),
            resolution: .skip,
            isSelected: false,
            externalSymlinkTargetPath: incoming.path
        )
        state.discoveries = [liveDiscovery]
        state.openConflictDiff(for: liveDiscovery.id)
        XCTAssertTrue(state.isLoadingConflictDiff)
        await waitFor("真实目录对比应完成") { !state.isLoadingConflictDiff }
        let diff = try XCTUnwrap(state.activeConflictDiff)
        XCTAssertNil(state.activeConflictDiffError)
        XCTAssertTrue(diff.hasDifferences)
        XCTAssertEqual(diff.files.first { $0.relativePath == "SKILL.md" }?.status, .modified)
        XCTAssertTrue(diff.incomingDirectoryPath.contains(incoming.lastPathComponent))
        XCTAssertFalse(diff.incomingDirectoryPath.contains("not-the-real-one"))
        state.applyConflictDecision(.overwriteVault, for: liveDiscovery.id)
        XCTAssertEqual(state.discoveries[0].resolution, .overwriteVault)
        XCTAssertTrue(state.discoveries[0].isSelected)
        XCTAssertNil(state.activeConflictDiffDiscoveryID)
        XCTAssertEqual(try String(contentsOf: vaultSkill.appendingPathComponent("SKILL.md"), encoding: .utf8), "old-body")
        XCTAssertEqual(try String(contentsOf: incoming.appendingPathComponent("SKILL.md"), encoding: .utf8), "new-body")
    }

    @MainActor
    func testAppStateTrashRestoreDeleteAndEmpty() async throws {
        let vault = try makeDirectory("app-trash")
        let (state, _, defaults, suite) = try makeWatchState(vault: vault, debounce: 20_000_000, suppression: 0.2)
        defer { defaults.removePersistentDomain(forName: suite) }
        let trashed = try makeTrashItem("20200102-030405-demo", under: vault)
        try write("keep", to: "SKILL.md", under: trashed)
        let loose = vault.appendingPathComponent(".trash/loose.txt")
        try Data("x".utf8).write(to: loose)
        let other = try makeTrashItem("20200102-030406-other", under: vault)
        try write("other", to: "SKILL.md", under: other)

        state.refreshTrashItems()
        XCTAssertEqual(state.trashItems.count, 3)
        XCTAssertGreaterThan(state.trashTotalByteSize, 0)
        XCTAssertFalse(state.formattedTrashTotalSize.isEmpty)

        state.restoreTrashItem(id: "20200102-030405-demo")
        XCTAssertEqual(state.toastMessage, "已还原为 demo")
        XCTAssertEqual(try String(contentsOf: vault.appendingPathComponent("demo/SKILL.md"), encoding: .utf8), "keep")
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashed.path))
        XCTAssertEqual(Set(state.trashItems.map(\.id)), Set(["loose.txt", "20200102-030406-other"]))
        XCTAssertFalse(state.isPresentingScanSheet)
        await waitFor("还原后应静默扫描") { !state.isScanning && state.manifest.skills["demo"] != nil }
        XCTAssertFalse(state.isPresentingScanSheet)
        XCTAssertEqual(try String(contentsOf: vault.appendingPathComponent("demo/SKILL.md"), encoding: .utf8), "keep")

        state.deleteTrashItem(id: "loose.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: loose.path))
        XCTAssertEqual(state.trashItems.map(\.id), ["20200102-030406-other"])
        XCTAssertEqual(state.toastMessage, "已删除废纸篓项目")

        state.deleteTrashItem(id: "../demo")
        XCTAssertNotNil(state.pendingErrorMessage)
        XCTAssertEqual(try String(contentsOf: vault.appendingPathComponent("demo/SKILL.md"), encoding: .utf8), "keep")
        XCTAssertEqual(state.trashItems.map(\.id), ["20200102-030406-other"])

        state.emptyTrash()
        XCTAssertEqual(state.trashItems, [])
        XCTAssertEqual(state.toastMessage, "已清空 1 项")
        XCTAssertEqual(try String(contentsOf: vault.appendingPathComponent("demo/SKILL.md"), encoding: .utf8), "keep")
        XCTAssertFalse(state.isPresentingScanSheet)
    }

    private func makeDirectory(_ relative: String) throws -> URL {
        let url = sandbox.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ text: String, to relative: String, under directory: URL) throws {
        let url = directory.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func makeTrashItem(_ name: String, under vault: URL) throws -> URL {
        let url = vault.appendingPathComponent(".trash", isDirectory: true).appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeDiscovery(tokens: Int) -> DiscoveredSkill {
        DiscoveredSkill(
            id: UUID(),
            folderName: "pdf-reader",
            discoveredPath: "/tmp/incoming/pdf-reader",
            sourceTargetID: nil,
            nativeName: "PDF Reader",
            nativeDescription: "读取 PDF",
            directoryContentHash: "abc",
            estimatedTokens: tokens,
            conflict: .contentDiffers(existingSkillID: "pdf-reader"),
            resolution: .skip,
            isSelected: false
        )
    }

    private func date(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) -> Date {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone.current
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return components.date ?? Date()
    }

    private func canonical(_ path: String) -> String {
        let standardized = (path as NSString).standardizingPath
        return URL(fileURLWithPath: standardized).resolvingSymlinksInPath().standardizedFileURL.path
    }

    @MainActor
    private func makeWatchState(
        vault: URL,
        debounce: UInt64,
        suppression: TimeInterval,
        targets: [MountTarget] = []
    ) throws -> (AppState, MockFileWatcher, UserDefaults, String) {
        let suite = "skill-manager-m7-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let service = VaultService(vaultRootURL: vault)
        try service.ensureVaultDirectory()
        var manifest = VaultManifest.defaultEmpty()
        manifest.scanTargets = targets
        manifest.scanRoots = []
        try service.saveManifest(manifest)
        let watcher = MockFileWatcher()
        let state = AppState(
            vaultService: service,
            vaultRootPath: vault.path,
            secretStore: InMemorySecretStore(),
            userDefaults: defaults,
            aiSettings: AISummarySettings(),
            fileWatcher: watcher,
            watchDebounceNanoseconds: debounce,
            selfWriteSuppressionDuration: suppression
        )
        return (state, watcher, defaults, suite)
    }

    @MainActor
    private func waitFor(
        _ message: String,
        timeout: TimeInterval = 5,
        _ predicate: @MainActor () -> Bool
    ) async {
        let start = Date()
        while !predicate() {
            if Date().timeIntervalSince(start) > timeout {
                XCTFail(message)
                return
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func waitUntil(timeout: TimeInterval, _ predicate: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return predicate()
    }
}

private final class EventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [FileWatchEvent] = []

    func append(_ event: FileWatchEvent) {
        lock.lock()
        events.append(event)
        lock.unlock()
    }

    func snapshot() -> [FileWatchEvent] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}
