// Открытые страницы приложения Stream (читалка книг на английском) для App Store:
// /         — поддержка (Support URL)
// /privacy  — политика конфиденциальности (Privacy Policy URL)
// Сервер ничего не хранит и не записывает: отдаёт готовый текст.

const UPDATED_RU = "31 декабря 2026";
const UPDATED_EN = "December 31, 2026";
// Почта для связи на странице поддержки. Пока не выбрана — главная ведёт на политику
const CONTACT = "";

const STYLE = `
  :root { color-scheme: light dark; --bg: #faf7f0; --text: #1f2a2e; --muted: #5d6b70; --accent: #2149c2; }
  @media (prefers-color-scheme: dark) { :root { --bg: #14161a; --text: #ecebe6; --muted: #a3acb0; --accent: #8eaaff; } }
  body { margin: 0; background: var(--bg); color: var(--text); font: 17px/1.6 -apple-system, system-ui, sans-serif; }
  main { max-width: 680px; margin: 0 auto; padding: 40px 22px 64px; }
  h1 { font-size: 30px; line-height: 1.2; margin: 0 0 6px; }
  h2 { font-size: 20px; margin: 32px 0 8px; }
  p, li { margin: 8px 0; }
  .muted { color: var(--muted); font-size: 15px; }
  a { color: var(--accent); }
  hr { border: 0; border-top: 1px solid color-mix(in srgb, var(--muted) 30%, transparent); margin: 40px 0; }
  nav { margin-bottom: 28px; font-size: 15px; }
`;

function page(title, body) {
  return `<!DOCTYPE html>
<html lang="ru">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title>
<style>${STYLE}</style>
</head>
<body><main>
<nav><a href="/">Stream</a> · <a href="/privacy">Конфиденциальность / Privacy</a></nav>
${body}
</main></body>
</html>`;
}

