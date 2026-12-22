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

    func testDanglingSymlinkDetection() throws {
        let manager = SymlinkManager(vaultRootURL: try makeDirectory("vault"))
        let dangling = sandbox.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(
            at: dangling,
            withDestinationURL: sandbox.appendingPathComponent("missing-target")
        )
        let realFile = sandbox.appendingPathComponent("real.txt")
        try Data("x".utf8).write(to: realFile)
        let realLink = sandbox.appendingPathComponent("real-link")
        try FileManager.default.createSymbolicLink(at: realLink, withDestinationURL: realFile)
        let directory = try makeDirectory("real-dir")

        XCTAssertFalse(FileManager.default.fileExists(atPath: dangling.path))
        XCTAssertTrue(manager.itemExistsIncludingDanglingSymlink(at: dangling))
        XCTAssertTrue(manager.isSymbolicLink(at: dangling))
        XCTAssertTrue(manager.isSymbolicLink(at: realLink))
        XCTAssertFalse(manager.isSymbolicLink(at: realFile))
        XCTAssertFalse(manager.isSymbolicLink(at: directory))
        XCTAssertFalse(manager.itemExistsIncludingDanglingSymlink(at: sandbox.appendingPathComponent("absent")))
        XCTAssertFalse(manager.isSymbolicLink(at: sandbox.appendingPathComponent("absent")))
    }

    func testMoveToTrashPreservesContentAndNeverOverwrites() throws {
        let vault = try makeDirectory("vault")
        let manager = SymlinkManager(vaultRootURL: vault)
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
        XCTAssertFalse(manager.itemExistsIncludingDanglingSymlink(at: source))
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
        let manager = SymlinkManager(vaultRootURL: vault)
        let targetRoot = try makeDirectory("targets/claude")
        let symlinkTarget = makeTarget(name: "Claude", path: targetRoot, mode: .symlink)
        let copyTarget = makeTarget(name: "Copy", path: targetRoot, mode: .copy)

        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: symlinkTarget), .unmounted)
        if case .conflict = manager.inspectMountHealth(skillFolderName: "../demo", in: symlinkTarget) {
        } else {
            XCTFail("illegal folder name should be a conflict")
        }

        let link = targetRoot.appendingPathComponent("demo")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: skill)
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: symlinkTarget), .healthy)

        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(
            at: link,
            withDestinationURL: sandbox.appendingPathComponent("missing-skill")
        )
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: symlinkTarget), .dangling)

        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: sandbox)
        if case .conflict = manager.inspectMountHealth(skillFolderName: "demo", in: symlinkTarget) {
        } else {
            XCTFail("external symlink should conflict")
        }

        try FileManager.default.removeItem(at: link)
        try FileManager.default.createDirectory(at: link, withIntermediateDirectories: true)
        try Data("occupied".utf8).write(to: link.appendingPathComponent("KEEP.txt"))
        if case .conflict = manager.inspectMountHealth(skillFolderName: "demo", in: symlinkTarget) {
        } else {
            XCTFail("real directory in symlink mode should conflict")
        }
        XCTAssertEqual(try String(contentsOf: link.appendingPathComponent("KEEP.txt"), encoding: .utf8), "occupied")

        try FileManager.default.removeItem(at: link)
        try FileManager.default.copyItem(at: skill, to: link)
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: copyTarget), .copySynced)
        try Data("drift".utf8).write(to: link.appendingPathComponent("SKILL.md"))
        if case .conflict = manager.inspectMountHealth(skillFolderName: "demo", in: copyTarget) {
        } else {
            XCTFail("drifted copy should conflict")
        }
        XCTAssertEqual(try String(contentsOf: skill.appendingPathComponent("SKILL.md"), encoding: .utf8), "---\nname: demo\n---\nhello\n")
    }

    func testMountSymlinkIdempotentParentCreationAndDanglingRebuild() throws {
        let vault = try makeDirectory("vault")
        let skill = try skillDirectory("vault/demo", markdown: "---\nname: demo\n---\nhello\n")
        let original = try Data(contentsOf: skill.appendingPathComponent("SKILL.md"))
        let manager = SymlinkManager(vaultRootURL: vault)
        let targetRoot = sandbox.appendingPathComponent("nested/targets")
        let target = makeTarget(name: "Tools", path: targetRoot, mode: .symlink)

        try manager.mount(
            skillFolderName: "  demo  ",
            nativeName: "demo",
            to: target,
            existingMountedSkillsOnTarget: []
        )
        let link = targetRoot.appendingPathComponent("demo")
        XCTAssertTrue(manager.isSymbolicLink(at: link))
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: target), .healthy)
        try manager.mount(skillFolderName: "demo", nativeName: "demo", to: target, existingMountedSkillsOnTarget: [])
        XCTAssertTrue(manager.isSymbolicLink(at: link))
        XCTAssertEqual(try Data(contentsOf: skill.appendingPathComponent("SKILL.md")), original)

        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(
            at: link,
            withDestinationURL: sandbox.appendingPathComponent("gone")
        )
        try manager.mount(skillFolderName: "demo", nativeName: "demo", to: target, existingMountedSkillsOnTarget: [])
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: target), .healthy)
        XCTAssertEqual(try Data(contentsOf: skill.appendingPathComponent("SKILL.md")), original)
    }

    func testMountCopyModeAndDrift() throws {
        let vault = try makeDirectory("vault")
        let skill = try skillDirectory("vault/demo", markdown: "---\nname: demo\n---\nhello\n")
        try write("extra", to: "notes.txt", under: skill)
        let originalMarkdown = try Data(contentsOf: skill.appendingPathComponent("SKILL.md"))
        let manager = SymlinkManager(vaultRootURL: vault)
        let targetRoot = try makeDirectory("copy-target")
        let target = makeTarget(name: "Copy", path: targetRoot, mode: .copy)

        try manager.mount(skillFolderName: "demo", nativeName: "demo", to: target, existingMountedSkillsOnTarget: [])
        let copy = targetRoot.appendingPathComponent("demo")
        XCTAssertFalse(manager.isSymbolicLink(at: copy))
        XCTAssertEqual(manager.inspectMountHealth(skillFolderName: "demo", in: target), .copySynced)
        XCTAssertEqual(try Data(contentsOf: skill.appendingPathComponent("SKILL.md")), originalMarkdown)
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("SKILL.md")), originalMarkdown)

        XCTAssertThrowsError(
            try manager.mount(skillFolderName: "demo", nativeName: "demo", to: target, existingMountedSkillsOnTarget: [])
        ) { error in
            guard case SkillServiceError.targetOccupiedByNonSymlink = error else {
                return XCTFail("unexpected \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("notes.txt")), Data("extra".utf8))

        let symlinkTarget = makeTarget(name: "Link", path: try makeDirectory("link-target"), mode: .symlink)
        try FileManager.default.createSymbolicLink(
            at: symlinkTarget.expandedURL.appendingPathComponent("demo"),
            withDestinationURL: skill
        )
        let copyModeOnExistingLink = MountTarget(
            id: "copy-on-link",
            name: "Copy",
            path: symlinkTarget.path,
            type: .project,
            mountMode: .copy
        )
        try manager.mount(
            skillFolderName: "demo",
            nativeName: "demo",
            to: copyModeOnExistingLink,
            existingMountedSkillsOnTarget: []
        )
        XCTAssertTrue(manager.isSymbolicLink(at: symlinkTarget.expandedURL.appendingPathComponent("demo")))
    }

    func testMountRefusesOccupiedAndDuplicateNativeName() throws {
        let vault = try makeDirectory("vault")
        let skill = try skillDirectory("vault/demo", markdown: "---\nname: demo\n---\n")
        let manager = SymlinkManager(vaultRootURL: vault)
        let targetRoot = try makeDirectory("occupied-target")
        let target = makeTarget(name: "Tools", path: targetRoot, mode: .symlink)
        let occupied = targetRoot.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: occupied.appendingPathComponent("KEEP.txt"))

        XCTAssertThrowsError(
            try manager.mount(skillFolderName: "demo", nativeName: "demo", to: target, existingMountedSkillsOnTarget: [])
        ) { error in
            guard case SkillServiceError.targetOccupiedByNonSymlink(let path) = error else {
                return XCTFail("unexpected \(error)")
            }
            XCTAssertEqual(path, occupied.path)
        }
        XCTAssertEqual(try String(contentsOf: occupied.appendingPathComponent("KEEP.txt"), encoding: .utf8), "keep")

        try FileManager.default.removeItem(at: occupied)
        let external = targetRoot.appendingPathComponent("demo")
        try FileManager.default.createSymbolicLink(at: external, withDestinationURL: sandbox)
        XCTAssertThrowsError(
            try manager.mount(skillFolderName: "demo", nativeName: "demo", to: target, existingMountedSkillsOnTarget: [])
        ) { error in
            guard case SkillServiceError.targetOccupiedByNonSymlink = error else {
                return XCTFail("unexpected \(error)")
            }
        }
        XCTAssertTrue(manager.isSymbolicLink(at: external))
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: external.path),
            sandbox.path
        )

        try FileManager.default.removeItem(at: external)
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
        XCTAssertFalse(manager.itemExistsIncludingDanglingSymlink(at: targetRoot.appendingPathComponent("demo")))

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
        XCTAssertFalse(manager.itemExistsIncludingDanglingSymlink(at: sandbox.appendingPathComponent("escape")))
        XCTAssertTrue(manager.itemExistsIncludingDanglingSymlink(at: skill))

        XCTAssertThrowsError(
            try manager.mount(skillFolderName: "missing", nativeName: "missing", to: target, existingMountedSkillsOnTarget: [])
        ) { error in
            XCTAssertEqual(error as? SkillServiceError, .vaultSkillNotFound("missing"))
        }
    }

    func testUnmountSafety() throws {
        let vault = try makeDirectory("vault")
        let skill = try skillDirectory("vault/demo", markdown: "---\nname: demo\n---\nhello\n")
        try write("keep", to: "KEEP.txt", under: skill)
        let manager = SymlinkManager(vaultRootURL: vault)
        let targetRoot = try makeDirectory("unmount-target")
        let symlinkTarget = makeTarget(name: "Tools", path: targetRoot, mode: .symlink)
        let copyTarget = makeTarget(name: "Copy", path: targetRoot, mode: .copy)

        try manager.unmount(skillFolderName: "demo", from: symlinkTarget)

        try manager.mount(skillFolderName: "demo", nativeName: "demo", to: symlinkTarget, existingMountedSkillsOnTarget: [])
        try manager.unmount(skillFolderName: "demo", from: symlinkTarget)
        XCTAssertFalse(manager.itemExistsIncludingDanglingSymlink(at: targetRoot.appendingPathComponent("demo")))
        XCTAssertEqual(try String(contentsOf: skill.appendingPathComponent("KEEP.txt"), encoding: .utf8), "keep")

        let occupied = targetRoot.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: true)
        try Data("stay".utf8).write(to: occupied.appendingPathComponent("KEEP.txt"))
        XCTAssertThrowsError(try manager.unmount(skillFolderName: "demo", from: symlinkTarget)) { error in
            guard case SkillServiceError.unsafeUnmountTarget = error else {
                return XCTFail("unexpected \(error)")
            }
        }
        XCTAssertEqual(try String(contentsOf: occupied.appendingPathComponent("KEEP.txt"), encoding: .utf8), "stay")

        try FileManager.default.removeItem(at: occupied)
        try FileManager.default.createSymbolicLink(at: occupied, withDestinationURL: sandbox)
        XCTAssertThrowsError(try manager.unmount(skillFolderName: "demo", from: symlinkTarget)) { error in
            guard case SkillServiceError.unsafeUnmountTarget = error else {
                return XCTFail("unexpected \(error)")
            }
        }
        XCTAssertTrue(manager.isSymbolicLink(at: occupied))

        try FileManager.default.removeItem(at: occupied)
        try FileManager.default.createSymbolicLink(
            at: occupied,
            withDestinationURL: skill
        )
        try FileManager.default.removeItem(at: skill)
        try manager.unmount(skillFolderName: "demo", from: symlinkTarget)
        XCTAssertFalse(manager.itemExistsIncludingDanglingSymlink(at: occupied))

        let restored = try skillDirectory("vault/demo", markdown: "---\nname: demo\n---\nhello\n")
        try write("keep", to: "KEEP.txt", under: restored)
        try FileManager.default.copyItem(at: restored, to: occupied)
        try manager.unmount(skillFolderName: "demo", from: copyTarget)
        XCTAssertFalse(manager.itemExistsIncludingDanglingSymlink(at: occupied))
        XCTAssertEqual(try String(contentsOf: restored.appendingPathComponent("KEEP.txt"), encoding: .utf8), "keep")

        try FileManager.default.copyItem(at: restored, to: occupied)
        try Data("changed".utf8).write(to: occupied.appendingPathComponent("SKILL.md"))
        XCTAssertThrowsError(try manager.unmount(skillFolderName: "demo", from: copyTarget)) { error in
            XCTAssertEqual(error as? SkillServiceError, .copyModeDrift(path: occupied.path))
        }
        XCTAssertEqual(try String(contentsOf: occupied.appendingPathComponent("SKILL.md"), encoding: .utf8), "changed")
        XCTAssertEqual(try String(contentsOf: restored.appendingPathComponent("KEEP.txt"), encoding: .utf8), "keep")

        try FileManager.default.removeItem(at: occupied)
        try FileManager.default.createSymbolicLink(at: occupied, withDestinationURL: restored)
        XCTAssertThrowsError(try manager.unmount(skillFolderName: "demo", from: copyTarget)) { error in
            guard case SkillServiceError.unsafeUnmountTarget = error else {
                return XCTFail("unexpected \(error)")
            }
        }
        XCTAssertTrue(manager.isSymbolicLink(at: occupied))
        XCTAssertEqual(try String(contentsOf: restored.appendingPathComponent("KEEP.txt"), encoding: .utf8), "keep")
    }

    func testHealDanglingSymlinksOnly() throws {
        let vault = try makeDirectory("vault")
        let skill = try skillDirectory("vault/demo", markdown: "---\nname: demo\n---\n")
        let manager = SymlinkManager(vaultRootURL: vault)
        let targetRoot = try makeDirectory("heal-target")
        let healthy = targetRoot.appendingPathComponent("demo")
        try FileManager.default.createSymbolicLink(at: healthy, withDestinationURL: skill)
        let dangling = targetRoot.appendingPathComponent("broken")
        try FileManager.default.createSymbolicLink(
            at: dangling,
            withDestinationURL: sandbox.appendingPathComponent("missing")
        )
        let validExternal = targetRoot.appendingPathComponent("outside")
        try FileManager.default.createSymbolicLink(at: validExternal, withDestinationURL: sandbox)
        try write("file", to: "plain.txt", under: targetRoot)
        let nested = try makeDirectory("heal-target/nested")
        let nestedDangling = nested.appendingPathComponent("inner")
        try FileManager.default.createSymbolicLink(
            at: nestedDangling,
            withDestinationURL: sandbox.appendingPathComponent("also-missing")
        )

        let removed = try manager.healDanglingSymlinks(in: [makeTarget(name: "Tools", path: targetRoot, mode: .symlink)])
        XCTAssertEqual(removed.map(\.lastPathComponent), ["broken"])
        XCTAssertFalse(manager.itemExistsIncludingDanglingSymlink(at: dangling))
        XCTAssertTrue(manager.isSymbolicLink(at: healthy))
        XCTAssertTrue(manager.isSymbolicLink(at: validExternal))
        XCTAssertTrue(manager.itemExistsIncludingDanglingSymlink(at: nestedDangling))
        XCTAssertEqual(try String(contentsOf: skill.appendingPathComponent("SKILL.md"), encoding: .utf8), "---\nname: demo\n---\n")

        let missingTarget = makeTarget(
            name: "Missing",
            path: sandbox.appendingPathComponent("no-target"),
            mode: .symlink
        )
        XCTAssertEqual(try manager.healDanglingSymlinks(in: [missingTarget]), [])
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

    private func makeTarget(name: String, path: URL, mode: MountMode) -> MountTarget {
        MountTarget(id: "target-\(name)", name: name, path: path.path, type: .project, mountMode: mode)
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
