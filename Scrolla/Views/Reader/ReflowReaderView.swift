import SwiftUI
import UIKit

struct ReflowReaderView: UIViewControllerRepresentable {
    let chapters: [EPUBChapter]
    let currentChapterIndex: Int
    let initialParagraphIndex: Int
    let settings: ReaderSettings
    let palette: ThemePalette
    let highlightedParagraphIndex: Int?
    let locateTrigger: UUID?
    let onTapCenter: () -> Void
    let onChapterChanged: (Int) -> Void
    let onVisibleParagraphChanged: (Int) -> Void
    let onParagraphTapped: (Int) -> Void
    let onHighlightText: (Int, String) -> Void
    let onBlockAdText: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> ReflowHostViewController {
        let vc = ReflowHostViewController()
        vc.coordinator = context.coordinator
        vc.update(
            chapters: chapters,
            chapterIndex: currentChapterIndex,
            initialParagraphIndex: initialParagraphIndex,
            settings: settings,
            palette: palette,
            highlightedParagraphIndex: highlightedParagraphIndex,
            locateTrigger: locateTrigger
        )
        return vc
    }

    func updateUIViewController(_ uiViewController: ReflowHostViewController, context: Context) {
        context.coordinator.parent = self
        uiViewController.update(
            chapters: chapters,
            chapterIndex: currentChapterIndex,
            initialParagraphIndex: initialParagraphIndex,
            settings: settings,
            palette: palette,
            highlightedParagraphIndex: highlightedParagraphIndex,
            locateTrigger: locateTrigger
        )
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: ReflowReaderView

        init(parent: ReflowReaderView) {
            self.parent = parent
        }

        func handleCenterTap() { parent.onTapCenter() }
        func handleChapterChanged(_ newIndex: Int) { parent.onChapterChanged(newIndex) }
        func handleVisibleParagraphChanged(_ paraIndex: Int) { parent.onVisibleParagraphChanged(paraIndex) }
        func handleParagraphTap(_ index: Int) { parent.onParagraphTapped(index) }
        func handleHighlight(_ paragraphIndex: Int, _ text: String) { parent.onHighlightText(paragraphIndex, text) }
        func handleBlockAdText(_ text: String) { parent.onBlockAdText(text) }
    }
}

private struct ChapterLayout {
    let attributedText: NSAttributedString
    let paragraphRanges: [NSRange]
    let pageRanges: [NSRange]
}

@MainActor
final class ReflowHostViewController: UIViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UITextViewDelegate, UIGestureRecognizerDelegate {
    weak var coordinator: ReflowReaderView.Coordinator?

    private var chapters: [EPUBChapter] = []
    private var currentChapterIndex: Int = 0
    private var currentPageIndex: Int = 0
    private var currentPalette: ThemePalette?
    private var currentPageTurnMode: PageTurnMode = .slide
    private var currentTapZoneMode: TapZoneMode = .threeZone
    private var highlightedParagraphIndex: Int?

    private var lastLayoutSize: CGSize = .zero
    private var lastStyleSignature: String = ""
    private var lastLocateTrigger: UUID?
    private var lastContentSignature: String = ""
    private var hasAppliedInitialParagraph = false
    private var layoutCache: [Int: ChapterLayout] = [:]
    private var isProgrammaticScroll = false

    // Cached typography attributes per styleSignature to avoid per-cell allocations
    private var cachedTitleFont: UIFont = UIFont.systemFont(ofSize: 24, weight: .semibold)
    private var cachedBodyFont: UIFont = UIFont.systemFont(ofSize: 19)
    private var cachedTitleStyle: NSParagraphStyle = NSParagraphStyle()
    private var cachedBodyStyle: NSParagraphStyle = NSParagraphStyle()

    // Continuous multi-chapter scroll mode view (single UITextView for native cross-paragraph selection)
    private struct ScrollChapterSlice {
        let chapterIndex: Int
        let chapterRange: NSRange
        let titleLocation: Int
        let paragraphRanges: [NSRange]
    }

    private var scrollLoadedChapters: [ScrollChapterSlice] = []
    private var loadedChapterSignatures: [Int: String] = [:]
    private var pendingScrollChapterIndex: Int?
    private var lastScrollProbeY: CGFloat = -.greatestFiniteMagnitude
    private lazy var scrollTextView: UITextView = {
        let tv = UITextView(usingTextLayoutManager: false)
        tv.isEditable = false
        tv.isSelectable = true
        tv.alwaysBounceVertical = true
        tv.showsVerticalScrollIndicator = true
        tv.textContainer.lineFragmentPadding = 0
        tv.layoutManager.allowsNonContiguousLayout = false
        tv.delegate = self
        tv.translatesAutoresizingMaskIntoConstraints = false
        return tv
    }()

