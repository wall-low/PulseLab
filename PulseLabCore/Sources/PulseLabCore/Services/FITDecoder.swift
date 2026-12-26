import Foundation
import Compression

/// Результат декодирования оригинального файла .FIT из Garmin Connect.
public struct FITDecodedActivity: Sendable {
    public let gpsPoints: [GPSPoint]
    public let hrPoints: [HRPoint]
    public let lapEvents: [WorkoutEvent]
}

/// Лёгкий чистый Swift-декодер для ZIP-архивов и бинарных файлов Garmin .FIT (без внешних зависимостей).
public enum FITDecoder {

    private static let fitEpochOffset: TimeInterval = 631_065_600 // 1989-12-31 00:00:00 UTC

    /// Принимает сырые байты ответа Garmin (ZIP с .fit внутри или напрямую .fit) и извлекает GPS, пульс и круги.
    public static func decode(data: Data, workoutID: UUID, fallbackStartDate: Date) -> FITDecodedActivity {
        let fitData = extractFITFromZipIfNeeded(data) ?? data
        return parseFIT(fitData, workoutID: workoutID, fallbackStartDate: fallbackStartDate)
    }

    // MARK: - Minimal ZIP Extractor (Store = 0, Deflate = 8 via Apple Compression)

    public static func extractFITFromZipIfNeeded(_ data: Data) -> Data? {
        guard data.count >= 30 else { return nil }
        let bytes = [UInt8](data)
        // ZIP local file header signature: 0x04034b50 ("PK\x03\x04")
        guard bytes[0] == 0x50, bytes[1] == 0x4B, bytes[2] == 0x03, bytes[3] == 0x04 else {
            return nil
        }

        var offset = 0
        while offset + 30 <= bytes.count {
            guard bytes[offset] == 0x50, bytes[offset + 1] == 0x4B,
                  bytes[offset + 2] == 0x03, bytes[offset + 3] == 0x04 else { break }

            let flags = readUInt16LE(bytes, offset + 6)
            let method = readUInt16LE(bytes, offset + 8)
            var compSize = Int(readUInt32LE(bytes, offset + 18))
            let uncompSize = Int(readUInt32LE(bytes, offset + 22))
            let nameLen = Int(readUInt16LE(bytes, offset + 26))
            let extraLen = Int(readUInt16LE(bytes, offset + 28))

            let nameStart = offset + 30
            let dataStart = nameStart + nameLen + extraLen
            guard dataStart <= bytes.count else { break }

            let fileName = String(bytes: bytes[nameStart..<(nameStart + nameLen)], encoding: .utf8)?.lowercased() ?? ""

            // Если стоит бит data descriptor (0x08) и compSize == 0, ищем конец потока по следующей сигнатуре PK
            if (flags & 0x08) != 0 && compSize == 0 {
                if let nextPK = findNextPKSignature(bytes, from: dataStart) {
                    compSize = max(0, nextPK - dataStart)
                } else {
                    compSize = bytes.count - dataStart
                }
            }
            guard dataStart + compSize <= bytes.count else { break }

            if fileName.hasSuffix(".fit") || fileName.isEmpty {
                let slice = Data(bytes[dataStart..<(dataStart + compSize)])
                if method == 0 {
                    return slice
                } else if method == 8 {
                    let expectedOut = max(uncompSize, compSize * 6, 65_536)
                    if let inflated = inflateRawDeflate(slice, expectedSize: expectedOut) {
                        return inflated
                    }
                }
            }

            offset = dataStart + compSize
            if (flags & 0x08) != 0, offset + 12 <= bytes.count {
                if bytes[offset] == 0x50 && bytes[offset + 1] == 0x4B && bytes[offset + 2] == 0x07 && bytes[offset + 3] == 0x08 {
                    offset += 16
                } else {
                    offset += 12
                }
            }
        }
        return nil
    }

