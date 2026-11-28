import CoreGraphics
import Foundation

enum IPCConfig {
    static var socketPath: String {
        if let env = ProcessInfo.processInfo.environment["AGENTSCREEN_SOCKET"], !env.isEmpty {
            return env
        }
        return "/tmp/agentscreen.sock"
    }
}

struct RectDTO: Codable, Equatable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    init(rect: CGRect) {
        self.x = Double(rect.origin.x)
        self.y = Double(rect.origin.y)
        self.width = Double(rect.size.width)
        self.height = Double(rect.size.height)
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

struct DisplayInfoDTO: Codable {
    let running: Bool
    let displayID: UInt32?
    let bounds: RectDTO?
    let dockOrientation: String
}

struct WindowInfoDTO: Codable {
    let windowID: UInt32
    let pid: Int32
    let appName: String
    let title: String
    let frame: RectDTO
    let isOnVirtualScreen: Bool
}

struct ChromeProfileDTO: Codable {
    let directory: String
    let name: String
    let email: String?
}

struct AnyCodable: Codable {
    let value: Any

    init(_ value: Any) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            value = NSNull()
        } else if let bool = try? container.decode(Bool.self) {
            value = bool
        } else if let int = try? container.decode(Int.self) {
            value = int
        } else if let double = try? container.decode(Double.self) {
            value = double
        } else if let string = try? container.decode(String.self) {
            value = string
        } else if let array = try? container.decode([AnyCodable].self) {
            value = array.map(\.value)
        } else if let dict = try? container.decode([String: AnyCodable].self) {
            value = dict.mapValues(\.value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case is NSNull:
            try container.encodeNil()
        case let bool as Bool:
            try container.encode(bool)
        case let int as Int:
            try container.encode(int)
        case let int32 as Int32:
            try container.encode(int32)
        case let uint32 as UInt32:
            try container.encode(uint32)
        case let double as Double:
            try container.encode(double)
        case let cgFloat as CGFloat:
            try container.encode(Double(cgFloat))
        case let string as String:
            try container.encode(string)
        case let array as [Any]:
            try container.encode(array.map(AnyCodable.init))
        case let dict as [String: Any]:
            try container.encode(dict.mapValues(AnyCodable.init))
        default:
            let encodable = String(describing: value)
            try container.encode(encodable)
        }
    }
}

struct IPCRequest: Codable {
    let id: String
    let method: String
    let params: [String: AnyCodable]?
}

struct IPCErrorPayload: Codable {
    let code: Int
    let message: String
}

struct IPCResponse: Codable {
    let id: String
    let result: AnyCodable?
    let error: IPCErrorPayload?
}

extension Dictionary where Key == String, Value == AnyCodable {
    func string(_ key: String) -> String? {
        self[key]?.value as? String
    }

    func int(_ key: String) -> Int? {
        if let v = self[key]?.value as? Int { return v }
        if let v = self[key]?.value as? Double { return Int(v) }
        return nil
    }

    func double(_ key: String) -> Double? {
        if let v = self[key]?.value as? Double { return v }
        if let v = self[key]?.value as? Int { return Double(v) }
        return nil
    }

    func bool(_ key: String) -> Bool? {
        self[key]?.value as? Bool
    }

    func stringArray(_ key: String) -> [String]? {
        guard let arr = self[key]?.value as? [Any] else { return nil }
        return arr.compactMap { $0 as? String }
    }
}