const PRIVACY = page("Stream — политика конфиденциальности / Privacy Policy", `
<h1>Политика конфиденциальности</h1>
<p class="muted">Приложение Stream · обновлено ${UPDATED_RU}</p>

<p>Stream — читалка книг на английском языке. Мы, разработчики, не собираем данные о вас. Если вы сами подключите к приложению ИИ-помощника, ваши вопросы и отрывки книг будут уходить в выбранный вами сервис: это описано ниже.</p>

<h2>Что мы не делаем</h2>
<ul>
  <li>Нет аккаунта и регистрации: приложение не спрашивает имя, почту или телефон.</li>
  <li>Нет рекламы, аналитики и отслеживания. Мы не продаём данные.</li>
  <li>Приложение не отправляет ничего о вас и о том, что вы читаете, на наши серверы.</li>
</ul>

<h2>Что хранится на вашем iPhone</h2>
<p>Книги, место чтения, закладки, заметки, настройки, разговоры с ИИ-помощником и статистика чтения (сколько времени вы читали и слушали каждую книгу и в какие дни) хранятся только на вашем устройстве. Исключение — то, о чём вы спрашиваете ИИ-помощника, если подключили его: ваши вопросы, отрывки книги и заметки уходят выбранному вами сервису (подробнее ниже). Данные приложения могут попасть в резервную копию iPhone (iCloud или компьютер), если она у вас включена. Файл резервной копии приложения создаётся, только когда вы сами его сохраняете, и остаётся там, куда вы его сохранили.</p>

<h2>Когда приложение выходит в интернет</h2>
<ul>
  <li><b>Каталог книг Project Gutenberg.</b> Когда вы ищете или скачиваете книгу из каталога, приложение обращается к сайтам gutenberg.org, gutenberg.pglaf.org и gutendex.com. Они получают поисковый запрос и обычные сведения о подключении (например, IP-адрес), как любой сайт. Их правила — на их страницах.</li>
  <li><b>Перевод.</b> Слова переводит встроенный переводчик iOS на устройстве. Если вы сами нажмёте «перевести в Google», предложение откроется в браузере на сайте Google Translate.</li>
  <li><b>Голоса для чтения вслух.</b> Нейросетевые голоса скачиваются один раз — при первом чтении вслух или когда вы сами скачиваете голос в настройках — с сайтов huggingface.co и github.com. Они получают только запрос файла и обычные сведения о подключении (например, IP-адрес). Книгу голос читает на самом iPhone, её текст никуда не отправляется.</li>
  <li><b>Аудиокниги LibriVox и «Живой голос».</b> Когда вы ищете или слушаете аудиокнигу, приложение обращается к сайтам librivox.org и archive.org (поиск, обложки, звук). Они получают поисковый запрос и обычные сведения о подключении. Чтобы подсвечивать текст под запись, приложение распознаёт речь в записи на самом iPhone; звук никуда не отправляется.</li>
  <li><b>Каталоги OPDS, ленты RSS и встроенный браузер.</b> Когда вы сами открываете каталог OPDS, ленту или страницу во встроенном браузере, приложение обращается к сайту, адрес которого вы указали, и к страницам по ссылкам на нём (например, к следующим главам, если вы запустили «Собрать главы подряд»). Сайт получает обычные сведения о подключении (например, IP-адрес), как при открытии в Safari, и может сохранить свои cookie во встроенном браузере. Логин и пароль каталога, если вы их ввели, хранятся в связке ключей iPhone и отправляются только этому каталогу. Если в адресной строке браузера вы пишете не адрес, а слова, они уходят в поиск DuckDuckGo (duckduckgo.com). Текст страниц, которые вы добавили в книгу, остаётся на iPhone.</li>
  <li><b>Сведения о книге из Open Library.</b> Когда вы сами нажимаете «Заполнить автоматически» или «Выбрать из найденного…» в окне «Изменить», приложение отправляет на сайт openlibrary.org название и автора книги (или её ISBN), а обложку скачивает с covers.openlibrary.org и archive.org. Сайты получают этот запрос и обычные сведения о подключении (например, IP-адрес). Текст книги никуда не отправляется.</li>
  <li><b>ИИ-помощник.</b> По умолчанию он выключен. Он работает, только если вы сами подключите сервис ИИ своим ключом и согласитесь отправлять ему данные: Claude (компания Anthropic, адрес api.anthropic.com), DeepSeek (api.deepseek.com, серверы в Китае) или другой сервис по адресу, который укажете вы. Когда вы задаёте вопрос, приложение отправляет выбранному сервису напрямую, минуя нас: ваш вопрос и прошлые сообщения этого разговора, название и автора книги, место чтения, отрывки книги, нужные для ответа, а если вы спросили о своих заметках и закладках, то и их. Сервис получает также обычные сведения о подключении (например, IP-адрес). Как он хранит присланное и использует ли его для обучения, определяют его правила: у Anthropic — anthropic.com/legal/privacy, у DeepSeek — на сайте deepseek.com. Ключ хранится в связке ключей iPhone, отправляется только этому сервису и не попадает в резервную копию приложения. Разговоры хранятся на iPhone; «Новый разговор» и удаление книги стирают их. Отключить помощника можно в любой момент: «Профиль» → «Помощник».</li>
</ul>

<h2>Уведомления</h2>
<p>Напоминание о чтении, если вы его включите, создаётся на самом iPhone и никуда не отправляется.</p>

<h2>Дети</h2>
<p>Мы не собираем данные ни о ком, в том числе о детях.</p>

<h2>Изменения</h2>
<p>Если политика изменится, новая версия появится на этой странице с новой датой.</p>

<hr>

<h1>Privacy Policy</h1>
<p class="muted">Stream app · updated ${UPDATED_EN}</p>

<p>Stream is a reader for books in English. We, the developers, do not collect any data about you. If you choose to connect an AI assistant to the app, your questions and passages from your books go to the service you picked, as described below.</p>

<h2>What we don't do</h2>
<ul>
  <li>No account or sign-up: the app never asks for your name, email or phone number.</li>
  <li>No ads, analytics or tracking. We don't sell data.</li>
  <li>The app sends nothing about you or what you read to our servers.</li>
</ul>

<h2>What stays on your iPhone</h2>
<p>Your books, reading position, bookmarks, notes, settings, chats with the AI assistant and reading statistics (how long you read and listened to each book, and on which days) are stored only on your device. The exception is what you ask the AI assistant about, if you connect one: your questions, book passages and notes go to the service you chose (details below). App data may be included in your iPhone backup (iCloud or computer) if you have it turned on. An app backup file is created only when you save one yourself and stays wherever you saved it.</p>

<h2>When the app goes online</h2>
<ul>
  <li><b>Project Gutenberg catalog.</b> When you search for or download a book from the catalog, the app connects to gutenberg.org, gutenberg.pglaf.org and gutendex.com. They receive your search query and usual connection details (such as your IP address), like any website. Their own policies apply.</li>
  <li><b>Translation.</b> Words are translated by the built-in iOS translator on your device. If you tap “translate in Google” yourself, the sentence opens in your browser on Google Translate.</li>
  <li><b>Voices for reading aloud.</b> Neural voices are downloaded once — the first time you use reading aloud or when you download a voice in settings yourself — from huggingface.co and github.com. These sites receive only the file request and usual connection details (such as your IP address). The voice reads the book on your iPhone; the book text is not sent anywhere.</li>
  <li><b>LibriVox audiobooks and “Human narration”.</b> When you search for or listen to an audiobook, the app connects to librivox.org and archive.org (search, covers, audio). They receive your search query and usual connection details. To highlight the text along with a recording, the app recognizes the speech in the recording on your iPhone; the audio is not sent anywhere.</li>
  <li><b>OPDS catalogs, RSS feeds and the built-in browser.</b> When you open an OPDS catalog, a feed or a page in the built-in browser yourself, the app connects to the site at the address you entered and to pages it links to (for example, the next chapters if you start “Collect Chapters in a Row”). The site receives usual connection details (such as your IP address), as when you open it in Safari, and may store its own cookies in the built-in browser. A catalog login and password, if you entered them, are kept in the iPhone keychain and sent only to that catalog. If you type words rather than an address in the browser’s address bar, they go to DuckDuckGo search (duckduckgo.com). The text of pages you add as books stays on your iPhone.</li>
  <li><b>Book details from Open Library.</b> When you tap “Fill in automatically” or “Choose from results…” in the Edit window yourself, the app sends the book’s title and author (or its ISBN) to openlibrary.org and downloads the cover from covers.openlibrary.org and archive.org. These sites receive that request and usual connection details (such as your IP address). The book text is not sent anywhere.</li>
  <li><b>AI assistant.</b> It is off by default. It works only if you connect an AI service with your own key and agree to send data to it: Claude (by Anthropic, api.anthropic.com), DeepSeek (api.deepseek.com, servers in China) or another service at an address you enter. When you ask a question, the app sends the following directly to the service you chose, not through us: your question and earlier messages of that conversation, the book’s title and author, your reading position, the passages needed for the answer and, if you ask about your notes and bookmarks, those too. The service also receives usual connection details (such as your IP address). How it stores what it receives and whether it uses it for training is set by its own policy: Anthropic’s is at anthropic.com/legal/privacy, DeepSeek’s is on deepseek.com. Your key is kept in the iPhone keychain, is sent only to that service and is not included in the app’s backup file. Conversations stay on your iPhone; “New Conversation” and deleting the book erase them. You can disconnect the assistant at any time in Profile → Assistant.</li>
</ul>

<h2>Notifications</h2>
<p>The reading reminder, if you turn it on, is created on your iPhone and is not sent anywhere.</p>

<h2>Children</h2>
<p>We do not collect data about anyone, including children.</p>

<h2>Changes</h2>
<p>If this policy changes, the new version will appear on this page with a new date.</p>
`);

