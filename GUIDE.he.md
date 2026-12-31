# שדרוג LiteLLM צעד אחר צעד

31.12.2026

מעתיקים את ה-DB בלי הלוגים, ו-LiteLLM 1.108.35 רץ על ההעתק. קודם ב-staging, ושם בודקים ש-API key קיים עובד. אחר כך בפרודקשן. מה-DB הישן רק קוראים, ולכן הדרך חזרה היא פקודה אחת.

כל הצעדים האלה רצו על Kubernetes 1.34 עם הקבצים מהרפו הזה, עם האימג'ים הרשמיים ועם נתונים מדומים. הלוג המלא, באנגלית, נמצא ב-`test-log.en.txt`.

## חלק 1: להביא את הקבצים

**צעד 1. להוריד את הרפו ואת האימג',** במחשב עם אינטרנט ועם Docker:

```bash
git clone https://github.com/ttbeast10/litellm-upgrade-bundle-public.git
cd litellm-upgrade-bundle-public
bash 0-image.sh get litellm-database
```

כותבים את האימג' שרץ היום: `litellm-database`, `litellm` או `litellm-non_root`. הסקריפט מוריד מ-Docker Hub את האימג' הרשמי של 1.108.35, לפי digest קבוע, לתיקייה `image`. הגודל בין 385 ל-650MB, ל-linux/amd64.

אם האימג' כבר נמצא ב-registry, או שהקלאסטר מושך לבד מ-Docker Hub, מדלגים על השורה האחרונה ועל צעד 3.

**צעד 2. למלא שלוש שורות.** במחשב עם גישת `kubectl` לקלאסטר פותחים את `settings.sh`, וכותבים את ה-namespace, את שם ה-Deployment של LiteLLM ואת שם הפוד של Postgres:

```bash
kubectl get deploy,pod -A | grep -iE "litellm|pg|postgres"
```

**צעד 3. להעלות את האימג' ל-registry.** אם אין ל-registry גישה לאינטרנט, מעתיקים את כל התיקייה למחשב שמגיע אליו. אחר כך כותבים את השם המלא הרצוי:

```bash
bash 0-image.sh push <registry>/<project>/litellm-database:v1.108.35
```

טוב: השורה מתחילה ב-`OK`. אם השם הזה הוא לא שם האימג' של היום עם הטאג החדש, כותבים אותו גם ב-`IMAGE=` בתוך `settings.sh`.

## חלק 2: ה-staging, וה-API key שלכם

הפרודקשן ממשיך לעבוד בכל החלק הזה.

**צעד 4. לבדוק.** הפקודה רק קוראת.

```bash
bash 1-check.sh
```

עם שורות `OK` לא עושים כלום. לשורת `LOOK`:

| מה כתוב ב-LOOK | מה עושים |
| --- | --- |
| ה-master key הוא `sk-1234`, או שאין | ממשיכים. הסקריפטים נותנים ל-1.108.35 לעלות איתו. מחליפים אותו בסוף |
| יש מיגרציה שלא הסתיימה | ממשיכים. הסקריפטים מתקנים את זה בהעתק |
| יש Redis | ממשיכים. ה-staging רץ בלעדיו |
| `fallbacks` כתוב כטקסט | משנים אותו ב-`config.yaml` לרשימה, `[{"model-a": ["model-b"]}]` |
| הכתובת של ה-DB כתובה בתוך `config.yaml` | מעבירים אותה למשתנה `DATABASE_URL` לפני צעד 7 |
| יש Argo CD או HPA | מכבים לפני צעד 7, ומדליקים שוב אחרי צעד 9 |

**צעד 5. לבנות staging.**

```bash
bash 2-staging.sh
```

הסקריפט יוצר namespace חדש, `litellm-staging`, עם Postgres משלו, עם העתק של הפרודקשן בלי הלוגים, ועם LiteLLM 1.108.35 ואותו master key. טוב: `LiteLLM is up`.

**צעד 6. אותו API key, מול הפרודקשן ומול ה-staging.** מכינים מפתח שמשתמשים בו היום, מודל שהוסיפו ב-UI ושהמפתח מורשה לקרוא לו, ואימייל וסיסמה של משתמש רגיל.

```bash
bash 3-compare.sh
```

