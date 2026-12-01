# ארכיטקטורה

**סטטוס: החלטה** (למעט סעיפים שמסומנים "הצעה").

## תמונה כללית

```
שחקן (טלפון/דסקטופ)
   │  HTTPS
   ▼
Cloudflare Pages ── משרת את המשחקים: /<GameId>/  (קבצים סטטיים, CDN עולמי)
   │
   │  fetch /v1/...
   ▼
Cloudflare Worker (api) ── נקודת API אחת לכל המשחקים
   ├── D1 (SQLite)            משתמשים, ניקודים, ספירות
   ├── Analytics Engine       אירועי אנליטיקה (כתיבה מאסיבית, שאילתות SQL)
   └── Cache API              לידרבורד ומספר שחקנים, 10-60 שניות
```

כל משחק הוא תיקייה סטטית. השרת לא יודע כלום על תוכן המשחק, רק על `gameId`.

## הלקוח (`common-game-code`)

```
common-game-code/
  src/
    core/        לולאת משחק, fit() עם DPR נכון, SAFE/H, קלט (מגע+מקלדת), סצנות, מעברים
    draw/        פרימיטיבים לציור: txt, rich, btn, rr, bubble, פונטים, פלטות
    screens/     המסכים המשותפים (title, cutscene, lose, result, board, facts, community)
    share/       ערכות שיתוף לפי קהל, קישור אתגר, העתקה, שיתוף מערכת
    api/         קריאות לשרת: scores, board, events, count. תור אירועים עם אצווה וניסיון חוזר
    analytics/   track(name, props) עם הרשימה הסגורה מ־EVENTS.md
    storage/     userId, כינוי, best score. עטיפה בטוחה ל־localStorage
    audio/       סינתזה (tone/noise/sequencer) כמו ב־FallingCEO; קבצי אודיו אופציונליים
    i18n/        מחרוזות התבנית (כפתורים, הודעות) ב־he וב־en, לפי audience
  game.schema.json   סכמת game.json
  build.ts           esbuild: src המשחק + התבנית → dist/index.html אחד (+ assets/)
```

משחק חדש (`Games/<GameId>/`) מחזיק: `game.json`, `content.ts` (כל הטקסט), `play/` (הסצנות
הייחודיות), `assets/` (אם יש), `research.md`. את השאר הוא מייבא.

### קנבס, גודל וחדות

- `W = 360`. `H` נקבע ב־`fit()` לפי יחס המסך, מוגבל ל־`640..780`. משחק עם `maxWidth` מקבל במסך רחב
  `view.fullW` עד הערך הזה ו־`view.x0` שלילי (חוק 8א); `toSafe()` ו־`place()` מתחשבים בזה.
- `SAFE = { top: (H-640)/2, bottom: top+640 }`. ממשק בתוך SAFE, רקע עד `0..H`.
- פיקסלים אמיתיים: `canvas.width = cssWidth * dpr` (dpr עד 3). `setTransform(scale*dpr)`.
  זה התיקון לטשטוש בדסקטופ שקיים במשחקים הנוכחיים.
- overlays של DOM (כפתורי שיתוף, שדה כינוי) ממוקמים ביחידות לוגיות דרך `place()` כמו היום.

## השרת (`server-and-data`)

```
server-and-data/
  worker/
    src/index.ts        ראוטר
    src/routes/*.ts     scores, board, events, count, stats, admin
    src/validate.ts     בדיקות קלט (zod או ידני), מקסימום/מינימום לפי משחק
    migrations/         0001_init.sql, ...   (wrangler d1 migrations)
    wrangler.toml       bindings: DB (D1), EVENTS (Analytics Engine), ADMIN_KEY (secret)
    test/               בדיקות יחידה לראוטים עם miniflare/vitest
  games.json            רישום המשחקים: id, maxScore, minDurationS, שם תצוגה
  backup/export.sh      wrangler d1 export → backups/<date>.sql (מקומי)
```

