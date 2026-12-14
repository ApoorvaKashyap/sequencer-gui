# Sequencer

A personal task scheduler. You add tasks in an extended [todo.txt](https://github.com/todotxt/todo.txt) syntax, and Sequencer fits them into your free time on a 5-minute grid over the next 14 days. It can sync the schedule to Google Calendar, and changes are shown as a preview before anything is applied.

Runs on **Android**, **Linux** and the **web**. Google Calendar sync is available only on Android and Linux.

## Task syntax

```
(A) Write report +work @office due:2026-12-31 dur:2h30m split:yes minchunk:30m window:09:00-17:00
```

| Token | Meaning |
| --- | --- |
| `(A)`–`(Z)` | Priority |
| `+project` | Project tag (repeatable) |
| `@context` | Context tag (repeatable); matches `context` slots |
| `due:YYYY-MM-DD` | Due date |
| `dur:` | Estimated duration, e.g. `45m`, `2h`, `1h30m` (default `30m`) |
| `split:yes\|no` | Whether the task may be split into several blocks (default `yes`) |
| `minchunk:` | Smallest block a split task may be cut into |
| `window:HH:MM-HH:MM` | Preferred time of day |

Standard todo.txt prefixes are also accepted: `x` for done, followed by the completion and creation dates.

## Time slots

Slots are set in **Settings** and tell the scheduler when it may place work:

- **type**: `blocked` (no work), `available` (work goes here) or `context` (only tasks with the matching `@context`)
- **strictness**: `hard` (never violated) or `soft` (avoided when possible)
- **days**: e.g. `Mon-Fri`, `Mon-Wed,Fri`, or wrapping ranges like `Fri-Mon`
- **start / end**: `HH:MM`

If there are hard `available` slots, nothing is scheduled outside them. With only soft ones, time outside them is a fallback.

## Views

- **Tasks**: add, complete and delete tasks
- **Week**: the current schedule
- **Preview**: proposed changes (new, moved and dropped blocks) to review and apply
- **Settings**: time slots and Google Calendar

## Google Calendar sync

Sequencer writes its blocks to a calendar you pick and reads other events as busy time. It only edits or deletes events it created; it marks them with a private extended property. If calendar task import is turned on, events on the target calendar written in todo.txt syntax are imported as tasks. A deleted imported task is not imported again.

The app asks for the `calendar.readonly` and `calendar.events` scopes. Before anything is pushed, the schedule is re-planned against the calendar's current state. If the result is different, you get a new preview instead of a push.

The sign-in flow is different on each platform.

### Linux

Sign-in opens your browser and uses a Google OAuth **Desktop app** client that you create yourself:

1. In [Google Cloud Console](https://console.cloud.google.com/), enable the **Google Calendar API**.
2. Configure the OAuth consent screen. While it is in *Testing*, add yourself as a test user.
3. Create an OAuth client of type **Desktop app** and download its JSON.
4. In Sequencer, open **Settings → Enter OAuth Secrets**, paste the JSON (or the client ID and secret), then click **Sign In with Google**.

Credentials and tokens are stored in the system keyring through `libsecret`.

### Android

Sign-in uses the system Google account picker (the `google_sign_in` plugin). The client ID is built into the app, so you don't enter any secrets. Google needs two OAuth clients in the same Cloud project:

1. Enable the **Google Calendar API** and configure the consent screen (see above).
2. Create an **Android** OAuth client:
   - Package name: `com.singularity.sequencer`
   - SHA-1 fingerprint of every key that signs the app: your debug key, your release/upload key and, if you use Play App Signing, Play's signing key. The debug fingerprint is shown by `cd android && ./gradlew signingReport`.
3. Create a **Web application** OAuth client. You don't add any redirect URIs. Its client ID is the *server client ID*, and you pass it at build time:

   ```sh
   flutter run --dart-define=GOOGLE_SERVER_CLIENT_ID=<web-client-id>.apps.googleusercontent.com
   ```

A build without this define shows "Google sign-in not configured in this build". If sign-in fails with a client configuration error, the package name or a SHA-1 fingerprint doesn't match the Android client.

Signing out on Android revokes the app's access, so the next sign-in asks for consent again.

## Development

Requires Flutter 3.50+ (Dart ^3.14.2).

Linux build dependencies (Debian/Ubuntu names):

```sh
sudo apt-get install clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libsecret-1-dev libsqlite3-dev
```

Common commands:

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d linux
flutter run -d chrome
flutter run -d <android-device> --dart-define=GOOGLE_SERVER_CLIENT_ID=...
```

### Data storage

- **Android / Linux**: SQLite database `sequencer.db` in the app support directory
- **Web**: browser local storage. If a stored record is corrupt, it is backed up under a `*.corrupt.<timestamp>` key instead of being dropped.

### Android release signing

For a local release build, create `android/key.properties`:

```properties
storeFile=upload-keystore.jks
storePassword=...
keyAlias=...
keyPassword=...
```

`storeFile` is relative to `android/`. Without this file, local release builds fall back to the debug key. CI sets `SEQUENCER_REQUIRE_RELEASE_SIGNING=true`, which makes a missing key a build error instead.

## Releases

[.github/workflows/release.yml](.github/workflows/release.yml) runs analyze and tests, then builds web, Android (APK + AAB) and Linux x64. It runs on pushed `v*` tags and can also be started by hand.

The Android job needs these repository settings:

| Name | Kind | Value |
| --- | --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Secret | Base64 of the upload keystore (`base64 -w0 upload-keystore.jks`) |
| `ANDROID_KEYSTORE_PASSWORD` | Secret | Keystore password |
| `ANDROID_KEY_PASSWORD` | Secret | Key password |
| `ANDROID_KEY_ALIAS` | Secret | Key alias |
| `GOOGLE_SERVER_CLIENT_ID` | Variable | Web OAuth client ID (not secret) |

If any of these is missing, the Android job fails rather than producing an unsigned or unconfigured build.
