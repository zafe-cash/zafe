# Sounds

Zafe plays a sound and haptic taps at six moments and is silent otherwise. Decided 2026-12-26:
the user picked [ruido](https://ruido.ana.sh) for them, payments included, and asked for few of
them. It replaces the three-strike signature of 2026-10-06 (`scripts/sounds/sounds.py` in
releases up to 0.1.33).

## The set

ruido 0.2.3 (MIT), theme `glass`, saved as files: nothing is fetched or synthesized while the
app runs.

| Moment | ruido cue | Length | Haptic taps (ms) | Where |
|---|---|---|---|---|
| approve | success, subtle | 0.75 s | 0 | payment page, after approving |
| ready | success, normal (this approval completed the payment) | 0.76 s | 0, 75 | payment page |
| sent | success, strong | 0.91 s | 0, 75, 150 | sending screen; a new vault's keys are ready |
| received | notify, normal | 1.13 s | 0, 90 | money arriving while the app is open |
| failed | error, normal | 0.41 s | 0, 90 (one REJECT on Android 11+) | a send or a cancel failed |
| warning | warning, normal | 0.60 s | 0, 140 | once, on opening a request with "Don't approve this" or a lookalike address |

- **Silent on purpose**: buttons, switches, menus, typing, the unlock code, scrolling, sync,
  background checks, other members' sends, history found by a long sync (received counts only
  unmined or up to 2 confirmations, never on the first load or a vault switch). Add a moment
  only if missing it could cost someone money or it closes something they waited for.
- `scripts/sounds/render.py` renders `scripts/sounds/wav/pay_*.wav` (needs `npm` and
  `agent-browser`; one gain for all six, so ruido's balance stays); `scripts/sounds/build.sh`
  turns them into `app/android/app/src/main/res/raw/pay_*.ogg` (`ffmpeg`). Windows and macOS
  builds copy the WAVs (`sounds.py`), Linux takes the Oggs. Never edit either by hand.
- Android: `xyz.zafe/payment_feedback` in `MainActivity` (SoundPool,
  `USAGE_ASSISTANCE_SONIFICATION`; no sound unless the ringer is in normal mode; taps via
  `performHapticFeedback`, which follows the system's touch-feedback setting). Dart:
  `core/feedback/payment_feedback.dart`. Setting Settings > App > Sounds (`zafe_payment_sounds`,
  default on). Haptics play even with sounds off.
- iOS has no handler yet: Dart falls back to haptic taps only. It needs an AVAudioPlayer (or
  `AudioServicesPlaySystemSound`) handler and CAF/M4A copies (iOS can't play Ogg).

## Research (2026-10-06, for the first set)

UI sounds (Material, Facebook, sound-design guides):
- Phone speakers play almost nothing under ~300 Hz: keep the character in 500 Hz-4 kHz.
  Measured: Google's Material hero sounds have 0% energy under 300 Hz, centroid
  1-1.5 kHz.
- Confirmations 50-500 ms, celebrations 0.6-1 s; a tail that overlaps the next action
  makes the app feel slow.
- Material celebrations are fast rising runs (3 notes ~65 ms apart); errors fall.
- Layer each sound: transient (touch), body (pitch), short tail (space).
- One family (timbre, key), a hierarchy (bigger moment = more notes), harmonically
  simple so it survives repetition; test on the phone, pair with haptics.

Payments are different: a signature that says money moved, not UI feedback.
- Apple Pay: two clean strikes ~140 ms apart rising an octave (~1.16 → 2.35 kHz, no
  bass). Apple started from "what does money sound like?", rejected a candidate as "too
  happy and frivolous", and found two simple haptic taps in the sound's tempo beat
  mimicking its waveform (WWDC19 810).
- Mastercard: a 1.3 s, six-note cut of its sonic logo at checkout; 3.4x trust in their
  tests. Visa: under a second, "energetic, optimistic", chosen through focus groups;
  people were 12% more likely to say the merchant cares for their security.
- So: a short ownable motif, clean struck tones, open intervals (thirds read as playful),
  haptics in the same tempo.

Sources: m2.material.io/design/sound, archive.org material-design-sound-resources
(CC BY-SA 4.0, measured, not shipped), medium.com/designatmeta/sound-advice,
20k.org/episodes/facebook-and-google-pixel, withfeeling.com/the-sonic-glossary/ui-sounds,
developer.apple.com/videos/play/wwdc2019/810, qz.com/1547366, investor.visa.com (2019
sensory branding release).
