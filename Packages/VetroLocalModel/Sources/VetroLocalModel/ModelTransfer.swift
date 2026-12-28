import Foundation
import Synchronization

struct ModelTransfer: Sendable {
    let file: URL
    let offset: Int64
    let length: Int64
    private var output: FileHandle?
    private var received: Int64 = 0
    private var lastPercent = -1

    init(file: URL, offset: Int64, length: Int64) {
        self.file = file
        self.offset = offset
        self.length = length
    }

    func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        return request
    }

    mutating func open(_ response: URLResponse) throws {
        guard output == nil, let response = response as? HTTPURLResponse,
              response.url.map(DownloadProgress.allows) == true else { throw ModelError.download }
        switch response.statusCode {
        case 206:
            guard response.value(forHTTPHeaderField: "Content-Range") == "bytes \(offset)-\(length - 1)/\(length)"
            else { throw ModelError.download }
            received = offset
        case 200:
            guard response.value(forHTTPHeaderField: "Content-Range") == nil else { throw ModelError.download }
            received = 0
        default: throw ModelError.download
        }
        guard response.expectedContentLength < 0 || response.expectedContentLength == length - received
        else { throw ModelError.download }

        let files = FileManager.default
        if !files.fileExists(atPath: file.path) {
            guard received == 0 else { throw ModelError.download }
            try Data().write(to: file, options: .withoutOverwriting)
        }
        let attributes = try files.attributesOfItem(atPath: file.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular, attributes[.referenceCount] as? Int == 1
        else { throw ModelError.invalidFile }
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let handle = try FileHandle(forWritingTo: file)
        if received == 0 { try handle.truncate(atOffset: 0) }
        guard try handle.seekToEnd() == UInt64(received) else { throw ModelError.download }
        output = handle
    }

    mutating func append(_ data: Data) throws -> Int? {
        guard let output, data.count <= length - received else { throw ModelError.download }
        try output.write(contentsOf: data)
        received += Int64(data.count)
        let percent = min(99, Int(received * 100 / length))
        guard lastPercent != percent else { return nil }
        lastPercent = percent
        return percent
    }

    mutating func finish() throws {
        try output?.close()
        output = nil
        guard received == length else { throw ModelError.download }
    }
}

final class DownloadProgress: NSObject, URLSessionDataDelegate {
    private struct State {
        var stream: ModelTransfer
        var failure: (any Error)?
    }

    private let state: Mutex<State>
    private let progress: @Sendable (Int) -> Void
    private let completion: CheckedContinuation<Void, any Error>

    private init(
        stream: ModelTransfer,
        progress: @escaping @Sendable (Int) -> Void,
        completion: CheckedContinuation<Void, any Error>
    ) {
        state = Mutex(State(stream: stream))
        self.progress = progress
        self.completion = completion
    }

    static func receive(
        _ stream: ModelTransfer,
        from url: URL,
        configuration: URLSessionConfiguration,
        progress: @escaping @Sendable (Int) -> Void
    ) async throws {
        guard allows(url) else { throw ModelError.download }
        let active = Mutex<URLSessionDataTask?>(nil)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, any Error>) in
                let delegate = DownloadProgress(stream: stream, progress: progress, completion: completion)
                let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
                let task = session.dataTask(with: stream.request(for: url))
                active.withLock { $0 = task }
                if Task.isCancelled { task.cancel() } else { task.resume() }
            }
        } onCancel: {
            active.withLock { $0 }?.cancel()
        }
    }

    static func allows(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else { return false }
        return host == "huggingface.co" || host.hasSuffix(".huggingface.co") || host.hasSuffix(".hf.co")
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let url = request.url, Self.allows(url) else { return completionHandler(nil) }
        completionHandler(state.withLock { $0.stream.request(for: url) })
    }

    func urlSession(
        _: URLSession,
        dataTask _: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        completionHandler(state.withLock { value in
            do {
                try value.stream.open(response)
                return .allow
            } catch {
                value.failure = error
                return .cancel
            }
        })
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            let percent = try state.withLock { value in
                guard value.failure == nil else { throw ModelError.download }
                return try value.stream.append(data)
            }
            if let percent { progress(percent) }
        } catch {
            state.withLock { if $0.failure == nil { $0.failure = error } }
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task _: URLSessionTask, didCompleteWithError error: (any Error)?) {
        session.finishTasksAndInvalidate()
        let result = state.withLock { value -> Result<Void, any Error> in
            let closed = Result { try value.stream.finish() }
            if let failure = value.failure ?? error { return .failure(failure) }
            return closed
        }
        completion.resume(with: result)
    }
}