הסקריפט שולח לשניהם את אותה בקשה עם אותו מפתח, ועוד "hi" קצר לכל מודל ששמור ב-DB. טוב: `same` בכל שורה, ובסוף:

```text
Your key on production: 200
Your key on staging: 200
OK    the same API key works on staging
```

| המפתח שלכם ב-staging | מה זה אומר |
| --- | --- |
| 400 `Invalid model name` | ה-staging לא מצליח לפתוח את המודלים. ה-master key שלו שונה מזה של הפרודקשן |
| 401 | המפתח נוצר אחרי ההעתקה. מריצים שוב את צעד 5 |
| 500 או 0 | ה-staging לא מגיע לשרת של המודל |

כדי לראות את ה-staging בדפדפן, מריצים את זה ופותחים את `http://localhost:4000/ui`:

```bash
kubectl -n litellm-staging port-forward svc/litellm 4000
```

**מעכשיו יש ב-staging מפתחות אמיתיים.** מי שיכול לקרוא את ה-namespace הזה יכול להשתמש בהם, ולכן מוחקים אותו בצעד 10.

## חלק 3: הפרודקשן

**צעד 7. לשדרג.** LiteLLM למטה בזמן הצעד הזה. הלקוחות מקבלים 503 עד שהוא נגמר, וזה צפוי. בהרצות הבדיקה זה לקח בערך חצי דקה.

```bash
bash 4-upgrade.sh
```

הסקריפט מריץ את הבדיקות, ומבקש להקליד `upgrade`. אחר כך הוא יורד ל-0 פודים, מעתיק שוב ל-DB חדש ששמו `new`, מעלה עליו פוד אחד של 1.108.35, ומריץ את אותן בדיקות. טוב: `RESULT: all 12 the same`. המספר משתנה לפי כמות המודלים.

**צעד 8. להתחבר ל-UI בדפדפן,** פעם כ-admin ופעם כמשתמש רגיל, ולראות שהמודלים והמפתחות שם.

**צעד 9. להחזיר הכול למקום.**

```bash
bash 6-finish.sh
```

הסקריפט מחזיר את ה-probes ואת מספר הפודים הרגיל. אחר כך כותבים בצ'ארט או במניפסטים את הטאג החדש, ואת השם `new` בסוף של `DATABASE_URL`. בלי זה, ה-deploy הבא יחזור ל-DB הישן.

**צעד 10. למחוק את ה-staging.**

```bash
bash 2-staging.sh delete
```

## הדרך חזרה

```bash
bash 5-back.sh
```

הסקריפט מחזיר את 1.91.3 על ה-DB הישן, ומריץ שוב את הבדיקות. הוא עובד אחרי צעד 7, וגם אחרי צעד 9. מפתחות ומודלים שנוצרו אחרי השדרוג נשארים רק ב-DB החדש.

כדאי לשמור את ה-DB הישן כמה שבועות. רק המחיקה שלו מפנה את הדיסק, ואחריה אין דרך חזרה.

## אם זה לא עולה

הסקריפט מדפיס את השורות האחרונות של הלוג. בפרודקשן קודם חוזרים אחורה, ורק אז בודקים:

