import Foundation
import Compression

/// Компактная точка GPS-маршрута (timestamp хранится как смещение в секундах от начала тренировки).
public struct GPSPoint: Codable, Equatable, Sendable {
    public var offsetSec: Double
    public var latitude: Double
    public var longitude: Double
    public var altitudeMeters: Double
    public var speedMps: Double
    public var horizontalAccuracy: Double
    public var verticalAccuracy: Double

    public init(
        offsetSec: Double,
        latitude: Double,
        longitude: Double,
        altitudeMeters: Double,
        speedMps: Double,
        horizontalAccuracy: Double = 5.0,
        verticalAccuracy: Double = 5.0
    ) {
        self.offsetSec = offsetSec
        self.latitude = latitude
        self.longitude = longitude
        self.altitudeMeters = altitudeMeters
        self.speedMps = speedMps
        self.horizontalAccuracy = horizontalAccuracy
        self.verticalAccuracy = verticalAccuracy
    }
}

/// Точка пульса (timestamp как смещение в секундах от начала тренировки).
public struct HRPoint: Codable, Equatable, Sendable {
    public var offsetSec: Double
    public var bpm: Double

    public init(offsetSec: Double, bpm: Double) {
        self.offsetSec = offsetSec
        self.bpm = bpm
    }
}

public enum WorkoutEventType: String, Codable, Sendable {
    case pause = "pause"
    case lap = "lap"
    case segment = "segment"
}

/// Событие тренировки (пауза, круг/lap, сегмент) в смещении секунд от старта.
public struct WorkoutEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let workoutID: UUID
    public var eventType: WorkoutEventType
    public var startOffsetSec: Double
    public var endOffsetSec: Double

    public init(
        id: UUID = UUID(),
        workoutID: UUID,
        eventType: WorkoutEventType,
        startOffsetSec: Double,
        endOffsetSec: Double
    ) {
        self.id = id
        self.workoutID = workoutID
        self.eventType = eventType
        self.startOffsetSec = startOffsetSec
        self.endOffsetSec = max(startOffsetSec, endOffsetSec)
    }
}

/// Временная таблица/аннотация с Apple Watch, которая может прийти раньше импорта из HealthKit.
public struct WatchWorkoutAnnotation: Codable, Equatable, Sendable {
    public let workoutID: UUID
    public var sportType: SportType?
    public var snowCondition: SnowCondition?
    public var motionSummaryJSON: String?
    public var updatedAt: Date

    public init(
        workoutID: UUID,
        sportType: SportType? = nil,
        snowCondition: SnowCondition? = nil,
        motionSummaryJSON: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.workoutID = workoutID
        self.sportType = sportType
        self.snowCondition = snowCondition
        self.motionSummaryJSON = motionSummaryJSON
        self.updatedAt = updatedAt
    }
}

/// Полный набор временных рядов тренировки.
public struct WorkoutTrack: Codable, Equatable, Sendable {
    public let workoutID: UUID
    public var gpsPoints: [GPSPoint]
    public var hrPoints: [HRPoint]
    public var motionSummaryJSON: String?
    public var updatedAt: Date

    public init(
        workoutID: UUID,
        gpsPoints: [GPSPoint] = [],
        hrPoints: [HRPoint] = [],
        motionSummaryJSON: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.workoutID = workoutID
        self.gpsPoints = gpsPoints
        self.hrPoints = hrPoints
        self.motionSummaryJSON = motionSummaryJSON
        self.updatedAt = updatedAt
    }
}

/// Сжатие временных рядов с помощью системного LZFSE (NSData.compressed/decompressed).
public enum TrackCompression {
    public static func compress<T: Encodable>(_ value: T) throws -> Data {
        let raw = try JSONEncoder().encode(value)
        return try (raw as NSData).compressed(using: .lzfse) as Data
    }

    public static func decompress<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let raw = try (data as NSData).decompressed(using: .lzfse) as Data
        return try JSONDecoder().decode(type, from: raw)
    }
}
