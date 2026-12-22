# NoraGlass Native

An original iOS connection probe using Meta's official Wearables Device Access Toolkit, pinned to 1.2.0.
It does not link ReGlass code, reuse its owner identity, contact its private pairing endpoints, or change its data.

The first milestone is deliberately small: register this app through Meta AI, observe actual device compatibility,
start and stop an official SDK device session, and open the owner's existing Nora Shortcut. The app displays
registration, link, compatibility and session as separate facts. An iOS Shortcut handoff is not proof that ChatGPT
Voice began or chose a particular microphone.

Build 2 adds read-only Bluetooth authorization, counts of SDK-reported and resolved devices, and device-stream
updates. These distinguish a missing SDK device from an identifier that the SDK has not resolved yet. Status
refreshes when the app returns to the foreground and when the user explicitly requests it. No extra Bluetooth
manager, scan, recording, identifier log, or background session is introduced. An explicit connection check uses
one current SDK-reported identifier; the SDK still validates availability and returns its normal typed errors.

## Development registration

Keep the glasses paired in Meta AI. This build uses Meta's documented Developer Mode registration with
`MetaAppID` set to `0`; it contains no client token. The owner must enable Developer Mode in Meta AI and approve
app registration there. This is a development build, not a production-authorized integration. Meta now requires
a verified Wearables Developer Center developer account with a designated test account for Developer Mode.
The no-AppID test configuration does not remove that account-eligibility requirement. Complete any
identity/business verification privately with Meta.

To reveal the switch, use Meta AI's app Settings → App Info and tap App version five times. This is separate from
Early Access beta enrollment and iPhone Developer Mode. See Meta's
[current enrollment announcement](https://developers.meta.com/blog/submissions-open-ai-glasses/) and
[developer setup](https://wearables.developer.meta.com/docs/develop/dat/getting-started-toolkit).

The callback scheme is `noraglassnative`, with the matching SDK AppLink URL. Install under the separate bundle ID
`com.example.noraglassnative` (Sideloadly may add its signing suffix), leaving the existing NoraGlass app installed.
For future production, use a project and credentials belonging to this app in Meta's Wearables Developer Center;
configure the actual installed bundle/signing identity and obtain the required capabilities/release approvals.

Ray-Ban Meta Audio is not explicitly named in the reviewed SDK model list. Its compatibility, session and physical
action button must be verified on the actual device. A discovered device is not proof of a supported action button.

## Limits of this first milestone

- No microphone capture, camera access, local recording or experimental Inputs/Speech/Voice Invocation integration.
- The session stops on background entry. No background or locked-phone trigger promise.
- No private Meta client values, owner-key transfer, signature workaround, or destructive recovery action.
- SDK analytics and crash collection are opted out through the documented configuration.
- Registration, SDK device session and hardware behavior remain unverified until tested on the iPhone.

The existing Nora Shortcut provides the ChatGPT account/Voice action. This probe does not implement ChatGPT's
private Voice protocol or require a separate AI API key.

## Build

Use Xcode with an SDK-compatible Swift toolchain, or dispatch the included free-public-runner GitHub Actions
workflow. It tests the original Foundation helpers, generates the Xcode project with XcodeGen, builds an unsigned
arm64 iOS app, verifies the pinned SDK resolution and packages source with the IPA. Signing is a separate step.

Meta's SDK is distributed under its own [Developer Terms](https://wearables.developer.meta.com/terms) and
[Acceptable Use Policy](https://wearables.developer.meta.com/acceptable-use-policy). This project uses the vendor
package without redistributing or modifying its source. No ReGlass source was copied into this app.

Primary references: [official getting started](https://github.com/meta/meta-wearables-dat-ios/blob/main/plugins/mwdat-ios/skills/getting-started/SKILL.md),
[registration](https://github.com/meta/meta-wearables-dat-ios/blob/main/plugins/mwdat-ios/skills/permissions-registration/SKILL.md),
[device FAQ](https://developers.meta.com/wearables/faq/),
[SDK release](https://github.com/meta/meta-wearables-dat-ios/releases/tag/1.2.0).
