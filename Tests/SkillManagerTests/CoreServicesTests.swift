// Created by a

import Darwin
import XCTest
@testable import SkillManager

final class CoreServicesTests: XCTestCase {
    private var sandbox: URL!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SkillManager-CoreServices-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sandbox = root
    }

    override func tearDownWithError() throws {
        if sandbox != nil {
            try? FileManager.default.removeItem(at: sandbox)
        }
        sandbox = nil
    }

    func testSHA256HexKnownVectors() {
        XCTAssertEqual(
            SkillHashing.sha256Hex(of: Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            SkillHashing.sha256Hex(of: Data("hello".utf8)),
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        )
        XCTAssertEqual(SkillHashing.sha256Hex(of: Data("hello".utf8)).count, 64)
    }

    func testSkillMarkdownHashReadsRawBytes() throws {
        let skill = try makeDirectory("vault/demo")
        let bytes = Data("a\r\nb".utf8)
        try bytes.write(to: skill.appendingPathComponent("SKILL.md"))
        XCTAssertEqual(try SkillHashing.skillMarkdownHash(in: skill), SkillHashing.sha256Hex(of: bytes))
    }

    func testSkillMarkdownHashMissingThrows() throws {
        let skill = try makeDirectory("empty-skill")
        XCTAssertThrowsError(try SkillHashing.skillMarkdownHash(in: skill)) { error in
            guard case SkillServiceError.missingSkillMarkdown(let url) = error else {
                return XCTFail("unexpected \(error)")
            }
            XCTAssertEqual(url.lastPathComponent, "SKILL.md")
        }
    }

    func testDirectoryContentHashEmptyAndHiddenOnly() throws {
        let empty = try makeDirectory("empty-dir")
        XCTAssertEqual(try SkillHashing.directoryContentHash(at: empty), SkillHashing.sha256Hex(of: Data()))

        let hidden = try makeDirectory("hidden-only")
        try write("secret", to: ".DS_Store", under: hidden)
        try write("git", to: ".git/config", under: hidden)
        _ = try makeDirectory("hidden-only/notes")
        XCTAssertEqual(try SkillHashing.directoryContentHash(at: hidden), try SkillHashing.directoryContentHash(at: empty))

        try write("visible", to: "a.txt", under: hidden)
        XCTAssertNotEqual(try SkillHashing.directoryContentHash(at: hidden), SkillHashing.sha256Hex(of: Data()))
    }

    func testDirectoryContentHashFormatSortAndSymlink() throws {
        let directory = try makeDirectory("hashed")
        try write("b", to: "b.txt", under: directory)
        try write("a", to: "a.txt", under: directory)
        try write("c", to: "mid/c.txt", under: directory)
        try write("skip", to: "mid/.skip", under: directory)
        try write("space", to: "my file.txt", under: directory)
        try write("secret", to: ".hidden", under: directory)
        try write("git", to: ".git/HEAD", under: directory)
        let link = directory.appendingPathComponent("jump")
        XCTAssertEqual(symlink("a.txt", link.path), 0)

        let expected = try expectedDirectoryHash([
            ("a.txt", .file(Data("a".utf8))),
            ("b.txt", .file(Data("b".utf8))),
            ("jump", .symlink("a.txt")),
            ("mid/c.txt", .file(Data("c".utf8))),
            ("my file.txt", .file(Data("space".utf8)))
        ])
        XCTAssertEqual(try SkillHashing.directoryContentHash(at: directory), expected)
    }

    func testDirectoryContentHashDoesNotFollowSymlink() throws {
        let outside = sandbox.appendingPathComponent("outside.txt")
        try Data("v1".utf8).write(to: outside)
        let directory = try makeDirectory("linked")
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent("jump"),
            withDestinationURL: outside
        )
        let before = try SkillHashing.directoryContentHash(at: directory)
        let stored = try FileManager.default.destinationOfSymbolicLink(atPath: directory.appendingPathComponent("jump").path)
        let expected = try expectedDirectoryHash([
            ("jump", .symlink(stored))
        ])
        XCTAssertEqual(before, expected)

        try Data("v2-completely-different".utf8).write(to: outside)
        XCTAssertEqual(try SkillHashing.directoryContentHash(at: directory), before)
    }

    func testStableTargetID() {
        let viaParent = SkillHashing.stableTargetID(prefix: "project", expandedPath: "/tmp/a/../c")
        let direct = SkillHashing.stableTargetID(prefix: "project", expandedPath: "/tmp/c")
        XCTAssertEqual(viaParent, direct)

        let standardized = ("/tmp/a/../c" as NSString).standardizingPath
        let hex = SkillHashing.sha256Hex(of: Data(standardized.utf8))
        XCTAssertEqual(viaParent, "project-\(hex.prefix(12))")
        XCTAssertEqual(viaParent.count, "project-".count + 12)
        XCTAssertTrue(viaParent.dropFirst("project-".count).allSatisfy { $0.isHexDigit && !$0.isUppercase })

        XCTAssertEqual(
            SkillHashing.stableTargetID(prefix: "root", expandedPath: "/tmp/projects/demo"),
            SkillHashing.stableTargetID(prefix: "root", expandedPath: "/tmp/projects/demo/")
        )
        XCTAssertEqual(
            SkillHashing.stableTargetID(prefix: "root", expandedPath: "~/SkillManagerTestPath"),
            SkillHashing.stableTargetID(
                prefix: "root",
                expandedPath: (NSHomeDirectory() as NSString).appendingPathComponent("SkillManagerTestPath")
            )
        )
    }

    func testValidateFolderName() throws {
        XCTAssertEqual(try SkillHashing.validateFolderName("  pdf-reader  "), "pdf-reader")
        XCTAssertEqual(try SkillHashing.validateFolderName("a.b"), "a.b")
        XCTAssertEqual(try SkillHashing.validateFolderName("中文技能"), "中文技能")

        for illegal in ["", "   ", ".hidden", "  .hidden", "a/b", "..", "foo..bar", "../escape"] {
            XCTAssertThrowsError(try SkillHashing.validateFolderName(illegal)) { error in
                guard case SkillServiceError.invalidFolderName = error else {
                    return XCTFail("unexpected \(error)")
                }
            }
        }
    }

    func testParseFrontmatterScalarsBlocksAndTokens() throws {
        let scalar = try skillDirectory(
            "parse/scalar",
            markdown: "---\nname: \"Quoted Name\"\ndescription: 'it''s fine'\n---\n# Body\n"
        )
        let scalarParsed = try SkillMetadataParser.parseSkillDirectory(at: scalar)
        XCTAssertEqual(scalarParsed.nativeName, "Quoted Name")
        XCTAssertEqual(scalarParsed.nativeDescription, "it's fine")
        XCTAssertEqual(scalarParsed.skillMarkdownHash, try SkillHashing.skillMarkdownHash(in: scalar))

        let literal = try skillDirectory(
            "parse/literal",
            markdown: "---\nname: literal\ndescription: |\n  alpha\n  beta\n---\n"
        )
        XCTAssertEqual(try SkillMetadataParser.parseSkillDirectory(at: literal).nativeDescription, "alpha\nbeta\n")

        let stripped = try skillDirectory(
            "parse/strip",
            markdown: "---\ndescription: |-\n  alpha\n  beta\n---\n"
        )
        let strippedParsed = try SkillMetadataParser.parseSkillDirectory(at: stripped)
        XCTAssertEqual(strippedParsed.nativeName, "strip")
        XCTAssertEqual(strippedParsed.nativeDescription, "alpha\nbeta")

        let folded = try skillDirectory(
            "parse/fold",
            markdown: "---\nname: fold\ndescription: >\n  hello\n  world\n\n  next\n---\n"
        )
        XCTAssertEqual(
            try SkillMetadataParser.parseSkillDirectory(at: folded).nativeDescription,
            "hello world\n\nnext\n"
        )

        let plain = try skillDirectory("parse/plain", markdown: "---\ndescription: hello world\n---\n")
        let plainParsed = try SkillMetadataParser.parseSkillDirectory(at: plain)
        XCTAssertEqual(plainParsed.nativeName, "plain")
        XCTAssertEqual(plainParsed.nativeDescription, "hello world")

        let noFrontmatter = try skillDirectory("parse/none", markdown: "# Just markdown\n")
        let noneParsed = try SkillMetadataParser.parseSkillDirectory(at: noFrontmatter)
        XCTAssertEqual(noneParsed.nativeName, "none")
        XCTAssertEqual(noneParsed.nativeDescription, "")

        let unclosed = try skillDirectory("parse/unclosed", markdown: "---\nname: forgotten\n")
        XCTAssertEqual(try SkillMetadataParser.parseSkillDirectory(at: unclosed).nativeName, "unclosed")

        let bom = try skillDirectory("parse/bom", markdown: "\u{FEFF}---\nname: \"a\\\"b\"\ndescription: \"a\\nb\"\n---\n")
        let bomParsed = try SkillMetadataParser.parseSkillDirectory(at: bom)
        XCTAssertEqual(bomParsed.nativeName, "a\"b")
        XCTAssertEqual(bomParsed.nativeDescription, "a\nb")

        let four = try skillDirectory("parse/four", markdown: "abcd")
        XCTAssertEqual(try SkillMetadataParser.parseSkillDirectory(at: four).estimatedTokens, 1)
        let five = try skillDirectory("parse/five", markdown: "abcde")
        XCTAssertEqual(try SkillMetadataParser.parseSkillDirectory(at: five).estimatedTokens, 2)
        let emptyFile = try skillDirectory("parse/empty", markdown: "")
        let emptyParsed = try SkillMetadataParser.parseSkillDirectory(at: emptyFile)
        XCTAssertEqual(emptyParsed.estimatedTokens, 0)
        XCTAssertEqual(emptyParsed.nativeName, "empty")

        let missing = try makeDirectory("parse/missing")
        XCTAssertThrowsError(try SkillMetadataParser.parseSkillDirectory(at: missing)) { error in
            guard case SkillServiceError.missingSkillMarkdown = error else {
                return XCTFail("unexpected \(error)")
            }
        }
    }

    func testParseFileTreeIgnoresHiddenAndDoesNotFollowSymlinks() throws {
        let skill = try skillDirectory("tree/demo", markdown: "---\nname: demo\n---\n")
        try write("note", to: "notes.txt", under: skill)
        try write("doc", to: "refs/a.md", under: skill)
        try write("secret", to: ".hidden", under: skill)
        try write("secret", to: "refs/.secret", under: skill)
        _ = try makeDirectory("tree/demo/zzz")
        let link = skill.appendingPathComponent("jump")
        XCTAssertEqual(symlink("refs", link.path), 0)

        let parsed = try SkillMetadataParser.parseSkillDirectory(at: skill)
        XCTAssertEqual(parsed.fileTree.map(\.name), ["refs", "zzz", "SKILL.md", "jump", "notes.txt"])
        XCTAssertEqual(parsed.fileTree.map(\.isDirectory), [true, true, false, false, false])

        let refs = try XCTUnwrap(parsed.fileTree.first { $0.name == "refs" })
        XCTAssertEqual(refs.children?.map(\.name), ["a.md"])
        XCTAssertEqual(refs.relativePath, "refs")
        XCTAssertEqual(refs.children?.first?.relativePath, "refs/a.md")
        XCTAssertEqual(refs.children?.first?.sizeBytes, Int64("doc".utf8.count))
        XCTAssertNil(refs.children?.first?.children)

        let emptyDirectory = try XCTUnwrap(parsed.fileTree.first { $0.name == "zzz" })
        XCTAssertEqual(emptyDirectory.children, [])

        let jump = try XCTUnwrap(parsed.fileTree.first { $0.name == "jump" })
        XCTAssertFalse(jump.isDirectory)
        XCTAssertNil(jump.children)
        XCTAssertNil(jump.sizeBytes)
        XCTAssertFalse(parsed.fileTree.contains { $0.name == ".hidden" || $0.relativePath.contains(".secret") })
    }

    func testParseIsReadOnly() throws {
        let skill = try skillDirectory("readonly/demo", markdown: "---\nname: demo\ndescription: keep\n---\nbody\n")
        try write("same", to: "extra.txt", under: skill)
        let beforeHash = try SkillHashing.directoryContentHash(at: skill)
        let beforeMarkdown = try Data(contentsOf: skill.appendingPathComponent("SKILL.md"))
        _ = try SkillMetadataParser.parseSkillDirectory(at: skill)
        XCTAssertEqual(try SkillHashing.directoryContentHash(at: skill), beforeHash)
        XCTAssertEqual(try Data(contentsOf: skill.appendingPathComponent("SKILL.md")), beforeMarkdown)
    }

    func testMoveToTrashPreservesContentAndNeverOverwrites() throws {
        let vault = try makeDirectory("vault")
        let manager = DirectoryMountManager(vaultRootURL: vault)
        let source = try makeDirectory("incoming/foo")
        try write("payload", to: "KEEP.txt", under: source)

        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let now = Date()
        for offset in 0..<5 {
            let stamp = formatter.string(from: now.addingTimeInterval(TimeInterval(offset)))
            let blocker = manager.trashDirectoryURL.appendingPathComponent("\(stamp)-foo")
            try FileManager.default.createDirectory(at: manager.trashDirectoryURL, withIntermediateDirectories: true)
            try Data("keep-\(offset)".utf8).write(to: blocker)
        }

        let moved = try manager.moveToTrash(itemAt: source)
        XCTAssertNil(LStatEntry.at(source))
        XCTAssertTrue(moved.path.hasPrefix(manager.trashDirectoryURL.path))
        XCTAssertNotNil(moved.lastPathComponent.range(of: #"^\d{8}-\d{6}-foo-\d+$"#, options: .regularExpression))
        XCTAssertEqual(try String(contentsOf: moved.appendingPathComponent("KEEP.txt"), encoding: .utf8), "payload")
        for offset in 0..<5 {
            let stamp = formatter.string(from: now.addingTimeInterval(TimeInterval(offset)))
            let blocker = manager.trashDirectoryURL.appendingPathComponent("\(stamp)-foo")
            XCTAssertEqual(try String(contentsOf: blocker, encoding: .utf8), "keep-\(offset)")
        }
    }

    func testInspectMountHealthStates() throws {
        let vault = try makeDirectory("vault")
        let skill = try skillDirectory("vault/demo", markdown: "---\nname: demo\n---\nhello\n")
        let manager = DirectoryMountManager(vaultRootURL: vault)
        let targetRoot = try makeDirectory("targets/claude")
        let target = makeTarget(name: "Claude", path: targetRoot)

        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: target), .unmounted)
        if case .conflict = manager.inspectMountHealth(skillFolderName: "../demo", in: target) {
        } else {
            XCTFail("illegal folder name should be a conflict")
        }

        let mountPoint = targetRoot.appendingPathComponent("demo")
        try FileManager.default.createSymbolicLink(at: mountPoint, withDestinationURL: skill)
        if case .conflict = manager.inspectMountHealth(skillFolderName: "demo", in: target) {
        } else {
            XCTFail("legacy symlink should conflict")
        }

        try FileManager.default.removeItem(at: mountPoint)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        try Data("occupied".utf8).write(to: mountPoint.appendingPathComponent("KEEP.txt"))
        if case .conflict = manager.inspectMountHealth(skillFolderName: "demo", in: target) {
        } else {
            XCTFail("directory without SKILL.md should conflict")
        }

        try FileManager.default.removeItem(at: mountPoint)
        try FileManager.default.copyItem(at: skill, to: mountPoint)
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: target), .synced)

        try Data("---\nname: demo\n---\ndrift\n".utf8).write(to: mountPoint.appendingPathComponent("SKILL.md"))
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: target), .drifted)
        XCTAssertEqual(try String(contentsOf: skill.appendingPathComponent("SKILL.md"), encoding: .utf8), "---\nname: demo\n---\nhello\n")
    }

    func testMountRealDirectoryIdempotentParentCreationAndPushOverwrite() throws {
        let vault = try makeDirectory("vault")
        let skill = try skillDirectory("vault/demo", markdown: "---\nname: demo\n---\nhello\n")
        try write("extra", to: "notes.txt", under: skill)
        let originalMarkdown = try Data(contentsOf: skill.appendingPathComponent("SKILL.md"))
        let manager = DirectoryMountManager(vaultRootURL: vault)
        let targetRoot = sandbox.appendingPathComponent("nested/targets")
        let target = makeTarget(name: "Tools", path: targetRoot)

        try manager.mount(
            skillFolderName: "  demo  ",
            nativeName: "demo",
            to: target,
            existingMountedSkillsOnTarget: []
        )
        let copy = targetRoot.appendingPathComponent("demo")
        guard case .directory = LStatEntry.at(copy) else {
            return XCTFail("mount must create a real directory")
        }
        XCTAssertFalse(LStatEntry.isSymbolicLink(copy))
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: target), .synced)
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("SKILL.md")), originalMarkdown)
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("notes.txt")), Data("extra".utf8))

        try manager.mount(skillFolderName: "demo", nativeName: "demo", to: target, existingMountedSkillsOnTarget: [])
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: target), .synced)

        try Data("---\nname: demo\n---\nlocal-edit\n".utf8).write(to: copy.appendingPathComponent("SKILL.md"))
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: target), .drifted)
        try manager.pushVaultToTarget(
            skillFolderName: "demo",
            nativeName: "demo",
            to: target,
            existingMountedSkillsOnTarget: []
        )
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: target), .synced)
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("SKILL.md")), originalMarkdown)
        let trashed = try TrashService(vaultRootURL: vault).listItems()
        XCTAssertEqual(trashed.count, 1)
    }

    func testMountRefusesOccupiedLegacySymlinkAndDuplicateNativeName() throws {
        let vault = try makeDirectory("vault")
        let skill = try skillDirectory("vault/demo", markdown: "---\nname: demo\n---\n")
        let manager = DirectoryMountManager(vaultRootURL: vault)
        let targetRoot = try makeDirectory("occupied-target")
        let target = makeTarget(name: "Tools", path: targetRoot)
        let occupied = targetRoot.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: occupied.appendingPathComponent("KEEP.txt"))

        XCTAssertThrowsError(
            try manager.mount(skillFolderName: "demo", nativeName: "demo", to: target, existingMountedSkillsOnTarget: [])
        ) { error in
            guard case SkillServiceError.targetOccupied(let path) = error else {
                return XCTFail("unexpected \(error)")
            }
            XCTAssertEqual(path, occupied.path)
        }
        XCTAssertEqual(try String(contentsOf: occupied.appendingPathComponent("KEEP.txt"), encoding: .utf8), "keep")

        try FileManager.default.removeItem(at: occupied)
        let legacyLink = targetRoot.appendingPathComponent("demo")
        try FileManager.default.createSymbolicLink(at: legacyLink, withDestinationURL: skill)
        XCTAssertThrowsError(
            try manager.mount(skillFolderName: "demo", nativeName: "demo", to: target, existingMountedSkillsOnTarget: [])
        ) { error in
            guard case SkillServiceError.targetOccupied = error else {
                return XCTFail("unexpected \(error)")
            }
        }
        XCTAssertTrue(LStatEntry.isSymbolicLink(legacyLink))

        try FileManager.default.removeItem(at: legacyLink)
        let other = makeSkill(folder: "demo-v2", native: "demo")
        XCTAssertThrowsError(
            try manager.mount(
                skillFolderName: "demo",
                nativeName: "demo",
                to: target,
                existingMountedSkillsOnTarget: [other]
            )
        ) { error in
            XCTAssertEqual(
                error as? SkillServiceError,
                .duplicateNativeNameOnTarget(nativeName: "demo", existingFolderName: "demo-v2", targetName: "Tools")
            )
        }
        XCTAssertNil(LStatEntry.at(targetRoot.appendingPathComponent("demo")))

        XCTAssertThrowsError(
            try manager.mount(
                skillFolderName: "../escape",
                nativeName: "demo",
                to: target,
                existingMountedSkillsOnTarget: []
            )
        ) { error in
            guard case SkillServiceError.invalidFolderName = error else {
                return XCTFail("unexpected \(error)")
            }
        }
        XCTAssertNil(LStatEntry.at(sandbox.appendingPathComponent("escape")))
        XCTAssertNotNil(LStatEntry.at(skill))

        XCTAssertThrowsError(
            try manager.mount(skillFolderName: "missing", nativeName: "missing", to: target, existingMountedSkillsOnTarget: [])
        ) { error in
            XCTAssertEqual(error as? SkillServiceError, .vaultSkillNotFound("missing"))
        }
    }

    func testUnmountSafetyAndTrashIfDrifted() throws {
        let vault = try makeDirectory("vault")
        let skill = try skillDirectory("vault/demo", markdown: "---\nname: demo\n---\nhello\n")
        try write("keep", to: "KEEP.txt", under: skill)
        let manager = DirectoryMountManager(vaultRootURL: vault)
        let targetRoot = try makeDirectory("unmount-target")
        let target = makeTarget(name: "Tools", path: targetRoot)

        try manager.unmount(skillFolderName: "demo", from: target)

        try manager.mount(skillFolderName: "demo", nativeName: "demo", to: target, existingMountedSkillsOnTarget: [])
        let mountPoint = targetRoot.appendingPathComponent("demo")
        try manager.unmount(skillFolderName: "demo", from: target)
        XCTAssertNil(LStatEntry.at(mountPoint))
        XCTAssertEqual(try String(contentsOf: skill.appendingPathComponent("KEEP.txt"), encoding: .utf8), "keep")

        try manager.mount(skillFolderName: "demo", nativeName: "demo", to: target, existingMountedSkillsOnTarget: [])
        try Data("changed".utf8).write(to: mountPoint.appendingPathComponent("SKILL.md"))
        XCTAssertThrowsError(try manager.unmount(skillFolderName: "demo", from: target)) { error in
            XCTAssertEqual(error as? SkillServiceError, .directoryDrifted(path: mountPoint.path))
        }
        XCTAssertEqual(try String(contentsOf: mountPoint.appendingPathComponent("SKILL.md"), encoding: .utf8), "changed")

        try manager.unmount(skillFolderName: "demo", from: target, trashIfDrifted: true)
        XCTAssertNil(LStatEntry.at(mountPoint))
        XCTAssertEqual(try String(contentsOf: skill.appendingPathComponent("KEEP.txt"), encoding: .utf8), "keep")
        let trashItems = try TrashService(vaultRootURL: vault).listItems()
        XCTAssertEqual(trashItems.count, 1)

        try FileManager.default.createSymbolicLink(at: mountPoint, withDestinationURL: skill)
        XCTAssertThrowsError(try manager.unmount(skillFolderName: "demo", from: target)) { error in
            guard case SkillServiceError.unsafeUnmountTarget = error else {
                return XCTFail("unexpected \(error)")
            }
        }
        XCTAssertTrue(LStatEntry.isSymbolicLink(mountPoint))
        XCTAssertEqual(try String(contentsOf: skill.appendingPathComponent("KEEP.txt"), encoding: .utf8), "keep")
    }

    private enum HashPayload {
        case file(Data)
        case symlink(String)
    }

    private func expectedDirectoryHash(_ entries: [(String, HashPayload)]) throws -> String {
        let lines = entries.map { path, payload -> (String, String) in
            switch payload {
            case .file(let data):
                return (path, path + "\0" + SkillHashing.sha256Hex(of: data))
            case .symlink(let destination):
                return (path, path + "\0" + "symlink:" + destination)
            }
        }
        .sorted { $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) }
        .map(\.1)
        return SkillHashing.sha256Hex(of: Data(lines.joined(separator: "\n").utf8))
    }

    private func makeDirectory(_ relative: String) throws -> URL {
        let url = url(relative, under: sandbox)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func skillDirectory(_ relative: String, markdown: String) throws -> URL {
        let url = try makeDirectory(relative)
        try Data(markdown.utf8).write(to: url.appendingPathComponent("SKILL.md"))
        return url
    }

    private func write(_ contents: String, to relative: String, under root: URL) throws {
        let url = url(relative, under: root)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
    }

    private func url(_ relative: String, under root: URL) -> URL {
        relative.split(separator: "/").reduce(root) { partial, part in
            partial.appendingPathComponent(String(part))
        }
    }

    private func makeTarget(name: String, path: URL) -> MountTarget {
        MountTarget(id: "target-\(name)", name: name, path: path.path, type: .project)
    }

    private func makeSkill(folder: String, native: String) -> SkillItem {
        SkillItem(
            id: folder,
            folderName: folder,
            nativeName: native,
            updatedAt: Date(timeIntervalSince1970: 0)
        )
    }
}
