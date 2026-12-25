import SwiftData
import SwiftUI

@main
struct ScrollaApp: App {
    let modelContainer: ModelContainer

    init() {
        let schema = Schema([
            Book.self,
            BookGroup.self,
            Bookmark.self,
            ReadingHighlight.self,
            ReadingSession.self,
            BookSource.self,
            BookList.self,
            BookListItem.self,
            ReplaceRule.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            modelContainer = try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("Failed to initialize SwiftData ModelContainer: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onOpenURL { url in
                    handleIncomingFile(url: url)
                }
        }
        .modelContainer(modelContainer)
    }

    @MainActor
    private func handleIncomingFile(url: URL) {
        let ext = url.pathExtension.lowercased()
        guard ext == "epub" || ext == "txt" else { return }
        do {
            let imported = ext == "txt"
                ? try TXTParserService.importTXT(from: url)
                : try EPUBParserService.importEPUB(from: url)
            let book = Book(
                id: imported.bookId,
                title: imported.parsed.metadata.title,
                author: imported.parsed.metadata.author,
                bookDescription: imported.parsed.metadata.description,
                folderRelativePath: imported.folderRelativePath,
                coverRelativePath: imported.parsed.metadata.coverRelativePath,
                fileFormat: ext,
                fileSize: imported.fileSize,
                totalChapters: imported.parsed.chapters.count
            )
            modelContainer.mainContext.insert(book)
        } catch {
            // Silently ignore malformed external file drops
        }
    }
}
