import Foundation
import SQLite3

public struct DatabaseError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

/// A thin wrapper over SQLite. Use one instance from one thread at a time.
public final class Database {
    private var handle: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(path: String, readOnly: Bool = false) throws {
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            let message = error
            sqlite3_close(handle)
            handle = nil
            throw DatabaseError(message: message)
        }
        sqlite3_busy_timeout(handle, 3000)
    }

    deinit { sqlite3_close(handle) }

    private var error: String { handle.map { String(cString: sqlite3_errmsg($0)) } ?? String(localized: "Can’t open the database.") }

    public struct Row {
        fileprivate let statement: OpaquePointer?
        public func string(_ i: Int32) -> String { sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" }
        public func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(statement, i)) }
        public func double(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
        public func data(_ i: Int32) -> Data { sqlite3_column_blob(statement, i).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, i))) } ?? Data() }
        public func isNull(_ i: Int32) -> Bool { sqlite3_column_type(statement, i) == SQLITE_NULL }
        public func date(_ i: Int32) -> Date? { isNull(i) ? nil : Date(timeIntervalSince1970: double(i)) }
    }

    /// Runs one statement, calling `each` for every row. Arguments may be String, Int, Double, Bool, Date or nil.
    public func run(_ sql: String, _ arguments: [Any?] = [], each: (Row) throws -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw DatabaseError(message: error) }
        defer { sqlite3_finalize(statement) }
        try bind(arguments, to: statement)
        try step(statement, each: each)
    }

    /// Runs one statement many times, once per set of arguments.
    public func runMany(_ sql: String, _ rows: some Sequence<[Any?]>) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw DatabaseError(message: error) }
        defer { sqlite3_finalize(statement) }
        for row in rows {
            sqlite3_reset(statement)
            try bind(row, to: statement)
            try step(statement) { _ in }
        }
    }

    public func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do { try body(); try run("COMMIT") } catch { try? run("ROLLBACK"); throw error }
    }

    public func inTransaction<T>(_ body: () throws -> T) throws -> T {
        var out: T?
        try transaction { out = try body() }
        return out!
    }

    /// Rows changed since the database was opened.
    public var changes: Int { Int(sqlite3_total_changes64(handle)) }

    private func bind(_ arguments: [Any?], to statement: OpaquePointer?) throws {
        for (n, value) in arguments.enumerated() {
            let i = Int32(n + 1)
            switch value {
            case nil: sqlite3_bind_null(statement, i)
            case let v as String: sqlite3_bind_text(statement, i, v, -1, Self.transient)
            case let v as Bool: sqlite3_bind_int(statement, i, v ? 1 : 0)
            case let v as Int: sqlite3_bind_int64(statement, i, Int64(v))
            case let v as Double: sqlite3_bind_double(statement, i, v)
            case let v as Data: _ = v.withUnsafeBytes { sqlite3_bind_blob(statement, i, $0.baseAddress, Int32(v.count), Self.transient) }
            case let v as Date: sqlite3_bind_double(statement, i, v.timeIntervalSince1970)
            default: throw DatabaseError(message: "Unsupported value: \(String(describing: value))")
            }
        }
    }

    private func step(_ statement: OpaquePointer?, each: (Row) throws -> Void) throws {
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try each(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw DatabaseError(message: error)
            }
        }
    }
}
