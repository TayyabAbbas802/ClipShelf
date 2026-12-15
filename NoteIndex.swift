import AppKit
import SQLite3

struct VoiceHint {
    var minute:Int?
    var seconds:Int?
    mutating func read(_ label:String) {
        let normalized = label.lowercased().replacingOccurrences(of:"\u{200e}",with:"").replacingOccurrences(of:"\u{200f}",with:"")
        // Quoted replies may include a second time or duration.
        let s = (normalized.components(separatedBy:"voice message").last ?? normalized).replacingOccurrences(of:"\u{202f}",with:" ").replacingOccurrences(of:"\u{00a0}",with:" ")
        func parts(_ pattern:String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern:pattern),
                  let match = re.firstMatch(in:s,range:NSRange(s.startIndex...,in:s)) else { return nil }
            return (1..<match.numberOfRanges).map {
                Range(match.range(at:$0),in:s).map{ String(s[$0]) } ?? ""
            }
        }
        if let p = parts(#"\b(\d{1,2}):(\d{2})\s*([ap])\.?m"#), let h = Int(p[0]), let m = Int(p[1]) {
            minute = (h%12 + (p[2]=="p" ? 12:0))*60 + m
        }
        if let p = parts(#"\b(\d{1,3}):(\d{2})\b(?!\s*[ap]\.?m)"#), let m = Int(p[0]), let v = Int(p[1]) {
            seconds = 60*m+v
        } else if let p = parts(#"(?:(\d+)\s*min(?:ute)?s?[, ]+)?(\d+)\s*sec(?:ond)?s?\b"#), let v = Int(p[1]) {
            seconds = 60*(Int(p[0]) ?? 0)+v
        }
    }
}

struct LocalNote {
    let date:Date
    let duration:Int
    let file:URL?
    var minute:Int {
        let c = Calendar.current.dateComponents([.hour,.minute],from:date)
        return (c.hour ?? 0)*60 + (c.minute ?? 0)
    }
    var label:String { date.formatted(date:.abbreviated,time:.standard) + String(format:"   ·   %d:%02d",duration/60,duration%60) }
    func matches(_ hint:VoiceHint) -> Bool {
        (hint.minute == nil || minute == hint.minute) && (hint.seconds.map{abs(duration-$0)<=1} ?? true)
    }
}

enum NoteIndex {
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared")
    static func read(from folder:URL = root, starredID:Int64? = nil) throws -> [LocalNote] {
        let error = VoiceError("Can’t read WhatsApp’s local media index. Allow access to WhatsApp data if macOS asks, then try again.")
        var db:OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(folder.appendingPathComponent("ChatStorage.sqlite").path,&db,SQLITE_OPEN_READONLY,nil) == SQLITE_OK else { throw error }
        sqlite3_busy_timeout(db,500)
        var sql = """
        SELECT m.ZMESSAGEDATE,a.ZMOVIEDURATION,a.ZMEDIALOCALPATH
        FROM ZWAMEDIAITEM a JOIN ZWAMESSAGE m ON m.Z_PK=a.ZMESSAGE
        WHERE m.ZMESSAGETYPE=3 AND m.ZMESSAGEDATE IS NOT NULL
        """
        if starredID != nil { sql += " AND m.Z_PK=? AND m.ZSTARRED=1" }
        else { sql += " ORDER BY m.ZMESSAGEDATE DESC" }
        var stmt:OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil) == SQLITE_OK else { throw error }
        if let starredID { sqlite3_bind_int64(stmt,1,starredID) }
        let base = folder.appendingPathComponent("Message")
        var notes = [LocalNote]()
        while true {
            let status = sqlite3_step(stmt)
            if status == SQLITE_DONE { return notes }
            guard status == SQLITE_ROW else { throw error }
            var file:URL?
            if let raw = sqlite3_column_text(stmt,2) {
                let path = String(cString:raw)
                if path.hasPrefix("Media/"), !path.split(separator:"/").contains("..") {
                    let url = base.appendingPathComponent(path)
                    if ["opus","ogg","m4a","aac","mp3","wav","oga"].contains(url.pathExtension.lowercased()) { file = url }
                }
            }
            notes.append(LocalNote(date:Date(timeIntervalSinceReferenceDate:sqlite3_column_double(stmt,0)),
                                   duration:max(0,Int(sqlite3_column_int(stmt,1))),file:file))
        }
    }
    static func available(_ note:LocalNote, from folder:URL = root) -> URL? {
        let media = folder.appendingPathComponent("Message/Media").resolvingSymlinksInPath()
        guard let file = note.file, file.resolvingSymlinksInPath().path.hasPrefix(media.path+"/"),
              FileManager.default.isReadableFile(atPath:file.path) else { return nil }
        return file
    }
}
