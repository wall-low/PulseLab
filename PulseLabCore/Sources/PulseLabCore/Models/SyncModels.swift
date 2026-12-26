import Foundation

/// Пакет двусторонней дельта-синхронизации между iPhone и Mac (протокол v2).
public struct SyncDeltaPayload: Codable, Sendable {
    public static let currentProtocolVersion = 2

    public let protocolVersion: Int
    public let generatedAt: Date
    public let deviceID: String
    public let deviceName: String
    public let workouts: [Workout]
    public let tracks: [WorkoutTrack]
    public let events: [WorkoutEvent]
    public let watchAnnotations: [WatchWorkoutAnnotation]
    public let weather: [WorkoutWeather]
    public let swimLaps: [SwimLap]
    public let dailyBiometrics: [DailyBiometrics]
    public let ecgRecordings: [ECGRecording]
    public let athleteProfile: AthleteProfile?

    public init(
        protocolVersion: Int = SyncDeltaPayload.currentProtocolVersion,
        generatedAt: Date = Date(),
        deviceID: String = "",
        deviceName: String,
        workouts: [Workout] = [],
        tracks: [WorkoutTrack] = [],
        events: [WorkoutEvent] = [],
        watchAnnotations: [WatchWorkoutAnnotation] = [],
        weather: [WorkoutWeather] = [],
        swimLaps: [SwimLap] = [],
        dailyBiometrics: [DailyBiometrics] = [],
        ecgRecordings: [ECGRecording] = [],
        athleteProfile: AthleteProfile? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.generatedAt = generatedAt
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.workouts = workouts
        self.tracks = tracks
        self.events = events
        self.watchAnnotations = watchAnnotations
        self.weather = weather
        self.swimLaps = swimLaps
        self.dailyBiometrics = dailyBiometrics
        self.ecgRecordings = ecgRecordings
        self.athleteProfile = athleteProfile
    }

    /// Обратная совместимость со старыми версиями протокола.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.protocolVersion = try c.decodeIfPresent(Int.self, forKey: .protocolVersion) ?? 1
        self.generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt) ?? Date()
        self.deviceID = try c.decodeIfPresent(String.self, forKey: .deviceID) ?? ""
        self.deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? "Unknown"
        self.workouts = try c.decodeIfPresent([Workout].self, forKey: .workouts) ?? []
        self.tracks = try c.decodeIfPresent([WorkoutTrack].self, forKey: .tracks) ?? []
        self.events = try c.decodeIfPresent([WorkoutEvent].self, forKey: .events) ?? []
        self.watchAnnotations = try c.decodeIfPresent([WatchWorkoutAnnotation].self, forKey: .watchAnnotations) ?? []
        self.weather = try c.decodeIfPresent([WorkoutWeather].self, forKey: .weather) ?? []
        self.swimLaps = try c.decodeIfPresent([SwimLap].self, forKey: .swimLaps) ?? []
        self.dailyBiometrics = try c.decodeIfPresent([DailyBiometrics].self, forKey: .dailyBiometrics) ?? []
        self.ecgRecordings = try c.decodeIfPresent([ECGRecording].self, forKey: .ecgRecordings) ?? []
        self.athleteProfile = try c.decodeIfPresent(AthleteProfile.self, forKey: .athleteProfile)
    }
}
