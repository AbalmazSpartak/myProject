import SwiftUI
import WebKit

/// Страницы грузит WKWebView — как обычный браузер: сайты на скриптах, вход по логину, защита от ботов проходят.
/// Один и тот же для встроенного браузера (его видимое окно) и ленты RSS (скрытое окно, полный текст записей)
@MainActor
final class WebPageReader: NSObject, WKNavigationDelegate, WKUIDelegate {
    enum Failure: Error { case timeout, failed }

    let webView: WKWebView
    /// Браузер: что делать с ответом сайта (файл книги — скачать); nil — показать
    var decideResponse: ((WKNavigationResponse) -> WKNavigationResponsePolicy)?
    /// Браузер: началась загрузка файла
    var onDownload: ((WKDownload) -> Void)?
    private var waiting: CheckedContinuation<Void, Error>?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    /// Открыть адрес и дождаться загрузки (или начала скачивания файла)
    func load(_ url: URL, timeout: Duration = .seconds(40)) async throws {
        finish(CancellationError())
        webView.load(URLRequest(url: url))
        try await withTaskCancellationHandler {
            try await waitForLoad(timeout: timeout)
        } onCancel: {
            Task { @MainActor in self.finish(CancellationError()) }
        }
    }

    private func waitForLoad(timeout: Duration) async throws {
        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled { self?.finish(Failure.timeout) }
        }
        defer { watchdog.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if Task.isCancelled { continuation.resume(throwing: CancellationError()) } else { waiting = continuation }
        }
    }

    private func finish(_ error: Error?) {
        guard let waiting else { return }
        self.waiting = nil
        if let error { waiting.resume(throwing: error) } else { waiting.resume() }
    }

    /// Текст открытой страницы. patience — сколько раз по секунде ждать, если текста мало:
    /// сайты на скриптах дорисовывают текст после загрузки, а проверка «вы не робот» сама переходит на страницу
    func read(patience: Int = 0) async throws -> WebPage {
        var page = webView.isLoading ? nil : try await extract()
        var attempt = 0
        while attempt < patience, page.map({ $0.textLength < 400 }) ?? true {
            try await Task.sleep(for: .seconds(1))
            if !webView.isLoading { page = try await extract() }
            attempt += 1
        }
        if let page { return page }
        return try await extract()
    }

    private func extract() async throws -> WebPage {
        guard let json = try await webView.evaluateJavaScript(Self.script) as? String,
              let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { throw Failure.failed }
        let url = webView.url ?? URL(string: "about:blank")!
        let next = (object["next"] as? String).flatMap { URL(string: $0) }
        return WebPage(url: url, title: Self.clean(object["title"] as? String), author: Self.clean(object["author"] as? String),
                       contentHTML: object["content"] as? String ?? "", next: next)
    }

    private static func clean(_ text: String?) -> String {
        (text ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { finish(error) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { finish(error) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        navigationAction.shouldPerformDownload ? .download : .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        decideResponse?(navigationResponse) ?? .allow
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        finish(nil)
        onDownload?(download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        finish(nil)
        onDownload?(download)
    }

    /// Ссылки «в новом окне» (target=_blank) открываем здесь же
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    // MARK: - Скрипт «основной текст»

    /// Упрощённый Readability: баллы абзацам (длина, запятые) — родителю и деду; штраф за меню/комментарии и за долю ссылок;
    /// у лучшего блока убираются вложенные меню и комментарии. Ссылка «дальше» — rel=next или текст «Следующая глава», «Next»…
    static let script = #"""
    (function () {
      var NEG = /comment|footer|footnote|sidebar|sponsor|advert|\bad-|\bads\b|promo|related|share|social|nav|menu|breadcrumb|cookie|popup|subscribe|banner|widget|rating|author-bio/i;
      var POS = /article|content|entry|main|post|text|story|chapter|reader|prose|body/i;
      function classOf(e) { return ((typeof e.className === 'string' ? e.className : '') + ' ' + (e.id || '')); }
      function textOf(e) { return (e.textContent || '').replace(/\s+/g, ' ').trim(); }
      function linkDensity(e) {
        var total = textOf(e).length || 1, links = 0;
        e.querySelectorAll('a').forEach(function (a) { links += textOf(a).length; });
        return links / total;
      }
      var root = document.body ? document.body.cloneNode(true) : document.documentElement.cloneNode(true);
      root.querySelectorAll('script,style,noscript,iframe,svg,canvas,form,button,input,select,textarea,nav,footer,aside,header').forEach(function (e) { e.remove(); });
      var scores = new Map();
      function add(e, value) {
        if (!e || e === root.parentNode) return;
        if (!scores.has(e)) {
          var base = /^(ARTICLE|MAIN)$/.test(e.tagName) ? 10 : (e.tagName === 'DIV' ? 5 : 0);
          var c = classOf(e);
          if (NEG.test(c)) base -= 25;
          if (POS.test(c)) base += 25;
          scores.set(e, base);
        }
        scores.set(e, scores.get(e) + value);
      }
      root.querySelectorAll('p,pre,blockquote,td').forEach(function (p) {
        var t = textOf(p);
        if (t.length < 25) return;
        var value = 1 + t.split(/[,，、]/).length + Math.min(3, Math.floor(t.length / 100));
        add(p.parentElement, value);
        add(p.parentElement && p.parentElement.parentElement, value / 2);
      });
      // Текст строками через <br> внутри одного блока (без <p>) — частый случай на сайтах с главами
      root.querySelectorAll('div,section,article').forEach(function (d) {
        var brs = d.querySelectorAll(':scope > br').length;
        if (brs >= 4 && !d.querySelector(':scope > p')) add(d, textOf(d).length / 100 + brs / 2);
      });
      var best = null, bestScore = 0;
      scores.forEach(function (s, e) {
        var value = s * (1 - linkDensity(e));
        if (value > bestScore) { bestScore = value; best = e; }
      });
      if (!best) best = root;
      // Статья шире лучшего блока (разделы во вложенных блоках, как у Википедии): поднимаемся к предку,
      // если у него на четверть больше обычного текста — не ссылок и не блоков вроде комментариев
      function plainLength(e) {
        var length = textOf(e).length;
        e.querySelectorAll('a').forEach(function (a) { length -= textOf(a).length; });
        e.querySelectorAll('[class],[id]').forEach(function (x) { if (NEG.test(classOf(x))) length -= textOf(x).length; });
        return length;
      }
      var base = plainLength(best);
      for (var up = best.parentElement; up && best !== root; up = up.parentElement) {
        if (NEG.test(classOf(up))) break;
        var value = plainLength(up);
        if (value >= base * 1.25 && linkDensity(up) < 0.5) { best = up; base = value; }
        if (up === root) break;
      }
      // Соседние блоки с текстом — тоже статья (разделы Википедии, абзацы рядом с главным блоком)
      if (best !== root && best.parentElement) {
        var threshold = Math.max(10, bestScore * 0.2);
        var wrap = document.createElement('div');
        Array.prototype.slice.call(best.parentElement.children).forEach(function (sibling) {
          var take = sibling === best;
          if (!take && scores.has(sibling)) take = scores.get(sibling) * (1 - linkDensity(sibling)) >= threshold;
          if (!take && sibling.tagName === 'P') take = textOf(sibling).length > 80 && linkDensity(sibling) < 0.25;
          if (take) wrap.appendChild(sibling);
        });
        best = wrap;
      }
      var size = textOf(best).length;
      best.querySelectorAll('*').forEach(function (e) {
        if (!e.isConnected && e.parentNode === null) return;
        var t = textOf(e).length;
        if (t < size * 0.5 && (NEG.test(classOf(e)) || (t > 0 && linkDensity(e) > 0.6 && e.tagName !== 'A' && t < 400))) e.remove();
      });
      // Заголовок: <h1> статьи или страницы, иначе первый заголовок текста, иначе заголовок окна
      var heading = best.querySelector('h1') || document.querySelector('h1') || best.querySelector('h2,h3');
      var title = heading ? textOf(heading) : '';
      if (!title || title.length > 200) title = document.title || '';
      var authorMeta = document.querySelector('meta[name="author" i], meta[property="article:author" i], meta[name="dc.creator" i]');
      var author = authorMeta ? (authorMeta.getAttribute('content') || '') : '';
      if (/^https?:/.test(author)) author = '';

      function sameDoc(href) { return href.split('#')[0] === location.href.split('#')[0]; }
      function nextLink() {
        var rel = document.querySelector('link[rel~="next" i][href], a[rel~="next" i][href]');
        if (rel && rel.href && !sameDoc(rel.href)) return rel.href;
        var exact = /^(?:следующ(?:ая|ий|ее)(?:\s+(?:глава|страница|часть))?|далее|дальше|вперёд|вперед|next(?:\s+(?:chapter|page|part))?|›|»|→|>>|>)(?:\s*[›»→>]+)?$/i;
        var loose = /(следующая глава|следующая часть|next chapter|next part)/i;
        var anchors = Array.prototype.slice.call(document.querySelectorAll('a[href]'));
        var found = null;
        anchors.some(function (a) {
          var t = (textOf(a) || a.getAttribute('aria-label') || a.getAttribute('title') || '').trim();
          if (!t || !(exact.test(t) || loose.test(t))) return false;
          if (!a.href || a.href.indexOf('javascript:') === 0 || sameDoc(a.href)) return false;
          found = a.href;
          return true;
        });
        if (found) return found;
        // Кнопка или блок «дальше» по классу: .next, .next-chapter, .nav-next, .wst-header-forward (Wikisource)…
        var NEXT_CLASS = /(^|[\s_-])next([\s_-]|$)|next[-_]?(chap|page|link|btn|button|part)|forward/i;
        var boxes = document.querySelectorAll('[class],[id]');
        for (var i = 0; i < boxes.length; i++) {
          var box = boxes[i], name = classOf(box);
          // Карусели («swiper-slide-next») и реклама — не «дальше»
          if (box.id === '__next' || !NEXT_CLASS.test(name) || /prev|back|disabled|slide|swiper|carousel|slick|owl/i.test(name) || NEG.test(name) || textOf(box).length > 200) continue;
          var link = box.tagName === 'A' ? box : box.querySelector('a[href]');
          if (link && link.href && link.href.indexOf('javascript:') !== 0 && !sameDoc(link.href)) return link.href;
        }
        return null;
      }
      return JSON.stringify({ title: title, author: author, content: best.innerHTML, next: nextLink() });
    })();
    """#
}

/// Скрытое окно для WebPageReader: страницы грузятся вне экрана (лента RSS берёт полный текст записей)
struct HiddenWebView: UIViewRepresentable {
    let reader: WebPageReader

    func makeUIView(context: Context) -> UIView {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        host.isUserInteractionEnabled = false
        host.alpha = 0.01
        reader.webView.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        host.addSubview(reader.webView)
        return host
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