    private static func findNextPKSignature(_ bytes: [UInt8], from start: Int) -> Int? {
        guard start + 4 <= bytes.count else { return nil }
        for i in start...(bytes.count - 4) {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4B &&
                ((bytes[i + 2] == 0x07 && bytes[i + 3] == 0x08) ||
                 (bytes[i + 2] == 0x01 && bytes[i + 3] == 0x02) ||
                 (bytes[i + 2] == 0x03 && bytes[i + 3] == 0x04)) {
                return i
            }
        }
        return nil
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) -> Data? {
        var capacity = max(expectedSize, 65_536)
        for _ in 0..<4 {
            let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
            defer { dst.deallocate() }
            let decodedCount = compressed.withUnsafeBytes { rawPtr -> Int in
                guard let src = rawPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dst, capacity, src, compressed.count, nil, COMPRESSION_ZLIB)
            }
            if decodedCount > 0 && decodedCount < capacity {
                return Data(bytes: dst, count: decodedCount)
            }
            capacity *= 3
        }
        return nil
    }

    // MARK: - Garmin FIT Binary Parser

    private struct FieldDef {
        let num: UInt8
        let size: Int
        let baseType: UInt8
    }

    private struct MessageDef {
        let globalMesgNum: UInt16
        let bigEndian: Bool
        let fields: [FieldDef]
        let devFieldTotalBytes: Int
    }

    private static func parseFIT(_ data: Data, workoutID: UUID, fallbackStartDate: Date) -> FITDecodedActivity {
        let bytes = [UInt8](data)
        guard bytes.count >= 14 else {
            return FITDecodedActivity(gpsPoints: [], hrPoints: [], lapEvents: [])
        }
        let headerSize = Int(bytes[0])
        guard headerSize >= 12, headerSize <= bytes.count else {
            return FITDecodedActivity(gpsPoints: [], hrPoints: [], lapEvents: [])
        }
        // Проверяем сигнатуру ".FIT"
        guard bytes[8] == 0x2E, bytes[9] == 0x46, bytes[10] == 0x49, bytes[11] == 0x54 else {
            return FITDecodedActivity(gpsPoints: [], hrPoints: [], lapEvents: [])
        }

        let dataSize = Int(readUInt32LE(bytes, 4))
        let endOffset = min(bytes.count, headerSize + dataSize)
        var offset = headerSize

        var defs: [UInt8: MessageDef] = [:]
        var lastTimestamp: UInt32 = 0
        var sessionStartEpoch: TimeInterval?

        var rawGPS: [(ts: TimeInterval, lat: Double, lon: Double, alt: Double, spd: Double)] = []
        var rawHR: [(ts: TimeInterval, bpm: Double)] = []
        var rawLaps: [(startTs: TimeInterval, elapsedSec: Double)] = []

        while offset < endOffset {
            let recordHeader = bytes[offset]
            offset += 1

            let isCompressedTS = (recordHeader & 0x80) != 0
            if isCompressedTS {
                let localNum = (recordHeader >> 5) & 0x03
                let timeOffset = UInt32(recordHeader & 0x1F)
                if timeOffset >= (lastTimestamp & 0x1F) {
                    lastTimestamp = (lastTimestamp & ~0x1F) | timeOffset
                } else {
                    lastTimestamp = ((lastTimestamp & ~0x1F) + 0x20) | timeOffset
                }
                guard let def = defs[localNum] else { break }
                if !consumeDataMessage(
                    def: def, bytes: bytes, offset: &offset, endOffset: endOffset,
                    lastTimestamp: &lastTimestamp, sessionStartEpoch: &sessionStartEpoch,
                    rawGPS: &rawGPS, rawHR: &rawHR, rawLaps: &rawLaps
                ) { break }
            } else {
                let isDefinition = (recordHeader & 0x40) != 0
                let hasDevData = (recordHeader & 0x20) != 0
                let localNum = recordHeader & 0x0F

                if isDefinition {
                    guard offset + 5 <= endOffset else { break }
                    offset += 1 // reserved
                    let arch = bytes[offset]; offset += 1
                    let bigEndian = arch != 0
                    let globalMesg = bigEndian
                        ? (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
                        : UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
                    offset += 2
                    let numFields = Int(bytes[offset]); offset += 1
                    guard offset + numFields * 3 <= endOffset else { break }

                    var fields: [FieldDef] = []
                    fields.reserveCapacity(numFields)
                    for _ in 0..<numFields {
                        let fNum = bytes[offset]
                        let fSize = Int(bytes[offset + 1])
                        let fType = bytes[offset + 2]
                        offset += 3
                        fields.append(FieldDef(num: fNum, size: fSize, baseType: fType))
                    }

                    var devBytes = 0
                    if hasDevData {
                        guard offset < endOffset else { break }
                        let numDev = Int(bytes[offset]); offset += 1
                        guard offset + numDev * 3 <= endOffset else { break }
                        for _ in 0..<numDev {
                            devBytes += Int(bytes[offset + 1])
                            offset += 3
                        }
                    }

                    defs[localNum] = MessageDef(
                        globalMesgNum: globalMesg,
                        bigEndian: bigEndian,
                        fields: fields,
                        devFieldTotalBytes: devBytes
                    )
                } else {
                    guard let def = defs[localNum] else { break }
                    if !consumeDataMessage(
                        def: def, bytes: bytes, offset: &offset, endOffset: endOffset,
                        lastTimestamp: &lastTimestamp, sessionStartEpoch: &sessionStartEpoch,
                        rawGPS: &rawGPS, rawHR: &rawHR, rawLaps: &rawLaps
                    ) { break }
                }
            }
        }

        let baseEpoch = sessionStartEpoch
            ?? rawGPS.first?.ts
            ?? rawHR.first?.ts
            ?? fallbackStartDate.timeIntervalSince1970

        let gpsPoints: [GPSPoint] = rawGPS.map {
            GPSPoint(
                offsetSec: max(0, $0.ts - baseEpoch),
                latitude: $0.lat,
                longitude: $0.lon,
                altitudeMeters: $0.alt,
                speedMps: max(0, $0.spd),
                horizontalAccuracy: 5.0,
                verticalAccuracy: 5.0
            )
        }

        let hrPoints: [HRPoint] = rawHR.map {
            HRPoint(offsetSec: max(0, $0.ts - baseEpoch), bpm: $0.bpm)
        }

        let lapEvents: [WorkoutEvent] = rawLaps.compactMap { lap in
            guard lap.elapsedSec >= 5 else { return nil }
            let startOff = max(0, lap.startTs - baseEpoch)
            return WorkoutEvent(
                workoutID: workoutID,
                eventType: .lap,
                startOffsetSec: startOff,
                endOffsetSec: startOff + lap.elapsedSec
            )
        }

        return FITDecodedActivity(gpsPoints: gpsPoints, hrPoints: hrPoints, lapEvents: lapEvents)
    }

    private static func consumeDataMessage(
        def: MessageDef,
        bytes: [UInt8],
        offset: inout Int,
        endOffset: Int,
        lastTimestamp: inout UInt32,
        sessionStartEpoch: inout TimeInterval?,
        rawGPS: inout [(ts: TimeInterval, lat: Double, lon: Double, alt: Double, spd: Double)],
        rawHR: inout [(ts: TimeInterval, bpm: Double)],
        rawLaps: inout [(startTs: TimeInterval, elapsedSec: Double)]
    ) -> Bool {
        let totalBytes = def.fields.reduce(0) { $0 + $1.size } + def.devFieldTotalBytes
        guard offset + totalBytes <= endOffset else { return false }

        var msgTS: UInt32?
        var latSemi: Int32?
        var lonSemi: Int32?
        var altRaw: UInt16?
        var enhAltRaw: UInt32?
        var hrRaw: UInt8?
        var spdRaw: UInt16?
        var enhSpdRaw: UInt32?
        var lapStartRaw: UInt32?
        var lapElapsedRaw: UInt32?

        for f in def.fields {
            let fOff = offset
            offset += f.size

            switch def.globalMesgNum {
            case 20: // record
                switch f.num {
                case 253 where f.size == 4:
                    let v = readUInt32(bytes, fOff, bigEndian: def.bigEndian)
                    if v != 0xFFFFFFFF { msgTS = v; lastTimestamp = v }
                case 0 where f.size == 4:
                    let v = Int32(bitPattern: readUInt32(bytes, fOff, bigEndian: def.bigEndian))
                    if v != 0x7FFFFFFF { latSemi = v }
                case 1 where f.size == 4:
                    let v = Int32(bitPattern: readUInt32(bytes, fOff, bigEndian: def.bigEndian))
                    if v != 0x7FFFFFFF { lonSemi = v }
                case 2 where f.size == 2:
                    let v = readUInt16(bytes, fOff, bigEndian: def.bigEndian)
                    if v != 0xFFFF { altRaw = v }
                case 78 where f.size == 4:
                    let v = readUInt32(bytes, fOff, bigEndian: def.bigEndian)
                    if v != 0xFFFFFFFF { enhAltRaw = v }
                case 3 where f.size == 1:
                    let v = bytes[fOff]
                    if v != 0xFF && v > 30 && v < 240 { hrRaw = v }
                case 6 where f.size == 2:
                    let v = readUInt16(bytes, fOff, bigEndian: def.bigEndian)
                    if v != 0xFFFF { spdRaw = v }
                case 73 where f.size == 4:
                    let v = readUInt32(bytes, fOff, bigEndian: def.bigEndian)
                    if v != 0xFFFFFFFF { enhSpdRaw = v }
                default:
                    break
                }
            case 19: // lap
                switch f.num {
                case 2 where f.size == 4:
                    let v = readUInt32(bytes, fOff, bigEndian: def.bigEndian)
                    if v != 0xFFFFFFFF { lapStartRaw = v }
                case 7 where f.size == 4:
                    let v = readUInt32(bytes, fOff, bigEndian: def.bigEndian)
                    if v != 0xFFFFFFFF { lapElapsedRaw = v }
                default:
                    break
                }
            case 18: // session
                if f.num == 2 && f.size == 4 {
                    let v = readUInt32(bytes, fOff, bigEndian: def.bigEndian)
                    if v != 0xFFFFFFFF && sessionStartEpoch == nil {
                        sessionStartEpoch = TimeInterval(v) + fitEpochOffset
                    }
                }
            default:
                break
            }
        }
        offset += def.devFieldTotalBytes

        if def.globalMesgNum == 20 {
            let tsVal = msgTS ?? lastTimestamp
            guard tsVal > 0 else { return true }
            let unixTs = TimeInterval(tsVal) + fitEpochOffset
            if sessionStartEpoch == nil { sessionStartEpoch = unixTs }

            if let latS = latSemi, let lonS = lonSemi {
                let lat = Double(latS) * (180.0 / 2_147_483_648.0)
                let lon = Double(lonS) * (180.0 / 2_147_483_648.0)
                if abs(lat) <= 90 && abs(lon) <= 180 && (abs(lat) > 0.001 || abs(lon) > 0.001) {
                    let alt: Double = {
                        if let e = enhAltRaw { return Double(e) / 5.0 - 500.0 }
                        if let a = altRaw { return Double(a) / 5.0 - 500.0 }
                        return 0
                    }()
                    let spd: Double = {
                        if let e = enhSpdRaw { return Double(e) / 1000.0 }
                        if let s = spdRaw { return Double(s) / 1000.0 }
                        return 0
                    }()
                    rawGPS.append((unixTs, lat, lon, alt, spd))
                }
            }
            if let hr = hrRaw {
                rawHR.append((unixTs, Double(hr)))
            }
        } else if def.globalMesgNum == 19, let s = lapStartRaw, let el = lapElapsedRaw {
            rawLaps.append((TimeInterval(s) + fitEpochOffset, Double(el) / 1000.0))
        }

        return true
    }

    private static func readUInt16LE(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func readUInt32LE(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }

    private static func readUInt16(_ b: [UInt8], _ o: Int, bigEndian: Bool) -> UInt16 {
        bigEndian ? ((UInt16(b[o]) << 8) | UInt16(b[o + 1])) : readUInt16LE(b, o)
    }

    private static func readUInt32(_ b: [UInt8], _ o: Int, bigEndian: Bool) -> UInt32 {
        bigEndian
            ? ((UInt32(b[o]) << 24) | (UInt32(b[o + 1]) << 16) | (UInt32(b[o + 2]) << 8) | UInt32(b[o + 3]))
            : readUInt32LE(b, o)
    }
}
