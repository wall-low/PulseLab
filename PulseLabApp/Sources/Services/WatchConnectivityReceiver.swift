#if os(iOS)
import Foundation
import WatchConnectivity
import PulseLabCore

/// Принимает с Apple Watch метаданные тренировки (тип лыж, условия снега, SkiMotionSummary).
/// Сначала сохраняет в буферную таблицу watch_workout_annotations (работает даже ДО импорта из HealthKit!).
public final class WatchConnectivityReceiver: NSObject, WCSessionDelegate, @unchecked Sendable {
    private let repository: PulseLabRepository
    public var onWorkoutMetadataReceived: (@Sendable () -> Void)?
    public var onError: (@Sendable (String) -> Void)?

    public init(repository: PulseLabRepository) {
        self.repository = repository
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error {
            onError?("WatchConnectivity: \(error.localizedDescription)")
        }
    }

    public func sessionDidBecomeInactive(_ session: WCSession) {}

    public func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }

    public func pushHRProfileToWatch(maxHR: Double, restingHR: Double) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        try? WCSession.default.updateApplicationContext([
            "hrMax": maxHR,
            "hrRest": restingHR
        ])
    }

    public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if (userInfo["type"] as? String) == "watch_workout_rpe",
           let rpe = userInfo["rpe"] as? Int, rpe >= 1, rpe <= 10 {
            if let latestSki = (try? repository.fetchWorkouts(limit: 10))?.first(where: { $0.sportType.isSki && !$0.isDeleted }) {
                var updated = latestSki
                updated.rpe = rpe
                updated.userUpdatedAt = Date()
                updated.updatedAt = Date()
                try? repository.upsertWorkout(updated)
                onWorkoutMetadataReceived?()
            }
            return
        }

        guard let workoutIDStr = userInfo["workout_id"] as? String,
              let workoutID = UUID(uuidString: workoutIDStr) else {
            return
        }

        let annotation = WatchWorkoutAnnotation(
            workoutID: workoutID,
            sportType: (userInfo["sport_type"] as? String).flatMap(SportType.init(rawValue:)),
            snowCondition: (userInfo["snow_condition"] as? String).flatMap(SnowCondition.init(rawValue:)),
            motionSummaryJSON: userInfo["motion_summary_json"] as? String,
            updatedAt: Date()
        )

        do {
            // 1. Всегда надёжно сохраняем в watch_workout_annotations (без FK-конфликта)
            try repository.upsertWatchAnnotation(annotation)

            // 2. Если тренировка уже импортирована из HealthKit, сразу применяем и пересчитываем
            if try repository.fetchWorkout(id: workoutID) != nil {
                try AnalysisOrchestrator.analyzeWorkout(id: workoutID, repository: repository)
            }
            onWorkoutMetadataReceived?()
        } catch {
            onError?("Ошибка сохранения данных Watch: \(error.localizedDescription)")
        }
    }
}
#endif
