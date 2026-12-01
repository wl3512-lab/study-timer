# Offer rules

How lock in decides when to offer a math round, what each "no" does, and how it learns.
Each rule below is marked **built** (in the app now) or **planned** (design approved, not coded yet).

## Where things happen

- **Computer: offers.** If you're on the computer, you're working or could be, so offers only appear there. The laptop camera is where the ML (phone and studying detection) runs.
- **Phone: one job only.** During a study session, if you pick up your phone, a small widget reminds you to get off it. The phone never shows offers, and you don't set it up like the laptop camera. *(planned)*

## When an offer appears (built, `menubar/Offer.swift`)

It offers **math only**: other homework gets done anyway, and math needs a protected round. All of these must be true:

1. Math is due within 7 days (homework Thursdays 11:59 pm, quiz Fridays 11:59 pm).
2. You've done under 25 min of math today.
3. Your calendar is free now and stays free for at least 60 min.
4. You've been active on the laptop for about 2 minutes.
5. At night, only if math is due within 24 hours.
6. At least 45 min since the last offer, and no round is already running.

Nothing starts on its own. You start a round with one click or ⌃⌥L.

## What "not now" does (planned)

Tapping **not now** makes the orb ask **"why not?"** with one-tap reasons:

| Reason | What happens |
|---|---|
| later today | asks again in 2 h |
| already did math | no more math offers until that assignment's due date has passed, then they start again for the next one |
| busy / in class | no offers for 90 min |
| tired | no offers for the rest of the evening |
| not today | waits until tomorrow morning |
| no tap within 8 s | no offers for 45 min (same as now) |

## How it learns from "no" (planned)

- If you say "no" at the same hour on the same weekday **3 weeks in a row**, and your calendar looks the same on each of those days, offers stop at that hour for **2 weeks**.
- **One-off "no"s don't count.** A different Tuesday for the gym or groceries (not on the calendar) breaks the streak, so it never becomes a rule.
- **A changed schedule resets the streak.** A new class, or an event that's gone, starts the count over.
- No tap (timeout) never counts toward learning.
- Every answer (start, each reason, timeout) is logged as a labeled example for the offline model (`analysis/offer-model.cjs` in ml-arts-lock-in-handsfree). The log stays on this Mac: `~/Library/Application Support/StudyTimerBar/lockin-log.jsonl`.

## Off-days (built)

About 1 day in 5, the offer rests so you keep choosing when to start yourself. The moments it would have offered are still logged (`holdout`), which gives clean days to test the rules or a learned model against.

---
Decided with Lucy, 2026-12-01. Design-only rules will move to **built** when the redesign is coded.
