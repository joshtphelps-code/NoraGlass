# NoraGlass development and device guide

NoraGlass adds a ChatGPT Voice Shortcut route to ReGlass, followed by deliberate, local iPhone audio recording.
The base revision is recorded in [NORAGLASS-UPSTREAM.txt](NORAGLASS-UPSTREAM.txt). Original AGPL-3.0 notices and
third-party notices remain in place. Distribute corresponding source with any build; the manual workflow includes
a source archive at the exact build revision.

## What is implemented

- Persistent **ChatGPT Voice** control before pairing or Meta sign-in. Default Shortcut: **Nora**, containing
  ChatGPT's **Start voice conversation** action. No paid AI API is needed for this route.
- Configurable routing of upstream action-button release, long release, touchpad hold, or assistant activation.
  Only one selected source routes to Voice. A shared monotonic 1.5-second debounce suppresses repeat triggers.
- Main-actor Shortcuts URL handoff with encoded names and visible accepted/declined state. Acceptance means iOS
  accepted the URL, not that ChatGPT started Voice or selected the glasses' microphone/speakers.
- Incoming activation diagnostics record receipt date and app state before waiting for microphone-turn cleanup.
  A finite background task protects an already received handoff, with a ten-second deadline and stale-result guards.
  It cannot wake a suspended app, extend execution indefinitely, or authorize a background external-app launch.
  Stored previous diagnostics are labeled as previous; background and locked operation need real-device tests.
- Explicit upstream assistant fallback. Shortcut mode ends incoming assistant microphone turns instead of invoking
  Claude or transcription. App-owned capture, queued announcements, delayed PCM playback, and audio-session holds
  stop before external Voice or recording. Upstream lifecycle callbacks cannot reclaim a suspended session.
- Playback engines are created only for permitted, nonempty audio after the first-audio callback. Empty, cancelled
  and suspended paths stay idle; deterministic backend probes test these guards without simulator audio hardware.
- Optional foreground recording from the **iPhone built-in microphone**. No glasses recording gesture is assigned.
  The owner confirms the Voice path was tested, then confirms permission for each session. Microphone permission,
  start/stop sounds, persistent Stop control, local playback/delete/export, protected files, backup exclusion,
  interruption/disconnect/background stopping and a one-hour limit are implemented. There is no automatic resume,
  transcription or upload. iOS can suppress a stop sound during interruption; visible status remains.
- The optional **lockscreen** build embeds NoraGlass's circular and rectangular **Nora shortcut** widgets.
  Choose the existing Nora shortcut in the system widget editor. Its button uses iOS 27's system shortcut intent,
  independently of NoraGlass's Bluetooth listener. iOS may require unlocking. This is a user-tapped entry point;
  it does not establish automatic background glasses activation or initiate local recording.
- Explicit runtime import of privately generated Meta client configuration and sign-in function data. The app
  stores these encrypted using its device-only Keychain-backed Vault. The public build is configured to exclude both,
  and packaging rejects known credential inputs. Import
  itself does not sign in, pair, transfer ownership, or prove the supplied data's provenance.

Implementation and source-level review do not establish device compatibility. Swift compilation, signing,
installation and real-device checks must each have their own recorded outcome.

## Identity preservation update: 0.1.5 (7)

