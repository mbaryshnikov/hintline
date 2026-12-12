import Foundation
import CryptoKit

/// Downloads one fixed version of a model from Hugging Face into a folder, once, and checks every file:
/// its size and its hash (SHA-256 for large files, the git blob hash for small ones), as listed below.
/// A file that does not match is deleted and the download fails, so a changed or damaged model is never used.
/// An interrupted download resumes next time: files already checked are kept.
enum ModelDownloader {
    struct File {
        let path: String
        let size: Int
        let sha256: String?     // large (LFS) files
        let gitSHA1: String?    // small files kept in git

        init(_ path: String, _ size: Int, sha256: String) { self.path = path; self.size = size; self.sha256 = sha256; self.gitSHA1 = nil }
        init(_ path: String, _ size: Int, git: String) { self.path = path; self.size = size; self.sha256 = nil; self.gitSHA1 = git }
    }

    struct Model {
        let repo: String
        let revision: String    // a commit, never "main": the model cannot change under the app
        let files: [File]
    }

    enum Failure: LocalizedError {
        case http(Int, String)
        case mismatch(String)
        var errorDescription: String? {
            switch self {
            case .http(let code, let what): return "Model download: HTTP \(code) for \(what)"
            case .mismatch(let path): return "Model download: \(path) does not match the expected file"
            }
        }
    }

    static func isComplete(_ model: Model, in dir: URL) -> Bool {
        FileManager.default.fileExists(atPath: dir.appendingPathComponent(".complete-" + model.revision).path)
    }

    /// Total size of the model in bytes (for "400 MB" and the progress bar).
    static func totalBytes(_ model: Model) -> Int64 { model.files.reduce(0) { $0 + Int64($1.size) } }

    /// - Parameters:
    ///   - allowCellular: false — only Wi-Fi/Ethernet; without them the download fails with `URLError.notConnectedToInternet`.
    ///   - progress: bytes on disk so far (checked files plus the file in progress), called often.
    static func download(_ model: Model, to dir: URL, allowCellular: Bool = true,
                         progress: (@Sendable (Int64) -> Void)? = nil) async throws {
        let fm = FileManager.default
        let marker = dir.appendingPathComponent(".complete-" + model.revision)
        if fm.fileExists(atPath: marker.path) { return }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let config = URLSessionConfiguration.default
        config.allowsCellularAccess = allowCellular
        config.allowsExpensiveNetworkAccess = allowCellular
        config.waitsForConnectivity = false

        var done: Int64 = 0
        for file in model.files {
            try Task.checkCancellation()
            let dest = dir.appendingPathComponent(file.path)
            if fm.fileExists(atPath: dest.path) {
                if (try? verify(dest, file)) == true { done += Int64(file.size); progress?(done); continue }
                try? fm.removeItem(at: dest)                      // left over and wrong: fetch again
            }
            guard let encoded = file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "https://huggingface.co/\(model.repo)/resolve/\(model.revision)/\(encoded)") else {
                throw Failure.mismatch(file.path)
            }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            let base = done
            let (tmp, resp) = try await FileDownload.run(url, config: config) { written in progress?(base + written) }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                try? fm.removeItem(at: tmp)
                throw Failure.http(status, file.path)
            }
            guard (try? verify(tmp, file)) == true else {
                try? fm.removeItem(at: tmp)
                throw Failure.mismatch(file.path)
            }
            try fm.moveItem(at: tmp, to: dest)
            done += Int64(file.size)
            progress?(done)
        }
        try Data().write(to: marker)
    }

    /// Size first (cheap), then the hash, read in 4 MB pieces (the largest file is ~255 MB).
    static func verify(_ url: URL, _ file: File) throws -> Bool {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attrs[.size] as? NSNumber)?.intValue == file.size else { return false }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        if let expected = file.sha256 {
            var hasher = SHA256()
            while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
            return hex(hasher.finalize()) == expected
        }
        if let expected = file.gitSHA1 {
            var hasher = Insecure.SHA1()
            hasher.update(data: Data("blob \(file.size)\0".utf8))
            while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
            return hex(hasher.finalize()) == expected
        }
        return false
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// One file with progress and cancellation (URLSession's async download reports no progress).
final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Int64) -> Void
    private var continuation: CheckedContinuation<(URL, URLResponse?), Error>?
    private let lock = NSLock()

    private init(_ onProgress: @escaping @Sendable (Int64) -> Void) { self.onProgress = onProgress }

    static func run(_ url: URL, config: URLSessionConfiguration,
                    progress: @escaping @Sendable (Int64) -> Void) async throws -> (URL, URLResponse?) {
        let d = FileDownload(progress)
        let session = URLSession(configuration: config, delegate: d, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                d.lock.lock(); d.continuation = c; d.lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ result: Result<(URL, URLResponse?), Error>) {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        c?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // the system deletes `location` when this returns: keep a copy
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: keep)
            finish(.success((keep, downloadTask.response)))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}

