import CoreGraphics
import Foundation
import PDFKit

/// ロック解除で起こり得るエラー
enum UnlockError: LocalizedError, Equatable {
    case unreadable
    case passwordRequired
    case incorrectPassword
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "PDFとして読み込めませんでした。ファイルが壊れているか、PDFではない可能性があります。"
        case .passwordRequired:
            return "このPDFを開くにはパスワードが必要です。"
        case .incorrectPassword:
            return "パスワードが違います。"
        case .writeFailed:
            return "ロックを外したPDFを書き出せませんでした。"
        }
    }
}

/// PDF にかかっている保護の種類
enum PDFProtection: Equatable {
    /// 保護なし
    case none
    /// 権限パスワードのみ（開けるが、印刷・コピー・編集などが制限されている）
    case permissionsOnly
    /// 閲覧パスワード（開くのにパスワードが必要）
    case openPassword
}

/// 保護のない PDF を書き出す方法。上から順に試し、検証に通った最初のものを使う。
enum UnlockMethod: String, CaseIterable {
    /// PDFKit でそのまま保存し直す。注釈・リンク・しおりなどがそのまま残る。
    case rewrite
    /// 全ページを新しい文書へコピーして保存する。しおり（目次）は残らない。
    case pageCopy
    /// ページの内容を新しい PDF に描き直す（最終手段）。注釈・リンク・フォームは残らない。
    case redraw
}

enum UnlockOutcome: Equatable {
    /// もともと保護されていなかった（ファイルは書き出さない）
    case notProtected
    /// 保護を外して書き出した
    case unlocked(protection: PDFProtection, method: UnlockMethod, pageCount: Int)
}

/// PDF のパスワード・制限を外す処理。UI に依存しないので、どのスレッドから呼んでもよい。
enum PDFUnlocker {
    static func protection(of url: URL) throws -> PDFProtection {
        guard let document = PDFDocument(url: url) else { throw UnlockError.unreadable }
        return protection(of: document)
    }

    static func protection(of document: PDFDocument) -> PDFProtection {
        if document.isLocked { return .openPassword }
        return document.isEncrypted ? .permissionsOnly : .none
    }

    /// `input` の保護を外し、暗号化されていない PDF を `output` に書き出す。
    ///
    /// - 閲覧パスワード付きの PDF は `password` が必須（閲覧パスワード・権限パスワードのどちらでも開ける）。
    /// - 権限パスワードだけの PDF は、パスワードなしで制限を外せる。
    /// - 保護のない PDF は何も書き出さず `.notProtected` を返す。
    static func unlock(_ input: URL, password: String?, to output: URL) throws -> UnlockOutcome {
        guard let document = PDFDocument(url: input) else { throw UnlockError.unreadable }

        let protection = protection(of: document)
        switch protection {
        case .none:
            return .notProtected
        case .openPassword:
            guard let password, !password.isEmpty else { throw UnlockError.passwordRequired }
            if !passwordVariants(password).contains(where: { document.unlock(withPassword: $0) }) {
                // PDFKit が受け付けない文字（日本語など）のパスワードは、CoreGraphics にバイト列で直接渡して試す。
                // この経路ではページの内容を描き直して書き出す（注釈・リンクは残らない）。
                guard let cgDocument = CGPDFDocument(input as CFURL), unlock(cgDocument, password: password) else {
                    throw UnlockError.incorrectPassword
                }
                let pages = (0..<cgDocument.numberOfPages).compactMap { cgDocument.page(at: $0 + 1) }
                return try writeVerified(protection: protection, pageCount: pages.count, to: output, attempts: [
                    (.redraw, { writeRedrawn(pages: pages, info: [:], to: $0) }),
                ])
            }
        case .permissionsOnly:
            // 権限パスワードが分かっていれば使う（分からなくても解除はできる）
            if let password, !password.isEmpty {
                _ = passwordVariants(password).contains(where: { document.unlock(withPassword: $0) })
            }
        }

        return try writeVerified(
            protection: protection,
            pageCount: document.pageCount,
            to: output,
            attempts: UnlockMethod.allCases.map { method -> (UnlockMethod, (URL) -> Bool) in
                (method, { write(document, using: method, to: $0) })
            }
        )
    }

