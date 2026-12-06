import Foundation
import Testing
@testable import PulseLabCore

@Suite("Track Compression Tests")
struct TrackCompressionTests {
    @Test("Compress and decompress 3600 GPS points with LZFSE")
    func roundTripGPSCompression() throws {
        let points: [GPSPoint] = (0..<3600).map { i in
            GPSPoint(
                offsetSec: Double(i),
                latitude: 55.75 + Double(i) * 0.00001,
                longitude: 37.61 + Double(i) * 0.00002,
                altitudeMeters: 150.0 + sin(Double(i) / 60.0) * 15.0,
                speedMps: 4.5 + cos(Double(i) / 30.0) * 1.2
            )
        }

        let rawJSON = try JSONEncoder().encode(points)
        let compressed = try TrackCompression.compress(points)
        let restored = try TrackCompression.decompress([GPSPoint].self, from: compressed)

        #expect(restored == points)
        #expect(compressed.count < rawJSON.count / 2)
    }
}
