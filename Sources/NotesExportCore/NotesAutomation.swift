import Foundation
import Carbon
import CSQLite

public struct AutomationAttachment {
    public let scriptID: String
    public let contentID: String
    public init(scriptID: String, contentID: String) { self.scriptID = scriptID; self.contentID = contentID }
}
public struct AutomationNote {
    public let html: String
    public let attachments: [AutomationAttachment]
    public let attachmentListIncomplete: Bool
    public init(html: String, attachments: [AutomationAttachment], attachmentListIncomplete: Bool) {
        self.html = html; self.attachments = attachments; self.attachmentListIncomplete = attachmentListIncomplete
    }
}

public enum NotesAutomationError: Error, Equatable {
    case invalidIdentifier, cannotCompile, scriptFailed(Int), invalidResponse, metadataUnavailable
}

/// Calls the fixed AppleScript handler with a descriptor argument, never source interpolation.
public final class NotesAutomation {
    private let script: NSAppleScript
    public convenience init() throws { try self.init(source: Self.source) }
    init(source: String) throws {
        guard let script = NSAppleScript(source: source) else { throw NotesAutomationError.cannotCompile }
        var error: NSDictionary?
        guard script.compileAndReturnError(&error) else { throw NotesAutomationError.cannotCompile }
        self.script = script
    }
    public func body(noteScriptID: String) throws -> String {
        guard noteScriptID.hasPrefix("x-coredata://"), noteScriptID.utf8.count < 256 else { throw NotesAutomationError.invalidIdentifier }
        return try note(noteScriptID: noteScriptID).html
    }
    public func note(noteScriptID: String) throws -> AutomationNote {
        guard noteScriptID.hasPrefix("x-coredata://"), noteScriptID.utf8.count < 256 else { throw NotesAutomationError.invalidIdentifier }
        let value = try invoke(noteScriptID)
        guard value.numberOfItems == 3, let html = value.atIndex(1)?.stringValue, let items = value.atIndex(2), let incomplete = value.atIndex(3) else { throw NotesAutomationError.invalidResponse }
        var attachments: [AutomationAttachment] = []
        for index in 1...max(1, items.numberOfItems) where items.numberOfItems > 0 {
            guard let item = items.atIndex(index), item.numberOfItems == 2, let id = item.atIndex(1)?.stringValue, let cid = item.atIndex(2)?.stringValue else { throw NotesAutomationError.invalidResponse }
            attachments.append(AutomationAttachment(scriptID: id, contentID: cid))
        }
        return AutomationNote(html: html, attachments: attachments, attachmentListIncomplete: incomplete.booleanValue)
    }
    func call(_ argument: String) throws -> String {
        guard let result = try invoke(argument).stringValue else { throw NotesAutomationError.invalidResponse }; return result
    }
    private func invoke(_ argument: String) throws -> NSAppleEventDescriptor {
        let target = NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier)
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent), targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "readnote"), forKeyword: AEKeyword(keyASSubroutineName))
        let list = NSAppleEventDescriptor.list(); list.insert(NSAppleEventDescriptor(string: argument), at: 1)
        event.setParam(list, forKeyword: AEKeyword(keyDirectObject))
        var error: NSDictionary?
        let value = script.executeAppleEvent(event, error: &error)
        if let error { throw NotesAutomationError.scriptFailed((error[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? 0) }
        return value
    }
    private static let source = """
    on readnote(noteID)
        with timeout of 15 seconds
            tell application "Notes"
                set targetNote to note id noteID
                set noteBody to body of targetNote
                set attachmentItems to {}
                set incompleteList to false
                repeat with oneAttachment in (attachments of targetNote)
                    try
                        set end of attachmentItems to {id of oneAttachment, content identifier of oneAttachment}
                    on error
                        set incompleteList to true
                    end try
                end repeat
                return {noteBody, attachmentItems, incompleteList}
            end tell
        end timeout
    end readnote
    """
}

public enum NotesScriptIdentity {
    public static func storeUUID(snapshotURL: URL) throws -> UUID {
        var db: OpaquePointer?
        guard sqlite3_open_v2(snapshotURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }; throw NotesAutomationError.metadataUnavailable
        }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT Z_UUID FROM Z_METADATA LIMIT 2", -1, &statement, nil) == SQLITE_OK else { throw NotesAutomationError.metadataUnavailable }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let value = sqlite3_column_text(statement, 0), let uuid = UUID(uuidString: String(cString: value)), sqlite3_step(statement) == SQLITE_DONE else { throw NotesAutomationError.metadataUnavailable }
        return uuid
    }
    public static func attachmentRowID(scriptID: String, storeUUID: UUID) throws -> Int64 {
        guard let url = URLComponents(string: scriptID), url.scheme == "x-coredata", let host = url.host,
              UUID(uuidString: host) == storeUUID, url.query == nil, url.fragment == nil,
              url.user == nil, url.password == nil, url.port == nil,
              url.percentEncodedPath == url.path, url.path.hasPrefix("/ICAttachment/p"),
              let row = Int64(url.path.dropFirst("/ICAttachment/p".count)), row > 0 else { throw NotesAutomationError.invalidIdentifier }
        return row
    }
    public static func noteID(storeUUID: UUID, rowID: Int64) throws -> String {
        guard rowID > 0 else { throw NotesAutomationError.invalidIdentifier }
        return "x-coredata://\(storeUUID.uuidString)/ICNote/p\(rowID)"
    }
}
