import AppKit
import SQLite3

// A fresh read-only connection for each short observation, never a standing
// transaction. IDs stay in memory only while WhatsApp is in front.
struct StarSnapshot {
    let ids:Set<Int64>

    static func read(from root:URL = NoteIndex.root) throws -> StarSnapshot {
        let failure = VoiceError("Can’t check starred WhatsApp audio. Check access to WhatsApp’s local data and try again.")
        var db:OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(root.appendingPathComponent("ChatStorage.sqlite").path,&db,SQLITE_OPEN_READONLY,nil) == SQLITE_OK else { throw failure }
        sqlite3_busy_timeout(db,200)
        var statement:OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = "SELECT Z_PK FROM ZWAMESSAGE WHERE ZSTARRED=1 AND ZMESSAGETYPE=3"
        guard sqlite3_prepare_v2(db,sql,-1,&statement,nil) == SQLITE_OK else { throw failure }
        var ids = Set<Int64>()
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: ids.insert(sqlite3_column_int64(statement,0))
            case SQLITE_DONE: return StarSnapshot(ids:ids)
            default: throw failure
            }
        }
    }

    func added(since previous:StarSnapshot) throws -> Int64? {
        let changes = ids.subtracting(previous.ids)
        guard changes.count <= 1 else { throw VoiceError("Several audio messages were starred. Nothing copied. Star one at a time.") }
        return changes.first
    }
}

// Observe the database and WAL on a private queue. A write can arrive before
// SQLite commits, so follow up after a short delay and periodically reconcile.
final class StarObserver: @unchecked Sendable {
    private let queue = DispatchQueue(label:"local.clipshelf.star",qos:.userInitiated)
    private let root:URL
    private let deliver:(Result<LocalNote,Error>)->Void
    private var sources = [String:DispatchSourceFileSystemObject]()
    private var timer:DispatchSourceTimer?
    private var previous:StarSnapshot?
    private var scheduled = false
    private var failed = false

    init(root:URL = NoteIndex.root, deliver:@escaping (Result<LocalNote,Error>)->Void) {
        self.root = root
        self.deliver = deliver
    }
    func start(ready:(()->Void)? = nil) {
        queue.async { [self] in
            let tick = DispatchSource.makeTimerSource(queue:queue)
            timer = tick
            tick.schedule(deadline:.now() + .seconds(1),repeating:.seconds(1),leeway:.milliseconds(60))
            tick.setEventHandler { [weak self] in
                self?.attach()
                self?.check()
            }
            tick.resume()
            attach()
            check()
            ready?()
        }
    }
    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            sources.values.forEach { $0.cancel() }
            sources.removeAll()
            previous = nil
        }
    }
    private func attach() {
        guard timer != nil else { return }
        for name in ["ChatStorage.sqlite","ChatStorage.sqlite-wal"] where sources[name] == nil {
            let fd = open(root.appendingPathComponent(name).path,O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.extend,.rename,.delete,.revoke],queue:queue)
            source.setCancelHandler { close(fd) }
            source.setEventHandler { [weak self] in
                guard let self, let current = self.sources[name] else { return }
                if !current.data.intersection([.rename,.delete,.revoke]).isEmpty {
                    current.cancel()
                    self.sources[name] = nil
                    self.attach()
                }
                guard !self.scheduled else { return }
                self.scheduled = true
                self.queue.asyncAfter(deadline:.now() + .milliseconds(25)) { [weak self] in
                    self?.scheduled = false
                    self?.attach()
                    self?.check()
                }
            }
            sources[name] = source
            source.resume()
        }
    }
    private func check() {
        guard timer != nil else { return }
        do {
            let latest = try StarSnapshot.read(from:root)
            let before = previous
            previous = latest
            failed = false
            guard let before, let id = try latest.added(since:before) else { return }
            let found = try NoteIndex.read(from:root,starredID:id)
            guard found.count == 1, let note = found.first else {
                throw VoiceError("No unique local audio file for this star. Nothing copied.")
            }
            deliver(.success(note))
        } catch {
            if !failed { deliver(.failure(error)) }
            failed = true
        }
    }
}

@MainActor final class StarCopy {
    static let setting = "whatsAppStarCopy"
    private var observer:StarObserver?
    private var generation = 0
    var onCopy:((LocalNote)->Void)?
    var onError:((String)->Void)?
    private var watching:Bool {
        UserDefaults.standard.bool(forKey:WhatsAppMenu.setting) &&
        UserDefaults.standard.bool(forKey:Self.setting) &&
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == WhatsAppMenu.bundle
    }
    func refresh() {
        guard watching else {
            generation += 1
            observer?.stop()
            observer = nil
            return
        }
        guard observer == nil else { return }
        let session = generation
        let next = StarObserver { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.generation == session, self.watching else { return }
                switch result {
                case .success(let note): self.onCopy?(note)
                case .failure(let error): self.onError?(error.localizedDescription)
                }
            }
        }
        observer = next
        next.start()
    }
}
