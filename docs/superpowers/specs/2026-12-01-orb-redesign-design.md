# lock in: glass orb redesign (design spec)

Date: 2026-12-01 · Status: **draft for Lucy's review** · Branch: `aura-menubar`

## Goal

Give the StudyTimerBar menu bar app ("lock in") a new look built around one character: a **liquid glass orb**.
The look and feel change, but **what the app does stays the same**. Timer logic, presets, join a friend,
Today logging, the camera/phone bridge, receipts and the offer rules in `docs/offer-rules.md` keep their behaviour.
The one behaviour change is the offer's "yes" flow and decline reasons, which `offer-rules.md` already marks as **planned**.

The mockups referenced below are in `.superpowers/brainstorm/74623-1796155799/content/` (gitignored). The newest
version of each was approved.

## Scope and build order

This spec is too big to build in one go. It splits into four sub-projects, each with its own plan, built in this order:

1. **Orb engine + running panel + menu bar.** Metal orb, states, faces, menu bar ring.
2. **Setup + settings.** The wheels setup and the tabbed settings.
3. **Offer redesign.** Drop animation, offer face, yes → prefilled setup, "why not?" reasons, see-your-no's list.
4. **Onboarding + nudges for other people.** Onboarding, personal models, sticky note, due-date sources. This is the
   largest and most open part, so it gets its own spec pass before planning.

Sub-projects 1–3 are fully described below. Sub-project 4 is captured so the decisions aren't lost.

---

## 1. Orb engine, running panel, menu bar

### The orb
- A 3D raymarched metaball. A main sphere plus 4 small buds that grow out, drift and melt back in, with a gentle surface wobble.
- **Look:** fixed at glass ≈ 0.45 on the glass ↔ soft blend. Glass gives see-through refraction with a thin-film rainbow rim; soft gives a milky, diffused look. This is not a setting. (`orb-glass-v4.html`)
- **Colors:**
  - 4 color stops, blended around the surface.
  - 5 presets: Holo, Aqua, Bloom, Pearl, Ember.
  - Users can also set custom stops.
- **Liquid motion:**
  - Default 2.35, the lively end.
  - Range 0.4–2.4.
  - Adjustable in Settings → orb.

### States (`orb-states-v3.html`, faces in `faces-v5.html`)

| State | Orb | Face (only while a timer runs, never in the menu bar) | Label |
|---|---|---|---|
| focus | liquid, buds drifting | happy, cycling A → B → C with morphs | focus · <subject> |
| break | buds melt in over ~1.5 s, then one sphere breathes **2.5 s in / 2.5 s out**; liquid slows to 25% | relaxed, eyes + mouth, idle animation | break · breathe in / breathe out |
| phone, 0–8 s | unchanged | unchanged | phone · Ns |
| phone, last 7 s of the 15 s | anger ramps to 0.35 × (progress²): pink-red tint, small spikes | — | phone · Ns |
| phone, angry | red/magenta palette, slow liquid ferrofluid spikes, churn 1.7×, small sine tremble, red panel glow | angry brows (white bars slanting to the middle, on the glass) | put the phone down |
| leaving the phone | anger eases out slower than it came in | — | — |
| away | **frozen**, dimmed to ~55%, no motion at all | confused, cycling all three | away |
| paused | frozen, dimmed | — | paused |

- Anger snaps in about 3× faster than it eases out.
- Every animation loop clamps `dt`. A negative or huge `dt` froze the faces-v5 mockup.

### Running panel (`orb-glass-v4.html`)
- A frosted panel with the orb on top, the big time, and the state label.
- **Buttons:** frosted, milky-white, neumorphic glass with a soft shadow underneath.
  - Only the primary button gets a faint iridescent rim.
  - Pause and end are round icon buttons.
  - Button text never wraps.

### Menu bar (`menubar-v3.html`)
- **Icon:** the same orb at 18 pt, framed tighter and slightly milkier so it reads on light and dark bars. Buds are damped.
- **Time-left ring (P):** a thin ring around the orb that runs down. Rainbow in focus, mint on a break, red when angry.
- **States:** the orb animates the same way as the big one (liquid, breathing, angry). The phone alert ("phone down?") keeps its text.
- The existing bar styles stay: icon + time, icon only, time only.
- **CPU budget:**
  - Renders at ~15 fps, only while the state is moving.
  - Frozen when paused, away or idle: no timer runs and the last frame is reused.

