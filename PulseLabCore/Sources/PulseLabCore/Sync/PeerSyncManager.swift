import Foundation
import Network

public struct DiscoveredPeer: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let endpointDescription: String

    public init(id: String, name: String, endpointDescription: String) {
        self.id = id
        self.name = name
        self.endpointDescription = endpointDescription
    }
}

public enum PeerSyncState: Equatable, Sendable {
    case idle
    case listening
    case syncing(String)
    case completed(Int)
    case failed(String)
}

/// Двусторонняя синхронизация iPhone ↔ Mac через Network.framework + Bonjour с includePeerToPeer = true.
/// Один раунд: Клиент -> Дельта A -> Сервер транзакционно применяет и пересчитывает -> Сервер отвечает Дельтой B (ACK) -> Клиент применяет и сдвигает курсор.
public final class PeerSyncManager: @unchecked Sendable {
    public static let serviceType = "_pulselab-sync._tcp"
    public static let maxPayloadBytes = 64 * 1024 * 1024 // 64 МБ лимит на кадр

    private let repository: PulseLabRepository
    private let deviceName: String
    private let queue = DispatchQueue(label: "com.pulselab.peersync", qos: .userInitiated)

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var endpointsByID: [String: NWEndpoint] = [:]
    private var peerNamesByID: [String: String] = [:]

    public var onPeersChanged: (@Sendable ([DiscoveredPeer]) -> Void)?
    public var onStateChanged: (@Sendable (PeerSyncState) -> Void)?
    public var onDataSynced: (@Sendable () -> Void)?

    public init(repository: PulseLabRepository, deviceName: String) {
        self.repository = repository
        self.deviceName = deviceName
    }

    public func start() {
        startListener()
        startBrowser()
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        endpointsByID.removeAll()
        peerNamesByID.removeAll()
        onStateChanged?(.idle)
    }

