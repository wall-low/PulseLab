import Foundation
import SQLite3

public enum SQLiteError: Error, LocalizedError, Sendable {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case executeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite open failed: \(msg)"
        case .prepareFailed(let msg): return "SQLite prepare failed: \(msg)"
        case .stepFailed(let msg): return "SQLite step failed: \(msg)"
        case .executeFailed(let msg): return "SQLite execute failed: \(msg)"
        }
    }
}

public enum SQLiteValue: Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

public struct SQLiteRow: Sendable {
    private let values: [String: SQLiteValue]

    init(values: [String: SQLiteValue]) {
        self.values = values
    }

    public func string(_ column: String) -> String? {
        guard case .text(let v) = values[column] else { return nil }
        return v
    }

    public func int(_ column: String) -> Int? {
        guard case .integer(let v) = values[column] else { return nil }
        return Int(v)
    }

    public func int64(_ column: String) -> Int64? {
        guard case .integer(let v) = values[column] else { return nil }
        return v
    }

    public func double(_ column: String) -> Double? {
        switch values[column] {
        case .real(let v): return v
        case .integer(let v): return Double(v)
        default: return nil
        }
    }

    public func bool(_ column: String) -> Bool {
        (int(column) ?? 0) != 0
    }

    public func data(_ column: String) -> Data? {
        guard case .blob(let v) = values[column] else { return nil }
        return v
    }

    public func date(_ column: String) -> Date? {
        guard let ts = double(column) else { return nil }
        return Date(timeIntervalSince1970: ts)
    }

    public func uuid(_ column: String) -> UUID? {
        guard let s = string(column) else { return nil }
        return UUID(uuidString: s)
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Потокобезопасная обёртка над встроенным SQLite3 (WAL mode, внешние ключи, транзакции).
public final class SQLiteDatabase: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    private var transactionDepth = 0
    public let path: String

    public init(path: String, readOnly: Bool = false) throws {
        self.path = path
        var pointer: OpaquePointer?
        let flags = readOnly
            ? (SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX)
            : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX)

        let rc = sqlite3_open_v2(path, &pointer, flags, nil)
        guard rc == SQLITE_OK, let opened = pointer else {
            let msg = pointer.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error (\(rc))"
            if let pointer { sqlite3_close(pointer) }
            throw SQLiteError.openFailed(msg)
        }
        self.db = opened
        sqlite3_busy_timeout(opened, 5_000)

        if !readOnly {
            try execute("PRAGMA journal_mode = WAL;")
            try execute("PRAGMA foreign_keys = ON;")
            try execute("PRAGMA synchronous = NORMAL;")
        }
    }

    public static func inMemory() throws -> SQLiteDatabase {
        try SQLiteDatabase(path: ":memory:")
    }

    deinit {
        lock.lock()
        if let db {
            sqlite3_close_v2(db)
            self.db = nil
        }
        lock.unlock()
    }

    public func execute(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw SQLiteError.executeFailed("Database closed") }

        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? lastErrorMessage()
            if let errMsg { sqlite3_free(errMsg) }
            throw SQLiteError.executeFailed(msg)
        }
    }

    @discardableResult
    public func run(_ sql: String, bindings: [SQLiteValue] = []) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw SQLiteError.executeFailed("Database closed") }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SQLiteError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        try bind(bindings, to: stmt)

        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw SQLiteError.stepFailed(lastErrorMessage())
        }
        return Int(sqlite3_changes(db))
    }

    public func query(_ sql: String, bindings: [SQLiteValue] = []) throws -> [SQLiteRow] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw SQLiteError.executeFailed("Database closed") }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SQLiteError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        try bind(bindings, to: stmt)

        var rows: [SQLiteRow] = []
        let columnCount = sqlite3_column_count(stmt)
        let columnNames: [String] = (0..<columnCount).map { idx in
            String(cString: sqlite3_column_name(stmt, idx))
        }

        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                var dict: [String: SQLiteValue] = [:]
                dict.reserveCapacity(Int(columnCount))
                for i in 0..<columnCount {
                    let name = columnNames[Int(i)]
                    switch sqlite3_column_type(stmt, i) {
                    case SQLITE_INTEGER:
                        dict[name] = .integer(sqlite3_column_int64(stmt, i))
                    case SQLITE_FLOAT:
                        dict[name] = .real(sqlite3_column_double(stmt, i))
                    case SQLITE_TEXT:
                        if let ptr = sqlite3_column_text(stmt, i) {
                            dict[name] = .text(String(cString: ptr))
                        } else {
                            dict[name] = .null
                        }
                    case SQLITE_BLOB:
                        let bytes = sqlite3_column_bytes(stmt, i)
                        if let ptr = sqlite3_column_blob(stmt, i), bytes > 0 {
                            dict[name] = .blob(Data(bytes: ptr, count: Int(bytes)))
                        } else {
                            dict[name] = .blob(Data())
                        }
                    default:
                        dict[name] = .null
                    }
                }
                rows.append(SQLiteRow(values: dict))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteError.stepFailed(lastErrorMessage())
            }
        }
        return rows
    }

    public func transaction<T>(_ block: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        let isOuter = (transactionDepth == 0)
        let savepoint = "sp_\(transactionDepth)"
        transactionDepth += 1
        defer { transactionDepth -= 1 }

        if isOuter {
            try execute("BEGIN IMMEDIATE TRANSACTION;")
        } else {
            try execute("SAVEPOINT \(savepoint);")
        }

        do {
            let result = try block()
            if isOuter {
                try execute("COMMIT;")
            } else {
                try execute("RELEASE SAVEPOINT \(savepoint);")
            }
            return result
        } catch {
            if isOuter {
                try? execute("ROLLBACK;")
            } else {
                try? execute("ROLLBACK TO SAVEPOINT \(savepoint);")
                try? execute("RELEASE SAVEPOINT \(savepoint);")
            }
            throw error
        }
    }

    private func bind(_ values: [SQLiteValue], to stmt: OpaquePointer) throws {
        for (index, value) in values.enumerated() {
            let pos = Int32(index + 1)
            let rc: Int32
            switch value {
            case .null:
                rc = sqlite3_bind_null(stmt, pos)
            case .integer(let v):
                rc = sqlite3_bind_int64(stmt, pos, v)
            case .real(let v):
                rc = sqlite3_bind_double(stmt, pos, v)
            case .text(let v):
                rc = sqlite3_bind_text(stmt, pos, v, -1, sqliteTransient)
            case .blob(let data):
                rc = data.withUnsafeBytes { rawBuf in
                    sqlite3_bind_blob(stmt, pos, rawBuf.baseAddress, Int32(data.count), sqliteTransient)
                }
            }
            if rc != SQLITE_OK {
                throw SQLiteError.prepareFailed(lastErrorMessage())
            }
        }
    }

    private func lastErrorMessage() -> String {
        guard let db else { return "Database closed" }
        return String(cString: sqlite3_errmsg(db))
    }
}

public extension SQLiteValue {
    static func optionalText(_ value: String?) -> SQLiteValue {
        value.map { .text($0) } ?? .null
    }

    static func optionalReal(_ value: Double?) -> SQLiteValue {
        value.map { .real($0) } ?? .null
    }

    static func optionalInt(_ value: Int?) -> SQLiteValue {
        value.map { .integer(Int64($0)) } ?? .null
    }

    static func date(_ value: Date) -> SQLiteValue {
        .real(value.timeIntervalSince1970)
    }

    static func bool(_ value: Bool) -> SQLiteValue {
        .integer(value ? 1 : 0)
    }
}
