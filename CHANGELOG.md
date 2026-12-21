# Changelog

This project follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## NoraGlass [0.1.4] - 2026-12-21

### Fixed

- Re-establish Bluetooth wake notifications after a connection drop or radio reset; ignore subscription callbacks
  from an earlier connection so they cannot suppress the current connection's subscription.
- Honor setup cancellation before saving a verified result, and prevent delayed setup completion from changing
  a newer setup screen.
- Accept pairing success responses only over HTTP with a 2xx status. Redirects and non-HTTP responses cannot
  proceed as successful setup responses.

### Verification limits

- These are connection-recovery and setup correctness fixes. The reported final Meta HTTP 403 is still denied;
  its cause and recovery on the owner's glasses are not established. No authentication or trust checks are relaxed.
- The Lock Screen widget and existing data/signing identities are retained. Short physical-button release remains
  a separate selectable trigger; actual button-event delivery still needs verification on the glasses.

## [0.1.0] - 2026-11-23

### Added

- Setup for Ray-Ban Meta Clubmaster (Audio) using Meta's signed hand-over, with encrypted Bluetooth, background
  reconnection and battery, case, charging and wearing status.
- A voice assistant with "Hey Meta" and touch-and-hold activation, streaming replies, follow-ups, interruption
  during playback and typed requests.
- Claude answers with web search and a model picker in **Settings → Assistant → Model**. Choose Haiku 5.5
  (the default), Sonnet 5.5, Opus 5.5 or Fable 5.2.
- On-device Apple speech recognition and voice by default, with optional ElevenLabs Scribe and voices. An
  experimental live interpreter translates speech in about 30 languages into English.
- Chats, notes, reminders and lists with categories, search, Recently Deleted and optional iCloud sync for the
  library.
- Connectors for glasses timers, reminders and lists, notes, Calendar, Alarms, Apple Music and Weather.
- Factory wake word downloads and imports, with a separate confirmation before installation.
- Signed firmware updates from Meta over Bluetooth for the Clubmaster (Audio), with progress in the app.
