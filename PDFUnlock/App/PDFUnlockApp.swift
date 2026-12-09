import SwiftUI

@main
struct PDFUnlockApp: App {
    @StateObject private var store = UnlockStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
        }
    }
}