### API

| שיטה | נתיב | גוף / פרמטרים | מחזיר |
|---|---|---|---|
| POST | `/v1/games/:game/scores` | `{userId, nick?, score, durationS, stage?, version}` | `{rank, total}` |
| GET | `/v1/games/:game/board?limit=10&userId=` | | `{top:[{rank,nick,score,isYou}], you:{rank,score,nick}?, total}`; `you` רק כשהשחקן ברשימה. בלי ספירת דירוג (החלטה 89) |
| POST | `/v1/games/:game/events` | `[{name, ts, props}]` עד 50 | `204` |
| GET | `/v1/games/:game/count` | | `{players}` (cache 60s) |
| GET | `/v1/games/:game/stats?days=7` | header `x-admin-key` | סיכומים יומיים |
| DELETE | `/v1/games/:game/scores/:userId` | header `x-admin-key` | מחיקת טרול |
| DELETE | `/v1/admin/games/:game` | header `x-admin-key` | מחיקת משחק עם השחקנים והניקודים שלו (משחק בדיקת העשן, slug ששונה) |
| DELETE | `/v1/admin/users/:userId?reason=` | header `x-admin-key` | הוצאת משתמש מהדאטה: שורות D1 נמחקות והמזהה נכנס ל־`excluded_users` (שחקני בדיקת העשן, מכשירי הבעלים) |
| GET | `/v1/version` | | `{version, deployedAt}` |

- CORS: רק הדומיין שלנו (ו־localhost בפיתוח).
- Rate limit: 60 בקשות לדקה ל־IP ל־`scores`, 600 ל־`events`, 120 ל־`board` ו־`count` יחד. (Workers Rate Limiting binding, חינמי.)
- הדירוג (`COUNT(*) WHERE score > ?`) נספר פעם אחת לריצה, בשליחת הניקוד. הלוח מחזיר רק את ה־top מהמטמון, והמשחק מציג את הדירוג שקיבל בשליחה (החלטה 89).
- אירועים נשלחים מהלקוח באצווה כל 5 שניות או 10 אירועים, ועם `sendBeacon` ביציאה.
- הלקוח לעולם לא נתקע על השרת: כל כישלון נבלע, המשחק ממשיך, לידרבורד מציג "לא זמין כרגע".

### נתונים (D1)

```sql
users   (user_id TEXT PK, created_at, last_seen, first_game, lang, country, city, device, nick)
scores  (id PK, game_id, user_id, nick, score, duration_s, stage, version, country, created_at)
        INDEX (game_id, score DESC), INDEX (game_id, user_id)
games   (game_id PK, name, max_score, min_duration_s, created_at)
```
- לידרבורד: `SELECT ... WHERE game_id=? ORDER BY score DESC LIMIT 20`. שורה אחת לשחקן למשחק
  (הניקוד הטוב ביותר), `UPSERT` כשמשתפרים.
- מספר השחקנים: `COUNT(DISTINCT user_id)` מתוך scores + ספירת `game_start` מ־Analytics Engine.
  נשמר ב־cache.
- חשבונות: טבלת `accounts` מצמידה הרשמה ל־userId קיים (EVENTS.md, "חשבונות").

### אנליטיקה (Analytics Engine)

כל אירוע נכתב כנקודה: `blobs=[game, name, userId, country, city, device, version, ...props]`,
`doubles=[value]`, `index=game`. שאילתות ב־SQL דרך ה־API של Cloudflare (או דשבורד קטן בהמשך).
מגבלה חינמית: 100K נקודות ביום. **הצעה:** מעל זה, דגימה אוטומטית של אירועי משחק תכופים
(`stage_start`) ולא של אירועי שיתוף.

### עומס

