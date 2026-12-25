import Foundation
import Vision

/// Finds the words in images on this Mac, so that the search covers screenshots.
/// Vision keeps tens of megabytes once it has run. A second copy of the app does the reading and quits when nothing is left to read.
/// Images reach it through a pipe and never touch the disk.
final class WordReader {
    static let flag = "--read-words"
    /// How long the helper waits for the next image.
    var patience = 20.0
    private static let failed = UInt64.max
    private let queue = DispatchQueue(label:"dachsclip.words",qos:.utility)
    private var helper: (process: Process, to: FileHandle, from: FileHandle)?
    private var rest: DispatchWorkItem?

    /// The helper's process, while there is one.
    var pid: Int32? { queue.sync { helper?.process.processIdentifier } }
    var running: Bool { pid != nil }

    /// `image` is asked for on the reader's own queue, so only one image is in memory at a time. `done` gets nil when nothing could be read.
    func read(_ image: @escaping () -> Data?, _ done: @escaping (String?) -> Void) {
        queue.async { [self] in
            rest?.cancel()
            let words = image().flatMap(ask)
            let later = DispatchWorkItem { [weak self] in self?.dismiss() }
            rest = later
            queue.asyncAfter(deadline:.now()+patience,execute:later)
            DispatchQueue.main.async { done(words) }
        }
    }

    private func ask(_ image: Data) -> String? {
        // A helper that was ended while it waited is let go, so that this image gets a new one and is not lost with it.
        if helper?.process.isRunning == false { dismiss() }
        // Without a helper the words are still read, here.
        guard let helper = helper ?? start() else { return Self.words(in:image) }
        // A helper that never answers must not hold up every later image.
        let watch = DispatchWorkItem { helper.process.terminate() }
        DispatchQueue.global().asyncAfter(deadline:.now()+120,execute:watch)
        defer { watch.cancel() }
        do {
            try helper.to.write(contentsOf:Self.head(image.count))
            try helper.to.write(contentsOf:image)
            if let head = Self.exactly(helper.from,8) {
                if Self.size(head) == Self.failed { return nil }
                if let words = Self.exactly(helper.from,Int(Self.size(head))) { return String(decoding:words,as:UTF8.self) }
            }
        } catch {}
        NSLog("DachsClip's reader stopped while it read the words in an image")
        dismiss()
        return nil
    }
    private func start() -> (process: Process, to: FileHandle, from: FileHandle)? {
        guard let path = Bundle.main.executablePath else { return nil }
        let process = Process(), to = Pipe(), from = Pipe()
        process.executableURL = URL(fileURLWithPath:path)
        process.arguments = [Self.flag]
        process.standardInput = to
        process.standardOutput = from
        // The first image makes macOS compile the text model for this app. At background priority that took over a minute.
        process.qualityOfService = .utility
        do { try process.run() } catch { return nil }
        helper = (process,to.fileHandleForWriting,from.fileHandleForReading)
        return helper
    }
    /// The helper quits when its pipe closes.
    private func dismiss() {
        guard let helper else { return }
        try? helper.to.close()
        self.helper = nil
        // Held until it has quit, so that no dead process is left waiting to be collected.
        DispatchQueue.global(qos:.utility).async { helper.process.waitUntilExit() }
    }

    // MARK: - The helper

    /// Eight bytes that say how many follow.
    private static func head(_ count: Int?) -> Data { withUnsafeBytes(of:(count.map(UInt64.init) ?? failed).littleEndian) { Data($0) } }
    private static func size(_ head: Data) -> UInt64 { head.reversed().reduce(0) { $0 << 8 | UInt64($1) } }
    private static func exactly(_ handle: FileHandle, _ count: Int) -> Data? {
        var all = Data()
        while all.count < count {
            guard let part = try? handle.read(upToCount:count-all.count), !part.isEmpty else { return nil }
            all.append(part)
        }
        return all
    }
    static func words(in image: Data) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["ko-KR","en-US"]
        request.recognitionLevel = .accurate
        do { try VNImageRequestHandler(data:image).perform([request]) }
        catch { NSLog("DachsClip could not read the words in an image: %@",String(describing:error)); return nil }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:"\n")
    }
    /// The helper's whole life: images in, words out, until the pipe closes.
    static func serve() -> Never {
        // Answers go out on a descriptor of their own, so that nothing a framework prints can land among them.
        let input = FileHandle.standardInput, output = FileHandle(fileDescriptor:dup(STDOUT_FILENO))
        dup2(STDERR_FILENO,STDOUT_FILENO)
        while let first = exactly(input,8), size(first) <= UInt64(Board.limit)*2, let image = exactly(input,Int(size(first))) {
            let words = autoreleasepool { Self.words(in:image) }
            let answer = words.map { Data($0.utf8) }
            do { try output.write(contentsOf:head(answer?.count) + (answer ?? Data())) } catch { break }
        }
        exit(0)
    }
}
