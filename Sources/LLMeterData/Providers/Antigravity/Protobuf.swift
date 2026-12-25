import Foundation

/// A minimal protobuf wire-format reader: varint and length-delimited
/// fields only. That is all Antigravity's usage metadata needs, and it
/// avoids a generated-code dependency for an undocumented schema.
enum Protobuf {
    enum Value: Equatable, Sendable {
        case varint(UInt64)
        case bytes(Data)
    }

    /// Decodes one message into field number -> values in wire order.
    /// Returns nil on truncated or unsupported wire data instead of
    /// guessing; callers skip such records.
    static func decode(_ data: Data) -> [Int: [Value]]? {
        var fields: [Int: [Value]] = [:]
        var index = data.startIndex

        while index < data.endIndex {
            guard let (tag, afterTag) = readVarint(data, from: index) else {
                return nil
            }
            index = afterTag
            let fieldNumber = Int(tag >> 3)
            let wireType = tag & 0x7
            guard fieldNumber > 0 else { return nil }

            switch wireType {
            case 0: // varint
                guard let (value, next) = readVarint(data, from: index) else {
                    return nil
                }
                index = next
                fields[fieldNumber, default: []].append(.varint(value))
            case 2: // length-delimited
                guard let (length, afterLength) = readVarint(data, from: index) else {
                    return nil
                }
                index = afterLength
                guard length <= UInt64(data.distance(from: index, to: data.endIndex)) else {
                    return nil
                }
                let end = data.index(index, offsetBy: Int(length))
                fields[fieldNumber, default: []].append(.bytes(Data(data[index..<end])))
                index = end
            case 1: // 64-bit, skipped
                guard data.distance(from: index, to: data.endIndex) >= 8 else {
                    return nil
                }
                index = data.index(index, offsetBy: 8)
            case 5: // 32-bit, skipped
                guard data.distance(from: index, to: data.endIndex) >= 4 else {
                    return nil
                }
                index = data.index(index, offsetBy: 4)
            default:
                return nil
            }
        }
        return fields
    }

    static func readVarint(_ data: Data, from start: Data.Index) -> (UInt64, Data.Index)? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        var index = start
        while index < data.endIndex {
            let byte = data[index]
            index = data.index(after: index)
            if shift == 63 {
                // Tenth byte may only contribute the lowest bit.
                guard byte <= 1 else { return nil }
                result |= UInt64(byte) << shift
                return (result, index)
            }
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 {
                return (result, index)
            }
            shift += 7
            if shift >= 70 {
                return nil
            }
        }
        return nil
    }
}

extension Dictionary where Key == Int, Value == [Protobuf.Value] {
    /// First varint stored under `field`, if any.
    func varint(_ field: Int) -> UInt64? {
        guard let values = self[field] else { return nil }
        for value in values {
            if case .varint(let number) = value {
                return number
            }
        }
        return nil
    }

    /// First length-delimited value stored under `field`, if any.
    func bytes(_ field: Int) -> Data? {
        guard let values = self[field] else { return nil }
        for value in values {
            if case .bytes(let data) = value {
                return data
            }
        }
        return nil
    }
}