    // Paged mode controller
    private var pageViewController: UIPageViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        guard size != lastLayoutSize, size.width > 40, size.height > 80 else { return }
        lastLayoutSize = size
        layoutCache.removeAll()
        if currentPageTurnMode != .scroll {
            if let layout = layoutForChapter(currentChapterIndex) {
                currentPageIndex = max(0, min(currentPageIndex, max(0, layout.pageRanges.count - 1)))
            }
            refreshCurrentVisiblePage()
        }
    }

    func update(
        chapters: [EPUBChapter],
        chapterIndex: Int,
        initialParagraphIndex: Int,
        settings: ReaderSettings,
        palette: ThemePalette,
        highlightedParagraphIndex: Int?,
        locateTrigger: UUID?
    ) {
        let effectiveRequestedChapter: Int
        var isScrollTriggeredCatchup = false
        if settings.pageTurnMode == .scroll, let pending = pendingScrollChapterIndex {
            if chapterIndex == pending {
                pendingScrollChapterIndex = nil
                effectiveRequestedChapter = chapterIndex
                isScrollTriggeredCatchup = true
            } else {
                // Ignore stale SwiftUI chapterIndex while scroll-triggered chapter change is in flight
                effectiveRequestedChapter = pending
                isScrollTriggeredCatchup = true
            }
        } else {
            effectiveRequestedChapter = chapterIndex
        }

        let prevParaCount = chapters.indices.contains(effectiveRequestedChapter - 1) ? chapters[effectiveRequestedChapter - 1].paragraphs.count : 0
        let currentParaCount = chapters.indices.contains(effectiveRequestedChapter) ? chapters[effectiveRequestedChapter].paragraphs.count : 0
        let nextParaCount = chapters.indices.contains(effectiveRequestedChapter + 1) ? chapters[effectiveRequestedChapter + 1].paragraphs.count : 0
        let contentSignature = "\(chapters.count)|\(chapters.first?.id ?? "")|\(prevParaCount)|\(currentParaCount)|\(chapters.indices.contains(effectiveRequestedChapter) ? (chapters[effectiveRequestedChapter].paragraphs.first?.hashValue ?? 0) : 0)|\(nextParaCount)"
        let chaptersChanged = self.lastContentSignature != contentSignature
        let chapterIndexChanged = self.currentChapterIndex != effectiveRequestedChapter
        let modeChanged = self.currentPageTurnMode != settings.pageTurnMode
        let highlightChanged = self.highlightedParagraphIndex != highlightedParagraphIndex
        let locateTriggered = locateTrigger != nil && self.lastLocateTrigger != locateTrigger
        let styleSignature = "\(settings.fontSize)|\(settings.lineSpacing)|\(settings.paragraphSpacing)|\(settings.firstLineIndent)|\(settings.horizontalMargin)|\(settings.verticalMargin)|\(settings.fontFamily.rawValue)|\(palette.isDark)|\(settings.theme.rawValue)"
        let styleChanged = self.lastStyleSignature != styleSignature

        guard chaptersChanged || chapterIndexChanged || modeChanged || highlightChanged || styleChanged || locateTriggered else {
            return
        }

        self.lastLocateTrigger = locateTrigger
        self.lastContentSignature = contentSignature

        if chaptersChanged || styleChanged {
            layoutCache.removeAll()
        }
        if styleChanged || lastStyleSignature.isEmpty {
            rebuildCachedTypography(settings: settings)
        }

        let previousHighlight = self.highlightedParagraphIndex
        self.chapters = chapters
        self.currentChapterIndex = max(0, min(effectiveRequestedChapter, max(0, chapters.count - 1)))
        self.currentPalette = palette
        self.currentPageTurnMode = settings.pageTurnMode
        self.currentTapZoneMode = settings.tapZoneMode
        self.highlightedParagraphIndex = highlightedParagraphIndex
        self.lastStyleSignature = styleSignature

        view.backgroundColor = palette.uiBackground

        let shouldRestoreInitial = !hasAppliedInitialParagraph && initialParagraphIndex > 0 && currentParaCount > 0
        if shouldRestoreInitial {
            hasAppliedInitialParagraph = true
        }

        if settings.pageTurnMode == .scroll {
            teardownPageController()
            if modeChanged || styleChanged {
                loadedChapterSignatures.removeAll()
            }
            setupScrollMode(
                needsReload: chaptersChanged || modeChanged || styleChanged,
                chapterChanged: chapterIndexChanged,
                scrollToChapterStart: chapterIndexChanged && !isScrollTriggeredCatchup,
                previousHighlight: previousHighlight,
                highlightChanged: highlightChanged,
                scrollToHighlight: locateTriggered,
                initialParagraphIndex: shouldRestoreInitial ? initialParagraphIndex : nil,
                settings: settings,
                palette: palette
            )
        } else {
            teardownScrollMode()
            if modeChanged || pageViewController == nil {
                setupPageController(mode: settings.pageTurnMode)
            }
            if chapterIndexChanged {
                currentPageIndex = 0
            }
            let targetPara = locateTriggered ? highlightedParagraphIndex : (shouldRestoreInitial ? initialParagraphIndex : nil)
            if let idx = targetPara,
               let layout = layoutForChapter(currentChapterIndex),
               layout.paragraphRanges.indices.contains(idx) {
                let targetLoc = layout.paragraphRanges[idx].location
                if let targetPage = layout.pageRanges.firstIndex(where: { NSLocationInRange(targetLoc, $0) }) {
                    currentPageIndex = targetPage
                }
            }
            if let layout = layoutForChapter(currentChapterIndex) {
                currentPageIndex = max(0, min(currentPageIndex, max(0, layout.pageRanges.count - 1)))
            }
            refreshCurrentVisiblePage()
        }
    }

    private func teardownScrollMode() {
        scrollTextView.removeFromSuperview()
        scrollLoadedChapters.removeAll()
        loadedChapterSignatures.removeAll()
        pendingScrollChapterIndex = nil
        lastScrollProbeY = -.greatestFiniteMagnitude
    }

    private func scrollToTopOfChapter() {
        isProgrammaticScroll = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.scrollTextView.window != nil else {
                self.isProgrammaticScroll = false
                return
            }
            self.scrollTextView.layoutIfNeeded()
            let topY = -self.scrollTextView.adjustedContentInset.top
            self.scrollTextView.setContentOffset(CGPoint(x: 0, y: topY), animated: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.isProgrammaticScroll = false
            }
        }
    }

    private func scrollToTextRange(_ range: NSRange, centered: Bool, animated: Bool) {
        isProgrammaticScroll = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.scrollTextView.window != nil else {
                self?.isProgrammaticScroll = false
                return
            }
            self.scrollTextView.layoutIfNeeded()
            let tv = self.scrollTextView
            let fullLen = tv.textStorage.length
            guard range.location < fullLen else {
                self.isProgrammaticScroll = false
                return
            }
            let safeRange = NSRange(location: range.location, length: min(range.length, fullLen - range.location))
            tv.layoutManager.ensureLayout(for: tv.textContainer)
            tv.layoutIfNeeded()
            let glyphRange = tv.layoutManager.glyphRange(forCharacterRange: safeRange, actualCharacterRange: nil)
            let rect = tv.layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let rawY = rect.origin.y + tv.textContainerInset.top
            let maxOffsetY = max(-tv.adjustedContentInset.top, tv.contentSize.height - tv.bounds.height + tv.adjustedContentInset.bottom)
            let targetY: CGFloat
            if centered {
                let centeredY = rawY - (tv.bounds.height - rect.height) * 0.45
                targetY = min(max(-tv.adjustedContentInset.top, centeredY), maxOffsetY)
            } else {
                targetY = min(max(-tv.adjustedContentInset.top, rawY - tv.adjustedContentInset.top), maxOffsetY)
            }
            tv.setContentOffset(CGPoint(x: 0, y: targetY), animated: animated)
            DispatchQueue.main.asyncAfter(deadline: .now() + (animated ? 0.3 : 0.1)) { [weak self] in
                self?.isProgrammaticScroll = false
            }
        }
    }

    private func rebuildCachedTypography(settings: ReaderSettings) {
        cachedTitleFont = UIFont.systemFont(ofSize: settings.fontSize + 5, weight: .semibold)
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.lineSpacing = settings.lineSpacing
        titleStyle.paragraphSpacing = settings.paragraphSpacing * 1.4
        cachedTitleStyle = titleStyle

        cachedBodyFont = settings.fontFamily.uiFont(size: settings.fontSize)
        let bodyStyle = NSMutableParagraphStyle()
        bodyStyle.lineSpacing = settings.lineSpacing
        bodyStyle.paragraphSpacing = settings.paragraphSpacing
        bodyStyle.alignment = .justified
        if settings.firstLineIndent {
            bodyStyle.firstLineHeadIndent = settings.fontSize * 2
        }
        cachedBodyStyle = bodyStyle
    }

    // MARK: - Continuous Multi-Chapter Scroll Mode Helpers

    private func chapterContentSignature(for idx: Int) -> String {
        guard chapters.indices.contains(idx) else { return "" }
        let paras = chapters[idx].paragraphs
        return "\(paras.count)|\(paras.first?.hashValue ?? 0)"
    }

    private func setupScrollMode(
        needsReload: Bool,
        chapterChanged: Bool,
        scrollToChapterStart: Bool,
        previousHighlight: Int?,
        highlightChanged: Bool,
        scrollToHighlight: Bool,
        initialParagraphIndex: Int?,
        settings: ReaderSettings,
        palette: ThemePalette
    ) {
        let justAdded = scrollTextView.superview == nil
        if justAdded {
            view.addSubview(scrollTextView)
            NSLayoutConstraint.activate([
                scrollTextView.topAnchor.constraint(equalTo: view.topAnchor),
                scrollTextView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                scrollTextView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scrollTextView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
            ])
        }
        scrollTextView.backgroundColor = palette.uiBackground
        scrollTextView.textContainerInset = UIEdgeInsets(
            top: 8,
            left: settings.horizontalMargin,
            bottom: 64,
            right: settings.horizontalMargin
        )

        let currentChapSig = chapterContentSignature(for: currentChapterIndex)
        let currentChapterAlreadyLoaded = scrollLoadedChapters.contains { $0.chapterIndex == currentChapterIndex }
        let styleChanged = justAdded || (loadedChapterSignatures.isEmpty && !scrollLoadedChapters.isEmpty)
        let needsFullRebuild = justAdded || !currentChapterAlreadyLoaded || styleChanged || (loadedChapterSignatures[currentChapterIndex] != currentChapSig) || (needsReload && !chapterChanged && !currentChapterAlreadyLoaded)

        if needsFullRebuild {
            isProgrammaticScroll = true
            rebuildScrollTextContent(startingAt: currentChapterIndex, settings: settings, palette: palette)
        } else {
            if chapterChanged || needsReload {
                appendNextChapterIfNeeded(settings: settings, palette: palette)
            }
            if highlightChanged {
                applyScrollHighlight(
                    chapterIndex: currentChapterIndex,
                    previous: previousHighlight,
                    current: highlightedParagraphIndex,
                    palette: palette
                )
            }
        }

        if let initialPara = initialParagraphIndex,
           let slice = scrollLoadedChapters.first(where: { $0.chapterIndex == currentChapterIndex }),
           slice.paragraphRanges.indices.contains(initialPara) {
            if initialPara > 0 {
                scrollToTextRange(slice.paragraphRanges[initialPara], centered: false, animated: false)
            } else if slice.titleLocation == 0 {
                scrollToTopOfChapter()
            } else {
                scrollToTextRange(NSRange(location: slice.titleLocation, length: 1), centered: false, animated: false)
            }
        } else if (needsFullRebuild || scrollToChapterStart) && !scrollToHighlight,
                  let slice = scrollLoadedChapters.first(where: { $0.chapterIndex == currentChapterIndex }) {
            if slice.titleLocation == 0 {
                scrollToTopOfChapter()
            } else {
                scrollToTextRange(NSRange(location: slice.titleLocation, length: 1), centered: false, animated: false)
            }
        } else if needsFullRebuild {
            DispatchQueue.main.async { [weak self] in
                self?.isProgrammaticScroll = false
            }
        }

        if scrollToHighlight,
           let paraIdx = highlightedParagraphIndex,
           let slice = scrollLoadedChapters.first(where: { $0.chapterIndex == currentChapterIndex }),
           slice.paragraphRanges.indices.contains(paraIdx) {
            scrollToTextRange(slice.paragraphRanges[paraIdx], centered: true, animated: true)
        }
    }

    private func buildAttributedChapter(
        chapterIdx: Int,
        includeLeadingDivider: Bool,
        settings: ReaderSettings,
        palette: ThemePalette
    ) -> (attributed: NSAttributedString, titleOffset: Int, paragraphRanges: [NSRange]) {
        let chapter = chapters[chapterIdx]
        let mutable = NSMutableAttributedString()
        if includeLeadingDivider {
            let divStyle = NSMutableParagraphStyle()
            divStyle.alignment = .center
            divStyle.paragraphSpacingBefore = 28
            divStyle.paragraphSpacing = 18
            mutable.append(NSAttributedString(
                string: "— ❖ —\n",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13, weight: .regular),
                    .foregroundColor: palette.uiText.withAlphaComponent(0.35),
                    .paragraphStyle: divStyle
                ]
            ))
        }

        let titleOffset = mutable.length
        mutable.append(NSAttributedString(
            string: chapter.title + "\n",
            attributes: [
                .font: cachedTitleFont,
                .foregroundColor: palette.uiText,
                .paragraphStyle: cachedTitleStyle
            ]
        ))

        let paragraphsToRender = chapter.paragraphs.isEmpty
            ? ["（正在加载本章内容，若长时间无响应可点击右上角「换源」）"]
            : chapter.paragraphs
        var paragraphRanges: [NSRange] = []
        let activeHighlight = (chapterIdx == currentChapterIndex) ? highlightedParagraphIndex : nil

        for (idx, para) in paragraphsToRender.enumerated() {
            let start = mutable.length
            let suffix = (idx < paragraphsToRender.count - 1) ? "\n" : ""
            var attrs: [NSAttributedString.Key: Any] = [
                .font: cachedBodyFont,
                .foregroundColor: palette.uiText,
                .paragraphStyle: cachedBodyStyle
            ]
            if idx == activeHighlight {
                attrs[.backgroundColor] = palette.highlightBackground
            }
            mutable.append(NSAttributedString(string: para + suffix, attributes: attrs))
            paragraphRanges.append(NSRange(location: start, length: max(1, (para as NSString).length)))
        }
        return (mutable, titleOffset, paragraphRanges)
    }

    private func rebuildScrollTextContent(startingAt startIdx: Int, settings: ReaderSettings, palette: ThemePalette) {
        scrollLoadedChapters.removeAll()
        loadedChapterSignatures.removeAll()
        guard chapters.indices.contains(startIdx) else {
            scrollTextView.attributedText = NSAttributedString()
            return
        }

        let combined = NSMutableAttributedString()
        let first = buildAttributedChapter(chapterIdx: startIdx, includeLeadingDivider: false, settings: settings, palette: palette)
        combined.append(first.attributed)
        scrollLoadedChapters.append(ScrollChapterSlice(
            chapterIndex: startIdx,
            chapterRange: NSRange(location: 0, length: first.attributed.length),
            titleLocation: first.titleOffset,
            paragraphRanges: first.paragraphRanges
        ))
        loadedChapterSignatures[startIdx] = chapterContentSignature(for: startIdx)

        let nextIdx = startIdx + 1
        if chapters.indices.contains(nextIdx), !chapters[nextIdx].paragraphs.isEmpty {
            combined.append(NSAttributedString(string: "\n"))
            let offset = combined.length
            let nextBuilt = buildAttributedChapter(chapterIdx: nextIdx, includeLeadingDivider: true, settings: settings, palette: palette)
            let shiftedParagraphs = nextBuilt.paragraphRanges.map {
                NSRange(location: $0.location + offset, length: $0.length)
            }
            combined.append(nextBuilt.attributed)
            scrollLoadedChapters.append(ScrollChapterSlice(
                chapterIndex: nextIdx,
                chapterRange: NSRange(location: offset, length: nextBuilt.attributed.length),
                titleLocation: offset + nextBuilt.titleOffset,
                paragraphRanges: shiftedParagraphs
            ))
            loadedChapterSignatures[nextIdx] = chapterContentSignature(for: nextIdx)
        }

        scrollTextView.attributedText = combined
        scrollTextView.selectedRange = NSRange(location: 0, length: 0)
    }

    private func prependPreviousChapterIfNeeded(settings: ReaderSettings, palette: ThemePalette) {
        guard let firstSlice = scrollLoadedChapters.first else { return }
        let prevIdx = firstSlice.chapterIndex - 1
        guard prevIdx >= 0,
              chapters.indices.contains(prevIdx),
              !chapters[prevIdx].paragraphs.isEmpty,
              !scrollLoadedChapters.contains(where: { $0.chapterIndex == prevIdx }) else {
            return
        }

        let wasProgrammatic = isProgrammaticScroll
        isProgrammaticScroll = true
        scrollTextView.layoutIfNeeded()
        let oldHeight = scrollTextView.contentSize.height

        let prevBuilt = buildAttributedChapter(chapterIdx: prevIdx, includeLeadingDivider: false, settings: settings, palette: palette)
        let prefix = NSMutableAttributedString(attributedString: prevBuilt.attributed)
        prefix.append(NSAttributedString(string: "\n"))
        let insertedLen = prefix.length

        let storage = scrollTextView.textStorage
        storage.beginEditing()
        storage.insert(prefix, at: 0)
        storage.endEditing()

        var updatedSlices: [ScrollChapterSlice] = [
            ScrollChapterSlice(
                chapterIndex: prevIdx,
                chapterRange: NSRange(location: 0, length: prevBuilt.attributed.length),
                titleLocation: prevBuilt.titleOffset,
                paragraphRanges: prevBuilt.paragraphRanges
            )
        ]
        for slice in scrollLoadedChapters {
            updatedSlices.append(ScrollChapterSlice(
                chapterIndex: slice.chapterIndex,
                chapterRange: NSRange(location: slice.chapterRange.location + insertedLen, length: slice.chapterRange.length),
                titleLocation: slice.titleLocation + insertedLen,
                paragraphRanges: slice.paragraphRanges.map { NSRange(location: $0.location + insertedLen, length: $0.length) }
            ))
        }
        scrollLoadedChapters = updatedSlices
        loadedChapterSignatures[prevIdx] = chapterContentSignature(for: prevIdx)

        scrollTextView.layoutIfNeeded()
        let delta = max(0, scrollTextView.contentSize.height - oldHeight)
        if delta > 0 {
            scrollTextView.setContentOffset(CGPoint(x: 0, y: scrollTextView.contentOffset.y + delta), animated: false)
        }
        lastScrollProbeY = -.greatestFiniteMagnitude
        isProgrammaticScroll = wasProgrammatic
    }

    private func appendNextChapterIfNeeded(settings: ReaderSettings, palette: ThemePalette) {
        guard let lastSlice = scrollLoadedChapters.last else { return }
        let nextIdx = lastSlice.chapterIndex + 1
        guard chapters.indices.contains(nextIdx),
              !chapters[nextIdx].paragraphs.isEmpty,
              !scrollLoadedChapters.contains(where: { $0.chapterIndex == nextIdx }) else {
            return
        }

        let storage = scrollTextView.textStorage
        let nextBuilt = buildAttributedChapter(chapterIdx: nextIdx, includeLeadingDivider: true, settings: settings, palette: palette)
        storage.beginEditing()
        storage.append(NSAttributedString(string: "\n"))
        let offset = storage.length
        storage.append(nextBuilt.attributed)
        storage.endEditing()

        let shiftedParagraphs = nextBuilt.paragraphRanges.map {
            NSRange(location: $0.location + offset, length: $0.length)
        }
        scrollLoadedChapters.append(ScrollChapterSlice(
            chapterIndex: nextIdx,
            chapterRange: NSRange(location: offset, length: nextBuilt.attributed.length),
            titleLocation: offset + nextBuilt.titleOffset,
            paragraphRanges: shiftedParagraphs
        ))
        loadedChapterSignatures[nextIdx] = chapterContentSignature(for: nextIdx)
    }

    private func trimDistantScrollChaptersIfNeeded() {
        guard scrollLoadedChapters.count > 4, !isProgrammaticScroll else { return }
        let keepMin = currentChapterIndex - 1
        let keepMax = currentChapterIndex + 1

        // Trim trailing chapters first (no contentOffset shift needed)
        while let last = scrollLoadedChapters.last, last.chapterIndex > keepMax, scrollLoadedChapters.count > 3 {
            let storage = scrollTextView.textStorage
            let prevEnd = scrollLoadedChapters[scrollLoadedChapters.count - 2].chapterRange
            let deleteStart = prevEnd.location + prevEnd.length
            let deleteLen = storage.length - deleteStart
            if deleteLen > 0, deleteStart >= 0, deleteStart + deleteLen <= storage.length {
                storage.beginEditing()
                storage.deleteCharacters(in: NSRange(location: deleteStart, length: deleteLen))
                storage.endEditing()
            }
            loadedChapterSignatures.removeValue(forKey: last.chapterIndex)
            scrollLoadedChapters.removeLast()
        }

        // Trim leading chapters when scrolling far forward
        if let first = scrollLoadedChapters.first, first.chapterIndex < keepMin, scrollLoadedChapters.count > 3 {
            let nextSlice = scrollLoadedChapters[1]
            let deleteLen = nextSlice.chapterRange.location
            if deleteLen > 0, deleteLen <= scrollTextView.textStorage.length {
                isProgrammaticScroll = true
                scrollTextView.layoutIfNeeded()
                let oldHeight = scrollTextView.contentSize.height

                scrollTextView.textStorage.beginEditing()
                scrollTextView.textStorage.deleteCharacters(in: NSRange(location: 0, length: deleteLen))
                scrollTextView.textStorage.endEditing()

                loadedChapterSignatures.removeValue(forKey: first.chapterIndex)
                scrollLoadedChapters = scrollLoadedChapters.dropFirst().map { slice in
                    ScrollChapterSlice(
                        chapterIndex: slice.chapterIndex,
                        chapterRange: NSRange(location: slice.chapterRange.location - deleteLen, length: slice.chapterRange.length),
                        titleLocation: slice.titleLocation - deleteLen,
                        paragraphRanges: slice.paragraphRanges.map { NSRange(location: $0.location - deleteLen, length: $0.length) }
                    )
                }

                scrollTextView.layoutIfNeeded()
                let delta = max(0, oldHeight - scrollTextView.contentSize.height)
                if delta > 0 {
                    scrollTextView.setContentOffset(CGPoint(x: 0, y: max(-scrollTextView.adjustedContentInset.top, scrollTextView.contentOffset.y - delta)), animated: false)
                }
                lastScrollProbeY = -.greatestFiniteMagnitude
                isProgrammaticScroll = false
            }
        }
    }

    private func applyScrollHighlight(chapterIndex: Int, previous: Int?, current: Int?, palette: ThemePalette) {
        let storage = scrollTextView.textStorage
        let totalLen = storage.length
        guard totalLen > 0 else { return }
        storage.beginEditing()
        storage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: totalLen))
        if let curr = current,
           let slice = scrollLoadedChapters.first(where: { $0.chapterIndex == chapterIndex }),
           slice.paragraphRanges.indices.contains(curr) {
            let r = slice.paragraphRanges[curr]
            if r.location + r.length <= totalLen {
                storage.addAttribute(.backgroundColor, value: palette.highlightBackground, range: r)
            }
        }
        storage.endEditing()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        commitVisibleScrollPosition()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === scrollTextView, !isProgrammaticScroll, !scrollLoadedChapters.isEmpty else { return }

        if scrollLoadedChapters.count > 1 {
            let probeY = max(0, scrollView.contentOffset.y + scrollView.adjustedContentInset.top + 80)
            if abs(probeY - lastScrollProbeY) >= 24 {
                lastScrollProbeY = probeY
                let probePoint = CGPoint(x: scrollTextView.textContainerInset.left + 8, y: probeY)
                let charIdx = scrollTextView.layoutManager.characterIndex(
                    for: probePoint,
                    in: scrollTextView.textContainer,
                    fractionOfDistanceBetweenInsertionPoints: nil
                )

                if let activeSlice = scrollLoadedChapters.first(where: { NSLocationInRange(charIdx, $0.chapterRange) }),
                   activeSlice.chapterIndex != currentChapterIndex {
                    let newIdx = activeSlice.chapterIndex
                    pendingScrollChapterIndex = newIdx
                    currentChapterIndex = newIdx
                    DispatchQueue.main.async { [weak self] in
                        self?.coordinator?.handleChapterChanged(newIdx)
                    }
                }
            }
        }

        let settings = ReaderSettings.shared
        let palette = currentPalette ?? settings.theme.resolvedPalette(colorScheme: .light)
        // Seamless prepend only when user actively scrolls/drags near the top
        if (scrollView.isTracking || scrollView.isDecelerating), scrollView.contentOffset.y <= 180 {
            prependPreviousChapterIfNeeded(settings: settings, palette: palette)
        }
        // Seamless append when approaching bottom of loaded text
        if scrollView.contentOffset.y + scrollView.bounds.height >= scrollView.contentSize.height - 600 {
            appendNextChapterIfNeeded(settings: settings, palette: palette)
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === scrollTextView, !decelerate else { return }
        trimDistantScrollChaptersIfNeeded()
        commitVisibleScrollPosition()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === scrollTextView else { return }
        trimDistantScrollChaptersIfNeeded()
        commitVisibleScrollPosition()
    }

    private func commitVisibleScrollPosition() {
        guard !isProgrammaticScroll,
              let slice = scrollLoadedChapters.first(where: { $0.chapterIndex == currentChapterIndex }) else {
            return
        }
        let probeY = max(0, scrollTextView.contentOffset.y + scrollTextView.adjustedContentInset.top + 24)
        let probePoint = CGPoint(x: scrollTextView.textContainerInset.left + 8, y: probeY)
        let charIdx = scrollTextView.layoutManager.characterIndex(
            for: probePoint,
            in: scrollTextView.textContainer,
            fractionOfDistanceBetweenInsertionPoints: nil
        )
        let visiblePara = slice.paragraphRanges.firstIndex(where: { $0.location + $0.length >= charIdx }) ?? 0
        DispatchQueue.main.async { [weak self] in
            self?.coordinator?.handleVisibleParagraphChanged(visiblePara)
        }
    }

    // MARK: - Paged Mode & Caching

    private func layoutForChapter(_ chapterIdx: Int) -> ChapterLayout? {
        guard chapters.indices.contains(chapterIdx) else { return nil }
        if let cached = layoutCache[chapterIdx] {
            return cached
        }

        let settings = ReaderSettings.shared
        let palette = currentPalette ?? settings.theme.resolvedPalette(colorScheme: .light)
        let chapter = chapters[chapterIdx]

        let mutable = NSMutableAttributedString()
        var paragraphRanges: [NSRange] = []

        let titleFont = UIFont.systemFont(ofSize: settings.fontSize + 5, weight: .semibold)
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.paragraphSpacing = settings.paragraphSpacing * 1.6
        titleStyle.lineSpacing = settings.lineSpacing
        mutable.append(NSAttributedString(
            string: chapter.title + "\n",
            attributes: [
                .font: titleFont,
                .foregroundColor: palette.uiText,
                .paragraphStyle: titleStyle
            ]
        ))

        let bodyFont = settings.fontFamily.uiFont(size: settings.fontSize)
        let bodyStyle = NSMutableParagraphStyle()
        bodyStyle.lineSpacing = settings.lineSpacing
        bodyStyle.paragraphSpacing = settings.paragraphSpacing
        bodyStyle.alignment = .justified
        if settings.firstLineIndent {
            bodyStyle.firstLineHeadIndent = settings.fontSize * 2
        }

        let activeHighlight = (chapterIdx == currentChapterIndex) ? highlightedParagraphIndex : nil
        let paragraphsToRender = chapter.paragraphs.isEmpty
            ? ["（本页为封面或插图页，可点击右上角「原书排版」查看，或向后翻页继续阅读）"]
            : chapter.paragraphs

        for (idx, para) in paragraphsToRender.enumerated() {
            let start = mutable.length
            var attrs: [NSAttributedString.Key: Any] = [
                .font: bodyFont,
                .foregroundColor: palette.uiText,
                .paragraphStyle: bodyStyle
            ]
            if idx == activeHighlight {
                attrs[.backgroundColor] = palette.highlightBackground
            }
            let suffix = idx == paragraphsToRender.count - 1 ? "" : "\n"
            mutable.append(NSAttributedString(string: para + suffix, attributes: attrs))
            paragraphRanges.append(NSRange(location: start, length: max(1, para.utf16.count)))
        }

        // Paginate into pageRanges
        var computed: [NSRange] = []
        let size = view.bounds.size
        if size.width > 40, size.height > 80 {
            let insetWidth = max(100, size.width - settings.horizontalMargin * 2)
            let insetHeight = max(150, size.height - (settings.verticalMargin * 2 + 64))

            let storage = NSTextStorage(attributedString: mutable)
            let layoutManager = NSLayoutManager()
            storage.addLayoutManager(layoutManager)

            var glyphIndex = 0
            let totalGlyphs = layoutManager.numberOfGlyphs
            while glyphIndex < totalGlyphs {
                let container = NSTextContainer(size: CGSize(width: insetWidth, height: insetHeight))
                container.lineFragmentPadding = 0
                layoutManager.addTextContainer(container)
                let range = layoutManager.glyphRange(for: container)
                if range.length == 0 { break }
                let charRange = layoutManager.characterRange(forGlyphRange: range, actualGlyphRange: nil)
                computed.append(charRange)
                glyphIndex = NSMaxRange(range)
            }
        }

        if computed.isEmpty {
            computed = [NSRange(location: 0, length: mutable.length)]
        }

        let layout = ChapterLayout(attributedText: mutable, paragraphRanges: paragraphRanges, pageRanges: computed)
        if layoutCache.count >= 5 {
            let keysToRemove = layoutCache.keys.filter { abs($0 - currentChapterIndex) > 2 }
            for k in keysToRemove { layoutCache.removeValue(forKey: k) }
            if layoutCache.count >= 5, let firstKey = layoutCache.keys.first {
                layoutCache.removeValue(forKey: firstKey)
            }
        }
        layoutCache[chapterIdx] = layout
        return layout
    }

    private func setupPageController(mode: PageTurnMode) {
        teardownPageController()
        let style: UIPageViewController.TransitionStyle = (mode == .curl) ? .pageCurl : .scroll
        let pvc = UIPageViewController(transitionStyle: style, navigationOrientation: .horizontal)
        pvc.dataSource = self
        pvc.delegate = self
        addChild(pvc)
        pvc.view.frame = view.bounds
        pvc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pvc.view)
        pvc.didMove(toParent: self)
        self.pageViewController = pvc
    }

    private func teardownPageController() {
        guard let pvc = pageViewController else { return }
        pvc.willMove(toParent: nil)
        pvc.view.removeFromSuperview()
        pvc.removeFromParent()
        pageViewController = nil
    }

    private func refreshCurrentVisiblePage() {
        guard let pvc = pageViewController,
              let layout = layoutForChapter(currentChapterIndex) else { return }
        currentPageIndex = max(0, min(currentPageIndex, layout.pageRanges.count - 1))

        if let existing = pvc.viewControllers?.first as? SinglePageViewController,
           existing.chapterIndex == currentChapterIndex,
           existing.pageIndex == currentPageIndex,
           layout.pageRanges.indices.contains(currentPageIndex) {
            let palette = currentPalette ?? ReaderSettings.shared.theme.resolvedPalette(colorScheme: .light)
            let range = layout.pageRanges[currentPageIndex]
            let slice = NSMutableAttributedString(attributedString: layout.attributedText.attributedSubstring(from: range))
            slice.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: slice.length))
            if let hi = highlightedParagraphIndex,
               layout.paragraphRanges.indices.contains(hi) {
                let paraRange = layout.paragraphRanges[hi]
                let inter = NSIntersectionRange(paraRange, range)
                if inter.length > 0 {
                    let localRange = NSRange(location: inter.location - range.location, length: inter.length)
                    slice.addAttribute(.backgroundColor, value: palette.highlightBackground, range: localRange)
                }
            }
            UIView.performWithoutAnimation {
                existing.textView.attributedText = slice
            }
            return
        }

        if let pageVC = makePageContentVC(chapterIndex: currentChapterIndex, pageIndex: currentPageIndex) {
            pvc.setViewControllers([pageVC], direction: .forward, animated: false)
            reportVisibleParagraph(chapterIndex: currentChapterIndex, pageIndex: currentPageIndex, layout: layout)
        }
    }

    private func reportVisibleParagraph(chapterIndex: Int, pageIndex: Int, layout: ChapterLayout) {
        guard layout.pageRanges.indices.contains(pageIndex) else { return }
        let pageStart = layout.pageRanges[pageIndex].location
        let paraIdx = layout.paragraphRanges.firstIndex(where: { NSMaxRange($0) > pageStart }) ?? 0
        DispatchQueue.main.async { [weak self] in
            self?.coordinator?.handleVisibleParagraphChanged(paraIdx)
        }
    }

    private func makePageContentVC(chapterIndex: Int, pageIndex: Int) -> SinglePageViewController? {
        guard let layout = layoutForChapter(chapterIndex),
              layout.pageRanges.indices.contains(pageIndex),
              chapters.indices.contains(chapterIndex) else {
            return nil
        }
        let settings = ReaderSettings.shared
        let palette = currentPalette ?? settings.theme.resolvedPalette(colorScheme: .light)
        let range = layout.pageRanges[pageIndex]
        let slice = layout.attributedText.attributedSubstring(from: range)
        let vc = SinglePageViewController(
            chapterIndex: chapterIndex,
            chapterTitle: chapters[chapterIndex].title,
            pageIndex: pageIndex,
            totalPages: layout.pageRanges.count,
            attributedText: slice,
            settings: settings,
            palette: palette
        )
        vc.textView.delegate = self
        return vc
    }

    // MARK: - Tap Navigation

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: view)
        let width = view.bounds.width
        guard width > 0 else { return }
        let ratio = point.x / width

        if currentPageTurnMode == .scroll {
            if scrollTextView.selectedRange.length > 0 {
                return
            }
            // In scroll mode, any tap (outside text selection) toggles HUD cleanly
            coordinator?.handleCenterTap()
            return
        }

        switch currentTapZoneMode {
        case .threeZone:
            if ratio < 0.25 {
                goToPreviousPage()
            } else if ratio > 0.75 {
                goToNextPage()
            } else {
                coordinator?.handleCenterTap()
            }
        case .oneHanded:
            if ratio < 0.20 {
                goToPreviousPage()
            } else if ratio > 0.58 {
                goToNextPage()
            } else {
                coordinator?.handleCenterTap()
            }
        }
    }

    private func goToNextPage() {
        guard let layout = layoutForChapter(currentChapterIndex) else { return }
        if currentPageIndex + 1 < layout.pageRanges.count {
            goTo(chapterIndex: currentChapterIndex, pageIndex: currentPageIndex + 1, direction: .forward, animated: currentPageTurnMode != .none)
        } else if currentChapterIndex + 1 < chapters.count {
            goTo(chapterIndex: currentChapterIndex + 1, pageIndex: 0, direction: .forward, animated: currentPageTurnMode != .none)
        }
    }

    private func goToPreviousPage() {
        if currentPageIndex > 0 {
            goTo(chapterIndex: currentChapterIndex, pageIndex: currentPageIndex - 1, direction: .reverse, animated: currentPageTurnMode != .none)
        } else if currentChapterIndex > 0,
                  let prevLayout = layoutForChapter(currentChapterIndex - 1) {
            goTo(chapterIndex: currentChapterIndex - 1, pageIndex: max(0, prevLayout.pageRanges.count - 1), direction: .reverse, animated: currentPageTurnMode != .none)
        }
    }

    private func goTo(chapterIndex: Int, pageIndex: Int, direction: UIPageViewController.NavigationDirection, animated: Bool) {
        guard let pvc = pageViewController,
              let vc = makePageContentVC(chapterIndex: chapterIndex, pageIndex: pageIndex) else {
            return
        }
        let chapterChanged = currentChapterIndex != chapterIndex
        currentChapterIndex = chapterIndex
        currentPageIndex = pageIndex
        pvc.setViewControllers([vc], direction: direction, animated: animated)
        if chapterChanged {
            coordinator?.handleChapterChanged(chapterIndex)
        }
        if let layout = layoutForChapter(chapterIndex) {
            reportVisibleParagraph(chapterIndex: chapterIndex, pageIndex: pageIndex, layout: layout)
        }
    }

    // MARK: - UIPageViewControllerDataSource & Delegate (Seamless Cross-Chapter)

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard let pageVC = viewController as? SinglePageViewController else { return nil }
        if pageVC.pageIndex > 0 {
            return makePageContentVC(chapterIndex: pageVC.chapterIndex, pageIndex: pageVC.pageIndex - 1)
        }
        let prevChapter = pageVC.chapterIndex - 1
        guard prevChapter >= 0, let prevLayout = layoutForChapter(prevChapter) else {
            return nil
        }
        return makePageContentVC(chapterIndex: prevChapter, pageIndex: max(0, prevLayout.pageRanges.count - 1))
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard let pageVC = viewController as? SinglePageViewController,
              let layout = layoutForChapter(pageVC.chapterIndex) else {
            return nil
        }
        if pageVC.pageIndex + 1 < layout.pageRanges.count {
            return makePageContentVC(chapterIndex: pageVC.chapterIndex, pageIndex: pageVC.pageIndex + 1)
        }
        let nextChapter = pageVC.chapterIndex + 1
        guard nextChapter < chapters.count else {
            return nil
        }
        return makePageContentVC(chapterIndex: nextChapter, pageIndex: 0)
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        guard completed, let current = pageViewController.viewControllers?.first as? SinglePageViewController else { return }
        let chapterChanged = currentChapterIndex != current.chapterIndex
        currentChapterIndex = current.chapterIndex
        currentPageIndex = current.pageIndex
        if chapterChanged {
            coordinator?.handleChapterChanged(current.chapterIndex)
        }
        if let layout = layoutForChapter(current.chapterIndex) {
            reportVisibleParagraph(chapterIndex: current.chapterIndex, pageIndex: current.pageIndex, layout: layout)
        }
    }

    // MARK: - UITextView Edit Menu

    func textView(
        _ textView: UITextView,
        editMenuForTextIn range: NSRange,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        guard range.length > 0, let text = textView.text, let swiftRange = Range(range, in: text) else {
            return UIMenu(children: suggestedActions)
        }
        let selected = String(text[swiftRange])
        let matchedIdx: Int = {
            if textView === scrollTextView,
               let slice = scrollLoadedChapters.first(where: { NSLocationInRange(range.location, $0.chapterRange) }),
               let idx = slice.paragraphRanges.firstIndex(where: { $0.location + $0.length >= range.location }) {
                return idx
            }
            guard self.chapters.indices.contains(self.currentChapterIndex) else { return 0 }
            return self.chapters[self.currentChapterIndex].paragraphs.firstIndex(where: { $0.contains(selected) }) ?? 0
        }()
        let highlightAction = UIAction(title: "划线笔记", image: UIImage(systemName: "highlighter")) { [weak self] _ in
            self?.coordinator?.handleHighlight(matchedIdx, selected)
        }
        let speakAction = UIAction(title: "从此处朗读", image: UIImage(systemName: "headphones")) { [weak self] _ in
            self?.coordinator?.handleParagraphTap(matchedIdx)
        }
        let blockAdAction = UIAction(title: "屏蔽此广告", image: UIImage(systemName: "hand.raised.slash")) { [weak self] _ in
            self?.coordinator?.handleBlockAdText(selected)
        }
        return UIMenu(children: [speakAction, highlightAction, blockAdAction] + suggestedActions)
    }
}

