import Foundation

/// A snapshot of the choices made when the user requested the job.
public struct ConversionJob: Identifiable, Sendable {
    public let id = UUID()
    public let request: ConversionRequest

    public init(_ request: ConversionRequest) { self.request = request }

    public func remaining(after result: ConversionResult) -> ConversionRequest? {
        let finished = Set(result.completedInputs)
        var retry = request
        retry.inputs.removeAll { finished.contains($0) }
        return retry.inputs.isEmpty ? nil : retry
    }
}

public struct JobQueue: Sendable {
    public private(set) var waiting: [ConversionJob] = []

    public init() {}

    @discardableResult public mutating func enqueue(_ request: ConversionRequest) -> UUID {
        let job = ConversionJob(request)
        waiting.append(job)
        return job.id
    }

    public mutating func takeNext(busy: Bool, paused: Bool) -> ConversionJob? {
        guard !busy, !paused, !waiting.isEmpty else { return nil }
        return waiting.removeFirst()
    }

    public mutating func remove(_ id: UUID) { waiting.removeAll { $0.id == id } }
    public mutating func clear() { waiting.removeAll() }

    public mutating func move(_ id: UUID, by offset: Int) {
        guard let index = waiting.firstIndex(where: { $0.id == id }),
            waiting.indices.contains(index + offset)
        else { return }
        waiting.swapAt(index, index + offset)
    }
}
