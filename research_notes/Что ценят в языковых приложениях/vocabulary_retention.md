# Vocabulary learning, spaced repetition, retention and monetization in language apps

Research date: 2026-11-29. Evidence is from 2023–2026 unless marked as older. Many numbers are self-reported by companies (Duolingo) or come from vendor blogs, and each one is labelled that way.

## 1. Which vocabulary/review features do users value most (words from context, auto-generated cards, good SRS such as FSRS, example sentences, pronunciation)?

### Takeaway
The research evidence for spaced review is strong: spacing has a medium-to-large effect on second-language vocabulary, and the gain grows on delayed tests. Among enthusiasts, the most praised workflow is "sentence mining". The learner saves an unknown word together with its original sentence, audio and screenshot from real content, then reviews it in an SRS. FSRS is the current best-in-class scheduler and gives the same retention with fewer reviews. Users complain about generic or out-of-context example sentences, and about review backlogs that grow out of control.

### Cited Findings
**Spaced repetition: research base**
- Kim & Webb (2022) meta-analysis in *Language Learning* 72(1): 98 effect sizes from 48 experiments (N = 3,411). Spacing had a medium-to-large effect on L2 learning. Short spacing matched long spacing on immediate tests but fell behind on delayed tests. Equal and expanding schedules performed about the same — [Kim & Webb 2022, BL catalog](https://eld.bl.uk/catalog/100152978253_0x000001); [Applied Psycholinguistics citation context](https://cambridge.org/core/journals/applied-psycholinguistics/article/testing-the-deficient-processing-account-of-the-spacing-effect-in-second-language-vocabulary-learning-evidence-from-eye-tracking/988917446309D54CDDD868BDAA532C18)
- A secondary source reports the effect sizes as g = 0.58 on immediate posttests and g = 0.80 on delayed posttests, compared with massed study. It also says the benefit was more robust for vocabulary than for other L2 areas. Note: one citing paper says "37 studies", which conflicts with the abstract's 48 experiments; the abstract is more authoritative — [SSLLT article](https://pressto.amu.edu.pl/index.php/ssllt/article/download/49487/44378/139556); [dx.doi.org/10.14746/ssllt.2022.12.3.2](https://dx.doi.org/10.14746/ssllt.2022.12.3.2)
- Follow-up thesis work (Sukyung Kim) found that fill-in-the-blank (cloze) activities respond to spacing much like flashcards do. This is relevant to Clozemaster-style practice — [UWO thesis repository](https://ir.lib.uwo.ca/etd/8600/)

**FSRS vs SM-2 (Anki)**
- Anki's official FAQ: with FSRS, users do fewer reviews than with the default SM-2 algorithm for the same retention. Raising the desired retention raises the daily review count — [Anki manual FAQ](https://docs.ankiweb.net/faqs/what-spaced-repetition-algorithm)
- Open benchmark: 9,999 Anki collections and ~350M reviews (from a dataset of ~727M reviews from 10k users). FSRS-6 had lower log loss than SM-2 in 99.6% of collections. The author warns that SM-2 was never designed to predict recall probability, so the comparison is approximate. FSRS-6 beat FSRS-5 in 88.2% of collections. Optimized parameters beat the default ones in 84.3%. FSRS was built into Anki in November 2023 — [Expertium benchmark](https://expertium.github.io/Benchmark.html)
- The benchmark page itself makes no claim about how many fewer reviews FSRS needs — [Expertium benchmark](https://expertium.github.io/Benchmark.html)
- Anecdotal: one user compared a live SM-2 period with an FSRS period and saw a 4–8% drop in study time for a 1–2 point drop in retention. Another user felt FSRS scheduled cards more often at 90% desired retention — [Anki forum thread](https://forums.ankiweb.net/t/has-anyone-done-a-live-comparison-of-fsrs-and-sm2-as-implemented-in-anki-it-looks-like-no-so-can-anyone-help-me-set-it-up/34996/16)

**Words from context / auto-generated cards**
- A September 2025 r/languagelearning post praises Language Reactor: it keeps a saved list of every word and phrase flagged while watching Netflix or YouTube, which makes flashcards easy to create. Commenters recommend a Yomitan + asbplayer + Anki "sentence mining" stack — [r/languagelearning, Sep 2025 (mirror)](https://libreddit.winscloud.net/r/languagelearning/comments/1naqrt9/how_ive_used_netflix_to_learn_languages)
- Language Reactor's own description (vendor claim): its cards include the target word, the original context, audio, screenshots, definitions and AI explanations — [SourceForge listing](https://www.sourceforge.net/software/product/Language-Reactor)
- A LingQ forum user found that the built-in flashcards' example sentences were often unrelated to the source text ("seemingly useless"). They copy the surrounding sentence into Anki by hand, and a community "LingQ Exporter for Anki" exists for this. This shows that users value the original sentence over a generic dictionary example — [LingQ forum: Learning vocabulary in context](https://forum.lingq.com/t/learning-vocabulary-in-context/2482520)
- Sentence mining is defined as pulling sentences that contain one unknown word from real content and reviewing them with SRS (vendor blog) — [Clozemaster blog](https://clozemaster.com/blog/sentence-mining)
- A counter-view among immersion learners: "I made the mistake of focusing too much on flashcards." For these users, reading volume matters more than cards — [LingQ forum: Has anyone here used Anki?](https://forum.lingq.com/t/has-anyone-here-uses-anki/30425); [r/languagelearning "read, read, read" (Feb 2023, mirror)](https://redlib.hackliberty.org/r/languagelearning/comments/11ecz51/read_read_read)

**User-generated content (Memrise)**
- On 31 March 2024 Memrise removed community (user-made) courses from its apps and website, citing resource allocation. Users protested; they said these courses were essential for less common languages (e.g., Icelandic tied to specific texts). By 2026 Memrise had started bringing user content back as "word lists" — [Memrise help center](https://memrise.zendesk.com/hc/en-us/articles/20218164673681); [Memrise help: Will Memrise delete Community Courses](https://memrise.zendesk.com/hc/en-us/articles/29804562432913-Will-Memrise-delete-Community-Courses); [Memrise blog: changes to the app](https://memrise.com/blog/changes-to-the-memrise-app); [r/memrise CEO post Feb 2024 (mirror)](https://reddit.sudovanilla.org/r/memrise/s/kNGotpl3vm)

**Known SRS pain point: review backlog**
- Anki's FAQ explains the default of 20 new cards/day: every new card creates follow-up reviews, and learning too many at once makes reviews pile up — [Anki manual FAQ](https://docs.ankiweb.net/faqs/anki-is-not-showing-me-all-my-cards)
- Forum rule of thumb: daily reviews run about 10× daily new cards. One user's FSRS simulation found that 20 new cards/day could push reviews toward several hundred per day, and suggested about 4 new/day to stay near 30 minutes a day (anecdotal) — [Anki forum: many more reviews than expected](https://forums.ankiweb.net/t/many-more-reviews-than-expected-with-new-card-settings/62292)
- Users returning after a break face thousands of due cards. One user worked through 10,000 cards over about 60 days — [Anki forum: urgent help](https://forums.ankiweb.net/t/subject-urgent-help-needed-anki-review-cards-issue/46817); [Anki forum: addressing backlog](https://forums.ankiweb.net/t/adressing-backlog/43842)

### Inferences
- For an app built around words met while reading, the strongest-evidence and most-praised design is: save the word together with its original sentence (plus audio), then review it on an expanding schedule. Cloze-style review of the original sentence is supported both by research (spacing works for cloze) and by user preference.
- FSRS is the de facto standard among serious users. It "wins" through review efficiency (fewer reviews for the same retention), which also lowers burnout.
- The biggest SRS risk for a "pleasant, no-pressure" product is a growing backlog after missed days. Sensible defaults (few new words per day, a soft cap on reviews, gentle catch-up after a break) matter as much as the algorithm.
- Memrise's 2024 decision suggests that removing user content or decks people rely on causes strong backlash.

### Gaps
- No rigorous data found on how often pronunciation/audio on cards is requested or how much it is valued. It shows up in vendor feature lists (Language Reactor audio), not in measured user studies.
- No reliable numbers on Lingvist, Drops, Clozemaster or Busuu vocabulary features (no reviews or studies located within the search budget).
- No found study that compares retention for "words from your own reading" against "pre-made decks". The preference evidence is anecdotal (Reddit, LingQ forum).
- The Expertium benchmark gives no numeric log-loss/RMSE values in its text and no "X% fewer reviews" figure.

## 2. What retention data exists (D1/D30 benchmarks, Duolingo DAU/MAU, streak effects)? Do streaks/gamification help or create guilt and burnout?

### Takeaway
Education apps have some of the weakest retention of any category: about 2–8% at Day 30, depending on the source. Duolingo is the big outlier, with Day 1 retention reported around 55% and a DAU/MAU ratio of about 37–39%. Duolingo's own A/B tests show streaks raise short-term retention. But peer-reviewed consumer research finds that a broken streak demotivates people and can make them quit or switch languages, especially when they blame themselves. Forgiveness mechanics reduce that harm (freezes, repair, "slack").

### Cited Findings
**Category benchmarks (vendor sources; methods differ widely)**
- Business of Apps 2025 Education App Report: education Day 30 retention is about 2%, one of the lowest of any sector — [Business of Apps education benchmarks](https://www.businessofapps.com/?p=98187)
- An OneSignal 2024 dataset puts education at about 8% at Day 30; a different method gives a very different number — cited in [Getstream retention guide](https://getstream.io/blog/user-retention/)
- PaywallPro (about 4,000 iOS subscription apps): education Day 1 retention averages 18.8%, against 55% for Duolingo. Getstream lists education Day 1 at 27.5% — [DEV Community / PaywallPro education onboarding](https://dev.to/paywallpro/successful-onboarding-examples-in-education-apps-ajo); [Getstream](https://getstream.io/blog/app-retention-guide)
- All-category baseline is about 25% at Day 1 and about 6% at Day 30 (AppsFlyer 2025, about 11,000 apps, via summaries) — [AppsFlyer 2025 retention benchmarks](https://appsflyer.com/?p=453529); [Braze on reading benchmarks by category](https://www.braze.com/resources/articles/mobile-app-retention)
- Amplitude publishes an education retention benchmark page (numbers not extracted) — [Amplitude education benchmarks](https://amplitude.com/benchmarks/retention/education.md)

**Duolingo scale (primary: SEC filings and shareholder letters)**
- Q3 2025: 50.5M DAU (+36% YoY), 135.3M MAU (+20%), 11.5M paid subscribers (+34%), paid penetration 9.0% of LTM MAU, revenue $271.7M (+41%). DAU/MAU is about 37% (my calculation, not a company figure) — [Duolingo Q3 2025 shareholder letter (SEC)](https://www.sec.gov/Archives/edgar/data/1562088/000162828025049514/q3fy25duolingo9-30x25share.htm); [Press release](https://duolingo.gcs-web.com/news-releases/news-release-details/duolingo-surpasses-50-million-daily-active-users-grows-dau-36)
- Q4/FY2025: 52.7M DAU (+30% YoY); medium-term goal of 100M DAU in 2028 — [Duolingo investor letter](https://investors.duolingo.com/static-files/961ce633-3cee-49d0-bd7a-2c63731d45fb)
- Q2 2026: DAU +23% YoY (two points faster than the previous quarter), MAU +10%, but bookings growth slowed to +8% ($289.1M); revenue $298.5M (+18%). Third-party summary: about 12.7M paid subscribers (+17%) — [Duolingo Q2 2026 letter (SEC)](https://www.sec.gov/Archives/edgar/data/0001562088/000162828026053299/q2fy26duolingo6-30x26share.htm); [GlobeNewswire Q2 2026](https://www.globenewswire.com/news-release/2026/08/05/3339653/0/en/Duolingo-Reports-Second-Quarter-2026-Results.html); [Quartr summary](https://quartr.com/events/duolingo-inc-duol-q2-2026_3P0xhIR9)
- Q2 2026 letter: a one-time "Streak Revival" event let 15.4M learners restore lost streaks; the company says the streak "matters to learners" — [Duolingo investor letter](https://investors.duolingo.com/node/11961/pdf)

**Streaks help (mostly Duolingo self-reported)**
- Learners who reach a 7-day streak are 2.4× more likely to come back the next day — [Duolingo blog: how the streak builds habit](https://blog.duolingo.com/how-duolingo-streak-builds-habit)
- Streak Wager A/B test: significant gains in D1, D7 and D14 retention, with D7 up +14%. Another experiment separating two streak mechanics gave +3.3% D14 retention — [Duolingo blog: streak research](https://blog.duolingo.com/duolingo-streak-research/); [making.duolingo.com](https://making.duolingo.com/how-streaks-keep-duolingo-learners-committed-to-their-language-goals)
- Allowing two Streak Freezes at once raised daily active learners about 0.38%. Duolingo justifies freezes with a UPenn/UCLA finding that a little "slack" motivates more than rigid rules — [Duolingo blog: improving the streak](https://blog.duolingo.com/improving-the-streak)
- Unverified secondary claim: over 5M users have year-plus streaks, and over half of daily learners have 7+ day streaks — [SQ Magazine](https://sqmagazine.co.uk/duolingo-statistics/) (could not find the primary source)
- 2024 quantitative study (Chinese students): gamification integration had a significant positive effect on language achievement, mediated by motivation. It did not measure anxiety — [Frontiers in Psychology 2024](https://www.frontiersin.org/journals/psychology/articles/10.3389/fpsyg.2024.1295709/epub)

**Streaks hurt / guilt and burnout (peer-reviewed and qualitative)**
- Silverman & Barasch, "On or Off Track: How (Broken) Streaks Affect Consumer Decisions", *Journal of Consumer Research*, 2023 (seven studies). Showing an intact streak increases further engagement; showing a broken one lowers it, even when the break was outside the person's control. The harm is stronger when people blame themselves, weaker when the streak can be repaired, and fades with time. Example: a language learner switched to a new language after a broken streak instead of rebuilding in the same one. Silverman advises apps not to highlight broken streaks and to offer other ways to keep going — [CU Boulder research summary](https://www.colorado.edu/business/faculty-research/2023/04/19/or-track-how-broken-streaks-affect-consumer-decisions); [Psychology Today](https://www.psychologytoday.com/us/blog/ulterior-motives/202306/how-broken-streaks-sap-motivation); [UDaily 2024](https://udel.edu/udaily/2024/march/power-of-streaks-motivation-jackie-silverman)
- Qualitative case study (2022, older): "gamification misuse". Duolingo users fixate on points, leagues and streaks and lose focus on learning, with effects on well-being — [arXiv 2203.16175](https://arxiv.org/pdf/2203.16175.pdf)
- The Decision Lab essay "Streak Creep": streaks can sap the joy of the activity itself, so people extend the streak instead of engaging with the content. It cites JCR work in which users see extending a streak as more important than the activity — [The Decision Lab](https://thedecisionlab.com/insights/consumer-insights/streak-creep-the-perils-of-too-much-gamification)
- A practitioner with 1,000 days on Duolingo: fear of losing the streak grows with its length, and losing a 500-day streak "might be enough to make someone quit entirely" (anecdotal) — [ATD blog](https://www.td.org/content/atd-blog/what-1-000-days-of-duolingo-taught-me-about-microlearning-and-gamification)
- A 2026 review analysis says "I didn't actually learn" is the most cited complaint, loudest for the apps that optimize hardest for retention (editorial, weakly sourced) — [unstar.app analysis](https://unstar.app/blog/language-learning-app-reviews-duolingo-babbel-rosetta-stone-2026)
- Mobbin's study of 859 streak designs says streak UIs are "about losing" and claims missing a day barely affected habit trajectories (method unverified) — [Mobbin](https://mobbin.com/blog/streaks-are-about-losing-a-study-of-859-streak-designs)

### Inferences
- Both sides hold. Streaks reliably raise short-term (D1–D14) return rates, but a broken streak is a real churn trigger, and the people most hurt are those who blame themselves. A "no-pressure" design that keeps the upside is supported by the evidence: show progress and continuity (words learned, days practiced this month) instead of a fragile consecutive count, build in slack (freezes, repair, weekly goals), and never frame a lapse as failure. Duolingo's own move toward freezes and the 2026 "Streak Revival" shows that even the most streak-heavy app found broken streaks costly.
- For a small app, the realistic benchmark is the category level (D30 of about 2–8%), not Duolingo's.

### Gaps
- No independent peer-reviewed study of Duolingo's streak mechanics specifically. Duolingo's numbers are internal A/B results.
- No D1/D30 data found for Anki, Memrise, Lingvist, Busuu, Drops, Clozemaster or the Russian apps.
- Some streak-anxiety claims (the JCR study cited by The Decision Lab) could not be checked at the source.
- The education-category benchmarks disagree a lot (D30 of 2% vs 8%; D1 of 14–27.5%). Methods are not public.

## 3. Why do users pay (paywalled features, what converts) and why do they cancel or uninstall?

### Takeaway
Education users mostly buy annual plans, at the highest median prices of any category: $44.99/yr and $9.99/mo. They convert more slowly than other categories (fewer Day 0 conversions), so the value has to be shown over days. In Duolingo's freemium model, people pay mainly to remove friction (ads, hearts/energy limits), and the top tier adds AI. The main reasons for 1-star reviews and churn are friction mechanics that punish practice (the 2025 energy system), ads between lessons, a paywall right after one "free" lesson, trial-billing surprises, repetitive content and a feeling of no real progress.

### Cited Findings
**Conversion and pricing benchmarks (RevenueCat)**
- RevenueCat State of Subscription Apps 2026, education category: median download-to-trial (D30) of 6.5%, among the highest categories. 78.5% of trials start on Day 0, the lowest share of any category. Only 28.5% of conversions happen on Day 0, also the lowest, so education users decide more slowly. 50.3% of trials last 5–9 days. 59–66% of plans are annual. The median yearly price, $44.99, is the highest of any category; the median monthly price is $9.99. D14 revenue per install is $0.30 (second highest). Median first-year revenue per payer on yearly plans is $22.82. There is a large gap between the top quartile and the top 10% — [RevenueCat SOSA 2026 Education](https://www.revenuecat.com/state-of-subscription-apps-2026-education)
- Across categories in 2025: apps with cheap annual plans keep up to about 36% of subscribers after a year, against 6.7% for high-priced monthly plans. 82% of trial starts happen on install day — [RevenueCat SOSA 2025](https://revenuecat.com/state-of-subscription-apps-2025); [RevenueCat 2025 launch post](https://revenuecat.com/blog/company/the-state-of-subscription-apps-2025-launch)
- Education is among the hardest categories for new apps to reach $1k MRR — [9to5Mac on RevenueCat 2026](https://9to5mac.com/2026/03/04/new-report-looks-into-the-sustainability-of-the-subscription-app-market-for-2026/)
- Duolingo cut its free trial from 14 to 7 days, which doubled its experiment speed (from an interview in the RevenueCat report) — [RevenueCat SOSA 2026 Education](https://www.revenuecat.com/state-of-subscription-apps-2026-education)

**Duolingo monetization**
- Paid penetration is 9.0% of LTM MAU and 11.5M subscribers (Q3 2025). About 12.7M subscribers in Q2 2026, with bookings growth slowing to +8% — [Q3 2025 letter](https://www.sec.gov/Archives/edgar/data/1562088/000162828025049514/q3fy25duolingo9-30x25share.htm); [Quartr Q2 2026](https://quartr.com/events/duolingo-inc-duol-q2-2026_3P0xhIR9)
- Max tier (AI features): Q2 2026 call summary says Duolingo may retire Max if its high-end AI features can move into Super without losing revenue. No Max subscriber share found — [Motley Fool Q2 2026 transcript](https://www.fool.com/earnings/call-transcripts/2026/08/12/duolingo-duol-q2-2026-earnings-call-transcript/); [Quartr](https://quartr.com/events/duolingo-inc-duol-q2-2026_3P0xhIR9)
- A PCWorld writer: "Duolingo got easier when I paid for it — that was the problem." Paying removes the friction (unlimited energy/hearts), which also removes the challenge — [PCWorld](https://www.pcworld.com/article/2924235/duolingo-got-easier-when-i-paid-for-it-that-was-the-problem.html)

**Why users churn or complain**
- Energy system (mid-2025): free users get 25 energy points instead of 5 hearts. Energy drains with every exercise, even correct ones, while hearts drained only on mistakes. Duolingo says learners do more under Energy. Several change.org petitions followed (one dated 7 Sept 2025); an Android Authority writer quit over it ("the final straw") — [Duolingo blog: Energy](https://blog.duolingo.com/duolingo-energy/); [Android Authority](https://www.androidauthority.com/quitting-duolingo-energy-system-3599842/); [change.org petition](https://www.change.org/p/duolingo-hearts-not-energy)
- A secondary blog cites an 11,000+ user community poll in which nearly half disliked Energy, with users moving to Babbel or LingQ (unverified) — [techissuestoday](https://techissuestoday.com/duolingo-energy-system-user-backlash)
- Small App Store sample (40 recent 1-star reviews per app). Duolingo complaints centre on energy running out even on correct answers, plus ads and upgrade pressure. Babbel complaints centre on a paywall after one lesson: "'Free' on the App Store, then $18/mo… felt like a bait-and-switch" — [Firecrawl app comparison](https://www.firecrawl.dev/prompts/compare-apps)
- Ads: Trustpilot and Capterra reviewers describe full-screen ads after every lesson on Duolingo's free tier, sometimes "longer than the lessons" — [Trustpilot Duolingo reviews](https://www.trustpilot.com/review/duolingo.com?page=7); [Capterra](https://www.capterra.com/p/210401/Duolingo-for-Schools//reviews/)
- Repetitive and low-quality content: "repetitive lessons, annoying animations… gamification over actual language acquisition". Some AI conversation features feel repetitive. Memrise's price ($89.99) is called hard to justify per language — [Trustpilot UK](https://uk.trustpilot.com/review/duolingo.com?page=5); [unstar.app ranking 2026](https://unstar.app/blog/duolingo-babbel-rosetta-stone-busuu-memrise-language-learning-apps-ranked-2026)
- Trial-billing surprise: a Babbel user forgot to cancel a trial and was charged $84 for a year (editorial blog example) — [unstar.app analysis](https://unstar.app/blog/language-learning-app-reviews-duolingo-babbel-rosetta-stone-2026)

**Russian market (thin evidence)**
- Lingualeo: mixed reviews. Users complain about support, call the paid subscription "a pig in a poke" and note that some extra courses are not included in Premium. It has a wide set of courses and drills. RuStore rating is 3.7 (87 ratings). A Habr commenter left Lingualeo for Puzzle English — [StartPack reviews](https://startpack.ru/application/lingualeo-learn-language/reviews); [Otzovik](https://otzovik.com/review_5744489.html); [RuStore](https://www.rustore.ru/catalog/app/com.lingualeo.android/reviews); [Habr comments](https://habr.com/en/specials/411495/comments)
- Puzzle English: Premium is 999 RUB/month with auto-renewal (App Store RU). Listening practice is praised. Trustpilot is about 3.4 from only 7 reviews — [App Store RU](https://apps.apple.com/ru/app/1032671465); [A2IS reviews](https://a2is.ru/catalog/samoobuchenie/Puzzleenglish/reviews-Puzzleenglish); [Trustpilot](https://pt.trustpilot.com/review/puzzle-english.com)
- Skyeng: reviews are mostly about live tutors and the Talks speaking club, plus flexible free rescheduling; little about the standalone app's vocabulary features — [Skyeng reviews](https://skyeng.ru/reviews/)

### Inferences
- In education, conversion happens later than in other categories (only 28.5% on Day 0), so a trial or free period that lets people feel real progress over several days fits the category. So does a lower-priced annual plan, which RevenueCat links to much better one-year retention.
- Paywalls that punish practice itself (energy draining on correct answers, a paywall after one lesson, ads between lessons) are the most visible churn drivers. For a "pleasant learning" product, the safer model is to never limit how much someone can practise, and to charge for real added value: AI explanations, audio and neural voices, unlimited saved words or books, sync.
- Duolingo's possible folding of Max into Super suggests that a separate AI premium tier did not stand on its own (speculative; no share data found).

### Gaps
- No education-specific trial-to-paid rate, renewal rate or refund rate in the parts of the RevenueCat page that were read. They may be in the gated PDF or the unread second half of the page.
- No reliable data on what Babbel, Busuu, Lingvist, Drops or Clozemaster put behind their paywalls, or how well it converts.
- No Max subscriber share published.
- Russian-market evidence is just a few user reviews; no numbers on revenue, conversion or retention for Lingualeo, Skyeng or Puzzle English.
- Quizlet's move of Learn mode and tests behind a paywall (around 2022–2023, older) is often mentioned but was not confirmed in this search.

## 4. Widgets and notifications: do they help, and what do users dislike?

### Takeaway
Duolingo treats both as retention tools. Its reminder notifications are tuned by a published bandit algorithm that accounts for novelty fading when the same message is repeated, and its widget is designed to make people tap and practise, not just to show stats. Neither has a public, isolated DAU impact figure. Users like widgets that show content (demand for third-party "word of the day" widgets shows this), while guilt-tripping notifications are a well-known meme and irritant.

### Cited Findings
- Yancey & Settles (KDD 2020, older): "A Sleeping, Recovering Bandit Algorithm for Optimizing Recurring Notifications", used to optimize millions of daily Duolingo reminders. Key idea: a notification's effect depends on how long ago that template was last sent, so repeating the same message wears out (novelty effects). Duolingo released 200M notification examples from 35 days — [Duolingo Research paper (PDF)](https://research.Duolingo.com/papers/yancey.kdd20.pdf); [Papers with Code](https://paperswithcode.com/paper/a-sleeping-recovering-bandit-algorithm-for)
- Duolingo's blog on "Duo, the AI behind the meme": the guilt-trip owl notifications are a cultural meme — [Duolingo blog](https://blog.duolingo.com/hi-its-duo-the-ai-behind-the-meme/)
- Duolingo widget: built to "motivate action" (see the widget, tap, finish a lesson, extend the streak). After an in-app promo with an animated install guide at the end of a lesson, "widget installs skyrocketed". No DAU impact figure published — [Duolingo blog: widget feature](https://blog.duolingo.com/widget-feature)
- A 2024 case study: a one-time widget-promo email got the highest install rates from new and at-risk weekly active users. No DAU effect reported — [Contra case study](https://contra.com/p/ZvRgsqLr-duolingo-widget-promo-newsletter)
- Third-party apps such as WidgetLingo (vocabulary on the home screen) exist to fill the gap, which shows user demand for passive word exposure through widgets — [App Store: WidgetLingo](https://apps.apple.com/dk/app/widgetlingo/id1560884784); [Product Hunt](https://www.producthunt.com/products/widgetlingo)
- An iOS developer calls Duolingo the best example of using iOS widgets well (opinion) — [Medium](https://medium.com/@Jager-yoo/the-best-example-of-leveraging-ios-widget-potential-duolingo-f677115ad3f6)

### Inferences
- Rotating, varied reminders work better than a fixed message, because each template loses effect when repeated. A timely, friendly reminder fits a no-pressure product. Guilt framing is risky, given the broken-streak research in Section 2.
- A widget that shows a word to review (with its example sentence) gives passive exposure and a gentle path back into the app. This matches what users seek in third-party word widgets, and it avoids pressure.

### Gaps
- No public numbers on how much widgets or notifications raise retention for any language app.
- No systematic data on notification opt-out or uninstall rates caused by notifications in language apps (only anecdote and meme culture).
