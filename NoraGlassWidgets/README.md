# Nora shortcut widget

This independent iOS 27 WidgetKit extension offers circular and rectangular Lock Screen widgets. The owner selects an existing shortcut using the system widget editor. The selected action is passed directly to `Button(intent: RunSystemShortcutIntent(shortcut: ...))`; the extension does not inspect or implement the shortcut. It does not use the containing app's Bluetooth connection, credentials, audio session, or recording controls.

## Set up on iPhone

1. Keep the existing **Nora** shortcut that already starts ChatGPT Voice.
2. Customize the Lock Screen, add **NoraGlass → Nora shortcut**, and choose the circular or rectangular size.
3. Tap the added widget while editing and choose the existing **Nora** shortcut in **Shortcut**, then finish editing.
4. Tap the widget to run that selected action. Authenticate or unlock if iOS requests it. Check that Voice starts and replies through the glasses.

An unset configuration shows setup instructions and contains no shortcut button. There is no guessed shortcut, URL fallback, or automatic recording. The system may open the containing app when tapping ordinary widget content outside an interactive button. Changing or removing the chosen shortcut is managed by iOS; this extension cannot validate the shortcut's contents or guarantee its outcome. Lock Screen execution and glasses audio still require a real device check.

## XcodeGen integration

Add a dedicated `NoraGlassWidgets` target of type `app-extension`, platform iOS, deployment target 27.0. Compile this folder's two Swift files and exclude `Info.plist` and this README from source resources. Point `INFOPLIST_FILE` to `NoraGlassWidgets/Info.plist` and set `GENERATE_INFOPLIST_FILE: NO`, `APPLICATION_EXTENSION_API_ONLY: YES`, and `SKIP_INSTALL: YES`.

Use the containing app's identifier plus a unique suffix such as `.norawidgets`, the same team and matching marketing/build versions. Explicitly clear `CODE_SIGN_ENTITLEMENTS` if inheriting the app's configuration; this extension needs no App Groups, iCloud, alarm, Bluetooth, microphone, network, or other custom entitlements. Embed this target in the intended app profile's `PlugIns` as a target dependency. It needs only the Apple SwiftUI, WidgetKit and AppIntents frameworks; no ReGlass packages or app source membership. The waveform and setup icons use SF Symbols, so no extra asset catalog is required.

Keep the existing alarm/Live Activity extension separate. A profile that currently rejects all `PlugIns` must be deliberately extended to allow only this expected extension, with its own identifier/metadata checks. This source addition alone does not alter build profiles or packaging policy.

## Apple API references

- [RunSystemShortcutIntent and its widget configuration example](https://developer.apple.com/documentation/appintents/runsystemshortcutintent)
- [SystemShortcut](https://developer.apple.com/documentation/appintents/systemshortcut)
- [WidgetConfigurationIntent](https://developer.apple.com/documentation/appintents/widgetconfigurationintent)
- [Interactive widget families and authentication](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)

Apple lists circular and rectangular accessory families as interactive; inline accessories are intentionally omitted. Button actions require authentication on a locked device. The system intent is documented only for widget buttons, so it is not invoked from app code or Bluetooth callbacks.