    /// 書き出し方法を順に試し、検証に通った最初の結果を `output` に置く。
    private static func writeVerified(
        protection: PDFProtection,
        pageCount: Int,
        to output: URL,
        attempts: [(UnlockMethod, (URL) -> Bool)]
    ) throws -> UnlockOutcome {
        let fileManager = FileManager.default
        let workDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("PDFUnlock-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workDirectory) }

        for (method, write) in attempts {
            let candidate = workDirectory.appendingPathComponent("\(method.rawValue).pdf")
            guard write(candidate), isUnprotectedPDF(at: candidate, expectedPageCount: pageCount) else { continue }

            if fileManager.fileExists(atPath: output.path) {
                try fileManager.removeItem(at: output)
            }
            try fileManager.moveItem(at: candidate, to: output)
            return .unlocked(protection: protection, method: method, pageCount: pageCount)
        }
        throw UnlockError.writeFailed
    }

    /// PDFKit に渡すパスワードの候補。
    /// PDFKit は文字列を Latin-1 系の 1 バイト文字として扱うことがあるため、
    /// UTF-8（AES-256 の規格）と Shift_JIS（古い日本語ソフト）のバイト列を 1 バイト文字に読み替えたものも試す。
    static func passwordVariants(_ password: String) -> [String] {
        var variants = [password]
        for encoding in [String.Encoding.utf8, .shiftJIS] {
            if let data = password.data(using: encoding),
               let reinterpreted = String(data: data, encoding: .isoLatin1),
               !variants.contains(reinterpreted) {
                variants.append(reinterpreted)
            }
        }
        return variants
    }

    /// CoreGraphics でパスワードをバイト列（UTF-8、Shift_JIS の順）として試す。
    static func unlock(_ document: CGPDFDocument, password: String) -> Bool {
        if document.isUnlocked { return true }
        for encoding in [String.Encoding.utf8, .shiftJIS] {
            guard let data = password.data(using: encoding) else { continue }
            let bytes = Array(data) + [0]
            let unlocked = bytes.withUnsafeBufferPointer { buffer in
                buffer.withMemoryRebound(to: CChar.self) { document.unlockWithPassword($0.baseAddress!) }
            }
            if unlocked { return true }
        }
        return false
    }

    /// 書き出した PDF が「暗号化されておらず、ページ数も元と同じ」かを読み直して確認する。
    static func isUnprotectedPDF(at url: URL, expectedPageCount: Int) -> Bool {
        guard let check = PDFDocument(url: url) else { return false }
        return !check.isEncrypted && !check.isLocked && check.pageCount == expectedPageCount
    }

    /// `document`（ロック解除済み）を指定の方法で書き出す。
    static func write(_ document: PDFDocument, using method: UnlockMethod, to url: URL) -> Bool {
        switch method {
        case .rewrite:
            // 暗号化オプションを渡さずに保存すると、暗号化なしの PDF になる
            return document.write(to: url)
        case .pageCopy:
            return writePageCopies(of: document, to: url)
        case .redraw:
            return writeRedrawn(document, to: url)
        }
    }

    private static func writePageCopies(of document: PDFDocument, to url: URL) -> Bool {
        let copy = PDFDocument()
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index)?.copy() as? PDFPage else { return false }
            copy.insert(page, at: copy.pageCount)
        }
        if let attributes = document.documentAttributes {
            copy.documentAttributes = attributes
        }
        return copy.write(to: url)
    }

    private static func writeRedrawn(_ document: PDFDocument, to url: URL) -> Bool {
        var info: [String: Any] = [:]
        if let attributes = document.documentAttributes {
            if let title = attributes[PDFDocumentAttribute.titleAttribute] { info[kCGPDFContextTitle as String] = title }
            if let author = attributes[PDFDocumentAttribute.authorAttribute] { info[kCGPDFContextAuthor as String] = author }
        }
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0)?.pageRef }
        guard pages.count == document.pageCount else { return false }
        return writeRedrawn(pages: pages, info: info, to: url)
    }

    private static func writeRedrawn(pages: [CGPDFPage], info: [String: Any], to url: URL) -> Bool {
        guard let context = CGContext(url as CFURL, mediaBox: nil, info as CFDictionary) else { return false }

        for page in pages {
            let box = CGPDFBox.cropBox
            let boxRect = page.getBoxRect(box)
            let rotation = ((Int(page.rotationAngle) % 360) + 360) % 360
            let size = rotation % 180 == 0
                ? boxRect.size
                : CGSize(width: boxRect.height, height: boxRect.width)
            var mediaBox = CGRect(origin: .zero, size: size)

            context.beginPage(mediaBox: &mediaBox)
            context.saveGState()
            // ページの回転（/Rotate）を反映した向きで描く
            context.concatenate(page.getDrawingTransform(box, rect: mediaBox, rotate: 0, preserveAspectRatio: true))
            context.clip(to: boxRect)
            context.drawPDFPage(page)
            context.restoreGState()
            context.endPage()
        }
        context.closePDF()
        return true
    }
}
