import AppKit
import NarCore

struct JobRecord: Identifiable {
    let id = UUID()
    let title: String
    var detail: String
    var files: [URL]
    var replacements: [Replacement] = []
    var retry: ConversionRequest?
    var problem: String?
}

// Written by the serial delivery callback and read only after the worker finishes.
private final class SavedSoFar: @unchecked Sendable {
    var result = ConversionResult(outputs: [])
    var failed: [URL] = []
}

extension AppState {
    /// The job's id, so an editor can follow its own save through the queue.
    @discardableResult func execute(
        _ operation: NarCore.Operation, options: OperationOptions = .init(),
        inputs: [URL]? = nil, replaceOriginals: Bool = false
    ) -> UUID? {
        guard termination.allowsNewWork else { return nil }
        var settings = options
        settings.replaceOriginals = replaceOriginals
        settings.revealInFinder = UserDefaults.standard.bool(forKey: "reveal")
        if case .move = operation { settings.revealInFinder = false }
        if !working && waiting.isEmpty { error = nil }
        let id = queue.enqueue(.init(inputs: inputs ?? self.inputs, operation: operation, options: settings))
        if !working && error != nil { onJobError?() }
        if !working && pendingStart == nil && error == nil {
            startNext()
        }
        return id
    }
    /// True while the job waits or runs.
    func isPending(_ id: UUID?) -> Bool { id != nil && (runningJob == id || waiting.contains { $0.id == id }) }