- Workers מתרחב אופקית, אין מה להגדיר.
- D1 הוא מסד יחיד; כתיבה של אלפי ניקודים בשנייה תאט אך לא תיפול. ה־top של הלוח נקרא מ־cache (10 שניות), אבל הדירוג
  של השחקן עצמו (`COUNT(*) WHERE score > ?`) נקרא בכל שליחת ניקוד ובכל צפייה, ועולה עם מספר הניקודים של המשחק.
  סך הניקודים נשמר ב־`games.scores_n` (מיגרציה 0004) ולא נספר.
- אירועים: בדיקת המשחק מול רשימה בזיכרון (`util.isKnownGame`), לא מול D1, כך שאירועים ממשיכים להגיע כש־D1 מחוץ למכסה.
  כתיבות D1 של האירועים (users, players, plays) רצות ברקע ונכשלות בלי להפיל את הבקשה.
- האתר: `_routes.json` מריץ את ה־Worker של Pages רק על עמודים, לא על קבצים סטטיים (שלא נספרים במכסה).
- המסלול: חינמי מ־2026-12-14 (החלטה 93; Workers Paid היה פעיל מ־2026-11-18). גבולות וקיבולת בשיא: `SETUP-CLOUDFLARE.md`. בחינמי הגבול כ־2,000 שחקנים ביום, ולפני השקה גדולה חוזרים ל־Paid לאותו חודש.

### גיבוי ושחזור

- **Time Travel:** D1 שומר 7 ימים בחינמי, 30 ב־Paid. שחזור: `wrangler d1 time-travel restore DB --timestamp=...`.
- **ייצוא מקומי:** `backup/export.sh` מריץ `wrangler d1 export` ושומר `backups/YYYY-MM-DD.sql`
  (לא ב־git). רץ אוטומטית בתחילת `/deploy-server`.
- **עדכון גרסה לא נוגע בנתונים.** migrations הן תוספות בלבד (`ALTER TABLE ADD`, טבלה חדשה);
  אסור `DROP` בלי ייצוא ואישור.

### פריסה

- `/deploy-server`: ייצוא גיבוי → `tsc` → בדיקות → `wrangler d1 migrations apply` → `wrangler deploy`
  → `GET /v1/version` → ‏`GET /v1/games/_smoke/board`.
- `/publish-game <GameId>`: כלי הבאגים → build → `wrangler pages deploy dist` → פתיחת הקישור
  הציבורי → תזכורת לבדיקת טלפון.
- Pages: פרויקט אחד, כל משחק בתת־נתיב `/<gameid>/`. דף הבית (`/`) הוא פורטל המשחקים הקודמים
  (רשימה מ־`games.json`).

### תצוגה מקדימה אישית לקישור אתגר (Pages Function)

`frontend/functions/[game]/index.ts` רץ רק כשיש `?c=` בכתובת: מביא את ה־`index.html` הסטטי של
המשחק, מחליף `og:title`/`og:description` עם HTMLRewriter, ומחזיר. בלי פרמטרים Pages מגיש את הקובץ
ישירות, בלי להריץ קוד. פירוט ובדיקות ב־SHARE.md.

### מסך אדמין (איך קוראים את הדאטה)

