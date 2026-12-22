// Created by a

import CoreServices
import Darwin
import Foundation

struct FileWatchEvent: Equatable, Sendable {
    let paths: [String]
    let isTrashOnly: Bool
    let isManifestOnly: Bool

    static func classify(paths: [String], vaultRootPath: String) -> FileWatchEvent {
        let normalized = FileWatchPath.uniqueSorted(paths.map(FileWatchPath.canonical))
        let root = FileWatchPath.canonical(vaultRootPath)
        let trashRoot = (root as NSString).appendingPathComponent(".trash")
        let trashPaths = normalized.filter { FileWatchPath.isInside($0, root: trashRoot) }
        let manifestPaths = normalized.filter { FileWatchPath.isManifestRelated($0, vaultRoot: root) }
        let isTrashOnly = !trashPaths.isEmpty && normalized.allSatisfy { path in
            FileWatchPath.isInside(path, root: trashRoot) || trashPaths.contains { FileWatchPath.isStrictAncestor(path, of: $0) }
        }
        let isManifestOnly = !manifestPaths.isEmpty && normalized.allSatisfy { path in
            FileWatchPath.isManifestRelated(path, vaultRoot: root) || manifestPaths.contains { FileWatchPath.isStrictAncestor(path, of: $0) }
        }
        return FileWatchEvent(paths: normalized, isTrashOnly: isTrashOnly, isManifestOnly: isManifestOnly)
    }
}

protocol FileWatcherProtocol: AnyObject, Sendable {
    var isWatching: Bool { get }
    var watchedPaths: [String] { get }
    func start(paths: [String], vaultRootPath: String, onChange: @escaping @Sendable (FileWatchEvent) -> Void)
    func stop()
}

final class FSEventsFileWatcher: FileWatcherProtocol, @unchecked Sendable {
    private let callbackQueue: DispatchQueue
    private let callbackQueueKey = DispatchSpecificKey<UInt8>()
    private let controlQueue: DispatchQueue
    private let controlQueueKey = DispatchSpecificKey<UInt8>()
    private let lock = NSLock()
    private var stream: FSEventStreamRef?
    private var onChange: (@Sendable (FileWatchEvent) -> Void)?
    private var vaultRootPath = ""
    private var watching = false
    private var paths: [String] = []

    private static let latency: CFTimeInterval = 0.6

    init() {
        let callbackQueue = DispatchQueue(label: "skillmanager.filewatcher.fsevents")
        callbackQueue.setSpecific(key: callbackQueueKey, value: 1)
        self.callbackQueue = callbackQueue
        let controlQueue = DispatchQueue(label: "skillmanager.filewatcher.control")
        controlQueue.setSpecific(key: controlQueueKey, value: 1)
        self.controlQueue = controlQueue
    }

    var isWatching: Bool {
        lock.lock()
        defer { lock.unlock() }
        return watching
    }

    var watchedPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return paths
    }

    func start(paths: [String], vaultRootPath: String, onChange: @escaping @Sendable (FileWatchEvent) -> Void) {
        let root = FileWatchPath.canonical(vaultRootPath)
        let existing = FileWatchPath.existingDirectories(FileWatchPath.uniqueSorted(paths.map(FileWatchPath.canonical)))
        performOnControl {
            self.startOnControl(paths: existing, vaultRootPath: root, onChange: onChange)
        }
    }

    func stop() {
        performOnControl {
            self.lock.lock()
            self.stopLocked()
            self.lock.unlock()
        }
    }

    deinit {
        stop()
    }

    private func startOnControl(
        paths: [String],
        vaultRootPath: String,
        onChange: @escaping @Sendable (FileWatchEvent) -> Void
    ) {
        lock.lock()
        stopLocked()
        self.onChange = onChange
        self.vaultRootPath = vaultRootPath
        self.paths = paths
        guard !paths.isEmpty else {
            watching = false
            self.onChange = nil
            lock.unlock()
            return
        }
        guard let created = makeStream(paths: paths) else {
            watching = false
            self.onChange = nil
            self.paths = []
            lock.unlock()
            return
        }
        stream = created
        lock.unlock()

        FSEventStreamSetDispatchQueue(created, callbackQueue)
        let started = FSEventStreamStart(created)

        lock.lock()
        if stream == created {
            if started {
                watching = true
            } else {
                FSEventStreamInvalidate(created)
                stream = nil
                scheduleRelease(created)
                watching = false
                self.onChange = nil
                self.paths = []
            }
        }
        lock.unlock()
    }

    private func makeStream(paths: [String]) -> FSEventStreamRef? {
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
        )
        return FSEventStreamCreate(
            kCFAllocatorDefault,
            fsEventsCallback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            Self.latency,
            flags
        )
    }

    private func stopLocked() {
        watching = false
        paths = []
        onChange = nil
        guard let stream else {
            return
        }
        self.stream = nil
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        scheduleRelease(stream)
    }

    private func scheduleRelease(_ stream: FSEventStreamRef) {

        callbackQueue.async {
            FSEventStreamRelease(stream)
        }
    }

    fileprivate func handle(numEvents: Int, eventPaths: UnsafeMutableRawPointer) {
        lock.lock()
        let callback = onChange
        let root = vaultRootPath
        lock.unlock()
        guard let callback else {
            return
        }
        callback(FileWatchEvent.classify(paths: extractPaths(numEvents: numEvents, eventPaths: eventPaths), vaultRootPath: root))
    }

    private func extractPaths(numEvents: Int, eventPaths: UnsafeMutableRawPointer) -> [String] {
        let array = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as NSArray
        let count = min(numEvents, array.count)
        var paths: [String] = []
        paths.reserveCapacity(count)
        for index in 0..<count {
            if let path = array.object(at: index) as? String {
                paths.append(path)
            }
        }
        return paths
    }

    private func performOnControl(_ body: () -> Void) {
        if DispatchQueue.getSpecific(key: controlQueueKey) != nil || DispatchQueue.getSpecific(key: callbackQueueKey) != nil {
            body()
            return
        }
        controlQueue.sync(execute: body)
    }
}

