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
            guard document.unlock(withPassword: password) else { throw UnlockError.incorrectPassword }
        case .permissionsOnly:
            // 権限パスワードが分かっていれば使う（分からなくても解除はできる）
            if let password, !password.isEmpty {
                _ = document.unlock(withPassword: password)
            }
        }

        let pageCount = document.pageCount
        let fileManager = FileManager.default
        let workDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("PDFUnlock-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workDirectory) }

        for method in UnlockMethod.allCases {
            let candidate = workDirectory.appendingPathComponent("\(method.rawValue).pdf")
            guard write(document, using: method, to: candidate),
                  isUnprotectedPDF(at: candidate, expectedPageCount: pageCount)
            else { continue }

            if fileManager.fileExists(atPath: output.path) {
                try fileManager.removeItem(at: output)
            }
            try fileManager.moveItem(at: candidate, to: output)
            return .unlocked(protection: protection, method: method, pageCount: pageCount)
        }
        throw UnlockError.writeFailed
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
        guard let context = CGContext(url as CFURL, mediaBox: nil, info as CFDictionary) else { return false }

        for index in 0..<document.pageCount {
            guard let page = document.page(at: index)?.pageRef else {
                context.closePDF()
                return false
            }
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