Sideloading replaces the complete signed app bundle. With the existing app still installed under the same
effective app/signing identity, this is an in-place update; do not delete NoraGlass before installing an update.
Apple distinguishes [Delete App, which removes related data, from Offload App, which retains documents/data](https://support.apple.com/en-us/108429).

Older releases kept the actual owner identity only in a sealed Application Support file. The Keychain held its
wrapping key, which cannot recreate that file if it was deleted. The owner reported deleting the app; whether
this preceded the connection failure remains unconfirmed. It is consistent with lost identity, not proof of the
cause of Meta's separate final-pair HTTP 403.

Version 0.1.5 preserves the currently available identity in a separate device-only Keychain item using standard
[Keychain Services](https://developer.apple.com/documentation/security/storing-keys-in-the-keychain). It retains
the sealed file for older-build compatibility, validates matching copies and read-back, and refuses replacement
when copies conflict or cannot be read. A retained Keychain copy can restore the sealed file without generating
a new identity. This does not promise survival of uninstall, recover an already lost identity, sync/export keys,
or authorize an ownership transfer. An install check is not proof that migration ran or glasses accepted the key.

Known explicit identity refusals are reported promptly and progress follows actual connection events. All normal
acceptance, serial/battery verification and explicit Transfer requirements remain in place. Actual connection
recovery remains a device test; the widget is retained.

## Earlier connection recovery update: 0.1.4 (6)

This update clears Bluetooth wake-subscription state on disconnect and radio reset and rejects stale subscription
callbacks. Setup cancellation cannot save a successful result after the run has been cancelled, and an old delayed
completion cannot navigate a newer setup run. Pairing accepts only HTTP 2xx responses before validating receipts.
The saved owner key, authentication checks, explicit Transfer decision, app identity and widget are preserved.

These fixes do not establish the cause of the owner's final Meta HTTP 403, which is still rejected. Installation
and a fresh saved-key reconnect must be tested when the iPhone returns. Do not repeat transfers or sign-ins to
test this update. The owner prefers **Nora Shortcut → Action button release**; selection filters events received
from the glasses and does not assign their physical controls. Existing gesture selections persist across updates.
The widget is the currently owner-verified Voice route. Automatic background triggering and the physical button
remain separate device checks.

## Build on GitHub Actions

The fork's `.github/workflows/build-ios.yml` is **manual dispatch only**, uses the standard `xcode-27` runner,
read-only repository permissions, a 30-minute timeout, no signing identity and no Meta secrets. It refuses to run
in private repositories so a private runner cost decision cannot happen implicitly. Public standard-runner compute
is free under GitHub's published billing terms; artifact storage has separate allowances. Artifacts expire in three
days. No larger runner is used. See [GitHub billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions)
and [Xcode runner announcement](https://github.com/actions/runner-images/issues/15397).

1. Authenticate the official GitHub CLI using `gh auth login --web`. Never paste passwords or tokens in chat.
2. Fork `cro13/reglass` to the authenticated owner's account, and push the NoraGlass changes **only to that fork**.
   Preserve an `upstream` remote and verify that `origin` names the owner's fork before pushing.
3. Ensure the build workflow exists on the fork's default branch and Actions is enabled.
4. Run `gh workflow run build-ios.yml --repo OWNER/FORK --ref main -f profile=minimal`.
5. Inspect `gh run list`, then `gh run watch RUN_ID --repo OWNER/FORK --exit-status`. Correct actual build errors
   using `gh run view RUN_ID --repo OWNER/FORK --log-failed`.
6. Download `gh run download RUN_ID --repo OWNER/FORK -n NoraGlass-unsigned` and check the IPA's SHA-256.

The workflow executes the Python helper/privacy tests and hostless iOS simulator tests for Voice routing,
delayed-playback handoff and runtime configuration. It does not rely on macOS compiling the whole iOS engine.
It regenerates project membership with XcodeGen before compiling. Output contains the unsigned IPA,
hash, manifest (source/upstream revisions, profile, unverified-device flag), source ZIP, toolchain version and notices.
An unsigned IPA is a compile checkpoint. iOS cannot install it until correctly signed.

The original starter baseline workflow was committed separately at `9b6fb4a5bd5d55ee0746c35e17b1d45dd5e4105d`.
That revision builds the unchanged upstream app without the NoraGlass feature changes. It is available for a
separate baseline dispatch after authentication; do not label it tested until an actual successful run exists.

## Project generation and profiles

- `xcodegen generate --spec project.yml`: full ReGlass project and widget, with NoraGlassCore added.
- `xcodegen generate --spec project-nora.yml`: `NoraGlass.xcodeproj`, **ReGlass** scheme, app only, no widget,
  iCloud, push entitlement or Time Sensitive Notifications entitlement. Bluetooth functionality is retained.
- `xcodegen generate --spec project-nora-lockscreen.yml`: same app identity, **NoraGlass 0.1.2 (4)**, plus the
  `NoraGlassWidgets.appex` WidgetKit extension. No App Groups or additional entitlements. Use
  `gh workflow run build-ios.yml --ref main -f profile=lockscreen` for this edition. The original **minimal**
  profile remains an app-only fallback. Packaging verifies the widget's identifier, versions and executable.

The checked-in full `ReGlass.xcodeproj` includes the new sources and package reference. XcodeGen remains the
canonical generator and CI always regenerates. Local `.xcconfig` overrides are ignored by git and forbidden in
the public build. Free Personal Team signing is a candidate to test, not a verified entitlement/provisioning result.
The shared `project-tests.yml` adds the `NoraGlassTests` scheme when XcodeGen runs; regenerate before running tests
from a local checkout. Simulator tests do not verify physical glasses or installed-device behavior.

### Add the Lock Screen widget

An immediate alternative requires no NoraGlass update: customize the Lock Screen, replace one bottom control
with **Shortcut**, then **Choose → Nora**. This uses Apple's Shortcuts control. See Apple's
[Lock Screen controls guide](https://support.apple.com/guide/iphone/iph4d0e6c351/ios) and
[Shortcuts controls release notes](https://support.apple.com/en-us/121131). Check authentication and Voice/audio
behavior on the actual iPhone; a control is a user-tapped entry point, not automatic background glasses activation.

Sign and install the **lockscreen** IPA as an update using the same Apple ID and bundle identity as the existing
NoraGlass app. Keep `NoraGlassWidgets.appex` when the signing tool offers removal of extensions or PlugIns.
Do not uninstall the existing app to try the update. Actual free-team widget signing and installation must be
recorded separately from compilation; use the app-only fallback if the signing tool cannot retain the extension.

Customize the iPhone Lock Screen, add **NoraGlass → Nora shortcut**, and pick a circular or rectangular widget.
Tap the added widget in the editor and choose the existing **Nora** shortcut in **Shortcut**, then finish editing.
Tap its waveform button, authenticate if requested, and verify ChatGPT Voice plus reply output through the glasses.
An unconfigured widget shows setup guidance and has no action. The selection is managed by iOS and is separate
from the shortcut-name field in NoraGlass. See [widget details](../NoraGlassWidgets/README.md).

## Private Meta configuration

Read [Meta credentials](META-CREDENTIALS.md) and [Ownership](OWNERSHIP.md) before setup. Use only the owner's own
verified Meta AI Android app and supported authentication. Do not use another person's client values. The existing
helper's verification requirements remain in force; do not disable signature checks merely to get an export.

From a private local directory, using Python and the helper:

```powershell
python tools/meta-tokens/extract_meta_tokens.py "C:\private\owned-meta-app.apk" --runtime-config "C:\private\nora-meta-config.json"
```

This option produces only the private runtime JSON instead of build-time credential files. Treat the JSON as a
credential: keep it out of git, public artifacts, shared folders, logs and chat. On Windows the file inherits the
destination folder's ACL; select a private folder. Transfer it directly to the iPhone through a trusted route, open
NoraGlass settings → **Private Meta configuration**, and import it. Delete the external copy from Files and Recently
Deleted after successful import. The app cannot remove that external file for the owner.

Removing imported configuration does not sign out, erase owner keys or restore Meta AI ownership. Existing supported
Meta account sign-in remains a separate step. Format validation does not establish actual sign-in success.

When configuration is missing, the Meta sign-in page offers **Set Up Meta Sign-in** to open the importer directly.
After a successful import, **Continue with Email** becomes available without restarting the app. Importing does
not start sign-in or the ownership handover. The persistent ChatGPT Voice Shortcut control remains available.

For a direct USB transfer, install NoraGlass 0.1.1 or later, open **Private Meta configuration**, and confirm
**USB import folder prepared**. Keep the iPhone unlocked. In iTunes, select the device, then **File Sharing →
NoraGlass → Add**, and copy only `nora-meta-config.json`. In the app's importer, choose **On My iPhone → NoraGlass**
and select that file. Documents is a staging folder: the app applies file protection and backup exclusion at launch
and when preparing/importing, then keeps the imported configuration encrypted elsewhere. After a successful import,
delete the plaintext staging copy from Files and Recently Deleted. Other Files-provider locations are outside this
folder's protection. Record actual USB transfer and import results separately from compilation.

## Windows signing and personal installation

The owner must perform Apple authentication and iPhone trust/Developer Mode prompts. Obtain signing software only
from [Sideloadly](https://sideloadly.io/) or [AltStore](https://altstore.io/). No installer was run or account created
as part of source development. Confirm current tool support for iOS 27 and the IPA before installation.

Official documentation checked December 13, 2026: Sideloadly explicitly advertises Windows and iOS 27+ support,
direct IPA installation and free Apple Account signing. Its prerequisites are the web-installed versions of
iTunes and iCloud. Current AltServer Windows instructions instead specify Microsoft Store iTunes and say iCloud
is no longer required. Its release notes document Shift-clicking the Windows tray icon → **Sideload .ipa…**;
an explicit iOS 27 compatibility statement was not found. Use AltStore Classic rather than AltStore PAL for this
development IPA. Do not mix the two tools' prerequisites or uninstall existing Apple software automatically.
See [Sideloadly FAQ](https://sideloadly.io/faq),
[AltServer Windows setup](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) and
[AltServer release notes](https://faq.altstore.io/release-notes/altserver.md).
Neither signing route has been tested with NoraGlass. Apple sign-in and two-factor codes stay in the official
tool's local UI; do not send them through chat, git or Actions.

Start with the minimal app-only IPA. Sign it with the owner's Apple Account using the tool's supported flow; inspect
the resulting provisioning, application identifier and entitlements. Free personal provisioning may expire after
seven days or reject capabilities. Remove nonessential capabilities through the project profile instead of bypassing
signing checks. Keep the same signing identity and bundle identifier for updates. Never place Apple credentials,
certificates or provisioning secrets into the public Actions workflow.

Before any device operation, record iOS version, glasses model/firmware and physical action-button menu. Do not reset,
unpair, modify firmware, change wake words or install to a device without the owner's explicit step-specific consent.

## Device acceptance record

Record app commit, iOS version, firmware, date and actual results. All rows start **NOT TESTED**.

| Check | Required observation | Initial state |
|---|---|---|
| Foreground on-screen Voice | Nora starts ChatGPT Voice without separate AI API credentials | NOT TESTED |
| Physical action button | Exact decoded event and resulting Voice launch | NOT TESTED |
| Touchpad hold | Tested independently; do not substitute for physical-button success | NOT TESTED |
| Background / locked | Actual accepted/declined handoff and unlock requirement | NOT TESTED |
| Idle / reconnect | No duplicate activation; reconnect resumes only the selected action | NOT TESTED |
| ChatGPT audio route | Identify mic and speaker; hear reply in glasses; end conversation | NOT TESTED |
| Recording start/stop | Permission, visible indicator, audible sounds, intended phone mic | NOT TESTED |
| Recording interruptions | Disconnect/lock/call stops and finalizes; no automatic resume | NOT TESTED |
| Recording management | Play, export by explicit selection, delete and inspect local outcome | NOT TESTED |
| Recovery to Meta AI | Document supported restore without default factory reset | NOT TESTED |

Source input path: `GlassesInputDecoder.kind` decodes existing service-28 pushes; `GlassesConnection.inputs()`
broadcasts them; `ShortcutActionRouter.attach/received` performs the selected mapping. No protocol opcodes were added.
The source comments say delivery depends on the glasses' app-manager mode. This does not prove Burbank delivery.
Assistant `.wake` lacks reliable physical-source metadata, so it is separately selectable and labeled unknown.

Media remote handlers were evaluated as a source-level alternative. Upstream deliberately avoids Now Playing and
remote-command registration so it does not take music controls. That mechanism does not provide a verified passive
physical-button listener. NoraGlass does not seize media controls or impersonate Siri.

If iOS declines a background or locked launch, preserve the explicit failure and the **Hey Siri, Nora** fallback.
Do not claim a notification or foreground-only path is button-only or locked-screen support. Foreground-only local
recording and the absence of a second verified recording gesture are explicit prototype limits.

## Ownership approval and recovery

Before pressing **Transfer to ReGlass**, explain that Meta's signed handover can remove Meta AI's owner connection.
Obtain explicit owner approval after the foreground Voice test, iOS/signing checks and recovery review. Upstream
supports forgetting glasses / disabling Stay connected in ReGlass, then setting them up again in Meta AI. Consult
the current upstream ownership guide for the actual device. No firmware changes or factory reset are a default
recovery action. Physical setup and recovery remain owner-assisted and must be recorded as actual outcomes.

Apple's supported URL format is documented in [Shortcuts URL schemes](https://support.apple.com/en-is/guide/shortcuts/apd624386f42/10.0/ios/27).
Microphone permission uses [AVAudioApplication](https://developer.apple.com/documentation/avfaudio/avaudioapplication).
