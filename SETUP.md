# Setting up the study database and Google sign-in

About 25 minutes. You need a Google account and a free Supabase account. Do the parts in order: each one needs a value from the one before.

**Your two addresses** (used below):
- App: `https://anuraghalder.github.io/watch_pulse/`
- Local testing: `http://localhost:8000/`

---

## Part A — Turn on GitHub Pages (2 min)

Google sign-in only works when the app is served from a real web address.

1. On GitHub, open the repo → **Settings** → **Pages**.
2. **Source:** Deploy from a branch → branch **main**, folder **/ (root)** → **Save**.
3. After a minute or two, check that `https://anuraghalder.github.io/watch_pulse/` opens.

## Part B — Create the Supabase project (5 min)

1. Go to **supabase.com** → sign in → **New project**.
2. Name it `watch-pulse`, set a strong database password and save it in your password manager, and choose the region **South Asia (Mumbai)**.
3. Wait about 2 minutes for it to be ready.
4. Open **Project Settings** → **API Keys** (or **API** on older dashboards) and note down:
   - **Project URL**: `https://xxxxxxxxxxxx.supabase.co`
   - **Publishable key** (`sb_publishable_…`) or, on older projects, the **anon public** key.
   This key is designed to be public, so it's safe to put in the app. Never use the **secret** / **service_role** key in the app.

## Part C — Create the tables (2 min)

1. In Supabase, open **SQL Editor** → **New query**.
2. Paste the whole of [`supabase/schema.sql`](supabase/schema.sql) → **Run**.
3. Under **Table Editor** you should now see: `contents`, `profiles`, `researchers`, `session_events`, `session_seconds`, `sessions`, `settings`, `studies`.

It's safe to run the file again later, for example after an update. It never deletes data.

## Part D — Set up Google sign-in (10 min)

### D1. Google Cloud: create the sign-in client

1. Go to **console.cloud.google.com** → create a project (e.g. `watch-pulse`) and select it.
2. Open **Google Auth Platform** (on older consoles: **APIs & Services → OAuth consent screen**):
   - **Branding:** app name `Watch Pulse`, your support email, and add `supabase.co` under **Authorized domains**.
   - **Audience:** **External**.
   - **Data access:** add only the scopes `openid`, `.../auth/userinfo.email` and `.../auth/userinfo.profile`. These basic scopes don't need Google's review.
3. Open **Clients** (or **Credentials → Create credentials → OAuth client ID**):
   - Type: **Web application**, name `Watch Pulse`.
   - **Authorised JavaScript origins:** `https://anuraghalder.github.io` and `http://localhost:8000`
   - **Authorised redirect URIs:** `https://xxxxxxxxxxxx.supabase.co/auth/v1/callback` (your Project URL from B4, plus `/auth/v1/callback`).
   - **Create**, then copy the **Client ID** and **Client secret**.
4. **Publishing:** while the app is in **Testing**, only the Google accounts you add under **Audience → Test users** can sign in (up to 100). That's fine for a pilot. For the full focus group, click **Publish app** to move it to **In production**. With only the basic scopes above, no verification is needed.

### D2. Supabase: switch on Google

1. In Supabase, open **Authentication → Sign In / Providers → Google** → turn it on.
2. Paste the **Client ID** and **Client secret** → **Save**.
3. Open **Authentication → URL Configuration**:
   - **Site URL:** `https://anuraghalder.github.io/watch_pulse/`
   - **Redirect URLs:** add `https://anuraghalder.github.io/watch_pulse/**` and `http://localhost:8000/**`
   - **Save**.

## Part E — Connect the app (2 min)

1. Edit [`config.js`](config.js) in the repo. You can use GitHub's pencil icon.
   ```js
   window.WATCH_PULSE_CONFIG = {
     supabaseUrl: 'https://xxxxxxxxxxxx.supabase.co',
     supabaseAnonKey: 'sb_publishable_...'   // or the anon public key
   };
   ```
2. Commit. GitHub Pages updates within a minute or two.

The app now shows **Sign in** and **About you** before the camera step. If `config.js` is left empty, the app runs exactly as before, with no sign-in and nothing saved.

## Part F — Make yourself a researcher (1 min)

