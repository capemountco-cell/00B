# Benter

A native iPhone and Mac app for Benter-style horse race handicapping: a fundamental
model blended with the public odds, Kelly staking, and a paper-bet ledger that shows
whether the model actually beats the crowd.

## Layout

- `app/BenterCore` — Swift package with all the logic (odds, model, Kelly, Harville,
  training, ledger) and its unit tests. `swift test` runs them on macOS or Linux.
- `app/Benter` — SwiftUI screens shared by the iOS and macOS targets.
  The Races tab lists the bets to place now and builds Pick 3 to Pick 6 tickets for a budget.
  It also loads Brisnet single-file past performance data files (`.DRF`, or the `.zip` they come in); the readers are `BrisnetFile.swift` and `Unzip.swift`.
- `app/project.yml` — XcodeGen spec. Run `xcodegen generate` in `app/` to get `Benter.xcodeproj`.
- `supabase/functions/benter-api` — the one server endpoint (Supabase project `fillsign`).
  It holds the OpenAI key, reads race cards, writes briefs and stores cloud backups.
- `supabase/migrations` — the `benter_*` tables the endpoint uses.
- `.github/workflows/build.yml` — runs the tests, builds an unsigned `.ipa` and an
  ad-hoc signed `.dmg`, and uploads both as workflow artifacts.

## Server setup

The endpoint needs one secret in Supabase (Edge Functions → Secrets):

- `BENTER_OPENAI_API_KEY` — an OpenAI key made for this project only.
- `BENTER_OPENAI_MODEL` — optional; overrides the default model.

Without the key the app works fully except "Read the card" and "Write a brief".

## Install

- iPhone: sideload `Benter.ipa` with Sideloadly.
- Mac: open `Benter.dmg`, drag Benter to Applications, then right-click → Open the first time.

Benter is a practice and analysis tool. It places no real bets.