    private func startNext() {
        guard termination.allowsNewWork,
            let job = queue.takeNext(busy: working, paused: error != nil)
        else { return }
        let request = job.request
        beginJob(request.operation.title)
        runningJob = job.id
        let cancel = token
        activeInputs = request.inputs
        if case .tool(let tool) = request.operation { activeTool = tool }
        Task {
            defer { finishJob() }
            let saved = SavedSoFar()
            let before = await Task.detached { Self.bytes(request.inputs) }.value
            do {
                let result = try await Task.detached(priority: .userInitiated) { [self] in
                    try ConversionEngine.runWithResult(
                        request, token: cancel,
                        delivered: {
                            saved.result.append($0)
                        }, failed: { saved.failed += $0 }
                    ) { [self] value, label in
                        Task { @MainActor in self.receiveProgress(value, label: label, token: cancel) }
                    }
                }.value
                progress = 1
                complete(job, result, before: before)
                if request.options.revealInFinder, !result.outputs.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(result.outputs)
                }
            } catch {
                complete(job, saved.result, before: before, failure: error, stopped: cancel.isCancelled, failed: saved.failed)
            }
        }
    }

    private func complete(
        _ job: ConversionJob, _ result: ConversionResult, before: Int64,
        failure: Error? = nil, stopped: Bool = false, failed: [URL] = []
    ) {
        stopProgressUpdates()
        let request = job.request
        if case .move = request.operation {
            // The selection and any open Float follow the files to their new place.
            let moved = Dictionary(zip(result.completedInputs, result.outputs), uniquingKeysWith: { $1 })
            inputs = inputs.map { moved[$0] ?? $0 }
            for shelf in floatShelves { shelf.follow(moved) }
        }
        outputs = result.outputs
        let done = result.completedInputs.count
        let total = request.inputs.count
        let unchanged = result.unchanged.count
        var summary = "\(done) of \(total) finished"
        if unchanged > 0 { summary += " · \(unchanged) unchanged" }
        if !failed.isEmpty { summary += " · \(failed.count) failed" }
        if !result.keptOriginals.isEmpty { summary += " · \(result.keptOriginals.count) originals kept" }
        let remaining = total - done - failed.count
        if remaining > 0 { summary += " · \(remaining) unfinished" }
        if failure == nil, case .tool(.compress) = request.operation {
            let saved = before - Self.bytes(result.outputs + result.unchanged)
            if saved > 0 {
                summary += " · " + ByteCountFormatter.string(fromByteCount: saved, countStyle: .file) + " saved"
            }
        }
        let name = request.inputs.first?.lastPathComponent ?? ""
        let title = request.operation.title + " · " + name + (total > 1 ? " +\(total - 1)" : "")
        var record = JobRecord(
            title: title, detail: summary, files: result.outputs + result.unchanged,
            replacements: result.replacements)
        if let failure {
            let names = failed.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
            record.problem = stopped ? "Stopped" : (total > 1 && !names.isEmpty ? names + " — " : "") + ErrorText.plain(failure, file: total == 1 ? request.inputs.first : nil)
            if request.options.password.isEmpty { record.retry = job.remaining(after: result) }
        }
        remember(record)
        if failure == nil { savedJob = job.id }
        if let failure, !stopped {
            failedJobID = record.id
            errorDetails = failure.localizedDescription
            error = total > 1 ? Self.batchProblem(summary, failed: failed, failure: failure) : ErrorText.plain(failure, file: request.inputs.first)
        } else if done > 0 {
            var message = notice(for: result, operation: request.operation, bytesBefore: before, id: record.id)
            if stopped {
                message.title = "Stopped. " + summary
            } else if total > 1 {
                message.detail = summary
                message.detailIsFileName = false
            }
            onSuccess?(message)
        }
    }

    /// What happened to the batch, which files failed, and the first line of the first reason.
    static func batchProblem(_ summary: String, failed: [URL], failure: Error) -> String {
        var names = failed.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
        if failed.count > 3 { names += " and \(failed.count - 3) more" }
        let reason = ErrorText.plain(failure, file: failed.count == 1 ? failed[0] : nil)
        return summary + (names.isEmpty ? "" : "\nFailed: " + names) + "\n" + reason
    }

    func remember(_ item: JobRecord) {
        activity.insert(item, at: 0)
        if activity.count > 30 { activity.removeLast() }
    }

    func retryJob(_ id: UUID) {
        guard let index = activity.firstIndex(where: { $0.id == id }),
            let request = activity[index].retry
        else { return }
        activity[index].retry = nil
        if failedJobID == id { error = nil }
        execute(
            request.operation, options: request.options, inputs: request.inputs,
            replaceOriginals: request.options.replaceOriginals)
    }

    /// The newest save that can still be undone: its original is in the Trash.
    var lastUndo: JobRecord? {
        activity.first { job in job.replacements.last.map { FileManager.default.fileExists(atPath: $0.trashed.path) } ?? false }
    }

    func undoJob(_ id: UUID) {
        guard let index = activity.firstIndex(where: { $0.id == id }),
            !activity[index].replacements.isEmpty
        else { return }
        if working {
            let inputs = Set(activeInputs + waiting.flatMap(\.request.inputs))
            if activity[index].replacements.contains(where: {
                inputs.contains($0.output) || !inputs.isDisjoint(with: $0.others)
            }) {
                self.error = "Undo is possible when the job that uses these files is finished."
                onJobError?()
                return
            }
        }
        do {
            while let change = activity[index].replacements.last {
                try OriginalReplacement.undo(change)
                activity[index].replacements.removeLast()
                let removed = Set([change.output] + change.others)
                activity[index].files.removeAll { removed.contains($0) }
                activity[index].files.append(change.original)
            }
            activity[index].detail = "Restored"
            reportSuccess(.action("Restored", files: activity[index].files))
        } catch {
            self.error = error.localizedDescription
            onJobError?()
        }
    }

    func stopProgressUpdates() { acceptsProgress = false }
    func stopAll() {
        queue.clear()
        token.cancel()
    }

    func finishJob() {
        stopProgressUpdates()
        runningJob = nil
        working = false
        if error != nil { onJobError?() }
        startWaitingJob()
    }

    // Let editor windows observe completion before starting the next request.
    func startWaitingJob() {
        guard !working, error == nil, !waiting.isEmpty, pendingStart == nil else { return }
        pendingStart = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self else { return }
            self.pendingStart = nil
            self.startingWaitingJob = true
            defer { self.startingWaitingJob = false }
            self.startNext()
        }
    }

    func beginJob(_ label: String) {
        token = CancellationToken()
        acceptsProgress = true
        failedJobID = nil
        errorDetails = ""
        error = nil
        outputs = []
        progress = 0
        progressIsDeterminate = false
        progressLabel = label
        activeTool = nil
        activeInputs = []
        working = true
        onJobStarted?()
    }
    func receiveProgress(_ value: Double, label: String, token: CancellationToken) {
        guard working, acceptsProgress, self.token === token, !token.isCancelled else { return }
        progressIsDeterminate = value.isFinite && value >= 0
        if progressIsDeterminate { progress = min(0.99, max(0, value)) }
        progressLabel = label
    }
    nonisolated static func bytes(_ urls: [URL]) -> Int64 {
        urls.reduce(0) {
            $0 + Int64((try? $1.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }
    /// One sentence on what changed. A replaced original can come back with Undo.
    func notice(for result: ConversionResult, operation: NarCore.Operation, bytesBefore: Int64, id: UUID)
        -> SuccessNotice
    {
        if case .move = operation {
            let kept = !result.keptOriginals.isEmpty
            var notice = SuccessNotice.action(kept ? "Copied. Nar could not delete the original." : "Files moved.", files: result.outputs)
            if result.outputs.count == 1 { notice.detail = result.outputs[0].lastPathComponent }
            return notice
        }
        var compressed = false
        if case .tool(.compress) = operation { compressed = true }
        if result.outputs.isEmpty, !result.unchanged.isEmpty {
            return SuccessNotice(
                title: result.unchanged.count == 1
                    ? "Already as small as it gets." : "Already as small as they get.",
                detail:
                    "Nar kept the original\(result.unchanged.count == 1 ? "":"s") as \(result.unchanged.count == 1 ? "it is":"they are").",
                files: result.unchanged)
        }
        let replaced = result.replacements
        var title: String
        if replaced.isEmpty {
            title = result.outputs.count == 1 ? "Saved a copy." : "Saved \(result.outputs.count) copies."
        } else {
            title =
                replaced.count == 1
                ? "Saved. The original is in the Trash."
                : "Saved \(replaced.count) files. The originals are in the Trash."
        }
        var detail =
            result.outputs.count == 1 ? result.outputs[0].lastPathComponent : "\(result.outputs.count) files"
        var detailIsFileName = result.outputs.count == 1
        if compressed {
            let after = Self.bytes(result.outputs) + Self.bytes(result.unchanged)
            if bytesBefore > 0, after < bytesBefore {
                let saved = Int(((1 - Double(after) / Double(bytesBefore)) * 100).rounded())
                detail =
                    "\(ByteCountFormatter.string(fromByteCount:bytesBefore,countStyle:.file)) → \(ByteCountFormatter.string(fromByteCount:after,countStyle:.file)) · \(saved)% smaller"
                detailIsFileName = false
            }
        } else if replaced.count == 1,
            replaced[0].output.lastPathComponent != replaced[0].original.lastPathComponent
        {
            title = "Saved as \(replaced[0].output.pathExtension.uppercased()). The original is in the Trash."
        }
        var notice = SuccessNotice(
            title: title, detail: detail, files: result.outputs, detailIsFileName: detailIsFileName)
        if replaced.isEmpty, !result.keptOriginals.isEmpty {
            notice.title = "Saved. Both files are there."
            notice.detail = "The original could not go to the Trash."
            notice.detailIsFileName = false
        }
        if !replaced.isEmpty { notice.undo = { [weak self] in self?.undoJob(id) } }
        return notice
    }
}
