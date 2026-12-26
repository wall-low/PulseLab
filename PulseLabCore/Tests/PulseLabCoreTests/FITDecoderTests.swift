import Foundation
import Compression
import Testing
@testable import PulseLabCore

@Suite("Garmin FIT & ZIP Decoder Tests")
struct FITDecoderTests {

    @Test("Decodes Garmin FIT binary records (GPS, altitude, speed, HR) and lap events inside a Deflate ZIP")
    func testDecodeZippedFIT() throws {
        let fitBytes = buildSyntheticFIT()
        let zipped = wrapInDeflateZip(fileName: "12345_ACTIVITY.fit", payload: fitBytes)

        let wid = UUID()
        let decoded = FITDecoder.decode(data: zipped, workoutID: wid, fallbackStartDate: Date())

        #expect(decoded.gpsPoints.count == 2)
        #expect(decoded.hrPoints.count == 2)
        #expect(decoded.lapEvents.count == 1)

        // Координаты Саратова (~51.5336, 46.0343)
        #expect(abs(decoded.gpsPoints[0].latitude - 51.5336) < 0.001)
        #expect(abs(decoded.gpsPoints[0].longitude - 46.0343) < 0.001)
        #expect(abs(decoded.gpsPoints[0].altitudeMeters - 120.0) < 0.5)
        #expect(abs(decoded.gpsPoints[0].speedMps - 3.5) < 0.05)

        #expect(decoded.hrPoints[0].bpm == 155)
        #expect(decoded.hrPoints[1].bpm == 168)
        #expect(decoded.hrPoints[1].offsetSec == 10.0)

        #expect(decoded.lapEvents[0].eventType == .lap)
        #expect(abs(decoded.lapEvents[0].endOffsetSec - 300.0) < 0.1)
    }

    // MARK: - Synthetic FIT & ZIP Builders

    private func buildSyntheticFIT() -> Data {
        var body = Data()

        func appendU16LE(_ v: UInt16) {
            body.append(UInt8(v & 0xFF))
            body.append(UInt8((v >> 8) & 0xFF))
        }
        func appendU32LE(_ v: UInt32) {
            body.append(UInt8(v & 0xFF))
            body.append(UInt8((v >> 8) & 0xFF))
            body.append(UInt8((v >> 16) & 0xFF))
            body.append(UInt8((v >> 24) & 0xFF))
        }

        // 1. Definition message: local 0 = record (global 20)
        // fields: timestamp(253,4), lat(0,4), lon(1,4), enh_alt(78,4), hr(3,1), enh_spd(73,4)
        body.append(0x40) // definition, local 0
        body.append(0x00) // reserved
        body.append(0x00) // little-endian
        appendU16LE(20)   // global mesg: record
        body.append(6)    // 6 fields
        body.append(contentsOf: [253, 4, 0x86])
        body.append(contentsOf: [0, 4, 0x85])
        body.append(contentsOf: [1, 4, 0x85])
        body.append(contentsOf: [78, 4, 0x86])
        body.append(contentsOf: [3, 1, 0x02])
        body.append(contentsOf: [73, 4, 0x86])

        let baseTS: UInt32 = 1_100_000_000
        let latSemi = Int32(51.5336 * (2_147_483_648.0 / 180.0))
        let lonSemi = Int32(46.0343 * (2_147_483_648.0 / 180.0))
        let altRaw = UInt32((120.0 + 500.0) * 5.0)
        let spdRaw = UInt32(3.5 * 1000.0)

        // Data record 1 (t = 0)
        body.append(0x00)
        appendU32LE(baseTS)
        appendU32LE(UInt32(bitPattern: latSemi))
        appendU32LE(UInt32(bitPattern: lonSemi))
        appendU32LE(altRaw)
        body.append(155)
        appendU32LE(spdRaw)

        // Data record 2 (t = +10s)
        body.append(0x00)
        appendU32LE(baseTS + 10)
        appendU32LE(UInt32(bitPattern: latSemi + 500))
        appendU32LE(UInt32(bitPattern: lonSemi + 500))
        appendU32LE(altRaw + 5)
        body.append(168)
        appendU32LE(spdRaw + 200)

        // 2. Definition message: local 1 = lap (global 19)
        // fields: start_time(2,4), total_elapsed_time(7,4)
        body.append(0x41)
        body.append(0x00)
        body.append(0x00)
        appendU16LE(19)
        body.append(2)
        body.append(contentsOf: [2, 4, 0x86])
        body.append(contentsOf: [7, 4, 0x86])

        // Data lap 1: 300 sec (300_000 ms)
        body.append(0x01)
        appendU32LE(baseTS)
        appendU32LE(300_000)

        // FIT 14-byte header + body + 2-byte CRC
        var fit = Data()
        fit.append(14)   // header size
        fit.append(0x20) // protocol version
        fit.append(contentsOf: [0x60, 0x08]) // profile version
        let len = UInt32(body.count)
        fit.append(UInt8(len & 0xFF))
        fit.append(UInt8((len >> 8) & 0xFF))
        fit.append(UInt8((len >> 16) & 0xFF))
        fit.append(UInt8((len >> 24) & 0xFF))
        fit.append(contentsOf: [0x2E, 0x46, 0x49, 0x54]) // ".FIT"
        fit.append(contentsOf: [0x00, 0x00]) // header CRC
        fit.append(body)
        fit.append(contentsOf: [0x00, 0x00]) // file CRC
        return fit
    }

    private func wrapInDeflateZip(fileName: String, payload: Data) -> Data {
        let capacity = max(1024, payload.count * 2)
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { dst.deallocate() }
        let compLen = payload.withUnsafeBytes { raw -> Int in
            guard let src = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(dst, capacity, src, payload.count, nil, COMPRESSION_ZLIB)
        }
        let compressed = Data(bytes: dst, count: compLen)
        let nameData = Data(fileName.utf8)

        var zip = Data()
        func u16(_ v: UInt16) {
            zip.append(UInt8(v & 0xFF)); zip.append(UInt8((v >> 8) & 0xFF))
        }
        func u32(_ v: UInt32) {
            zip.append(UInt8(v & 0xFF)); zip.append(UInt8((v >> 8) & 0xFF))
            zip.append(UInt8((v >> 16) & 0xFF)); zip.append(UInt8((v >> 24) & 0xFF))
        }
        zip.append(contentsOf: [0x50, 0x4B, 0x03, 0x04]) // PK\x03\x04
        u16(20) // version
        u16(0)  // flags
        u16(8)  // deflate
        u16(0); u16(0) // time/date
        u32(0)  // crc
        u32(UInt32(compressed.count))
        u32(UInt32(payload.count))
        u16(UInt16(nameData.count))
        u16(0)  // extra len
        zip.append(nameData)
        zip.append(compressed)
        return zip
    }
}
