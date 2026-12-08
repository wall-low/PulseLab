import Foundation

public enum TerrainType: String, Codable, CaseIterable, Sendable {
    case climb = "climb"
    case flat = "flat"
    case descent = "descent"

    public var displayName: String {
        switch self {
        case .climb: return "Подъём"
        case .flat: return "Равнина"
        case .descent: return "Спуск"
        }
    }
}

public struct WorkoutSegment: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let workoutID: UUID
    public var seqIndex: Int
    public var terrainType: TerrainType
    public var startOffsetSec: Double
    public var endOffsetSec: Double
    public var distanceMeters: Double
    public var durationSec: Double
    public var elevationGainMeters: Double
    public var elevationLossMeters: Double
    public var avgGradePercent: Double
    public var avgSpeedMps: Double
    public var avgHeartRate: Double?
    public var sei: Double?

    public init(
        id: UUID = UUID(),
        workoutID: UUID,
        seqIndex: Int,
        terrainType: TerrainType,
        startOffsetSec: Double,
        endOffsetSec: Double,
        distanceMeters: Double,
        durationSec: Double,
        elevationGainMeters: Double,
        elevationLossMeters: Double,
        avgGradePercent: Double,
        avgSpeedMps: Double,
        avgHeartRate: Double? = nil,
        sei: Double? = nil
    ) {
        self.id = id
        self.workoutID = workoutID
        self.seqIndex = seqIndex
        self.terrainType = terrainType
        self.startOffsetSec = startOffsetSec
        self.endOffsetSec = endOffsetSec
        self.distanceMeters = distanceMeters
        self.durationSec = durationSec
        self.elevationGainMeters = elevationGainMeters
        self.elevationLossMeters = elevationLossMeters
        self.avgGradePercent = avgGradePercent
        self.avgSpeedMps = avgSpeedMps
        self.avgHeartRate = avgHeartRate
        self.sei = sei
    }
}

public struct SkiSplit: Codable, Equatable, Sendable {
    public var kilometerIndex: Int
    public var distanceMeters: Double
    public var durationSec: Double
    public var movingDurationSec: Double
    public var avgSpeedMps: Double
    public var avgHeartRate: Double?
    public var elevationGainMeters: Double
    public var sei: Double?

    public init(
        kilometerIndex: Int,
        distanceMeters: Double,
        durationSec: Double,
        movingDurationSec: Double? = nil,
        avgSpeedMps: Double,
        avgHeartRate: Double? = nil,
        elevationGainMeters: Double = 0,
        sei: Double? = nil
    ) {
        self.kilometerIndex = kilometerIndex
        self.distanceMeters = distanceMeters
        self.durationSec = durationSec
        self.movingDurationSec = movingDurationSec ?? durationSec
        self.avgSpeedMps = avgSpeedMps
        self.avgHeartRate = avgHeartRate
        self.elevationGainMeters = elevationGainMeters
        self.sei = sei
    }
}

public struct SkiEngineConfig: Codable, Equatable, Sendable {
    /// Коэффициент поправки на уклон вверх (калибруется под технику и трассу; старт ~0.07 на 1% уклона).
    public var kUp: Double
    public var kDown: Double
    public var movingSpeedThresholdMps: Double
    public var maxGPSGapSec: Double
    public var climbGradeThreshold: Double
    public var descentGradeThreshold: Double
    public var minSegmentDistanceMeters: Double
    public var elevationHysteresisMeters: Double

    public static let `default` = SkiEngineConfig()

    public init(
        kUp: Double = 0.07,
        kDown: Double = 0.02,
        movingSpeedThresholdMps: Double = 0.8,
        maxGPSGapSec: Double = 12.0,
        climbGradeThreshold: Double = 2.5,
        descentGradeThreshold: Double = -2.5,
        minSegmentDistanceMeters: Double = 45.0,
        elevationHysteresisMeters: Double = 2.5
    ) {
        self.kUp = kUp
        self.kDown = kDown
        self.movingSpeedThresholdMps = movingSpeedThresholdMps
        self.maxGPSGapSec = maxGPSGapSec
        self.climbGradeThreshold = climbGradeThreshold
        self.descentGradeThreshold = descentGradeThreshold
        self.minSegmentDistanceMeters = minSegmentDistanceMeters
        self.elevationHysteresisMeters = elevationHysteresisMeters
    }
}