private final class SinglePageViewController: UIViewController {
    let chapterIndex: Int
    let pageIndex: Int
    let textView = UITextView(usingTextLayoutManager: true)
    private let footerLabel = UILabel()

    init(
        chapterIndex: Int,
        chapterTitle: String,
        pageIndex: Int,
        totalPages: Int,
        attributedText: NSAttributedString,
        settings: ReaderSettings,
        palette: ThemePalette
    ) {
        self.chapterIndex = chapterIndex
        self.pageIndex = pageIndex
        super.init(nibName: nil, bundle: nil)

        view.backgroundColor = palette.uiBackground
        textView.backgroundColor = palette.uiBackground
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        textView.textContainer.lineFragmentPadding = 0
        textView.attributedText = attributedText
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)

        footerLabel.text = "\(chapterTitle) · \(pageIndex + 1)/\(totalPages)"
        footerLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        footerLabel.textColor = palette.uiText.withAlphaComponent(0.45)
        footerLabel.textAlignment = .right
        footerLabel.lineBreakMode = .byTruncatingMiddle
        footerLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footerLabel)

        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: settings.verticalMargin * 0.5),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: settings.horizontalMargin),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -settings.horizontalMargin),
            textView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8),

            footerLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: settings.horizontalMargin),
            footerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -settings.horizontalMargin),
            footerLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private extension NSLayoutConstraint {
    func withPriority(_ value: Float) -> NSLayoutConstraint {
        self.priority = UILayoutPriority(value)
        return self
    }
}
