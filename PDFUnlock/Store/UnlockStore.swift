import Combine
import Foundation
import UniformTypeIdentifiers

struct UnlockJob: Identifiable, Equatable {
    enum State: Equatable {
        case processing
        case needsPassword(wrongAttempt: Bool)
        case unlocked(output: URL, protection: PDFProtection, method: UnlockMethod, pageCount: Int)
        case notProtected
        case failed(message: String)
    }

    let id = UUID()
    let fileName: String
    /// アプリ内の作業用コピー（パスワードの再入力に備えて残しておく）
    let inputURL: URL
    var state: State = .processing
    /// パスワード入力画面を一度自動で出したか
    var hasPrompted = false

    var isAwaitingPassword: Bool {
        if case .needsPassword = state { return true }
        return false
    }
}

@MainActor
final class UnlockStore: ObservableObject {
    @Published private(set) var jobs: [UnlockJob] = []

    /// 初めてパスワードが必要になったジョブの ID（入力画面を自動で出すため）
    let passwordNeeded = PassthroughSubject<UUID, Never>()

    /// 解除済み PDF の保存先。ファイル App の「このiPad内 › PDFロック解除」に表示される。
    let outputDirectory: URL
    private let workDirectory: URL
    private let fileManager = FileManager.default

    init() {
        outputDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        workDirectory = fileManager.temporaryDirectory.appendingPathComponent("Imported", isDirectory: true)
        // 前回起動時の作業ファイルを掃除する
        try? fileManager.removeItem(at: workDirectory)
        try? fileManager.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    }

    // MARK: - 取り込み

    /// ファイル選択・「このAppで開く」から受け取った PDF を取り込んで処理を始める
    func importFiles(_ urls: [URL]) {
        urls.forEach(importFile)
    }

    func importFile(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let fileName = url.lastPathComponent
        let jobDirectory = workDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let workingCopy = jobDirectory.appendingPathComponent(fileName)

        do {
            try fileManager.createDirectory(at: jobDirectory, withIntermediateDirectories: true)
            // iCloud Drive 上でまだダウンロードされていないファイルにも対応するため、ファイル調整を通して読む
            var coordinationError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordinationError) { readableURL in
                do {
                    try FileManager.default.copyItem(at: readableURL, to: workingCopy)
                } catch {
                    copyError = error
                }
            }
            if let error = coordinationError ?? copyError { throw error }
        } catch {
            try? fileManager.removeItem(at: jobDirectory)
            let message = "ファイルを読み込めませんでした（\(error.localizedDescription)）"
            jobs.insert(UnlockJob(fileName: fileName, inputURL: url, state: .failed(message: message)), at: 0)
            return
        }

        removeIfInInbox(url)
        let job = UnlockJob(fileName: fileName, inputURL: workingCopy)
        jobs.insert(job, at: 0)
        run(job.id, password: nil)
    }

    /// ドラッグ＆ドロップで受け取った PDF を取り込む
    func importDropped(_ providers: [NSItemProvider]) -> Bool {
        let pdfType = UTType.pdf.identifier
        let pdfProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(pdfType) }
        guard !pdfProviders.isEmpty else { return false }

        for provider in pdfProviders {
            let suggestedName = provider.suggestedName
            _ = provider.loadFileRepresentation(forTypeIdentifier: pdfType) { url, _ in
                // 渡された一時ファイルはこのクロージャを抜けると消えるので、すぐにコピーする
                guard let url else { return }
                var name = suggestedName ?? url.deletingPathExtension().lastPathComponent
                if !name.lowercased().hasSuffix(".pdf") { name += ".pdf" }
                let staging = FileManager.default.temporaryDirectory
                    .appendingPathComponent("Dropped-\(UUID().uuidString)", isDirectory: true)
                let stagedFile = staging.appendingPathComponent(name)
                do {
                    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: stagedFile)
                } catch {
                    return
                }
                Task { @MainActor in
                    self.importFile(stagedFile)
                    try? FileManager.default.removeItem(at: staging)
                }
            }
        }
        return true
    }

    // MARK: - 操作

    func submitPassword(_ password: String, for id: UUID) {
        run(id, password: password)
    }

    func markPrompted(_ id: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].hasPrompted = true
    }

    func job(withID id: UUID) -> UnlockJob? {
        jobs.first { $0.id == id }
    }

    /// 一覧から消す（解除済みの PDF ファイル自体は残る）
    func remove(atOffsets offsets: IndexSet) {
        for index in offsets {
            removeWorkingCopy(of: jobs[index])
        }
        jobs.remove(atOffsets: offsets)
    }

    func clear() {
        jobs.forEach(removeWorkingCopy)
        jobs.removeAll()
    }

    // MARK: - 処理

    private func run(_ id: UUID, password: String?) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].state = .processing
        let input = jobs[index].inputURL
        let temporaryOutput = workDirectory.appendingPathComponent("out-\(UUID().uuidString).pdf")

        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result { try PDFUnlocker.unlock(input, password: password, to: temporaryOutput) }
            await self?.finish(id, result: result, temporaryOutput: temporaryOutput)
        }
    }

    private func finish(_ id: UUID, result: Result<UnlockOutcome, Error>, temporaryOutput: URL) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else {
            try? fileManager.removeItem(at: temporaryOutput)
            return
        }

        switch result {
        case .success(.notProtected):
            jobs[index].state = .notProtected

        case let .success(.unlocked(protection, method, pageCount)):
            do {
                let destination = uniqueOutputURL(for: jobs[index].fileName)
                try fileManager.moveItem(at: temporaryOutput, to: destination)
                jobs[index].state = .unlocked(output: destination, protection: protection, method: method, pageCount: pageCount)
            } catch {
                try? fileManager.removeItem(at: temporaryOutput)
                jobs[index].state = .failed(message: "保存できませんでした（\(error.localizedDescription)）")
            }

        case let .failure(error):
            switch error as? UnlockError {
            case .passwordRequired?:
                jobs[index].state = .needsPassword(wrongAttempt: false)
                if !jobs[index].hasPrompted { passwordNeeded.send(id) }
            case .incorrectPassword?:
                jobs[index].state = .needsPassword(wrongAttempt: true)
            default:
                jobs[index].state = .failed(message: error.localizedDescription)
            }
        }
    }

    /// 「元の名前_unlocked.pdf」。同名のファイルがあれば番号を付ける。
    private func uniqueOutputURL(for fileName: String) -> URL {
        let base = (fileName as NSString).deletingPathExtension
        var candidate = outputDirectory.appendingPathComponent("\(base)_unlocked.pdf")
        var number = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = outputDirectory.appendingPathComponent("\(base)_unlocked (\(number)).pdf")
            number += 1
        }
        return candidate
    }

    private func removeWorkingCopy(of job: UnlockJob) {
        let directory = job.inputURL.deletingLastPathComponent()
        if directory.resolvingSymlinksInPath().path.hasPrefix(workDirectory.resolvingSymlinksInPath().path + "/") {
            try? fileManager.removeItem(at: directory)
        }
    }

    /// 他のアプリから「コピー」で渡されたファイル（Documents/Inbox 内）は取り込み後に消す
    private func removeIfInInbox(_ url: URL) {
        let inbox = outputDirectory.appendingPathComponent("Inbox", isDirectory: true)
            .resolvingSymlinksInPath().path
        if url.resolvingSymlinksInPath().path.hasPrefix(inbox + "/") {
            try? fileManager.removeItem(at: url)
        }
    }
}