final class NoOpFileWatcher: FileWatcherProtocol, @unchecked Sendable {
    var isWatching: Bool { false }
    var watchedPaths: [String] { [] }

    func start(paths: [String], vaultRootPath: String, onChange: @escaping @Sendable (FileWatchEvent) -> Void) {}

    func stop() {}
}

final class MockFileWatcher: FileWatcherProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var watching = false
    private var paths: [String] = []
    private var vaultRootPath = ""
    private var onChange: (@Sendable (FileWatchEvent) -> Void)?
    private var started = 0
    private var stopped = 0

    var isWatching: Bool {
        lock.lock()
        defer { lock.unlock() }
        return watching
    }

    var watchedPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return paths
    }

    var startCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return started
    }

    var stopCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    func start(paths: [String], vaultRootPath: String, onChange: @escaping @Sendable (FileWatchEvent) -> Void) {
        lock.lock()
        started += 1
        watching = true
        self.paths = FileWatchPath.uniqueSorted(paths.map(FileWatchPath.canonical))
        self.vaultRootPath = FileWatchPath.canonical(vaultRootPath)
        self.onChange = onChange
        lock.unlock()
    }

    func stop() {
        lock.lock()
        stopped += 1
        watching = false
        paths = []
        onChange = nil
        lock.unlock()
    }

    func emit(paths: [String]) {
        let callback: (@Sendable (FileWatchEvent) -> Void)?
        let root: String
        lock.lock()
        callback = onChange
        root = vaultRootPath
        lock.unlock()
        callback?(FileWatchEvent.classify(paths: paths, vaultRootPath: root))
    }
}

private func fsEventsCallback(
    _: ConstFSEventStreamRef,
    _ info: UnsafeMutableRawPointer?,
    _ numEvents: Int,
    _ eventPaths: UnsafeMutableRawPointer,
    _: UnsafePointer<FSEventStreamEventFlags>,
    _: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else {
        return
    }
    let unmanaged = Unmanaged<FSEventsFileWatcher>.fromOpaque(info)
    let watcher = unmanaged.takeUnretainedValue()
    let pinned = unmanaged.retain()
    watcher.handle(numEvents: numEvents, eventPaths: eventPaths)
    pinned.release()
}

private enum FileWatchPath {
    static func canonical(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        let standardized = (expanded as NSString).standardizingPath
        let absolute: String
        if (standardized as NSString).isAbsolutePath {
            absolute = standardized
        } else {
            absolute = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(standardized)
        }
        return resolve(absolute)
    }

    private static func resolve(_ path: String) -> String {
        if path == "/" || entryExists(path) {
            return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        }
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        if parent == path || name.isEmpty {
            return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        }
        return (resolve(parent) as NSString).appendingPathComponent(name)
    }

    private static func entryExists(_ path: String) -> Bool {
        var info = Darwin.stat()
        return path.withCString { Darwin.lstat($0, &info) == 0 }
    }

    static func uniqueSorted(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for path in paths.sorted() where !path.isEmpty && path != "." {
            if seen.insert(path).inserted {
                result.append(path)
            }
        }
        return result
    }

    static func existingDirectories(_ paths: [String]) -> [String] {
        paths.filter { path in
            var isDirectory = ObjCBool(false)
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
    }

    static func isInside(_ path: String, root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    static func isStrictAncestor(_ path: String, of other: String) -> Bool {
        other.hasPrefix(path + "/")
    }

    static func isManifestRelated(_ path: String, vaultRoot: String) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        guard parent == vaultRoot else {
            return false
        }
        let name = (path as NSString).lastPathComponent
        if name == "vault-manifest.json" {
            return true
        }
        if isFoundationAtomicTemp(name) {
            return true
        }
        if name.hasPrefix("vault-manifest.json."), name.count > "vault-manifest.json.".count {
            return true
        }
        if name.hasPrefix("."), name.contains("vault-manifest.json") {
            return true
        }
        return false
    }

    private static func isFoundationAtomicTemp(_ name: String) -> Bool {
        let prefix = ".dat.nosync"
        guard name.hasPrefix(prefix) else {
            return false
        }
        let rest = name.dropFirst(prefix.count)
        guard let dot = rest.firstIndex(of: ".") else {
            return false
        }
        let pid = rest[..<dot]
        let suffix = rest[rest.index(after: dot)...]
        guard !pid.isEmpty, pid.allSatisfy(\.isHexDigit) else {
            return false
        }
        return suffix.count >= 6 && suffix.allSatisfy { $0.isLetter || $0.isNumber }
    }
}