public struct SkiMetrics: Codable, Equatable, Sendable {
    public let workoutID: UUID
    public var avgSpeedMps: Double
    public var maxSpeedMps: Double
    public var gradeAdjustedSpeedMps: Double
    public var sei: Double?
    public var climbAvgSpeedMps: Double?
    public var flatAvgSpeedMps: Double?
    public var descentAvgSpeedMps: Double?
    public var cardiovascularDriftPercent: Double?
    public var speedStabilityCVPercent: Double?
    public var lateFadePercent: Double?
    public var splits: [SkiSplit]
    public var isEstimatedWithoutGPS: Bool
    public var calcVersion: String

    public init(
        workoutID: UUID,
        avgSpeedMps: Double,
        maxSpeedMps: Double,
        gradeAdjustedSpeedMps: Double,
        sei: Double? = nil,
        climbAvgSpeedMps: Double? = nil,
        flatAvgSpeedMps: Double? = nil,
        descentAvgSpeedMps: Double? = nil,
        cardiovascularDriftPercent: Double? = nil,
        speedStabilityCVPercent: Double? = nil,
        lateFadePercent: Double? = nil,
        splits: [SkiSplit] = [],
        isEstimatedWithoutGPS: Bool = false,
        calcVersion: String = AlgorithmVersion.ski
    ) {
        self.workoutID = workoutID
        self.avgSpeedMps = avgSpeedMps
        self.maxSpeedMps = maxSpeedMps
        self.gradeAdjustedSpeedMps = gradeAdjustedSpeedMps
        self.sei = sei
        self.climbAvgSpeedMps = climbAvgSpeedMps
        self.flatAvgSpeedMps = flatAvgSpeedMps
        self.descentAvgSpeedMps = descentAvgSpeedMps
        self.cardiovascularDriftPercent = cardiovascularDriftPercent
        self.speedStabilityCVPercent = speedStabilityCVPercent
        self.lateFadePercent = lateFadePercent
        self.splits = splits
        self.isEstimatedWithoutGPS = isEstimatedWithoutGPS
        self.calcVersion = calcVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.workoutID = try c.decode(UUID.self, forKey: .workoutID)
        self.avgSpeedMps = try c.decode(Double.self, forKey: .avgSpeedMps)
        self.maxSpeedMps = try c.decode(Double.self, forKey: .maxSpeedMps)
        self.gradeAdjustedSpeedMps = try c.decode(Double.self, forKey: .gradeAdjustedSpeedMps)
        self.sei = try c.decodeIfPresent(Double.self, forKey: .sei)
        self.climbAvgSpeedMps = try c.decodeIfPresent(Double.self, forKey: .climbAvgSpeedMps)
        self.flatAvgSpeedMps = try c.decodeIfPresent(Double.self, forKey: .flatAvgSpeedMps)
        self.descentAvgSpeedMps = try c.decodeIfPresent(Double.self, forKey: .descentAvgSpeedMps)
        self.cardiovascularDriftPercent = try c.decodeIfPresent(Double.self, forKey: .cardiovascularDriftPercent)
        self.speedStabilityCVPercent = try c.decodeIfPresent(Double.self, forKey: .speedStabilityCVPercent)
        self.lateFadePercent = try c.decodeIfPresent(Double.self, forKey: .lateFadePercent)
        self.splits = try c.decodeIfPresent([SkiSplit].self, forKey: .splits) ?? []
        self.isEstimatedWithoutGPS = try c.decodeIfPresent(Bool.self, forKey: .isEstimatedWithoutGPS) ?? false
        self.calcVersion = try c.decodeIfPresent(String.self, forKey: .calcVersion) ?? AlgorithmVersion.ski
    }
}

/// Экспериментальная сводка техники конькового хода по акселерометру запястья (Apple Watch CoreMotion).
/// Не является прямым измерением силы отталкивания или качества проката.
public struct SkiMotionSummary: Codable, Equatable, Sendable {
    public var avgCadencePerMin: Double
    public var peakCadencePerMin: Double
    public var rhythmStabilityCVPercent: Double?
    public var cadenceFadePercent: Double?
    public var sampleRateHz: Int
    public var analyzedMinutes: Double

    public init(
        avgCadencePerMin: Double,
        peakCadencePerMin: Double,
        rhythmStabilityCVPercent: Double? = nil,
        cadenceFadePercent: Double? = nil,
        sampleRateHz: Int = 50,
        analyzedMinutes: Double = 0
    ) {
        self.avgCadencePerMin = avgCadencePerMin
        self.peakCadencePerMin = peakCadencePerMin
        self.rhythmStabilityCVPercent = rhythmStabilityCVPercent
        self.cadenceFadePercent = cadenceFadePercent
        self.sampleRateHz = sampleRateHz
        self.analyzedMinutes = analyzedMinutes
    }
}
