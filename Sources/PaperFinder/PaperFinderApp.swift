import SwiftUI

@main
struct PaperFinderApp: App {
    @StateObject private var model = FinderModel()
    @StateObject private var brand = BrandStore.shared
    @StateObject private var library = LibraryStore.shared

    var body: some Scene {
        MenuBarExtra {
            ContentView()
                .environmentObject(model)
                .environmentObject(brand)
                .environmentObject(library)
        } label: {
            HStack(spacing: 4) {
                BrandImage.make(brand.kit.app.menuBarIcon, points: 16)
                if !brand.kit.app.menuBarTitle.isEmpty {
                    Text(brand.kit.app.menuBarTitle)
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