### Implementation approach (approved: Metal)
- **One renderer:** an `OrbRenderer` class that owns the Metal device, the pipeline, and a fragment shader ported line-for-line from the mockup GLSL.
  - Uniforms: time, look, break, breath, anger, colors and zoom.
  - The shader compiles at runtime from a source string (`device.makeLibrary(source:)`), so `build.sh` needs no metallib step.
- **Panel orb:** an `MTKView` wrapped in `NSViewRepresentable`. This works on macOS 13, the app's minimum; `.layerEffect` would need 14.
  - Runs at 60 fps only while the popover is visible.
  - Set `isPaused` when the popover is hidden or the state is frozen.
- **Menu bar orb:** the same renderer draws offscreen into a 36×36 texture, then converts it to `NSImage` for `statusItem.button.image`.
  - Driven by a 15 fps timer that runs only in animated states.
  - The ring is drawn with Core Graphics on top.
- **State model:** an `OrbState` struct holds the targets (break, anger, frozen, dim). An `OrbAnimator` eases toward them with the time constants above, so a state change never jumps.
- **Faces:** SwiftUI `Shape`s overlaid on the orb, morphed with `animatableData`.
- **Fallback:** if Metal is unavailable, show a static pre-rendered orb image per state. No crash.

### Visual quality (Lucy: "as good as possible")
Looks come first. Every item below should be at least as good as the browser mockups, and better where Metal allows:
- **Full Retina resolution.**
  - The drawable matches the backing scale (2×).
  - No upscaled or blurry orb anywhere.
- **Smooth edges.**
  - The panel orb is supersampled (it renders at 2× and resolves down), so the glass rim never stair-steps.
  - The menu bar orb renders at 72×72 and is downsampled to 36×36 (18 pt @2×).
- **Wide color.** The view uses Display P3, so the pastel and rainbow rims look richer than they did in the browser (sRGB).
- **ProMotion.**
  - The panel orb runs at the display's maximum rate (up to 120 Hz) while visible.
  - The menu bar orb stays at 15 fps to save CPU.
- **Real refraction.**
  - The glass bends the panel's actual frosted background, not a flat gradient.
  - The panel background is passed in as a texture.
- **Higher shader quality than the mockups.**
  - More raymarch steps, with no edge holes on the angry spikes.
  - Soft ambient occlusion where buds meet the body.
  - A subtle contact shadow under the orb.
- **Motion.**
  - All state changes ease, with no pops.
  - The offer drop uses spring physics.
  - Face morphs interpolate shapes; no cross-fading.
- **Check.** Each state is compared side by side with its mockup screenshot, on a Retina screen, in light and dark, before a sub-project is called done.

## 2. Setup and settings

### Setup: J wheels with P1 preset chips (`setup-v5.html`, `setup-v6.html` P1)
- The orb sits on top and shows the **total** (`focus × rounds + break × (rounds − 1)`, e.g. "2h 10m") and "done ~6:19 pm".
- **Three wheels: FOCUS / BREAK / ROUNDS.** They scroll or drag vertically. Ranges stay the same: focus 5–180 in steps of 5, break 1–60, rounds 1–12.
- **1 round:** the break wheel is muted (opacity .28, grayscale, struck through, labelled "NO BREAK", not interactive). The total ignores the break.
- **Preset chips under the wheels:**
  - Example chips: `25/5 ×4 · 50/10 ×3 · 90/15 ×2`.
  - Tapping a chip spins the wheels to it.
  - A **+** chip appears only when the current setup isn't saved yet.
  - Right-click deletes a chip. The max preset count is unchanged.
- **One primary button: "lock in".**
- **Join a friend:** a small link underneath. It opens the existing share-code field; the behaviour is unchanged.
- Removed: the dial ring, the stepper card, and the long summary text.

### Settings: V, five tabs (`settings-v2.html`)
- **orb:** colors (presets + 4 stops), liquid motion, menu bar style and ring. No look slider.
- **sound:** background sound and chimes.
- **alerts:** notifications, with the existing pencil editor kept.
- **spotify**
- **general**
- Everything currently in Settings keeps its function. It only moves into a tab.

## 3. Offer redesign (behaviour per `docs/offer-rules.md`, look per `offers-v6.html`)

