//
//  NowPlayingController.swift
//  Dynamite
//
//  Created by Alexander on 2025-03-29.
//

import AppKit
import Combine
import Foundation

@MainActor
final class NowPlayingController: ObservableObject, MediaControllerProtocol {
    func updatePlaybackInfo() async {
        // Playback updates arrive through the adapter stream.
    }

    // MARK: - Properties
    @Published private(set) var playbackState: PlaybackState = .init(
        bundleIdentifier: "com.apple.Music"
    )

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        $playbackState.eraseToAnyPublisher()
    }

    // MARK: - Media Remote Functions
    private let mediaRemoteBundle: CFBundle
    private let MRMediaRemoteSendCommandFunction: @convention(c) (Int, AnyObject?) -> Void
    private let MRMediaRemoteSetElapsedTimeFunction: @convention(c) (Double) -> Void

    private var process: Process?
    private var pipeHandler: JSONLinesPipeHandler?
    private var streamTask: Task<Void, Never>?
    private var stopRequested = false
    private let timestampFormatter = ISO8601DateFormatter()

    // MARK: - Initialization
    init?() {
        guard
            let bundle = CFBundleCreate(
                kCFAllocatorDefault,
                NSURL(fileURLWithPath: "/System/Library/PrivateFrameworks/MediaRemote.framework")),
            let MRMediaRemoteSendCommandPointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSendCommand" as CFString),
            let MRMediaRemoteSetElapsedTimePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetElapsedTime" as CFString)
        else { return nil }

        mediaRemoteBundle = bundle
        MRMediaRemoteSendCommandFunction = unsafeBitCast(
            MRMediaRemoteSendCommandPointer, to: (@convention(c) (Int, AnyObject?) -> Void).self)
        MRMediaRemoteSetElapsedTimeFunction = unsafeBitCast(
            MRMediaRemoteSetElapsedTimePointer, to: (@convention(c) (Double) -> Void).self)

        Task { await setupNowPlayingObserver() }
    }

    /// Stop the adapter immediately when the controller is replaced or the
    /// application quits. Relying only on deinit allowed the stream task to
    /// keep the Perl helper alive and accumulate orphaned processes.
    func stop() {
        stopRequested = true
        streamTask?.cancel()
        streamTask = nil
        
        if let pipeHandler = self.pipeHandler {
            Task { await pipeHandler.close() }
        }
        
        if let process = self.process {
            if process.isRunning {
                process.terminate()
            }
        }

        self.process = nil
        self.pipeHandler = nil
    }

    // MARK: - Protocol Implementation
    func play() async {
        MRMediaRemoteSendCommandFunction(0, nil)
    }

    func pause() async {
        MRMediaRemoteSendCommandFunction(1, nil)
    }

    func togglePlay() async {
        MRMediaRemoteSendCommandFunction(2, nil)
    }

    func nextTrack() async {
        MRMediaRemoteSendCommandFunction(4, nil)
    }

    func previousTrack() async {
        MRMediaRemoteSendCommandFunction(5, nil)
    }

    func seek(to time: Double) async {
        MRMediaRemoteSetElapsedTimeFunction(time)
    }

    func isActive() -> Bool {
        return true
    }
    
    private func setupNowPlayingObserver() async {
        guard !stopRequested else { return }

        let process = Process()
        guard
            let scriptURL = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
            let frameworkPath = Bundle.main.privateFrameworksPath?.appending("/MediaRemoteAdapter.framework")
        else {
            assertionFailure("Could not find mediaremote-adapter.pl script or framework path")
            return
        }

        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        // Playback position updates arrive repeatedly while audio is playing.
        // The UI publishes progress at most every 250 ms, so parsing faster
        // only creates temporary JSON/Foundation objects that are discarded.
        process.arguments = [scriptURL.path, frameworkPath, "stream", "--debounce=250"]
        
        let pipeHandler = JSONLinesPipeHandler()
        process.standardOutput = await pipeHandler.getPipe()

        // stop() can run while the async pipe is being prepared. Do not spawn
        // a helper after its controller has already been replaced or destroyed.
        guard !stopRequested else {
            await pipeHandler.close()
            return
        }
        
        self.process = process
        self.pipeHandler = pipeHandler

        do {
            try process.run()
            guard !stopRequested else {
                process.terminate()
                await pipeHandler.close()
                return
            }
            streamTask = Task { [weak self] in
                await self?.processJSONStream()
            }
        } catch {
            assertionFailure("Failed to launch mediaremote-adapter.pl: \(error)")
        }
    }

    // MARK: - Async Stream Processing
    private func processJSONStream() async {
        guard let pipeHandler = self.pipeHandler else { return }
        
        await pipeHandler.readJSONLines(as: NowPlayingUpdate.self) { [weak self] update in
            await self?.handleAdapterUpdate(update)
        }
    }

    // MARK: - Update Methods
    private func handleAdapterUpdate(_ update: NowPlayingUpdate) async {
        autoreleasepool {
            let payload = update.payload
            let diff = update.diff ?? false

            var newPlaybackState = PlaybackState(bundleIdentifier: playbackState.bundleIdentifier)

            newPlaybackState.title = payload.title ?? (diff ? self.playbackState.title : "")
            newPlaybackState.artist = payload.artist ?? (diff ? self.playbackState.artist : "")
            newPlaybackState.album = payload.album ?? (diff ? self.playbackState.album : "")
            newPlaybackState.duration = payload.duration ?? (diff ? self.playbackState.duration : 0)

            if let elapsedTime = payload.elapsedTime {
                newPlaybackState.currentTime = elapsedTime
            } else if diff {
                if payload.playing == false {
                    let timeSinceLastUpdate = Date().timeIntervalSince(self.playbackState.lastUpdated)
                    newPlaybackState.currentTime = self.playbackState.currentTime + (self.playbackState.playbackRate * timeSinceLastUpdate)
                } else {
                    newPlaybackState.currentTime = self.playbackState.currentTime
                }
            } else {
                newPlaybackState.currentTime = 0
            }

            if let artworkDataString = payload.artworkData {
                newPlaybackState.artwork = Data(
                    base64Encoded: artworkDataString.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            } else if !diff {
                newPlaybackState.artwork = nil
            }

            if let dateString = payload.timestamp,
               let date = timestampFormatter.date(from: dateString) {
                newPlaybackState.lastUpdated = date
            } else if !diff {
                newPlaybackState.lastUpdated = Date()
            } else {
                newPlaybackState.lastUpdated = self.playbackState.lastUpdated
            }

            newPlaybackState.playbackRate = payload.playbackRate ?? (diff ? self.playbackState.playbackRate : 1.0)
            newPlaybackState.isPlaying = payload.playing ?? (diff ? self.playbackState.isPlaying : false)
            newPlaybackState.bundleIdentifier = (
                payload.parentApplicationBundleIdentifier ??
                payload.bundleIdentifier ??
                (diff ? self.playbackState.bundleIdentifier : "")
            )

            self.playbackState = newPlaybackState
        }
    }
}

