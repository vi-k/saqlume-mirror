import Foundation

@testable import SaqlumeCore

/// `protocol/fixtures/tracker-type-fields.json` (task 425) as the cases
/// of the list, the archive and the summary read it: the type's file, the
/// summary of its fields, a task's values and an archive row.
enum TrackerTypeFieldsFixture {
    private static let object: [String: JSONValue] = {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appendingPathComponent("protocol/fixtures/tracker-type-fields.json")
        guard let data = try? Data(contentsOf: url),
            let object = try? JSONDecoder().decode([String: JSONValue].self, from: data)
        else { preconditionFailure("\(url.path) does not read") }
        return object
    }()

    static var typeFile: String {
        guard case .string(let text)? = object["type_file"] else { preconditionFailure("no type_file") }
        return text
    }

    static var summaryFields: JSONValue {
        guard let fields = object["summary_fields"] else { preconditionFailure("no summary_fields") }
        return fields
    }

    static var itemFields: [String: String] {
        guard case .object(let fields)? = object["item_fields"] else { preconditionFailure("no item_fields") }
        return fields.compactMapValues { value in
            guard case .string(let text) = value else { return nil }
            return text
        }
    }

    static var archiveRow: String {
        guard case .string(let text)? = object["archive_row"] else { preconditionFailure("no archive_row") }
        return text
    }
}
