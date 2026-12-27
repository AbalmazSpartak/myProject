import SwiftUI
import SwiftData
import UIKit

/// Комикс (CBZ) или скан PDF «как фото»: страницы-картинки на весь экран, листание вбок, масштаб щипком и двойным касанием.
/// Одно касание — показать/спрятать панели (закрыть, номер страницы, ползунок). Место — book.position (номер страницы)
struct ComicReaderView: View {
    @Bindable var book: Book
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var pages: ComicPages?
    @State private var page: Int?
    @State private var showsControls = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let pages {
                if pages.isMissing || pages.names.isEmpty {
                    missing
                } else {
                    pager(pages)
                }
            } else {
                ProgressView().tint(.white)
            }
            if showsControls { controls }
        }
        .statusBarHidden(!showsControls)
        .preferredColorScheme(.dark)
        .task {
            guard pages == nil else { return }
            let id = book.id, names = book.chapters.first?.paragraphs ?? [], isScan = book.isPhotoScan
            let loaded = await Task.detached(priority: .userInitiated) { ComicPages(book: id, names: names, isScan: isScan) }.value
            // Дочитанный до конца комикс (position = число страниц) открывается на последней странице
            page = min(max(book.position, 0), max(loaded.names.count - 1, 0))
            pages = loaded
            book.lastOpenedAt = Date()
            DailyReminder.rememberBook(book.title)
        }
        .onChange(of: page) { _, page in
            remember(page)
            ReadingTime.shared.touched()
        }
        .countsReadingTime(book: book.id, title: book.title)
        .onDisappear { modelContext.saveReporting() }
    }

    private func pager(_ pages: ComicPages) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(pages.names.indices, id: \.self) { index in
                    ComicPageView(pages: pages, name: pages.names[index]) {
                        withAnimation(.easeInOut(duration: 0.2)) { showsControls.toggle() }
                    }
                    .containerRelativeFrame([.horizontal, .vertical])
                    .id(index)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
    }

    /// Место: номер страницы; на последней — «прочитано до конца» (число страниц), чтобы библиотека показала «Прочитана»
    private func remember(_ page: Int?) {
        guard let page, let count = pages?.names.count, count > 0 else { return }
        book.position = page >= count - 1 ? count : page
        book.furthest = max(book.furthest, book.position)
    }

    // MARK: - Панели

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Закрыть")
                Text(book.title)
                    .scaledFont(size: 15, weight: .semibold)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            Spacer()
            if let count = pages?.names.count, count > 0, let page {
                VStack(spacing: 10) {
                    Text("Страница \(page + 1) из \(count)")
                        .scaledFont(size: 13, weight: .medium)
                        .monospacedDigit()
                    if count > 1 {
                        Slider(value: Binding(get: { Double(page) }, set: { self.page = Int($0.rounded()) }),
                               in: 0...Double(count - 1), step: 1)
                            .accessibilityLabel("Перейти к странице")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
        .foregroundStyle(.white)
        .transition(.opacity)
    }

    private var missing: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40))
            Text(book.isPhotoScan ? String(localized: "Страницы скана не найдены") : String(localized: "Страницы комикса не найдены"))
                .scaledFont(size: 17, weight: .semibold)
            Text(book.isPhotoScan
                 ? String(localized: "Файл скана пропал — например, книгу восстановили из резервной копии. Добавьте PDF заново.")
                 : String(localized: "Файл комикса пропал — например, книгу восстановили из резервной копии. Добавьте комикс заново."))
                .scaledFont(size: 14)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.7))
        }
        .foregroundStyle(.white)
        .padding(32)
    }
}

/// Одна страница: картинка грузится, когда страница рядом с экраном, уменьшенной под размер экрана
private struct ComicPageView: View {
    let pages: ComicPages
    let name: String
    let onTap: () -> Void
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let image {
                    ZoomableImage(image: image, onTap: onTap)
                } else {
                    ZStack {
                        if failed {
                            Label("Страница не открылась", systemImage: "exclamationmark.triangle")
                                .scaledFont(size: 14)
                                .foregroundStyle(.white.opacity(0.7))
                        } else {
                            ProgressView().tint(.white)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
                }
            }
            .task(id: name) {
                // Картинка — по большей стороне экрана в точках экрана: чётко без увеличения и без лишней памяти
                let side = max(geometry.size.width, geometry.size.height) * displayScale
                image = await pages.image(named: name, maxPixel: max(1024, Int(side)))
                failed = image == nil
            }
        }
    }
}

/// Картинка с масштабом: щипок, двойное касание — приблизить/отдалить; одно касание — onTap.
/// Без увеличения картинка не прокручивается, и листание вбок достаётся ленте страниц
/// Тоже — картинка крупно в читалке (ReaderFigureViewer)
struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let onTap: () -> Void

    func makeUIView(context: Context) -> ZoomingImageView { ZoomingImageView() }

    func updateUIView(_ view: ZoomingImageView, context: Context) {
        view.show(image)
        view.onTap = onTap
    }
}

final class ZoomingImageView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var fittedFor: CGSize = .zero
    var onTap: (() -> Void)?

    init() {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 4
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        isScrollEnabled = false
        backgroundColor = .clear
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(singleTapped))
        singleTap.require(toFail: doubleTap)
        addGestureRecognizer(singleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func show(_ image: UIImage) {
        guard imageView.image !== image else { return }
        imageView.image = image
        fittedFor = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Новый размер (поворот экрана) или новая картинка — вписать заново, без увеличения
        if bounds.size != fittedFor, bounds.width > 0, bounds.height > 0 {
            fittedFor = bounds.size
            zoomScale = 1
            let size = imageView.image?.size ?? bounds.size
            let scale = min(bounds.width / max(size.width, 1), bounds.height / max(size.height, 1))
            let fitted = CGSize(width: size.width * scale, height: size.height * scale)
            imageView.frame = CGRect(origin: .zero, size: fitted)
            contentSize = fitted
        }
        centerImage()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        isScrollEnabled = zoomScale > 1.01
        centerImage()
    }

    /// Картинка меньше экрана — по центру (отступами), больше — прокручивается
    private func centerImage() {
        let horizontal = max(0, (bounds.width - contentSize.width) / 2)
        let vertical = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: true)
        } else {
            let point = gesture.location(in: imageView)
            let scale: CGFloat = 2.5
            let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }

    @objc private func singleTapped() { onTap?() }
}
