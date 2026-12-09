import QuickLook
import UIKit

/// 共有シート・ファイル保存・プレビューを UIKit で表示する
@MainActor
enum Presenter {
    static func share(_ url: URL) {
        present(UIActivityViewController(activityItems: [url], applicationActivities: nil))
    }

    /// 「ファイル」App の好きな場所（iCloud Drive など）へコピーして保存する
    static func saveToFiles(_ url: URL) {
        present(UIDocumentPickerViewController(forExporting: [url], asCopy: true))
    }

    static func preview(_ url: URL) {
        present(SingleFilePreviewController(url: url))
    }

    private static func present(_ controller: UIViewController) {
        guard let top = topViewController() else { return }
        // iPad ではポップオーバー表示になるため、表示位置を指定する（未指定だとクラッシュする）
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

private final class SingleFilePreviewController: QLPreviewController, QLPreviewControllerDataSource {
    private let url: URL

    init(url: URL) {
        self.url = url
        super.init(nibName: nil, bundle: nil)
        dataSource = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
}