`GET /admin` ב־Worker מגיש דף HTML יחיד (מוגן: מפתח האדמין מוקלד פעם אחת ונשמר ב־sessionStorage,
נשלח ב־header). הדף שואל את `/v1/admin/*`. הוא בנוי מסקשנים לפי נושא שנפתחים ונסגרים (הדפדפן זוכר
מה פתוח), ובכל מספר בסיכום יש חץ מול התקופה הקודמת באותו אורך (2026-11-24). למעלה "במבט מהיר" (עיצוב A):
3 תובנות במילים שנבחרות לפי חומרה מתוך כללים קבועים (`gameInsights` / `siteInsights` ב־`admin.html`, צריך לפחות 20
ביקורים כדי לדבר) ו־3 מספרים גדולים. כל שאר הסקשנים סגורים כברירת מחדל:
- **עמוד משחק:** סיכום · משפך ושיעורים (התחילו, סיימו, ניצחו, ניסו שוב אחרי הפסד, שיתפו מתוך מי שסיים, K
  לכל מתחיל) · שלבים (הגעה, אחוז ניצחון, הפסדים, ניסו שוב, עזבו באמצע) · חזרה ומעורבות (D1/D7 קלאסי,
  תוך שבוע, אורך ביקור, מפת יום×שעה בשעון ישראל) · מקורות (ערוצים עם איכות, יומי, מדינות, ערים, מכשירים) ·
  ויראליות (מחזור ויראלי, שיתוף לפי ערוץ, מי הביא חברים, משתף של הבעלים מסומן "נדב") · לידרבורד · טכני
  (שגיאות לפי דפדפן, שגיאות אחרונות, כל האירועים)
- **העמוד הראשי (`site`):** סיכום · תנועה · התנהגות באתר · בין האתר למשחקים · קהילה (הרשמה ונרשמים) · טכני
- סורקים לא נספרים: השרת זורק אירועים של בוטים (`util.deviceOf`), ומשתמשים ב־`excluded_users` מושווים לפי
  8 התווים הראשונים של המזהה (רשימה מלאה עברה את מגבלת 10,000 התווים של ה־SQL API)
- `DELETE /v1/admin/users/:userId?reason=` מוציא משתמש מהדאטה (שורות D1 נמחקות, המזהה נכנס ל־`excluded_users`).
  בדיקת העשן קוראת לו לשני השחקנים שלה
מקור הנתונים: Analytics Engine דרך ה־SQL API של Cloudflare (ה־Worker שואל בשם החשבון עם API token
כסוד) ו־D1. בלי ספריות גרפים, SVG ידני. זה הדבר הראשון שנבנה אחרי נקודות הקצה, כי בלעדיו
האנליטיקה לא נקראת.

### חובה לכל אתר (עמודים סטטיים ב־`frontend`)

| נתיב | מה | למה |
|---|---|---|
| `/privacy` | מה נשמר (userId אנונימי, כינוי, ניקוד, מדינה/עיר), מה לא (IP, אימייל), למה, כמה זמן, איך מבקשים מחיקה | הדבר הראשון שעיתונאי או פלטפורמה בודקים |
| `/terms` | שימוש אישי, בלי אחריות, גיל 13+, הלוח ציבורי, כינויים פוגעניים נמחקים | מגן על הלוח והמחיקות |
| `/contact` | כתובת מייל ליצירת קשר, ובפרט להסרת תוכן (takedown) ולפניות תקשורת, זמן מענה | חוק 4ד; עמוד אחד שמונע מכתב מעורך דין |
| `/about` | מי אנחנו, מה אנחנו עושים, "פרודיה, לא קשור לגופים האמיתיים" | אמינות, ועוזר לכתבות |
| `/accessibility` | הצהרת נגישות קצרה: מה נתמך (reduced motion, ניגודיות, מקלדת), מה לא (משחק קנבס), דרך פנייה | נדרש בישראל לאתרים מסחריים מעל סף; זול לעשות נכון מההתחלה |
| `/404` | עמוד 404 בעיצוב הסטודיו עם קישור לפורטל | קישורים ישנים משיתופים |
| `robots.txt`, `sitemap.xml` | נוצרים ב־build מ־`games.json` | חיפוש |
| `favicon.svg`, `manifest.webmanifest`, אייקוני 192/512 | הסטודיו, לא המשחק | כרטיסיית דפדפן, "הוסף למסך הבית" |
| `og.png` לפורטל | 1200x630 של הסטודיו | שיתוף של העמוד הראשי |
| `.well-known/security.txt` | מייל לדיווח אבטחה | מקובל, שתי שורות |
| שורת קרדיטים ב־`/about` | פונטים, סאונד, ספריות, לפי רישיון | רישיונות פונטים דורשים זאת |
| באנר קוקיז | **לא.** אין קוקיות של צד שלישי ואין פרסום; ה־userId הוא זיהוי פונקציונלי בצד ראשון. מתועד ב־/privacy. אם ייכנסו פרסומות, זה משתנה | |

