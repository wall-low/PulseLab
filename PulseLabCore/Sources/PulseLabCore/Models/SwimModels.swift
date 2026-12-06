import Foundation

public enum SwimStrokeStyle: String, Codable, CaseIterable, Sendable {
    case freestyle = "freestyle"
    case breaststroke = "breaststroke"
    case backstroke = "backstroke"
    case butterfly = "butterfly"
    case mixed = "mixed"
    case kickboard = "kickboard"
    case unknown = "unknown"

    public var displayName: String {
        switch self {
        case .freestyle: return "Кроль"
        case .breaststroke: return "Брасс"
        case .backstroke: return "На спине"
        case .butterfly: return "Баттерфляй"
        case .mixed: return "Комплекс"
        case .kickboard: return "Ноги / доска"
        case .unknown: return "Не определён"
        }
    }
}

public struct SwimLap: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let workoutID: UUID
    public var lapIndex: Int
    public var startOffsetSec: Double
    public var distanceMeters: Double
    public var durationSec: Double
    public var restAfterSec: Double
    public var strokeCount: Int?
    public var strokeStyle: SwimStrokeStyle
    public var swolf: Double?
    public var avgHeartRate: Double?

    public init(
        id: UUID = UUID(),
        workoutID: UUID,
        lapIndex: Int,
        startOffsetSec: Double,
        distanceMeters: Double,
        durationSec: Double,
        restAfterSec: Double = 0,
        strokeCount: Int? = nil,
        strokeStyle: SwimStrokeStyle = .unknown,
        swolf: Double? = nil,
        avgHeartRate: Double? = nil
    ) {
        self.id = id
        self.workoutID = workoutID
        self.lapIndex = lapIndex
        self.startOffsetSec = startOffsetSec
        self.distanceMeters = distanceMeters
        self.durationSec = durationSec
        self.restAfterSec = restAfterSec
        self.strokeCount = strokeCount
        self.strokeStyle = strokeStyle
        self.swolf = swolf
        self.avgHeartRate = avgHeartRate
    }

    /// Темп на 100 метров в секундах.
    public var pacePer100mSec: Double? {
        guard distanceMeters > 0, durationSec > 0 else { return nil }
        return (durationSec / distanceMeters) * 100.0
    }
}

public struct SwimMetrics: Codable, Equatable, Sendable {
    public let workoutID: UUID
    public var poolLengthMeters: Double?
    public var lapCount: Int
    public var activeSwimSec: Double
    public var totalRestSec: Double
    public var avgPacePer100mSec: Double?
    public var bestPacePer100mSec: Double?
    public var avgSwolf: Double?
    public var avgStrokeRatePerMin: Double?
    public var avgStrokeCountPerLap: Double?
    public var paceStabilityCVPercent: Double?
    public var fatigueSwolfDriftPercent: Double?
    public var estimatedCSSPacePer100mSec: Double?
    public var dominantStrokeStyle: SwimStrokeStyle
    public var calcVersion: String

    public init(
        workoutID: UUID,
        poolLengthMeters: Double? = nil,
        lapCount: Int = 0,
        activeSwimSec: Double = 0,
        totalRestSec: Double = 0,
        avgPacePer100mSec: Double? = nil,
        bestPacePer100mSec: Double? = nil,
        avgSwolf: Double? = nil,
        avgStrokeRatePerMin: Double? = nil,
        avgStrokeCountPerLap: Double? = nil,
        paceStabilityCVPercent: Double? = nil,
        fatigueSwolfDriftPercent: Double? = nil,
        estimatedCSSPacePer100mSec: Double? = nil,
        dominantStrokeStyle: SwimStrokeStyle = .unknown,
        calcVersion: String = AlgorithmVersion.swim
    ) {
        self.workoutID = workoutID
        self.poolLengthMeters = poolLengthMeters
        self.lapCount = lapCount
        self.activeSwimSec = activeSwimSec
        self.totalRestSec = totalRestSec
        self.avgPacePer100mSec = avgPacePer100mSec
        self.bestPacePer100mSec = bestPacePer100mSec
        self.avgSwolf = avgSwolf
        self.avgStrokeRatePerMin = avgStrokeRatePerMin
        self.avgStrokeCountPerLap = avgStrokeCountPerLap
        self.paceStabilityCVPercent = paceStabilityCVPercent
        self.fatigueSwolfDriftPercent = fatigueSwolfDriftPercent
        self.estimatedCSSPacePer100mSec = estimatedCSSPacePer100mSec
        self.dominantStrokeStyle = dominantStrokeStyle
        self.calcVersion = calcVersion
    }
}
