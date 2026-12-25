# NoraGlass Native

Native 0.3.0/build4 adds an authenticated glasses-control connection and routes received action-button or assistant-activation events to the existing **Nora** iOS Shortcut. It keeps the Native app identity and local headset recording implementation from build3. It does not replace or delete the older NoraGlass app.

This release combines original Native UI and audio code with the existing, unmodified AGPL ReGlassKit library. It is not the official Meta DAT integration. See [source and licenses](THIRD_PARTY_NOTICES.md). No copied client configuration, account tokens, owner keys or private configuration are included in the IPA or public source.

## Setup and acceptance

1. Install over the existing **NoraGlass Native** with the same Apple ID and bundle identity. Keep the app installed so its account and saved connection identity can persist.
2. **Start Nora Voice** remains available without control setup and uses your existing Nora Shortcut.
3. Open **Glasses controls** and enable the control connection. Normal setup needs your own runtime configuration, normal Meta sign-in and a separate, explicit ownership-transfer decision. The importer accepts an existing owner-supplied file; this project does not extract private configuration from another app. Developer verification alone does not provide this configuration.
4. Complete the app's normal setup. A server refusal remains a failed enrollment; the app must not report success or repeatedly retry ownership automatically. A new Native identity cannot silently replace the older app's saved identity.
5. With a real connected control session and the phone unlocked with Native visible, press the glasses' physical Meta AI-mapped button. Check whether the activation source/count changes, Nora opens and ChatGPT replies through the glasses. The earlier app's touchpad test does not verify this physical button.

Receiving a control event, successfully opening Shortcuts, starting ChatGPT Voice and using its desired microphone are distinct checks. **Physical button behavior in this release remains unverified until tested on the actual glasses.**

## Audio and privacy

The screen button and glasses handler share one handoff path. Duplicate activation is suppressed; an active recording is not interrupted by a button event. Voice requests release this app's audio session before opening Shortcuts. This build requests Voice only while Native is active in the foreground; it does not attempt background URL launching. The Bluetooth background mode supports ordinary control-connection callbacks; it does not provide unrestricted background app launching, and there is no silent-audio keepalive.

Enabling controls activates the library's glasses assistant service. Incoming assistant audio can reach the library and is discarded by the Native handler: no transcription, assistant processing, clip storage or upload is attached. Local clips still require the explicit Record button. ReGlassKit emits local system debug messages described by its logging contract as state-only; no additional file, analytics or network logger is installed.

Normal account sign-in and owner enrollment contact Meta. No firmware/wake-word downloader or updater, Claude/Anthropic client, ElevenLabs client, Meta MCP connector or analytics system is attached by this app. Starting Nora intentionally invokes the owner's ChatGPT workflow. This is a source-level description, not a phone-wide packet-capture result.

Local recording uses Apple's ordinary Bluetooth HFP headset microphone and refuses a silent fallback to the phone microphone. It stops after five minutes, background entry, interruptions or input loss. One protected local clip is retained; a successfully saved new clip replaces the previous one. Playback and deletion are explicit. A2DP output and HFP input are separate routes; this app's route status does not establish ChatGPT's audio route.

## Build

The public GitHub Actions workflow defaults to the standard `macos-26-intel` runner (with an explicit `xcode-27` option), checks original core tests and pinned vendored bytes, generates the project with checksum-pinned XcodeGen, and compiles an unsigned arm64 application with minimum iOS27. The verified build used Xcode26.6 and the iOS26.5 SDK without changing that runtime minimum or the library bytes; the workflow records the actual toolchain. ReGlassKit's one exact package dependency is swift-opus0.0.2. Corresponding source accompanies the IPA. Signing, installation and real device acceptance are checked separately.

The original Native base bundle identifier stays `com.example.noraglassnative`. A sideload update is a full signed package installed over that identity; it does not require deleting the app. No old-app identity material is migrated and no cryptographic or ownership checks are weakened.