## כלים (`other-services`)

```
other-services/
  skills/event-research/   /event-research "<נושא>": תקציר, דמויות, זוויות הומור, הומור מקומי,
                           רגישויות, הרגע שמשתפים, מקורות עם תאריכים → research.md
  skills/deploy-server/
  skills/publish-game/
  bugcheck/                כלי בדיקת הבאגים (ראה למטה)
```

### כלי בדיקת הבאגים (`bugcheck`)

1. **סטטי:** `tsc --noEmit`, `game.json` מול הסכמה, שדות חובה לא ריקים, קבצים שהדף טוען קיימים,
   אין `localStorage`/`fetch` ישירים (חוק 12), charset ו־viewport.
2. **ריצה על כל מסך:** Playwright headless טוען את ה־build, קופץ לכל סצנה דרך `__go(scene)`,
   מריץ שניות אחדות עם `__advance`, אוסף שגיאות JS, מצלם צילום מסך לכל מסך ל־`bugcheck/out/`.
3. **מובייל ומגע:** אותו מעבר בשלושה גדלים (iPhone SE, iPhone 15, Pixel 8), מגע אמולציה,
   בדיקה שכל כפתור באזור הבטוח ובגובה ≥44, ואין גלילה של הדף.
4. **שרת:** מול Worker מקומי (`wrangler dev`): שליחת ניקוד, קריאת לידרבורד עם השורה, שליחת
   אירועים, ניקוד מעל המקסימום נדחה.
5. **ריצה מלאה (playthrough, החלטה 69):** `bugcheck/playthrough.mjs` משחק את המשחק מהשלב הראשון ועד מסך הסוף עם
   הבוט של המשחק (`Games/<GameId>/playthrough.mjs`), בשעון ידני (`__manual`) ועם seed קבוע. בודק: כל שלב במשחק
   (`__stages`) מופיע בקשת העלילה וההפך; כל שלב מושג ומסתיים בלחיצות מקשים אמיתיות, עם צילום לכל שלב ל־`out/playthrough/`;
   המשחק נגמר (בניצחון, אלא אם הקשת אומרת `endsBy: 'end'`); משחק קפוא 5 שניות או שלב שלא נגמר = אדום; אותו seed
   פעמיים נותן אותה ריצה בדיוק (אחרת צהוב: יש עוד `Math.random` או זמן אמיתי במשחקיות); הפסד מאולץ בכל שלב ו"חזרה
   לשלב" מחזירה לאותו שלב. `--quick` מדלג על הסעיף.

הפלט: דוח אחד `bugcheck/out/report.md` עם ירוק/אדום לכל סעיף, ובסופו כרטיס המסירה (חוק 21ב). אדום חוסם פרסום.

**`Games/<GameId>/playthrough.mjs`** (לא נכנס ל־build): `arc` = `{ start, stages: [{ id, beat, maxSeconds? }], end,
endsBy: 'win' | 'end', maxSeconds? }`, קשת העלילה מחוק 2א כשורה לכל שלב; `bot` = פונקציה לכל שלב
`({ world, peek, t }, io)` שנקראת כל 1/30 שנייה של משחק, קוראת מצב (`__world`, `__peek`) ולוחצת מקשים
(`io.press/down/up/hold`); הבוט לא כותב מצב משחק. `forceLose()` (אופציונלי) רץ בדף ומכריח הפסד, רק לבדיקת מסך ההפסד.
דוגמאות: `Games/HalfMarathon/playthrough.mjs`, `Games/FlightHeros/playthrough.mjs`.
