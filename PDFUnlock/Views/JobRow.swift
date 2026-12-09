import SwiftUI

struct JobRow: View {
    let job: UnlockJob
    var onEnterPassword: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        HStack(spacing: 12) {
            statusIcon
                .font(.title2)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 4) {
                Text(job.fileName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(statusText)
                    .font(.footnote)
                    .foregroundColor(statusColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)
            actions
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch job.state {
        case .processing:
            ProgressView()
        case .needsPassword:
            Image(systemName: "lock.fill").foregroundColor(.orange)
        case .unlocked:
            Image(systemName: "lock.open.fill").foregroundColor(.green)
        case .notProtected:
            Image(systemName: "doc.text").foregroundColor(.secondary)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.red)
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch job.state {
        case .needsPassword:
            Button("パスワード入力", action: onEnterPassword)
                .buttonStyle(.borderedProminent)
        case let .unlocked(output, _, _, _):
            HStack(spacing: 8) {
                actionButton("表示", systemImage: "eye") { Presenter.preview(output) }
                actionButton("共有", systemImage: "square.and.arrow.up") { Presenter.share(output) }
                actionButton("保存", systemImage: "folder") { Presenter.saveToFiles(output) }
            }
        default:
            EmptyView()
        }
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if horizontalSizeClass == .compact {
                Image(systemName: systemImage)
            } else {
                Label(title, systemImage: systemImage)
            }
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(title)
    }

    private var statusText: String {
        switch job.state {
        case .processing:
            return "処理中…"
        case let .needsPassword(wrongAttempt):
            return wrongAttempt ? "パスワードが違います" : "開くためのパスワードが必要です"
        case let .unlocked(output, protection, method, pageCount):
            var text = protection == .openPassword ? "閲覧パスワードを解除しました" : "印刷・コピー・編集の制限を解除しました"
            text += "（\(pageCount)ページ）→ \(output.lastPathComponent)"
            switch method {
            case .rewrite: break
            case .pageCopy: text += "\n※ しおり（目次）は引き継がれていません"
            case .redraw: text += "\n※ 注釈・リンク・入力フォームは引き継がれていません"
            }
            return text
        case .notProtected:
            return "このPDFにはロックがかかっていません"
        case let .failed(message):
            return message
        }
    }

    private var statusColor: Color {
        switch job.state {
        case .needsPassword(wrongAttempt: true), .failed:
            return .red
        default:
            return .secondary
        }
    }
}
