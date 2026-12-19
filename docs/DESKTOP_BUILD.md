# Building VoltSim desktop (Linux, Windows, macOS)

The desktop app is `apps/voltsim_desktop`. It shares all simulator code with
the phone app through `packages/voltsim`. Build each OS on that OS (Flutter
cannot cross-compile desktop apps).

## First time, on each computer
```
cd apps/voltsim_desktop
flutter create --platforms=linux,windows,macos .
flutter pub get
```
`flutter create .` keeps `lib/` and `pubspec.yaml`. If it overwrites
`lib/main.dart` with the counter demo, restore the real one.

## Run and build
```
flutter run -d linux            # or: -d windows, -d macos
flutter build linux --release
flutter build windows --release
flutter build macos --release
```

## macOS only
1. **Sandbox.** VoltSim saves circuits in a normal folder (default `~/VoltSim`)
   and talks to Supabase, so for direct downloads turn the App Sandbox off.
   In `macos/Runner/DebugProfile.entitlements` and
   `macos/Runner/Release.entitlements` set:
   ```xml
   <key>com.apple.security.app-sandbox</key>
   <false/>
   ```
   (If you keep the sandbox on, also add
   `com.apple.security.network.client` and
   `com.apple.security.files.user-selected.read-write`, and note the
   workspace folder then lives inside the app container. The Mac App Store
   needs the sandbox; that path is not set up yet.)
2. **Open `.voltsim` files by double-click.** In
   `macos/Runner/Info.plist` add inside the top `<dict>`:
   ```xml
   <key>CFBundleDocumentTypes</key>
   <array>
     <dict>
       <key>CFBundleTypeName</key><string>VoltSim circuit</string>
       <key>CFBundleTypeRole</key><string>Editor</string>
       <key>LSHandlerRank</key><string>Owner</string>
       <key>CFBundleTypeExtensions</key>
       <array><string>voltsim</string></array>
     </dict>
   </array>
   ```
3. **Distribution.** To hand the app to other people without the
   "unidentified developer" warning it must be signed and notarized with an
   Apple Developer ID (a paid Apple developer account).
4. Shortcuts use Cmd instead of Ctrl; the menus and tooltips show this
   automatically.

## Windows / Linux notes
- Windows: build with Visual Studio 2022 "Desktop development with C++".
- Linux: `sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev`.