| מה כתוב בלוג או בסקריפט | מה עושים |
| --- | --- |
| `the cluster can't pull the image` | בודקים את השם ב-registry, וכותבים אותו ב-`IMAGE=` בתוך `settings.sh` |
| `P3009` או `Migration completion could not be verified` | מריצים שוב את אותו סקריפט. הוא מתחיל מהעתק חדש |
| `the master key is a publicly known default` | זה עלה בלי הסקריפטים. מסתכלים בצעד 4 |
| `must be a list of model names` | מתקנים את `fallbacks`, כמו בצעד 4 |
| כל דבר אחר | מחפשים את השורה ב-[issues של LiteLLM](https://github.com/BerriAI/litellm/issues) |

## אם ה-master key היה `sk-1234`

עושים את זה אחרי צעד 9. `<new-key>` הוא ערך ארוך ואקראי שמתחיל ב-`sk-`. שומרים אותו במקום בטוח.

```bash
kubectl -n <namespace> scale deploy/<litellm> --replicas=1
kubectl -n <namespace> set env deploy/<litellm> LITELLM_MASTER_KEY=<new-key> \
  LITELLM_MIGRATE_FROM_MASTER_KEY=sk-1234 \
  LITELLM_DANGEROUSLY_PERMIT_WEAK_OR_UNSET_MASTER_KEY-
```

LiteLLM מצפין מחדש את המודלים לבד. המפתחות של המשתמשים לא משתנים. כשהמודלים עונים, מוציאים את `LITELLM_MIGRATE_FROM_MASTER_KEY`, חוזרים למספר הפודים הרגיל, וכותבים את המפתח החדש גם ב-Secret.

## ביד, בלי הסקריפטים

למקרה שאי אפשר להביא את הסקריפטים. גם הפקודות האלה נבדקו.

**להעתיק את הפרודקשן ל-staging שכבר קיים.** ה-master key ב-staging חייב להיות זה של הפרודקשן.

```bash
kubectl -n <prod> exec <postgres-pod> -- pg_dump -U <user> -Ox \
  --exclude-table-data='*pend?og*' <db> > copy.sql
kubectl -n <staging> exec <postgres-pod> -- createdb -U <user> new
kubectl -n <staging> exec -i <postgres-pod> -- psql -q -U <user> new < copy.sql
rm copy.sql
```

טוב: אין שורה שכתוב בה `ERROR`. אחר כך שמים ב-LiteLLM של ה-staging את הטאג `v1.108.35`, את ה-master key של הפרודקשן, ו-`DATABASE_URL` שנגמר ב-`/new`. מוציאים מההגדרות שלו את ה-Redis של הפרודקשן.

**הבדיקה של ה-API key.** מריצים פעם אחת עם הכתובת של הפרודקשן, ופעם אחת עם הכתובת של ה-staging:

```bash
curl -s https://<litellm>/v1/chat/completions \
  -H "Authorization: Bearer <api-key>" -H "Content-Type: application/json" \
  -d '{"model":"<model>","messages":[{"role":"user","content":"hi"}]}'
```

**הפרודקשן.** הפקודה הראשונה מראה את המספר של ה-revision הנוכחי. רושמים אותו בשביל הדרך חזרה.

```bash
kubectl -n <prod> rollout history deploy/<litellm>
kubectl -n <prod> scale deploy/<litellm> --replicas=0
kubectl -n <prod> exec -it <postgres-pod> -- sh
```

מחכים עד שלא נשאר פוד של LiteLLM. אז, בתוך הפוד של Postgres:

```bash
export PGUSER=<user>
createdb new
pg_dump -Ox --exclude-table-data='*pend?og*' <db> | psql -q new
exit
```

ושוב בחוץ:

```bash
kubectl -n <prod> set image deploy/<litellm> <container>=<image>:v1.108.35
kubectl -n <prod> set env deploy/<litellm> DATABASE_URL='postgresql://<user>:<password>@<host>:5432/new'
kubectl -n <prod> scale deploy/<litellm> --replicas=1
```

**חזרה, ביד:**

```bash
kubectl -n <prod> scale deploy/<litellm> --replicas=0
kubectl -n <prod> rollout undo deploy/<litellm> --to-revision=<number>
kubectl -n <prod> scale deploy/<litellm> --replicas=1
```

## מה נבדק, ומה לא

- **המקרה הרגיל:** master key אקראי, Postgres 16, ‏300,000 שורות לוג, צוות, משתמש רגיל, 8 מפתחות ו-3 מודלים מה-UI. מעבר דרך staging, שדרוג, דרך חזרה ושוב שדרוג: 12 בדיקות מתוך 12 זהות בכל פעם.
- **מקרה קשה יותר:** `sk-1234`, ‏Redis, מיגרציה שלא הסתיימה, 2 פודים, Postgres 14 ב-namespace אחר, ומשתמש DB שלא מורשה ליצור databases. הכול עבר, וגם הדרך חזרה וההחלפה של `sk-1234`.
- **ה-master key שגוי ב-staging:** שתי ההתחברויות עדיין עבדו, אבל צעד 6 נכשל עם 400, כמו שצריך.
- **שינויים שבאים עם 1.108.35:** ניהול ארגונים (organizations) דורש רישיון LiteLLM Enterprise, ומפתח שחרג מהתקציב מקבל 422 במקום 429.
- **לא נבדק:** אחסון רשת כמו NFS, ‏DB גדול מאוד, מודלים אמיתיים, Argo CD, ‏SSO, ואימג' של Postgres שהוא לא הרשמי.
