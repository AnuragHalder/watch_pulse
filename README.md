# Watch Pulse

Measures how engaging video content is, second by second, using the viewer's front camera. Built for focus-group testing: each participant watches on their own device, with consent, and the app produces an engagement score, timelines and a self-rating for comparison.

Everything runs in the browser. Camera frames never leave the device; only the scores you export are saved.

## How it works

- **Face tracking:** [MediaPipe Face Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/face_landmarker) reads 478 face points and 52 expression values about 15 times a second.
- **Calibration:** 3 seconds looking at the screen with a neutral face records the viewer's head position, gaze and resting expression.
- **Attention:** head angle and eye gaze compared with the calibration. Looking away, no face in view or switching tabs counts as 0.
- **Reaction:** smile, surprise and tension measured above the viewer's own neutral face, plus fast eye movement. Each second takes its peak reaction, which also lifts the 3 seconds around it.
- **Engagement per second:** `attention × (35% + 65% × reaction)`. A blank face while watching scores 35. The 65% reaction weight can be adjusted in the report.
- **Face framing:** if the face goes out of the camera frame (partly or fully) for more than a second, the video pauses and a popup shows the live camera view with a guide oval. Playback resumes once the whole face fits again. Turning the head while staying in frame is *not* out of frame: it counts as looking away (lower attention).
- **Session flow:** pausing or leaving asks "Do you want to leave or end this session?". On Yes, or when the video ends, the viewer rates engagement from 1 to 5.

## Report

- Overall score (0–100), verdict, and camera score converted to the 1–5 scale next to the viewer's rating
- Attention, time reacting, time blank-faced, look-aways, share of the runtime watched, blink rate
- Engagement and expressions timelines (hover for values, click to jump the video to that moment)
- Peak moments and drop-offs, mix of reactions
- JSON export with the content ID and title, and per-second attention, smile, surprise, tension, eye movement and engagement

## Content

YouTube only. The **YouTube video ID** (the 11 characters after `watch?v=`) is the content ID, so every viewing of the same video is recorded under the same ID. The app looks up the video's title and channel so the ID can be matched to the video, and both are included in the report and the JSON export.

Paste a link or ID, or open the app with the ID in the address, so participants don't have to choose:

```
https://<username>.github.io/watch_pulse/?content=dQw4w9WgXcQ
```

The video's owner must allow embedding on other sites.

## Study database (optional)

With a Supabase project connected (see **[SETUP.md](SETUP.md)**), participants:

1. sign in with Google (their account ID becomes the participant ID, consistent across devices),
2. give age band (BARC India ranges, adults only), gender, and consent — once,
3. watch; the session, per-second measurements and events are saved under the YouTube video ID.

Uploads are queued on the device and retried automatically if the connection drops. Database views pool valid first viewings into a score and an audience curve per video, overall and by age band and gender.

Files: [`supabase/schema.sql`](supabase/schema.sql) (tables, security rules, views) and [`config.js`](config.js) (project URL and public key). Leave `config.js` empty to run without a database.

## Trailer dashboard

[`dashboard.html`](dashboard.html) is for researchers only (Google sign-in plus the `researchers` table). It ranks trailers by engagement score with 95% margins, opening and ending strength, completion and self-rating. It also shows each trailer's audience curve, best and weakest moments and audience-group breakdown, compares up to 3 trailers, and reports data health. Open it with `?demo=1` to preview with sample data.

## Running it

The camera and YouTube need the page to be served from `https://` or `localhost`, not opened as a file.

**Locally:**

```bash
python3 -m http.server 8000
# then open http://localhost:8000
```

**For participants' phones:** turn on GitHub Pages (Settings → Pages → Deploy from branch `main`, folder `/root`). The app is then served over https at `https://<username>.github.io/watch_pulse/`.

## Notes

- Webcam tracking can tell whether someone is looking at the screen. It can't tell where on the screen they're looking.
- Face data is sensitive personal data. Get informed consent from every participant (in India, as the DPDP Act 2023 requires).
- Scoring thresholds are first estimates. Tune the reaction weight against participants' 1–5 ratings after a pilot.