    /// Двусторонняя дельта-синхронизация с найденным устройством (с сохранённым курсором).
    public func syncWithPeer(id: String, fullSync: Bool = false) {
        queue.async { [weak self] in
            guard let self, let endpoint = self.endpointsByID[id] else {
                self?.onStateChanged?(.failed("Устройство не найдено"))
                return
            }
            let peerName = self.peerNamesByID[id] ?? id
            let since: Date
            if fullSync {
                since = .distantPast
            } else {
                since = (try? self.repository.lastSyncDate(forPeer: peerName)) ?? .distantPast
            }

            self.onStateChanged?(.syncing("Подключение к \(peerName)..."))

            let params = Self.makePeerParameters()
            let connection = NWConnection(to: endpoint, using: params)
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.performClientRoundTrip(over: connection, peerKey: peerName, since: since)
                case .failed(let error):
                    self.onStateChanged?(.failed(error.localizedDescription))
                    connection.cancel()
                default:
                    break
                }
            }
            connection.start(queue: self.queue)
        }
    }

    /// Резервный экспорт файла `.pulselab-backup`.
    public func exportBackupData() throws -> Data {
        let payload = try repository.exportDelta(since: .distantPast, deviceName: deviceName)
        return try TrackCompression.compress(payload)
    }

    /// Транзакционный импорт пакета + автоматический пересчёт Ski/Swim/Performance метрик.
    public func importBackupData(_ data: Data) throws -> Int {
        let payload = try TrackCompression.decompress(SyncDeltaPayload.self, from: data)
        guard payload.protocolVersion <= SyncDeltaPayload.currentProtocolVersion else {
            throw NSError(domain: "PulseLabSync", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Неподдерживаемая версия протокола: \(payload.protocolVersion)"
            ])
        }
        // Если пришли реальные тренировки (не Demo), автоматически удаляем локальные демо-тренировки на Mac
        if payload.workouts.contains(where: { $0.sourceApp != "PulseLab Demo" }) {
            _ = try? repository.purgeDemoWorkouts()
        }
        let affected = try repository.mergeDelta(payload)
        for id in affected {
            try AnalysisOrchestrator.analyzeWorkout(id: id, repository: repository)
        }
        try AnalysisOrchestrator.recomputePerformanceHistory(repository: repository)
        return affected.count
    }

    // MARK: - Private Network.framework Two-Way Protocol

    private static func makePeerParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.includePeerToPeer = true
        return params
    }

    private func startListener() {
        do {
            let params = Self.makePeerParameters()
            let listener = try NWListener(using: params)
            listener.service = NWListener.Service(name: deviceName, type: Self.serviceType)
            listener.stateUpdateHandler = { [weak self] state in
                if case .ready = state {
                    self?.onStateChanged?(.listening)
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handleServerRoundTrip(connection)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            onStateChanged?(.failed("Не удалось запустить приём: \(error.localizedDescription)"))
        }
    }

    private func startBrowser() {
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            var peers: [DiscoveredPeer] = []
            self.endpointsByID.removeAll()
            self.peerNamesByID.removeAll()
            for result in results {
                if case .service(let name, _, _, _) = result.endpoint {
                    if name == self.deviceName { continue }
                    let id = "\(name)-\(result.endpoint.debugDescription)"
                    self.endpointsByID[id] = result.endpoint
                    self.peerNamesByID[id] = name
                    peers.append(DiscoveredPeer(id: id, name: name, endpointDescription: result.endpoint.debugDescription))
                }
            }
            self.onPeersChanged?(peers)
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    private func frameData(_ body: Data) -> Data {
        var length = UInt32(body.count).bigEndian
        var framed = Data(bytes: &length, count: 4)
        framed.append(body)
        return framed
    }

    private func performClientRoundTrip(over connection: NWConnection, peerKey: String, since: Date) {
        do {
            onStateChanged?(.syncing("Упаковка дельты..."))
            let syncStartedAt = Date()
            let outgoing = try repository.exportDelta(since: since, deviceName: deviceName)
            let compressed = try TrackCompression.compress(outgoing)
            let framed = frameData(compressed)

            onStateChanged?(.syncing("Отправка (\(ByteCountFormatter.string(fromByteCount: Int64(framed.count), countStyle: .file)))..."))
            connection.send(content: framed, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if let error {
                    self.onStateChanged?(.failed(error.localizedDescription))
                    connection.cancel()
                    return
                }
                // Ждём обратную дельту + подтверждение от принимающей стороны
                self.onStateChanged?(.syncing("Ожидание подтверждения и правок..."))
                self.receiveFrame(over: connection) { result in
                    defer { connection.cancel() }
                    switch result {
                    case .failure(let err):
                        self.onStateChanged?(.failed("Синхронизация не подтверждена: \(err.localizedDescription)"))
                    case .success(let responseData):
                        do {
                            let receivedCount = try self.importBackupData(responseData)
                            try self.repository.saveLastSyncDate(syncStartedAt, forPeer: peerKey)
                            self.onStateChanged?(.completed(outgoing.workouts.count + receivedCount))
                            self.onDataSynced?()
                        } catch {
                            self.onStateChanged?(.failed("Ошибка применения ответа: \(error.localizedDescription)"))
                        }
                    }
                }
            })
        } catch {
            onStateChanged?(.failed(error.localizedDescription))
            connection.cancel()
        }
    }

    private func handleServerRoundTrip(_ connection: NWConnection) {
        connection.start(queue: queue)
        onStateChanged?(.syncing("Приём данных..."))
        receiveFrame(over: connection) { [weak self] result in
            guard let self else { connection.cancel(); return }
            switch result {
            case .failure(let err):
                self.onStateChanged?(.failed("Ошибка приёма: \(err.localizedDescription)"))
                connection.cancel()
            case .success(let incomingData):
                do {
                    let syncTime = Date()
                    let incomingPayload = try TrackCompression.decompress(SyncDeltaPayload.self, from: incomingData)
                    let peerKey = incomingPayload.deviceName.isEmpty ? incomingPayload.deviceID : incomingPayload.deviceName
                    let lastSentToPeer = (try? self.repository.lastSyncDate(forPeer: peerKey)) ?? .distantPast

                    // 1. Применяем входящую дельту и пересчитываем лыжи/плавание/нагрузку
                    let appliedCount = try self.importBackupData(incomingData)

                    // 2. Отправляем обратно свои правки (например, условия снега/заметки с Mac) как ACK
                    let replyDelta = try self.repository.exportDelta(since: lastSentToPeer, deviceName: self.deviceName)
                    let replyFramed = self.frameData(try TrackCompression.compress(replyDelta))

                    connection.send(content: replyFramed, completion: .contentProcessed { sendErr in
                        defer { connection.cancel() }
                        if let sendErr {
                            self.onStateChanged?(.failed(sendErr.localizedDescription))
                        } else {
                            try? self.repository.saveLastSyncDate(syncTime, forPeer: peerKey)
                            self.onStateChanged?(.completed(appliedCount))
                            self.onDataSynced?()
                        }
                    })
                } catch {
                    self.onStateChanged?(.failed("Ошибка разбора: \(error.localizedDescription)"))
                    connection.cancel()
                }
            }
        }
    }

    private func receiveFrame(over connection: NWConnection, completion: @escaping @Sendable (Result<Data, Error>) -> Void) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, _, error in
            guard let self else { return }
            if let error {
                completion(.failure(error))
                return
            }
            guard let data, data.count == 4 else {
                completion(.failure(NSError(domain: "PulseLabSync", code: 1, userInfo: [NSLocalizedDescriptionKey: "Неполный заголовок пакета"])))
                return
            }
            let expectedLength = Int(data.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
            guard expectedLength > 0, expectedLength <= Self.maxPayloadBytes else {
                completion(.failure(NSError(domain: "PulseLabSync", code: 3, userInfo: [NSLocalizedDescriptionKey: "Недопустимый размер пакета (\(expectedLength))"])))
                return
            }
            self.receiveExactBody(over: connection, expectedLength: expectedLength, buffer: Data(), completion: completion)
        }
    }

    private func receiveExactBody(
        over connection: NWConnection,
        expectedLength: Int,
        buffer: Data,
        completion: @escaping @Sendable (Result<Data, Error>) -> Void
    ) {
        let remaining = expectedLength - buffer.count
        guard remaining > 0 else {
            completion(.success(buffer))
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: min(65_536, remaining)) { [weak self] chunk, _, isComplete, error in
            guard let self else { return }
            if let error {
                completion(.failure(error))
                return
            }
            var next = buffer
            if let chunk { next.append(chunk) }

            if next.count == expectedLength {
                completion(.success(next))
            } else if isComplete || (chunk?.isEmpty ?? true) {
                completion(.failure(NSError(domain: "PulseLabSync", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: "Соединение оборвано (получено \(next.count) из \(expectedLength) байт)"
                ])))
            } else {
                self.receiveExactBody(over: connection, expectedLength: expectedLength, buffer: next, completion: completion)
            }
        }
    }
}
