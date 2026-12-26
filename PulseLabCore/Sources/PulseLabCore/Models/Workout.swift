import Foundation

public struct Workout: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var sportType: SportType
    public var startDate: Date
    public var endDate: Date
    public var durationSec: Double
    public var movingDurationSec: Double?
    public var distanceMeters: Double?
    public var elevationGainMeters: Double?
    public var elevationLossMeters: Double?
    public var avgHeartRate: Double?
    public var maxHeartRate: Double?
    public var activeEnergyKcal: Double?
    public var trimp: Double?
    public var includeInTrainingLoad: Bool?
    public var rpe: Int?
    public var rpeIsEstimated: Bool?
    public var heartRateRecovery1Min: Double?
    public var avgRunningPowerWatts: Double?
    public var avgGroundContactTimeMs: Double?
    public var avgVerticalOscillationCm: Double?
    public var avgStrideLengthM: Double?
    public var snowCondition: SnowCondition?
    public var temperatureCelsius: Double?
    public var poolLengthMeters: Double?
    public var notes: String?
    public var sourceApp: String
    public var calcVersion: String?
    public var updatedAt: Date
    public var userUpdatedAt: Date?
    public var isDeleted: Bool

    public init(
        id: UUID = UUID(),
        sportType: SportType,
        startDate: Date,
        endDate: Date,
        durationSec: Double,
        movingDurationSec: Double? = nil,
        distanceMeters: Double? = nil,
        elevationGainMeters: Double? = nil,
        elevationLossMeters: Double? = nil,
        avgHeartRate: Double? = nil,
        maxHeartRate: Double? = nil,
        activeEnergyKcal: Double? = nil,
        trimp: Double? = nil,
        includeInTrainingLoad: Bool? = nil,
        rpe: Int? = nil,
        rpeIsEstimated: Bool? = nil,
        heartRateRecovery1Min: Double? = nil,
        avgRunningPowerWatts: Double? = nil,
        avgGroundContactTimeMs: Double? = nil,
        avgVerticalOscillationCm: Double? = nil,
        avgStrideLengthM: Double? = nil,
        snowCondition: SnowCondition? = nil,
        temperatureCelsius: Double? = nil,
        poolLengthMeters: Double? = nil,
        notes: String? = nil,
        sourceApp: String = "Apple Workout",
        calcVersion: String? = nil,
        updatedAt: Date = Date(),
        userUpdatedAt: Date? = nil,
        isDeleted: Bool = false
    ) {
        self.id = id
        self.sportType = sportType
        self.startDate = startDate
        self.endDate = endDate
        self.durationSec = durationSec
        self.movingDurationSec = movingDurationSec
        self.distanceMeters = distanceMeters
        self.elevationGainMeters = elevationGainMeters
        self.elevationLossMeters = elevationLossMeters
        self.avgHeartRate = avgHeartRate
        self.maxHeartRate = maxHeartRate
        self.activeEnergyKcal = activeEnergyKcal
        self.trimp = trimp
        self.includeInTrainingLoad = includeInTrainingLoad
        self.rpe = rpe
        self.rpeIsEstimated = rpeIsEstimated
        self.heartRateRecovery1Min = heartRateRecovery1Min
        self.avgRunningPowerWatts = avgRunningPowerWatts
        self.avgGroundContactTimeMs = avgGroundContactTimeMs
        self.avgVerticalOscillationCm = avgVerticalOscillationCm
        self.avgStrideLengthM = avgStrideLengthM
        self.snowCondition = snowCondition
        self.temperatureCelsius = temperatureCelsius
        self.poolLengthMeters = poolLengthMeters
        self.notes = notes
        self.sourceApp = sourceApp
        self.calcVersion = calcVersion
        self.updatedAt = updatedAt
        self.userUpdatedAt = userUpdatedAt
        self.isDeleted = isDeleted
    }

    public var effectiveIncludeInTrainingLoad: Bool {
        includeInTrainingLoad ?? sportType.countsTowardTrainingLoadByDefault
    }
}
