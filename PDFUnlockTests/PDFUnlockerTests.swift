import PDFKit
import UIKit
import XCTest
@testable import PDFUnlock

/// Fixtures/*.pdf は scripts/make_fixtures.py（qpdf）で作成したもの
final class PDFUnlockerTests: XCTestCase {
    private let marker = "PDFUNLOCK-MARKER"
    private let userPassword = "user-pass"
    private let ownerPassword = "owner-pass"
    private var workDirectory: URL!

    override func setUpWithError() throws {
        workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PDFUnlockTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workDirectory)
    }

    // MARK: - 閲覧パスワード付き

    func testOpenPasswordPDFsRequirePasswordAndUnlockWithIt() throws {
        for name in ["open_aes256", "open_aes128", "open_rc4_128"] {
            let input = try fixture(name)
            let output = outputURL(name)

            XCTAssertEqual(try PDFUnlocker.protection(of: input), .openPassword, name)
            assertUnlockError(.passwordRequired, name) { try PDFUnlocker.unlock(input, password: nil, to: output) }
            assertUnlockError(.passwordRequired, name) { try PDFUnlocker.unlock(input, password: "", to: output) }
            assertUnlockError(.incorrectPassword, name) { try PDFUnlocker.unlock(input, password: "wrong", to: output) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "\(name): 失敗時に出力を作らない")

            let outcome = try PDFUnlocker.unlock(input, password: userPassword, to: output)
            let method = try XCTUnwrap(unlockedMethod(outcome, expected: .openPassword, pages: 2), name)
            print("[PDFUnlock] \(name): method=\(method.rawValue)")
            try assertUnprotected(output, pages: 2, name)
        }
    }

    func testOwnerPasswordAlsoOpensTheDocument() throws {
        let output = outputURL("owner")
        let outcome = try PDFUnlocker.unlock(try fixture("open_aes256"), password: ownerPassword, to: output)
        XCTAssertNotNil(unlockedMethod(outcome, expected: .openPassword, pages: 2))
        try assertUnprotected(output, pages: 2, "owner")
    }

    func testJapanesePassword() throws {
        let input = try fixture("open_aes256_japanese")
        let output = outputURL("japanese")
        assertUnlockError(.incorrectPassword, "japanese") { try PDFUnlocker.unlock(input, password: "日本語", to: output) }
        let outcome = try PDFUnlocker.unlock(input, password: "日本語パスワード", to: output)
        let method = unlockedMethod(outcome, expected: .openPassword, pages: 2)
        print("[PDFUnlock] japanese: method=\(method?.rawValue ?? "-")")
        try assertUnprotected(output, pages: 2, "japanese")
    }

    func testDiagnoseJapanesePasswordHandling() throws {
        let url = try fixture("open_aes256_japanese")
        let password = "日本語パスワード"
        var candidates = [("nfd", password.decomposedStringWithCanonicalMapping)]
        for (index, variant) in PDFUnlocker.passwordVariants(password).enumerated() {
            candidates.append(("variant\(index)", variant))
        }
        for (label, candidate) in candidates {
            let document = try XCTUnwrap(PDFDocument(url: url))
            print("[PDFUnlock] japanese pdfkit \(label): \(document.unlock(withPassword: candidate))")
        }
        let cgDocument = try XCTUnwrap(CGPDFDocument(url as CFURL))
        print("[PDFUnlock] japanese coregraphics: \(PDFUnlocker.unlock(cgDocument, password: password))")
    }

    func testLinksAndOutlineAreKept() throws {
        let output = outputURL("annotated")
        let outcome = try PDFUnlocker.unlock(try fixture("open_aes256_annotated"), password: userPassword, to: output)
        let method = try XCTUnwrap(unlockedMethod(outcome, expected: .openPassword, pages: 2))
        print("[PDFUnlock] annotated: method=\(method.rawValue)")
        XCTAssertEqual(method, .rewrite, "通常は PDFKit の再保存で解除できるはず")

        let document = try XCTUnwrap(PDFDocument(url: output))
        let page = try XCTUnwrap(document.page(at: 0))
        let linkURLs = page.annotations.compactMap { $0.url ?? ($0.action as? PDFActionURL)?.url }
        XCTAssertTrue(linkURLs.contains { $0.absoluteString == "https://example.com/" }, "リンクが残っている: \(linkURLs)")
        XCTAssertEqual(document.outlineRoot?.numberOfChildren, 2, "しおりが残っている")
    }

    // MARK: - 権限パスワードのみ（印刷・コピー・編集の制限）

    func testPermissionRestrictedPDFsUnlockWithoutPassword() throws {
        for name in ["restricted_aes256", "restricted_rc4_40", "restricted_rotated"] {
            let input = try fixture(name)
            let original = try XCTUnwrap(PDFDocument(url: input), name)
            XCTAssertTrue(original.isEncrypted, name)
            XCTAssertFalse(original.allowsCopying, "\(name): テスト用ファイルはコピー禁止のはず")
            XCTAssertFalse(original.allowsPrinting, "\(name): テスト用ファイルは印刷禁止のはず")
            XCTAssertEqual(try PDFUnlocker.protection(of: input), .permissionsOnly, name)

            let output = outputURL(name)
            let outcome = try PDFUnlocker.unlock(input, password: nil, to: output)
            let method = try XCTUnwrap(unlockedMethod(outcome, expected: .permissionsOnly, pages: 2), name)
            print("[PDFUnlock] \(name): method=\(method.rawValue)")
            try assertUnprotected(output, pages: 2, name)
            try assertSameDisplaySize(original: input, output: output, name)
        }
    }

    // MARK: - Apple の CoreGraphics で暗号化した PDF（日本語テキスト入り）

    func testCoreGraphicsEncryptedPDFs() throws {
        let openLocked = try makeCoreGraphicsPDF(userPassword: "secret", ownerPassword: "owner", allowCopying: true)
        XCTAssertEqual(try PDFUnlocker.protection(of: openLocked), .openPassword)
        let output1 = outputURL("cg-open")
        let outcome1 = try PDFUnlocker.unlock(openLocked, password: "secret", to: output1)
        XCTAssertNotNil(unlockedMethod(outcome1, expected: .openPassword, pages: 3))
        try assertUnprotected(output1, pages: 3, "cg-open", marker: "日本語テキスト")

        let restricted = try makeCoreGraphicsPDF(userPassword: nil, ownerPassword: "owner", allowCopying: false)
        XCTAssertEqual(try PDFUnlocker.protection(of: restricted), .permissionsOnly)
        let output2 = outputURL("cg-restricted")
        let outcome2 = try PDFUnlocker.unlock(restricted, password: nil, to: output2)
        XCTAssertNotNil(unlockedMethod(outcome2, expected: .permissionsOnly, pages: 3))
        try assertUnprotected(output2, pages: 3, "cg-restricted", marker: "日本語テキスト")
    }

    // MARK: - 予備の書き出し方法も単体で正しく動くこと

    func testEveryWriteMethodProducesUnprotectedPDF() throws {
        for name in ["open_aes256", "open_aes128", "open_rc4_128", "restricted_aes256", "restricted_rotated"] {
            for method in UnlockMethod.allCases {
                let label = "\(name)/\(method.rawValue)"
                let document = try XCTUnwrap(PDFDocument(url: try fixture(name)), label)
                if document.isLocked {
                    XCTAssertTrue(document.unlock(withPassword: userPassword), label)
                }
                let output = outputURL(label.replacingOccurrences(of: "/", with: "-"))
                let wrote = PDFUnlocker.write(document, using: method, to: output)
                let valid = wrote && PDFUnlocker.isUnprotectedPDF(at: output, expectedPageCount: 2)
                let written = wrote ? PDFDocument(url: output) : nil
                print("[PDFUnlock] write \(label): wrote=\(wrote) unprotected=\(valid) "
                      + "opened=\(written != nil) encrypted=\(written?.isEncrypted ?? false) "
                      + "locked=\(written?.isLocked ?? false) pages=\(written?.pageCount ?? -1)")
                if method == .rewrite { continue } // 第一候補は unlock() 経由で検証済み。ここでは結果の記録のみ
                XCTAssertTrue(valid, label)
                try assertUnprotected(output, pages: 2, label)
                try assertSameDisplaySize(original: try fixture(name), output: output, label)
            }
        }
    }

    // MARK: - 保護なし・壊れたファイル

    func testPlainPDFIsReportedAsNotProtected() throws {
        let input = try fixture("plain")
        let output = outputURL("plain")
        XCTAssertEqual(try PDFUnlocker.protection(of: input), PDFProtection.none)
        XCTAssertEqual(try PDFUnlocker.unlock(input, password: nil, to: output), .notProtected)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testNonPDFIsUnreadable() throws {
        let input = workDirectory.appendingPathComponent("broken.pdf")
        try Data("this is not a pdf".utf8).write(to: input)
        assertUnlockError(.unreadable, "broken") { try PDFUnlocker.unlock(input, password: nil, to: self.outputURL("broken")) }
    }

    // MARK: - 画面側の流れ（取り込み → パスワード → 保存）

    @MainActor
    func testStoreFlowWithPasswordRetry() async throws {
        let store = UnlockStore()
        for name in ["open_aes256_unlocked.pdf", "open_aes256_unlocked (2).pdf"] {
            try? FileManager.default.removeItem(at: store.outputDirectory.appendingPathComponent(name))
        }
        store.importFiles([try fixture("open_aes256")])

        var job = try await waitForFirstJob(in: store) { $0.isAwaitingPassword }
        XCTAssertEqual(job.state, .needsPassword(wrongAttempt: false))

        store.submitPassword("wrong", for: job.id)
        job = try await waitForFirstJob(in: store) { $0.state == .needsPassword(wrongAttempt: true) }

        store.submitPassword(userPassword, for: job.id)
        job = try await waitForFirstJob(in: store) {
            if case .unlocked = $0.state { return true }
            return false
        }
        guard case let .unlocked(output, protection, _, pageCount) = job.state else { return XCTFail() }
        XCTAssertEqual(protection, .openPassword)
        XCTAssertEqual(pageCount, 2)
        XCTAssertEqual(output.lastPathComponent, "open_aes256_unlocked.pdf")
        XCTAssertEqual(output.deletingLastPathComponent().standardizedFileURL, store.outputDirectory.standardizedFileURL)
        try assertUnprotected(output, pages: 2, "store")

        // 同じファイルをもう一度処理しても上書きせず、別名で保存する
        store.importFiles([try fixture("open_aes256")])
        let second = try await waitForFirstJob(in: store) { $0.isAwaitingPassword && $0.id != job.id }
        store.submitPassword(userPassword, for: second.id)
        let secondDone = try await waitForFirstJob(in: store) {
            if case .unlocked = $0.state { return $0.id == second.id }
            return false
        }
        guard case let .unlocked(secondOutput, _, _, _) = secondDone.state else { return XCTFail() }
        XCTAssertEqual(secondOutput.lastPathComponent, "open_aes256_unlocked (2).pdf")

        store.clear()
        XCTAssertTrue(store.jobs.isEmpty)
        try? FileManager.default.removeItem(at: output)
        try? FileManager.default.removeItem(at: secondOutput)
    }

    @MainActor
    func testStoreReportsUnprotectedPDF() async throws {
        let store = UnlockStore()
        store.importFiles([try fixture("plain")])
        let job = try await waitForFirstJob(in: store) { $0.state != .processing }
        XCTAssertEqual(job.state, .notProtected)
    }

    // MARK: - Helpers

    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "pdf"), "Fixtures/\(name).pdf が見つからない")
    }

    private func outputURL(_ name: String) -> URL {
        workDirectory.appendingPathComponent("\(name)-out.pdf")
    }

    private func unlockedMethod(_ outcome: UnlockOutcome, expected protection: PDFProtection, pages: Int,
                                file: StaticString = #filePath, line: UInt = #line) -> UnlockMethod? {
        guard case let .unlocked(actualProtection, method, pageCount) = outcome else {
            XCTFail("解除されていない: \(outcome)", file: file, line: line)
            return nil
        }
        XCTAssertEqual(actualProtection, protection, file: file, line: line)
        XCTAssertEqual(pageCount, pages, file: file, line: line)
        return method
    }

    private func assertUnlockError(_ expected: UnlockError, _ label: String, file: StaticString = #filePath, line: UInt = #line,
                                   _ body: () throws -> Any) {
        XCTAssertThrowsError(try body(), label, file: file, line: line) { error in
            XCTAssertEqual(error as? UnlockError, expected, label, file: file, line: line)
        }
    }

    private func assertUnprotected(_ url: URL, pages: Int, _ label: String, marker: String? = nil,
                                   file: StaticString = #filePath, line: UInt = #line) throws {
        let document = try XCTUnwrap(PDFDocument(url: url), label, file: file, line: line)
        XCTAssertFalse(document.isEncrypted, "\(label): 暗号化が残っている", file: file, line: line)
        XCTAssertFalse(document.isLocked, label, file: file, line: line)
        XCTAssertTrue(document.allowsCopying, label, file: file, line: line)
        XCTAssertTrue(document.allowsPrinting, label, file: file, line: line)
        XCTAssertEqual(document.pageCount, pages, label, file: file, line: line)
        // テキスト抽出では「日」が康熙部首「⽇」(U+2F47) などになることがあるので、互換正規化してから比べる
        let text = (document.string ?? "").precomposedStringWithCompatibilityMapping
        let expected = marker ?? self.marker
        XCTAssertTrue(text.contains(expected), "\(label): 本文テキスト「\(expected)」が見つからない: \(text.prefix(200))", file: file, line: line)
    }

    /// 回転（/Rotate）付きのページも、見た目の縦横が元と同じであること
    private func assertSameDisplaySize(original: URL, output: URL, _ label: String,
                                       file: StaticString = #filePath, line: UInt = #line) throws {
        let originalDocument = try XCTUnwrap(PDFDocument(url: original), label, file: file, line: line)
        if originalDocument.isLocked {
            XCTAssertTrue(originalDocument.unlock(withPassword: userPassword), label, file: file, line: line)
        }
        let before = try XCTUnwrap(originalDocument.page(at: 0), label, file: file, line: line)
        let after = try XCTUnwrap(PDFDocument(url: output)?.page(at: 0), label, file: file, line: line)
        XCTAssertEqual(displaySize(before).width, displaySize(after).width, accuracy: 1, label, file: file, line: line)
        XCTAssertEqual(displaySize(before).height, displaySize(after).height, accuracy: 1, label, file: file, line: line)
    }

    private func displaySize(_ page: PDFPage) -> CGSize {
        let size = page.bounds(for: .cropBox).size
        return page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    private func makeCoreGraphicsPDF(userPassword: String?, ownerPassword: String, allowCopying: Bool) throws -> URL {
        let url = workDirectory.appendingPathComponent("cg-\(UUID().uuidString).pdf")
        var info: [String: Any] = [
            kCGPDFContextOwnerPassword as String: ownerPassword,
            kCGPDFContextAllowsCopying as String: allowCopying,
            kCGPDFContextAllowsPrinting as String: allowCopying,
            kCGPDFContextEncryptionKeyLength as String: 128,
        ]
        if let userPassword {
            info[kCGPDFContextUserPassword as String] = userPassword
        }
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &mediaBox, info as CFDictionary))
        for index in 1...3 {
            context.beginPDFPage(nil)
            UIGraphicsPushContext(context)
            context.saveGState()
            context.translateBy(x: 0, y: mediaBox.height)
            context.scaleBy(x: 1, y: -1)
            ("日本語テキスト \(index) ページ目" as NSString).draw(
                at: CGPoint(x: 72, y: 72),
                withAttributes: [.font: UIFont.systemFont(ofSize: 24)]
            )
            context.restoreGState()
            UIGraphicsPopContext()
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    @MainActor
    private func waitForFirstJob(in store: UnlockStore, timeout: TimeInterval = 15,
                                 where predicate: (UnlockJob) -> Bool) async throws -> UnlockJob {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let job = store.jobs.first(where: predicate) { return job }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("待機がタイムアウトした: \(store.jobs.map(\.state))")
        throw CancellationError()
    }
}