struct NowPlayingUpdate: Codable, Sendable {
    let payload: NowPlayingPayload
    let diff: Bool?
}

struct NowPlayingPayload: Codable, Sendable {
    let title: String?
    let artist: String?
    let album: String?
    let duration: Double?
    let elapsedTime: Double?
    let artworkData: String?
    let timestamp: String?
    let playbackRate: Double?
    let playing: Bool?
    let parentApplicationBundleIdentifier: String?
    let bundleIdentifier: String?
}

actor JSONLinesPipeHandler {
    private let pipe: Pipe
    private let fileHandle: FileHandle
    private let decoder = JSONDecoder()
    private let maxBufferedLineBytes = 32 * 1024 * 1024
    private var buffer = ""
    private var isClosed = false
    private var pendingRead: CheckedContinuation<Data, Error>?
    
    init() {
        self.pipe = Pipe()
        self.fileHandle = pipe.fileHandleForReading
    }
    
    func getPipe() -> Pipe {
        return pipe
    }
    
    func readJSONLines<T: Decodable & Sendable>(
        as type: T.Type,
        onLine: @escaping @Sendable (T) async -> Void
    ) async {
        do {
            try await self.processLines(as: type) { decodedObject in
                await onLine(decodedObject)
            }
        } catch {
            print("Error processing JSON stream: \(error)")
        }
    }
    
    private func processLines<T: Decodable & Sendable>(
        as type: T.Type,
        onLine: @escaping @Sendable (T) async -> Void
    ) async throws {
        while true {
            let data = try await readData()
            guard !data.isEmpty else { break }

            let completeLines = autoreleasepool { () -> [String] in
                guard let chunk = String(data: data, encoding: .utf8) else { return [] }
                buffer.append(chunk)

                var lines: [String] = []
                while let range = buffer.range(of: "\n") {
                    let line = String(buffer[..<range.lowerBound])
                    if line.utf8.count <= maxBufferedLineBytes {
                        lines.append(line)
                    }
                    buffer = String(buffer[range.upperBound...])
                }
                return lines
            }

            for line in completeLines where !line.isEmpty {
                await processJSONLine(line, as: type, onLine: onLine)
            }

            // A malformed or truncated helper response must not grow the
            // long-lived buffer without a limit.
            if buffer.utf8.count > maxBufferedLineBytes {
                buffer.removeAll(keepingCapacity: false)
            }
        }
    }

    private func processJSONLine<T: Decodable & Sendable>(
        _ line: String,
        as type: T.Type,
        onLine: @escaping @Sendable (T) async -> Void
    ) async {
        let decodedObject = autoreleasepool { () -> T? in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(type, from: data)
        }
        guard let decodedObject else { return }
        await onLine(decodedObject)
    }
    
    private func readData() async throws -> Data {
        guard !isClosed else { throw CancellationError() }

        return try await withCheckedThrowingContinuation { continuation in
            pendingRead = continuation
            fileHandle.readabilityHandler = { handle in
                let data = autoreleasepool { handle.availableData }
                Task { [weak self] in
                    await self?.finishRead(with: data)
                }
            }
        }
    }

    private func finishRead(with data: Data) {
        guard let pendingRead else { return }
        self.pendingRead = nil
        fileHandle.readabilityHandler = nil
        pendingRead.resume(returning: data)
    }
    
    func close() async {
        guard !isClosed else { return }
        isClosed = true
        fileHandle.readabilityHandler = nil
        pendingRead?.resume(throwing: CancellationError())
        pendingRead = nil
        try? fileHandle.close()
        try? pipe.fileHandleForWriting.close()
    }
}