extension ModelDownloader {
    /// aufklarer/Supertonic-3-CoreML at commit d159f984 (24 June 2026), ~400 MB.
    /// Sizes and hashes from the Hugging Face file list of that commit.
    static let supertonic3 = Model(
        repo: "aufklarer/Supertonic-3-CoreML",
        revision: "d159f984aa1c4ccaafd0541076463e422cf75408",
        files: [
            File("DurationPredictor.mlpackage/Data/com.apple.CoreML/model.mlmodel", 83267,
                 sha256: "23f4128d68de2cc0aacd5568d134d33f0340deeac64443bd5dc2073a4fada293"),
            File("DurationPredictor.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 3590080,
                 sha256: "714d7d6bcf0cbae95a8e0a27c88b643961d0785fe381d33243fc679fd1b76625"),
            File("DurationPredictor.mlpackage/Manifest.json", 617, git: "ac9c00a29c1da41147c863f67d8b61f528acf519"),
            File("TextEncoder.mlpackage/Data/com.apple.CoreML/model.mlmodel", 128982,
                 sha256: "3671067b6123ea2fdefc2b36fde98ea25d09a0c9ebc0051e7b2b195387d088a7"),
            File("TextEncoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 36035200,
                 sha256: "9618a75954419ab1e19d1f0946df20ab391d993632f0d2478085c32ddc17e8d7"),
            File("TextEncoder.mlpackage/Manifest.json", 617, git: "d4afc32f6f9d37365aca7923e57945b5e4146df2"),
            File("VectorEstimator.mlpackage/Data/com.apple.CoreML/model.mlmodel", 289258,
                 sha256: "b14fb761f8d755f4859d53116478be091cae378a32bbd75cad7be245ea475b2a"),
            File("VectorEstimator.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 255276032,
                 sha256: "593cb7df14efd8d98e6e0543e0c18fb5778f3602e36164ec0dcf35f5c713e1fd"),
            File("VectorEstimator.mlpackage/Manifest.json", 617, git: "0c86c460da5e714201ed09dc94b8582c8f03c4e5"),
            File("Vocoder.mlpackage/Data/com.apple.CoreML/model.mlmodel", 64393,
                 sha256: "a1f37fe142b88dc57487092be463de4e0a1ec8bf850128f03c34005a28c1be33"),
            File("Vocoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 101339136,
                 sha256: "f0f325c9e90fe325cf1450e7f5f204ded3a8771b32d5e151435a9fb0fc07ac6d"),
            File("Vocoder.mlpackage/Manifest.json", 617, git: "bfdc7090c09dd7de8032a6e28fbdb9d354baddfb"),
            File("tts.json", 8253, git: "28575b0793c92607a0f0a292550df9bd17709a79"),
            File("unicode_indexer.json", 277676, git: "3aaf4d33024aff0be455633c24b3636b3a810150"),
            File("voice_styles/F1.json", 292046, git: "421365f307ed1535d8da16845031d0e9fa3e60c5"),
            File("voice_styles/F2.json", 292423, git: "b09a3a433df8a4856d1d7d64736a56ddf37a4ea3"),
            File("voice_styles/F3.json", 290794, git: "a366f94c77c4b440404071f1a52bed3ccf83a5ff"),
            File("voice_styles/F4.json", 291808, git: "39c78a52795320c6101b7eaf984c0e2352fbdc18"),
            File("voice_styles/F5.json", 291479, git: "06983f8816ad00a8eeb7efd37a33d457587e16f8"),
            File("voice_styles/M1.json", 291748, git: "bddfff85a7c4c140c11620bd7005d86681dccdac"),
            File("voice_styles/M2.json", 292055, git: "602ff6c4d6d48cdb71c37461f7c175d71fe8b34b"),
            File("voice_styles/M3.json", 290198, git: "000b60436b77619b933fdc33628ad737595e6794"),
            File("voice_styles/M4.json", 291522, git: "aae253ae81185fa06a6469c3f1cdff04ed121ddf"),
            File("voice_styles/M5.json", 291469, git: "0536b252698830f8536c077edcb94e1ce4768ab6"),
        ])
}
