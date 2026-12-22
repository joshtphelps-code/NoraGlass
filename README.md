# NoraGlass Native

An original iPhone app using Apple's ordinary Bluetooth headset audio and the owner's existing Nora Shortcut. Version0.2.1/build3 replaces the earlier official-SDK discovery probe. It contains no Meta SDK, ReGlass source, private pairing endpoints, ownership transfer, analytics, account login or client tokens.

## First use

1. Leave the glasses paired with the iPhone normally. Do not delete either installed NoraGlass app or reset the glasses.
2. Open **NoraGlass Native** and tap **Start Nora Voice**. This opens the existing **Nora** Shortcut. Verify Voice and replies in ChatGPT; an accepted URL handoff does not prove microphone selection.
3. To check this app's output, choose the glasses with the system output picker or iPhone Control Center, then tap **Play test sound**. Displayed routes describe this app only. An inactive session snapshot does not prove a Bluetooth device is disconnected.
4. To test the microphone, tap **Record with glasses microphone** and grant microphone permission locally. The app requires an active Bluetooth HFP input and refuses to fall back silently to the phone microphone. Stop and play the clip to verify the actual result.

## Recording and privacy

Recording requires an explicit tap. It stops after at most five minutes, on background entry, on an interruption, or when its Bluetooth microphone route is lost. One latest clip is kept locally; a successfully saved new clip replaces it. Playback and deletion are explicit. Protected app-local files are excluded from backup; there is no upload, automatic sharing or transcription. The app releases its audio session before opening Voice. It does not run silent audio to stay alive or claim background button support.

## What Bluetooth does and does not provide

A2DP provides ordinary audio output; HFP provides headset audio input. These are separate from a vendor's authenticated control channel for gestures, battery and device settings. Pairing a headset does not grant raw physical-button events. The existing Nora Shortcut/Lock Screen widget remains the previously owner-verified Voice route. This build has no new widget and no physical glasses-button trigger. Hardware behavior of this new audio implementation remains pending until tested on the iPhone.

The old ReGlass-derived NoraGlass app and its data are left in place. No cryptographic protection, ownership check or private authorization flow is reverse-engineered or bypassed. The new app's base identity remains `com.example.noraglassnative`; update the existing Native installation in place with the same Apple ID and signing identity. An IPA update is a full signed package installed over the existing app, not an instruction to delete it.

## Build

The included GitHub Actions workflow uses a standard free public macOS runner, runs the original Foundation policy/URL tests, generates an Xcode project with XcodeGen and compiles an unsigned arm64 iOS17.2+ app. There are no remote Swift package dependencies. Packaging checks the exact app version, microphone-only permission scope, absence of background modes/Meta SDK/custom signing and includes the exact corresponding Git source archive. Signing and live audio acceptance are separate checks.

## Public API references

- [Apple: Bluetooth A2DP output](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/allowbluetootha2dp)
- [Apple: preferred input is a request](https://developer.apple.com/documentation/avfaudio/avaudiosession/setpreferredinput(_:))
- [Apple: bounded recording](https://developer.apple.com/documentation/avfaudio/avaudiorecorder/record(forduration:))
- [Apple: audio route changes](https://developer.apple.com/documentation/avfaudio/responding-to-audio-route-changes)
- [Apple: external player events require playback eligibility](https://developer.apple.com/documentation/mediaplayer/handling-external-player-events-notifications)

This build uses no Meta connector or MCP server and sends no prompts or recordings to Meta. Starting the Nora Shortcut uses ChatGPT and Shortcuts under the owner's existing configuration.