Researchers can see everyone's results; participants only ever see their own.

1. Open the app and **Continue with Google** once with your own account.
2. In Supabase **SQL Editor**, run (with your email):
   ```sql
   insert into public.researchers (user_id)
   select id from auth.users where email = 'you@example.com';
   ```

## Part G — Test run (5 min)

1. Open `https://anuraghalder.github.io/watch_pulse/?content=<YouTubeVideoID>`
2. Sign in → fill in **About you** → **Enable camera** → **Calibrate & start** → watch → rate.
3. The report should say **"Results saved to the study database."**
4. In Supabase **Table Editor**, check `sessions` (1 row), `session_seconds` (1 row per second watched) and `session_events`.

---

## Running a study

**Optional study code.** Create one to group sessions, e.g. a pilot:
```sql
insert into public.studies (id, name) values ('S01', 'Pilot – Dec 2026');
```

**Links to send participants:**
```
https://anuraghalder.github.io/watch_pulse/?study=S01&content=<YouTubeVideoID>
```
The YouTube video ID is the content ID. The first viewing registers the video's title, channel and length. Later viewings are checked against that length (±2 s), so a re-edited upload can't be mixed into the same results.

**Close a study** so no more sessions can start:
```sql
update public.studies set status = 'closed' where id = 'S01';
```

**Retire a video:**
```sql
update public.contents set active = false where id = '<YouTubeVideoID>';
```

## The trailer dashboard

Open **`https://anuraghalder.github.io/watch_pulse/dashboard.html`** and sign in with your researcher account (Part F). Participants who open it see only a message saying they don't have access.

**If you ran `schema.sql` before 25 Dec 2026**, run it again once in the SQL Editor. It adds the `curve_cells` view the dashboard needs, and keeps all your data.

To see the layout before you have real data, use **`…/dashboard.html?demo=1`**. It shows sample data under a clear banner.

What it shows:
- **Leaderboard:** each trailer's score out of 100 with its 95% margin of error, first-10-second and last-10-second engagement, the share of viewers who finished it, viewers' own 1–5 rating, and a verdict compared with the average. Trailers with fewer than 8 valid viewers show "Needs more viewers" instead of a rank.
- **Selected trailer:** the audience curve (mean engagement, the spread across viewers, and attention), best and weakest 5-second moments with "watch this moment" links, opening vs. ending, score by age band and gender, and what viewers did (smiling, surprised, tense) over time.
- **Compare:** the trailers chosen in the **Trailers** filter (up to 8 lines, top scores first), overlaid by share of running time. Each trailer keeps its colour as you add or remove others.
- **Data health:** sessions started, finished and valid, and why the rest weren't counted.
- **Filters:** **Trailers** (search, Select all, Clear, Top 3), study, age bands and gender, applied to everything. The trailer selection is saved in the page address, so you can bookmark a comparison or share it with another researcher. **Download CSV** exports the leaderboard.

## Reading the results (SQL Editor or Table Editor)

| View | What it gives you |
|---|---|
| `content_scores` | One row per video: viewers, mean/median score, 95% margin, mean 1–5 rating, camera-vs-rating correlation, `provisional` when there are fewer than 8 viewers |
| `content_scores_by_segment` | The same, split by age band and gender |
| `content_curve` | Audience curve: for each second, mean engagement and its spread, share of viewers reacting, mean smile/surprise/tension/eye movement |
| `content_curve_by_segment` | Audience curve by age band and gender |
| `session_summary` | Every session, with `is_valid` and `view_number` |

Only **valid first viewings** count towards scores. Valid means the session ended normally, covered at least 80% of the video, and had the face in view at least 70% of the time. Change the limits in the `settings` table:
```sql
update public.settings set min_runtime_pct = 75, min_face_pct = 70;
```

## What is stored

- **Stored:** a Google account ID (no name or email outside Supabase's own sign-in table), age band, gender, consent version and time, per-second measurements, events (pause, leave, face out of frame), the 1–5 rating, and device basics (browser, screen size).
- **Never stored or sent:** camera video or images.

**Deleting a participant:** delete them under **Authentication → Users**. Their profile and all their sessions are deleted with them.