const SUPPORT = () => page("Stream — поддержка / Support", `
<h1>Stream</h1>
<p class="muted">Читалка книг на английском · A reader for books in English</p>

<h2>Поддержка</h2>
<p>Stream помогает читать книги на английском: откройте EPUB, FB2, MOBI, PDF, комикс CBZ или другой файл, найдите книгу в каталоге Project Gutenberg или в каталогах OPDS, добавьте ленту RSS или главы с сайта, выделите слово или фразу долгим нажатием — и увидите перевод. Книгу можно слушать: её прочитает нейросетевой голос. Закладки и заметки хранятся на вашем iPhone.</p>
<p>Вопрос или ошибка? Напишите нам: <a href="mailto:${CONTACT}">${CONTACT}</a>.</p>

<h2>Support</h2>
<p>Stream helps you read books in English: open an EPUB, FB2, MOBI, PDF, CBZ comic or another file, find a book in the Project Gutenberg catalog or OPDS catalogs, add an RSS feed or chapters from a website, select a word or phrase with a long press and see its translation. You can also listen to a book: a neural voice reads it aloud. Bookmarks and notes stay on your iPhone.</p>
<p>A question or a bug? Write to us: <a href="mailto:${CONTACT}">${CONTACT}</a>.</p>

<p class="muted"><a href="/privacy">Политика конфиденциальности / Privacy Policy</a></p>
`);

export default {
  async fetch(request) {
    const { pathname } = new URL(request.url);
    const headers = {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "public, max-age=3600",
      "x-content-type-options": "nosniff",
      "referrer-policy": "no-referrer",
    };
    if (pathname === "/privacy" || pathname === "/privacy/") return new Response(PRIVACY, { headers });
    if (pathname === "/" || pathname === "/support" || pathname === "/support/") {
      if (!CONTACT) return Response.redirect(new URL("/privacy", request.url), 302);
      return new Response(SUPPORT(), { headers });
    }
    return new Response(page("Stream", "<h1>Страница не найдена</h1><p><a href=\"/\">Stream</a></p>"), { status: 404, headers });
  },
};
