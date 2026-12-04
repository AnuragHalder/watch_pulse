# Watch Pulse

Measures how engaging video content is, second by second, using the viewer's front camera. Built for focus-group testing: each participant watches on their own device, with consent, and the app produces an engagement score, timelines and a self-rating for comparison.

Everything runs in the browser. Camera frames never leave the device; only the scores you export are saved.

## How it works

- **Face tracking:** [MediaPipe Face Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/face_landmarker) reads 478 face points and 52 expression values about 15 times a second.
- **Calibration:** 3 seconds looking at the screen with a neutral face records the viewer's head position, gaze and resting expression.
- **Attention:** head angle and eye gaze compared with the calibration. Looking away, no face in view or switching tabs counts as 0.
- **Reaction:** smile, surprise and tension measured above the viewer's own neutral face, plus fast eye movement. Each second takes its peak reaction, which also lifts the 3 seconds around it.
- **Engagement per second:** `attention × (35% + 65% × reaction)`. A blank face while watching scores 35. The 65% reaction weight can be adjusted in the report.
- **Session flow:** pausing or leaving asks "Do you want to leave or end this session?". On Yes, or when the video ends, the viewer rates engagement from 1 to 5.

## Report

- Overall score (0–100), verdict, and camera score converted to the 1–5 scale next to the viewer's rating
- Attention, time reacting, time blank-faced, look-aways, share of the runtime watched, blink rate
- Engagement and expressions timelines (hover for values, click to jump the video to that moment)
- Peak moments and drop-offs, mix of reactions
- JSON export with per-second attention, smile, surprise, tension, eye movement and engagement

## Video sources

- Local video files
- Direct `.mp4` / `.webm` links
- YouTube and Vimeo links (the owner must allow embedding)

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
