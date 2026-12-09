import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var store: UnlockStore
    @State private var isImporterPresented = false
    @State private var isDropTargeted = false
    @State private var passwordTarget: PasswordTarget?

    var body: some View {
        NavigationView {
            List {
                Section {
                    PickerCard(isTargeted: isDropTargeted) { isImporterPresented = true }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                if !store.jobs.isEmpty {
                    Section(header: Text("結果")) {
                        ForEach(store.jobs) { job in
                            JobRow(job: job) { presentPassword(for: job.id) }
                        }
                        .onDelete(perform: store.remove(atOffsets:))
                    }
                }

                Section(header: Text("使い方")) {
                    HelpRow(number: 1, text: "「PDFを選択」からPDFを選びます（複数可）。ファイル App からこの画面へドラッグ＆ドロップするか、共有メニューの「PDFロック解除」で送っても取り込めます。")
                    HelpRow(number: 2, text: "開くのにパスワードが必要なPDFは、そのパスワードを入力します。印刷・コピー・編集の制限だけがかかったPDFは、パスワードなしで解除されます。")
                    HelpRow(number: 3, text: "解除したPDFは「ファイル」App の「このiPad内 › PDFロック解除」に「〜_unlocked.pdf」として保存されます。「共有」「保存」ボタンから他のアプリや iCloud Drive にも送れます。")
                }

                Section {
                    Text("処理はすべてこのiPadの中で行われ、PDFやパスワードが外部に送信されることはありません。開くためのパスワードが分からないPDFは解除できません。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("PDFロック解除")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !store.jobs.isEmpty {
                        Button("一覧を消去") { store.clear() }
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .onDrop(of: [UTType.pdf], isTargeted: $isDropTargeted) { providers in
            store.importDropped(providers)
        }
        .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result {
                store.importFiles(urls)
            }
        }
        .onOpenURL { url in
            store.importFiles([url])
        }
        .onReceive(store.passwordNeeded) { id in
            if passwordTarget == nil {
                presentPassword(for: id)
            }
        }
        .sheet(item: $passwordTarget, onDismiss: presentNextPasswordPrompt) { target in
            PasswordSheet(jobID: target.jobID)
                .environmentObject(store)
        }
    }

    private func presentPassword(for id: UUID) {
        store.markPrompted(id)
        passwordTarget = PasswordTarget(jobID: id)
    }

    /// 複数のファイルでパスワードが必要なとき、順番に入力画面を出す
    private func presentNextPasswordPrompt() {
        if let next = store.jobs.last(where: { $0.isAwaitingPassword && !$0.hasPrompted }) {
            presentPassword(for: next.id)
        }
    }
}

private struct PasswordTarget: Identifiable {
    let id = UUID()
    let jobID: UUID
}

private struct PickerCard: View {
    var isTargeted: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 12) {
                Image(systemName: "lock.open.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text("PDFを選択")
                    .font(.title2.bold())
                    .foregroundColor(.primary)
                Text("パスワード付きのPDFを選ぶと、ロックを外したPDFを作ります。\nここへドラッグ＆ドロップすることもできます。")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
            .padding(.horizontal, 16)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(isTargeted ? Color.accentColor.opacity(0.15) : Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .foregroundColor(isTargeted ? .accentColor : Color(.separator))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("ファイル App が開きます")
    }
}

private struct HelpRow: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.bold())
                .foregroundColor(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor))
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}