- **Arrival:**
  - A menubar-sized bead glides out of the icon, lands, and dissolves into a small rainbow mist.
  - A ripple ring uncovers the orb. The clip opens to 75% and is then removed, so the orb is never cut off.
  - No small-to-big zoom.
  - Leaving plays the same in reverse, back into the icon.
- **Content:**
  - "math?" and "25 min · free till 4" sit inside the orb. Hovering shows the reason.
  - Buttons: **yes** / **not now**.
- **Window:** a borderless, non-activating `NSPanel` under the menu bar, hosting the Metal orb with a spring animation.
- **Offer face:**
  - Hopeful pill eyes with a slow blink and a tilt bob.
  - Fades in only after the mist clears; never on the bead or in the menu bar.
  - yes → ^^ hop (~650 ms). A reason or timeout → content ‿‿ (~750 ms). Never sad.
- **yes:**
  - The orb glides home and the setup popover opens, prefilled: math, 25 / 5, rounds that fit before the next calendar block, and a line saying "fits before 4:00 pm".
  - The session starts **only on lock in**. Clicking outside starts nothing.
- **not now:**
  - The orb asks "why not?" with one-tap reasons and an 8 s timeout.
  - The effects of each reason and the slow-learning rule are exactly as in `offer-rules.md`.
- **See your no's:**
  - A list in the orb popover under "coming up". On top: what it decided. Below: the raw taps.
  - Tapping a row → **that's wrong**: the row is removed, its effect undone, and it's dropped from the training data.
- **Unchanged:** the rest of `Offer.swift`: when it offers (math only, 7-day window, <25 min today, 60 free min, active 2 min, night rule, 45 min gap) and off-days with `holdout` logging.

## 4. Onboarding and nudges for other people (captured; separate spec pass)

From `onboarding-v8.html`, approved:
1. **hello:** "hi, let's lock in", subtitled "a pomodoro timer that tracks itself". Rows for studying / on your phone / away, each with a mini face orb.
2. **teach me you:** Face ID-style tick ring, 4 poses as levels, an accuracy meter, an 80% gate, "your model unlocked".
   - An adaptive bonus round asks only for weak or unsure poses. It stops after 2 batches with no gain.
   - The score is accuracy on 1-in-5 held-back photos. Training is optional; the user can stop any time.
3. **want nudges?** Skipping leaves them off.
4. **what's due?:**
   - Multi-select sources: sticky note (main), Brightspace/Canvas private iCal link, Google Calendar.
   - Duplicates merge: same class + kind, due within a day. The school feed's time wins.
5. **ready**
6. **later:** the sticky note opens anytime from the orb or ⌃⌥N.
   - One line per assignment ("calc hw 6 thu").
   - A card turns amber when information is missing.

- **Models:**
  - Each person gets a camera model and an offer model. Each blends with Lucy's base model through a confidence gate: the user's model decides only when it is ≥ 80% sure **and** has ≥ ~30 of their own examples; otherwise the base model decides.
  - Both models are blended the same way.
- **Nudges:**
  - "Nudges" are offers for other users.
  - Each class has its own switch, all off by default.
  - The calendar-free check only happens when Google Calendar is connected.
- **Open before planning this sub-project:**
  - The on-device training approach (Create ML / updatable Core ML vs keeping the browser TF.js sketch).
  - Whether ⌃⌥N is OK as the sticky-note shortcut.
  - Where the sticky-note data lives.

## Testing
- **Orb:** snapshot-render each state offscreen and compare it against reference PNGs exported from the mockups (a loose pixel tolerance). The animator's ramps get unit tests: anger reaches 0.35 by 15 s, snaps to 1, then eases out.
- **Menu bar:** a perf check over a 10 min focus session. CPU stays under ~2% on an M-series Mac, and drops to 0 redraws while paused or away.
- **Setup:** unit tests for the total formula and the 1-round muted break. Presets keep their current behaviour, and the existing tests in `StudyTimerBar.swift` still pass.
- **Offer:** the existing offer tests still pass. New tests cover each decline reason's quiet window and the 3-weeks-in-a-row learning rule.
- **Manual pass:** compare against each mockup, light and dark, before calling a sub-project done.

## Out of scope
- Any change to when offers fire, or to timer, logging, camera or phone-bridge behaviour.
- The phone widget ("get off your phone"). It is planned in `offer-rules.md`, but it's a separate project.
- Retraining with Braxton's samples.
