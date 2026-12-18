import AVKit
import AppKit
import NarCore
import PDFKit
import SwiftUI

extension ToolEditor {
    /// Symlinked inputs count as the files they point to, as Finder counts them.
    var totalInputBytes: Int64 {
        inputs.reduce(0) {
            $0 + Int64((try? $1.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }
    var inputExtension: String { input?.pathExtension.lowercased() ?? "" }
    var compressionKey: String {
        "\(lossless)|\(level.rawValue)|\(compressionSize)|\(width)x\(height)|\(targetEnabled)|\(targetMode)|\(targetValue)|\(readyToApply)|\(isLoading)|"
            + inputs.map(\.path).joined(separator: "\0")
    }
    /// The Compress settings for the current controls, or a message that says what to fix.
    func compressionOptions() -> (options: OperationOptions?, error: String?) {
        var applied = options
        if lossless {
            applied.losslessCompression = true
            applied.width = nil
            applied.height = nil
            return (applied, nil)
        }
        // The size fields hold the first file's dimensions; only Custom sends them. Presets scale each file from its own size.
        if category == .image, compressionSize == "custom" {
            applied.width = width > 0 ? width : nil
            applied.height = height > 0 ? height : nil
        } else {
            applied.width = nil
            applied.height = nil
        }
        if category == .image {
            if let edge = ["large": 2560, "medium": 1920, "small": 1280][compressionSize] {
                applied.imageMaxEdge = edge
            } else if let percent = Double(compressionSize) {
                applied.imageScale = percent / 100
            }
        }
        applied.compressionLevel = level
        applied.quality = level.imageQuality
        if targetEnabled {
            guard targetValue.isFinite, targetValue > 0 else {
                return (nil, "Enter a positive, finite target size.")
            }
            if targetMode == "percent" {
                guard targetValue < 100 else {
                    return (nil, "Enter a reduction greater than 0% and less than 100%.")
                }
                applied.percentage = targetValue
            } else {
                let bytes = targetValue * (targetMode == "MB" ? 1_000_000 : 1_000)
                guard bytes.isFinite, bytes >= 1, bytes < Double(Int64.max) else {
                    return (nil, "Enter a target of at least one byte and less than \(Int64.max) bytes.")
                }
                applied.targetBytes = Int64(bytes)
            }
        }
        return (applied, nil)
    }
    func estimateCompression() async {
        let isImage = category == .image
        let media = category == .audio || category == .video
        // A mixed selection has no single estimate: each file type compresses differently.
        let sameKind = inputs.allSatisfy { FileCategory.detect($0) == category }
        guard tool == .compress, readyToApply, !isLoading, let input, sameKind,
            isImage || (media && (lossless || !targetEnabled))
        else {
            compressionEstimate = nil
            estimateNote = nil
            estimating = false
            return
        }
        let result = compressionOptions()
        guard let settings = result.options else {
            compressionEstimate = nil
            estimateNote = result.error
            estimating = false
            return
        }
        let token = CancellationToken()
        let generation = editorGeneration
        let files = inputs
        let totalBefore = totalInputBytes
        estimating = true
        do {
            // Wait for the controls to settle; a newer setting cancels this task.
            try await Task.sleep(nanoseconds: isImage ? 250_000_000 : 500_000_000)
            if compressImage {
                let preview = try await withTaskCancellationHandler {
                    try await Task.detached {
                        try ImageEngine.compressionPreview(input, options: settings, token: token)
                    }.value
                } onCancel: {
                    token.cancel()
                }
                guard generation == editorGeneration, !Task.isCancelled else { return }
                image = NSImage(cgImage: preview.image, size: .zero)
                previewSize = CGSize(width: preview.image.width, height: preview.image.height)
                compressionEstimate = preview.bytes
                estimateIsExact = true
            } else {
                // Compress up to 20 images (5 audio or video samples) and scale the result to the whole selection.
                let sample = Array(files.prefix(isImage ? 20 : 5))
                let sizes = try await withTaskCancellationHandler {
                    try await Task.detached { () throws -> (before: Int64, after: Int64) in
                        var before: Int64 = 0
                        var after: Int64 = 0
                        for url in sample {
                            try token.check()
                            before += Int64(
                                (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey])
                                    .fileSize) ?? 0)
                            after +=
                                isImage
                                ? try ImageEngine.compressedSize(url, options: settings, token: token)
                                : try MediaEngine.compressionEstimate(url, options: settings, token: token)
                        }
                        return (before, after)
                    }.value
                } onCancel: {
                    token.cancel()
                }
                guard generation == editorGeneration, !Task.isCancelled else { return }
                let whole = sample.count == files.count
                compressionEstimate =
                    whole || sizes.before == 0
                    ? sizes.after : Int64(Double(sizes.after) / Double(sizes.before) * Double(totalBefore))
                estimateIsExact = isImage && whole
            }
            estimateNote = nil
            estimating = false
        } catch {
            guard generation == editorGeneration, !Task.isCancelled, !(error is CancellationError) else { return }
            compressionEstimate = nil
            estimateNote = error.localizedDescription
            estimating = false
        }
    }
    func load() async {
        guard let input else { return }
        let generation = editorGeneration
        let token = previewToken
        isLoading = true
        readyToApply = false
        defer { if generation == editorGeneration, !token.isCancelled { isLoading = false } }
        do {
            try checkGeneration(generation, token: token)
            if category == .image {
                let cg = try await Task.detached { try ImageEngine.load(input) }.value
                try checkGeneration(generation, token: token)
                baseImage = cg
                image = NSImage(cgImage: cg, size: .zero)
                imageSize = CGSize(width: cg.width, height: cg.height)
                width = cg.width
                height = cg.height
                if tool == .compress { setCompressionDimensions(compressionSize) }
                if tool == .cropImage {
                    setCrop(EditRect(x: 0, y: 0, width: imageSize.width, height: imageSize.height))
                }
            }
            if category == .audio || category == .video {
                let info = try await Task.detached { try MediaEngine.inspect(input, token: token) }.value
                try checkGeneration(generation, token: token)
                duration = info.duration
                options.end = duration
                if let v = info.video {
                    imageSize = CGSize(width: v.width ?? 100, height: v.height ?? 100)
                    pixelAspect = v.sampleAspectRatio
                    width = v.width ?? 100
                    height = v.height ?? 100
                    frameRate = max(1, v.frameRate ?? 30)
                }
                if category == .video {
                    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: input))
                    generator.appliesPreferredTrackTransform = true
                    if let cg = try? generator.copyCGImage(at: .zero, actualTime: nil) {
                        image = NSImage(cgImage: cg, size: .zero)
                    }
                }
                if audio || video {
                    let prepared = try await withTaskCancellationHandler(
                        operation: { try await MediaPreviewEngine.prepare(input, token: token) },
                        onCancel: { token.cancel() })
                    guard generation == editorGeneration, !token.isCancelled, !Task.isCancelled else {
                        prepared.removeTemporaryFiles()
                        return
                    }
                    player?.pause()
                    if let old = mediaPreviewFolder { try? FileManager.default.removeItem(at: old) }
                    mediaPreviewFolder = prepared.ownedTemporaryDirectory
                    playbackURL = prepared.playbackURL
                    playerReachedEnd = false
                    player = AVPlayer(url: prepared.playbackURL)
                    // Settle on the first frame, so the picture, the playhead and the controls start in step.
                    player?.actionAtItemEnd = .pause
                    seek(0)
                    if category == .audio, tool != .audioToVideo {
                        let peaks = try await Task.detached {
                            try MediaPreviewEngine.waveformPeaks(input, token: token)
                        }.value
                        try checkGeneration(generation, token: token)
                        waveform = peaks
                        if tool == .audioChannels {
                            let left = try await Task.detached {
                                try MediaPreviewEngine.waveformPeaks(input, channel: 0, token: token)
                            }.value
                            try checkGeneration(generation, token: token)
                            leftWaveform = left
                            let right =
                                (info.audio?.channels ?? 1) > 1
                                ? try await Task.detached {
                                    try MediaPreviewEngine.waveformPeaks(input, channel: 1, token: token)
                                }.value : left
                            try checkGeneration(generation, token: token)
                            rightWaveform = right
                        }
                    }
                }
            }
            if tool == .removeMetadata, inputs.count == 1 {
                let loaded: [String: String]
                if usesImageMetadata {
                    loaded = try await Task.detached { try ImageEngine.readMetadata(input, token: token) }.value
                } else if category == .pdf {
                    let pdf = try PDFEngine.open(input)
                    var values: [String: String] = [:]
                    for (key, value) in pdf.documentAttributes ?? [:] {
                        values[String(describing: key)] = String(describing: value)
                    }
                    loaded = values
                } else {
                    loaded = try await Task.detached { try MediaEngine.readMetadata(input, token: token) }.value
                }
                try checkGeneration(generation, token: token)
                metadata = loaded
                originalMetadata = loaded
            }
            if tool == .organizePDF {
                pdfEditor.reset(document: try pdfUnlock.open(input))
                options.password = pdfUnlock.password
                previewError = nil
            }
            if tool == .frameImage { options.imageFrame = .init() }
            if tool == .createCollage { options.collage = .init() }
            if tool == .audioToVideo {
                width = 1920
                height = 1080
                options.backgroundColor = "#000000"
            }
            if tool == .redactVideo || tool == .redactImage || tool == .editImage || tool == .editVideo {
                options.backgroundColor = "#000000"
                options.redactionMode = "black"
            }
            if tool == .cropVideo {
                setCrop(EditRect(x: 0, y: 0, width: imageSize.width, height: imageSize.height))
            }
            if tool == .editAudio { options.audioMode = "mute" }
            // Frames start empty: Add frame puts in the frame at the playhead, the first one too.
            if tool == .videoSnapshots { options.snapshotTimes = [] }
            try checkGeneration(generation, token: token)
            readyToApply = true
            stableOptions = options
            history = []
        } catch {
            if generation == editorGeneration, !token.isCancelled, !Task.isCancelled {
                previewError = error.localizedDescription
            }
        }
    }
    func reset() {
        disposeMedia()
        previewToken = CancellationToken()
        visualizationToken = CancellationToken()
        isLoading = true
        readyToApply = false
        inputs = originalInputs
        options = OperationOptions()
        pdfEditor.reset()
        pdfUnlock.reset()
        selectedSplitClip = nil
        aspect = "Free"
        cropInteracting = false
        equalClips = 2
        width = 0
        height = 0
        image = nil
        baseImage = nil
        imageSize = CGSize(width: 100, height: 100)
        pixelAspect = 1
        previewSize = nil
        previewZoom = 1
        showOriginal = false
        duration = 0
        frameRate = 30
        playhead = 0
        playerReachedEnd = false
        playingRange = false
        processedPlayback = false
        processedDuration = nil
        waveform = []
        leftWaveform = []
        rightWaveform = []
        processedWaveform = nil
        playbackURL = nil
        visualizationReady = false
        processedPreviewBusy = false
        visualizationBusy = false
        previewError = nil
        metadata = [:]
        originalMetadata = [:]
        metadataSearch = ""
        metadataRemoveAll = false
        addingMetadataField = false
        newMetadataKey = "{XMP-dc}.Title"
        newMetadataValue = ""
        showAllFields = false
        section = initialSection
        videoSection = initialVideoSection
        audioSection = initialAudioSection
        selectedText = nil
        canvasSelection = nil
        history = []
        stableOptions = nil
        previewImage = nil
        collageThumbnails = []
        collageThumbnailInputs = []
        collageSelection = nil
        keepRatio = true
        annotationKind = .arrow
        annotationText = "Text"
        annotationColor = Color(cgColor: ImageEngine.color("#FF3B30"))
        annotationStroke = 3
        annotationFont = 24
        annotationFontFamily = "system"
        moreLight = false
        moreColor = false
        moreDetail = false
        showResize = false
        showExactCrop = false
        detectionNote = nil
        detecting = nil
        detectProgress = nil
        rendering = false
        targetEnabled = false
        targetMode = "MB"
        targetValue = 1
        level = .smaller
        lossless = false
        compressionSize = "original"
        compressionEstimate = nil
        estimateNote = nil
        if tool == .compress {
            let image = category == .image
            level = CompressionLevel(
                stored: image
                    ? FormatPreferences.shared.imageCompressionStrength
                    : FormatPreferences.shared.videoCompressionStrength)
            compressionSize = image ? FormatPreferences.shared.imageCompressionSize : "original"
        }
        loadRevision = UUID()
    }
    func checkGeneration(_ generation: UUID, token: CancellationToken) throws {
        try Task.checkCancellation()
        try token.check()
        if generation != editorGeneration { throw CancellationError() }
    }
    /// Saves the result. By default it replaces the original, which goes to the Trash; `copy` keeps the original.
    func apply(joinedSplit: Bool = false, copy: Bool = false) {
        guard canApply else { return }
        let replace = canReplace && !copy
        if tool == .organizePDF {
            saveOrganizedPDF(replace: replace)
            return
        }
        if tool == .compress {
            let result = compressionOptions()
            guard let settings = result.options else {
                previewError = result.error
                return
            }
            previewError = nil
            submitted = true
            state.execute(.tool(tool), options: settings, inputs: inputs, replaceOriginals: replace)
            return
        }
        var applied = options
        if tool == .splitVideo { applied.joinSplitClips = joinedSplit }
        if width > 0 { applied.width = width }
        if height > 0 { applied.height = height }
        // An unchanged size is not a resize: the edit keeps every pixel.
        if tool == .editImage, !resized {
            applied.width = nil
            applied.height = nil
        }
        if [.cropImage, .cropVideo].contains(tool), var crop = applied.crop {
            crop.width = Double(width)
            crop.height = Double(height)
            applied.crop = crop
        }
        if tool == .cropImage {
            applied.width = nil
            applied.height = nil
        }
        if tool == .editImage, fullCrop { applied.crop = nil }
        if tool == .editVideo {
            if fullCrop { applied.crop = nil }
            applied.width = nil
            applied.height = nil
        }
        if tool == .redactImage || tool == .editImage {
            var redact = options.imageRedaction ?? ImageRedactionOptions()
            redact.style =
                options.redactionMode == "black" ? .solid : options.redactionMode == "pixelate" ? .pixelate : .blur
            redact.color = options.backgroundColor
            applied.imageRedaction = redact
        }
        if tool == .removeMetadata {
            applied.metadata = metadata
            if !usesImageMetadata && (category == .audio || category == .video) {
                for key in originalMetadata.keys where metadata[key] == nil { applied.metadata[key] = "" }
            }
            applied.metadataRemoveAll = metadataRemoveAll
            if inputs.count > 1 {
                applied.metadata = [:]
                applied.metadataRemoveAll = true
            }
            if inputs.count > 1 {
                var edit = ImageMetadataOptions()
                edit.removeAll = true
                applied.imageMetadata = edit
            } else if usesImageMetadata {
                var edit = ImageMetadataOptions()
                edit.removeAll = metadataRemoveAll
                edit.updates = metadata.filter { originalMetadata[$0.key] != $0.value }
                edit.removals = metadataRemoveAll ? [] : originalMetadata.keys.filter { metadata[$0] == nil }
                applied.imageMetadata = edit
            }
        }
        previewError = nil
        submitted = true
        state.execute(.tool(tool), options: applied, inputs: inputs, replaceOriginals: replace)
    }
    func saveOrganizedPDF(replace: Bool) {
        guard canApply, !pdfEditor.pages.isEmpty else { return }
        var settings = options
        settings.pdfPageOrder = pdfEditor.sourceIndexes
        settings.pdfPageRotations = pdfEditor.rotations
        submitted = true
        state.execute(.tool(.organizePDF), options: settings, inputs: inputs, replaceOriginals: replace)
    }
}
