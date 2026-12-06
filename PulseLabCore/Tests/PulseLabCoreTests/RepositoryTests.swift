import Foundation
import Testing
@testable import PulseLabCore

@Suite("SQLite Repository & Sync Reliability Tests")
struct RepositoryTests {
    @Test("Upsert preserves user annotations even on newer HealthKit re-import")
    func upsertAndDeduplicate() throws {
        let repo = try PulseLabRepository(database: try .inMemory())
        let id = UUID()
        let start = Date(timeIntervalSince1970: 1_736_000_000)

        var first = Workout(
            id: id,
            sportType: .skiClassic,
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            durationSec: 3600,
            distanceMeters: 15_200,
            avgHeartRate: 154,
            snowCondition: .fast,
            notes: "Отличный скользкий снег",
            updatedAt: start,
            userUpdatedAt: start.addingTimeInterval(10)
        )
        try repo.upsertWorkout(first)

        // Повторный импорт из HealthKit с более свежим updatedAt, но без userUpdatedAt
        first.sportType = .skiSkate
        first.snowCondition = nil
        first.notes = nil
        first.distanceMeters = 15_350
        first.updatedAt = start.addingTimeInterval(120)
        first.userUpdatedAt = nil
        try repo.upsertWorkout(first)

        let all = try repo.fetchWorkouts()
        #expect(all.count == 1)
        #expect(all.first?.distanceMeters == 15_350)
        #expect(all.first?.sportType == .skiClassic)
        #expect(all.first?.snowCondition == .fast)
        #expect(all.first?.notes == "Отличный скользкий снег")
    }

    @Test("Watch annotation arriving BEFORE HealthKit import is preserved across re-imports")
    func watchAnnotationBeforeWorkoutImport() throws {
        let repo = try PulseLabRepository(database: try .inMemory())
        let id = UUID()
        let start = Date(timeIntervalSince1970: 1_736_100_000)

        // 1. Watch присылает метаданные ДО импорта из HealthKit (раньше здесь был FK crash!)
        let motion = SkiMotionSummary(avgCadencePerMin: 56, peakCadencePerMin: 68, rhythmStabilityCVPercent: 6.5, cadenceFadePercent: 4.0, sampleRateHz: 200, analyzedMinutes: 45)
        let motionJSON = String(data: try JSONEncoder().encode(motion), encoding: .utf8)!
        try repo.upsertWatchAnnotation(WatchWorkoutAnnotation(
            workoutID: id,
            sportType: .skiClassic,
            snowCondition: .fresh,
            motionSummaryJSON: motionJSON,
            updatedAt: start
        ))

        // 2. Позже HealthKit импортирует тренировку и GPS/HR с motionSummaryJSON: nil
        let workout = Workout(id: id, sportType: .skiSkate, startDate: start, endDate: start.addingTimeInterval(3600), durationSec: 3600, distanceMeters: 12_000, avgHeartRate: 150, updatedAt: start)
        try repo.upsertWorkout(workout)
        try repo.saveTrack(WorkoutTrack(workoutID: id, hrPoints: [HRPoint(offsetSec: 0, bpm: 145), HRPoint(offsetSec: 60, bpm: 155)], motionSummaryJSON: nil))
        try AnalysisOrchestrator.analyzeWorkout(id: id, repository: repo)

        // 3. Повторный импорт GPS/HR из HealthKit (motionSummaryJSON: nil) не должен стирать motion!
        try repo.saveTrack(WorkoutTrack(workoutID: id, hrPoints: [HRPoint(offsetSec: 0, bpm: 145), HRPoint(offsetSec: 60, bpm: 155)], motionSummaryJSON: nil))

        let savedWorkout = try #require(try repo.fetchWorkout(id: id))
        let savedTrack = try #require(try repo.fetchTrack(workoutID: id))
        #expect(savedWorkout.sportType == .skiClassic)
        #expect(savedWorkout.snowCondition == .fresh)
        #expect(savedTrack.motionSummaryJSON == motionJSON)
    }

    @Test("Track-only update is included in delta sync and Mac automatically computes SkiMetrics")
    func trackDeltaAndAutoRecomputeOnSync() throws {
        let iphoneRepo = try PulseLabRepository(database: try .inMemory())
        let macRepo = try PulseLabRepository(database: try .inMemory())

        let workoutID = UUID()
        let t0 = Date(timeIntervalSince1970: 1_736_200_000)
        let ski = Workout(
            id: workoutID,
            sportType: .skiSkate,
            startDate: t0,
            endDate: t0.addingTimeInterval(1800),
            durationSec: 1800,
            distanceMeters: 8000,
            avgHeartRate: 152,
            updatedAt: t0
        )
        try iphoneRepo.upsertWorkout(ski)

        // Трек добавлен ПОЗЖЕ времени тренировки (updated_at трека > t0 + 10)
        let gps: [GPSPoint] = (0..<600).map { s in
            GPSPoint(offsetSec: Double(s * 2), latitude: 55.75 + Double(s) * 0.00009, longitude: 37.61, altitudeMeters: 150 + sin(Double(s) / 40.0) * 12, speedMps: 5.0)
        }
        let hr: [HRPoint] = (0..<200).map { s in HRPoint(offsetSec: Double(s * 6), bpm: 152) }
        try iphoneRepo.saveTrack(WorkoutTrack(workoutID: workoutID, gpsPoints: gps, hrPoints: hr, updatedAt: t0.addingTimeInterval(60)))

        // Экспорт дельты после t0+10 должен подхватить обновлённый трек и саму тренировку
        let syncManagerMac = PeerSyncManager(repository: macRepo, deviceName: "Mac")
        let delta = try iphoneRepo.exportDelta(since: t0.addingTimeInterval(10), deviceName: "iPhone")
        #expect(delta.tracks.count == 1)
        #expect(delta.workouts.count == 1)

        let compressed = try TrackCompression.compress(delta)
        let affectedCount = try syncManagerMac.importBackupData(compressed)
        #expect(affectedCount == 1)

        // Mac обязан автоматически рассчитать SkiMetrics и сегменты после импорта дельты!
        let macSkiMetrics = try macRepo.fetchSkiMetrics(workoutID: workoutID)
        #expect(macSkiMetrics != nil)
        #expect((macSkiMetrics?.sei ?? 0) > 0)
    }
}
