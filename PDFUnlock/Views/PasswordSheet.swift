import SwiftUI

/// 閲覧パスワードの入力画面。解除に成功するまで閉じずに、その場で再入力できる。
struct PasswordSheet: View {
    @EnvironmentObject private var store: UnlockStore
    @Environment(\.dismiss) private var dismiss

    let jobID: UUID

    @State private var password = ""
    @State private var hasSubmitted = false
    @State private var isRevealed = false
    @FocusState private var isFieldFocused: Bool

    private var job: UnlockJob? { store.job(withID: jobID) }

    private var isProcessing: Bool { job?.state == .processing }

    private var showsWrongPassword: Bool {
        hasSubmitted && job?.state == .needsPassword(wrongAttempt: true)
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Label {
                        Text(job?.fileName ?? "")
                            .lineLimit(2)
                            .truncationMode(.middle)
                    } icon: {
                        Image(systemName: "lock.doc.fill").foregroundColor(.orange)
                    }
                }

                Section(footer: Text("PDFの作成者が設定した「開くためのパスワード」を入力してください。権限（編集用）パスワードでも開けます。パスワードは保存・送信されません。")) {
                    HStack {
                        Group {
                            if isRevealed {
                                TextField("パスワード", text: $password)
                            } else {
                                SecureField("パスワード", text: $password)
                            }
                        }
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .focused($isFieldFocused)
                        .submitLabel(.done)
                        .onSubmit(submit)
                        .disabled(isProcessing)

                        Button {
                            isRevealed.toggle()
                            isFieldFocused = true
                        } label: {
                            Image(systemName: isRevealed ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(isRevealed ? "パスワードを隠す" : "パスワードを表示")
                    }

                    if showsWrongPassword {
                        Label("パスワードが違います。もう一度入力してください。", systemImage: "xmark.octagon.fill")
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                }

                Section {
                    Button(action: submit) {
                        HStack {
                            Spacer()
                            if isProcessing {
                                ProgressView()
                            } else {
                                Text("ロックを解除").bold()
                            }
                            Spacer()
                        }
                    }
                    .disabled(password.isEmpty || isProcessing)
                }
            }
            .navigationTitle("パスワード入力")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { isFieldFocused = true }
            }
            .onChange(of: job?.state) { state in
                guard let state else {
                    dismiss() // 一覧から消された
                    return
                }
                guard hasSubmitted else { return }
                switch state {
                case .processing:
                    break
                case .needsPassword:
                    password = ""
                    isFieldFocused = true
                default:
                    dismiss() // 解除できた（またはエラーで一覧に表示）
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func submit() {
        guard !password.isEmpty, !isProcessing else { return }
        hasSubmitted = true
        store.submitPassword(password, for: jobID)
    }
}
