# Push notifications

Everything in the app and the backend is built. What is left is the Firebase
project, which only you can create — it needs your Google account, your Apple
Developer account, and decisions about billing.

Until those credentials are in place, **nothing is broken**: the app builds and
runs, notifications still arrive over the socket and still fill the
notifications tab. The only thing missing is the phone lighting up. The
settings screen says so in as many words rather than offering switches that
quietly do nothing.

---

## What is already done

**Backend**

| Piece | Where |
| --- | --- |
| Sender, preferences, dead-registration pruning | `src/services/push.js` |
| Wired into every notification | `src/utils/notify.js` |
| Chat messages | `src/controllers/chatController.js` → `pushMessage` |
| Register / forget a phone, read / change switches | `src/controllers/notificationController.js` |
| `DeviceRegistration`, `NotificationPreference` | `prisma/schema.prisma` + `prisma/migrations/20261208090000_push_notifications` |
| Credentials | `src/config/env.js` → `env.push` |
| Self-check | `npm run verify:push` |

**App**

| Piece | Where |
| --- | --- |
| Permission, registration, display, taps | `lib/services/push_service.dart` |
| Where a tapped notification lands | `lib/services/notification_router.dart` |
| A navigator reachable without a context | `lib/services/app_navigator.dart` |
| Settings screen | `lib/screens/notification_settings_screen.dart` |
| Status-bar icon | `android/app/src/main/res/drawable/ic_notification.xml` |

Addressed by **Firebase Installation ID**, not the older FCM registration
token. FCM is moving targeted sends onto FIDs, `getToken()` is deprecated on
the client, and the Flutter documentation says an app must not use both
registration schemes at once. Both platforms opt in
(`firebase_messaging_installation_id_enabled` on Android,
`FirebaseMessagingInstallationIdEnabled` on iOS) and
`test/push_contract_test.dart` fails if one of them stops.

---

## Setting it up

### 1. Create the Firebase project

1. <https://console.firebase.google.com> → **Add project** → call it `Fitrybe`.
2. Google Analytics is not needed; skip it.

### 2. Android

1. In the project, **Add app → Android**.
2. Package name: **`com.fitrybe.fitrybe`** — it must match exactly.
3. Download `google-services.json` and put it at:

   ```
   android/app/google-services.json
   ```

That is the whole Android side. The Gradle plugin is already declared and
applies itself as soon as that file exists.

> `google-services.json` is not a secret in the sense an API key is — it ships
> inside every copy of the app — but it is specific to your project, so keep it
> with the repo rather than publishing it anywhere public.

### 3. iOS

Building iOS needs no Mac: Codemagic builds from this repository. The one step
that normally happens in Xcode — registering the plist with the target — has
already been done to `ios/Runner.xcodeproj/project.pbxproj` by hand, and
`test/push_contract_test.dart` fails if it is ever undone.

Fitrybe is built against **iOS 15.0**, which is what `firebase_core` and
`firebase_messaging` require. Below that, `pod install` fails before anything
is compiled. The floor is set in two places that must agree — `platform :ios`
in `ios/Podfile` and `IPHONEOS_DEPLOYMENT_TARGET` in the Xcode project — and a
test fails if they drift apart.

iOS plugins are installed with **CocoaPods**. Swift Package Manager is switched
off in `pubspec.yaml`, because under it this Firebase and this Google Sign-In
need versions of `gtm-session-fetcher` that cannot coexist. The comment there
says what has to be upgraded before it can be switched back on.

1. **Add app → iOS**, bundle id **`com.fitrybe.fitrybe`**.
2. Download `GoogleService-Info.plist` and put it at
   `ios/Runner/GoogleService-Info.plist`, then commit it. It is already
   registered in the Xcode project's Resources build phase, so nothing further
   is needed — but if you ever regenerate the project, check that registration
   survived. Having the file in the folder without it being in the build phase
   is the usual mistake; the app then starts and push silently never works.
3. In the **Apple Developer** portal, on the App ID for `com.fitrybe.fitrybe`,
   enable the **Push Notifications** capability. Without it the
   `aps-environment` entitlement is rejected at signing time.
4. Create an **APNs authentication key**: Certificates, Identifiers & Profiles
   → Keys → **+** → tick *Apple Push Notifications service* → configure it as
   **Sandbox & Production**, **Team scoped (All topics)** → download the
   `.p8`. Note the **Key ID** and your **Team ID**.
5. Back in Firebase: **Project settings → Cloud Messaging → Apple app
   configuration → APNs Authentication Key → Upload**, and give it the `.p8`,
   the Key ID and the Team ID. Upload it to **both** rows, development and
   production.

Step 5 is the one that is easy to forget. Without it, iOS registers happily,
the server reports a successful send, and no notification ever appears — the
single most confusing failure in this whole feature.

Use the `.p8` **authentication key**, not an older `.p12` certificate. Choose
**Sandbox & Production** when creating it: a debug build uses sandbox APNs, and
TestFlight and the App Store use production. A key limited to Sandbox, or a
certificate (tied to one environment), works on a device plugged into a laptop
and goes quiet the moment the app reaches TestFlight. The environment cannot be
changed after the key is made; a wrong one means making a new key. This is what
first broke iOS push on TestFlight: the key was Sandbox only, and every send
failed with `messaging/third-party-auth-error`.

Enabling the Push Notifications capability in step 3 invalidates any existing
provisioning profile, because a profile records the capabilities an app uses.
Regenerate or re-fetch it in Codemagic afterwards, or the build fails at
signing with a profile mismatch that says nothing about push.

Once a build is on TestFlight, check `npm run verify:push` shows the iOS
device **before** judging whether notifications arrive. A device that
registered means the app and Firebase are fine and any silence is APNs; a
device that did not means the problem is in the app. That one look splits the
search in half.

### 4. The server's credentials

1. Firebase → **Project settings → Service accounts → Generate new private
   key**. A JSON file downloads.
2. Set it on Railway. Either shape works:

   **One variable** (simplest):

   ```
   FIREBASE_SERVICE_ACCOUNT = <the whole JSON, or its base64>
   ```

   **Three variables**, if the host dislikes long multi-line values:

   ```
   FIREBASE_PROJECT_ID   = fitrybe-xxxxx
   FIREBASE_CLIENT_EMAIL = firebase-adminsdk-xxxxx@fitrybe-xxxxx.iam.gserviceaccount.com
   FIREBASE_PRIVATE_KEY  = -----BEGIN PRIVATE KEY-----\nMIIE...\n-----END PRIVATE KEY-----\n
   ```

   With the three-variable form the newlines stay written as `\n`, exactly like
   `APPLE_PRIVATE_KEY`; they are put back on load.

**`FIREBASE_PRIVATE_KEY` is a real secret.** Unlike the OAuth client ids, it
does not belong in the app or in the repo.

### 5. Check it

```powershell
railway run node scripts/verify_push.js
```

That checks the credentials, that Google accepts them, and that the key is the
right shape — the mistakes that otherwise only show up as silence. Then, with
the app installed and signed in on a phone:

```powershell
railway run node scripts/verify_push.js you@example.com
```

which sends a real notification to every phone that account has registered.

---

## How it behaves

**Who gets what.** Every notification the app already created now also goes to
the phone: kudos, comments and replies, follows, Trybe and Clique invites,
Trybe events. Chat messages push too, and are the one kind that writes no row
in the notifications tab — a hundred messages would otherwise bury every invite
in it. Muting a Trybe still silences its notifications at the source, so a
muted Trybe pushes nothing. Blocking is checked in the same place as before, so
a blocked person's actions reach neither the tab nor the phone.

**Switches.** Settings → Notifications. One master switch and six categories,
stored per account, so they follow the athlete between phones. None of them
touch the notifications tab — that is said on the screen, because a page called
"Notifications" that silently emptied the list too would be a nasty surprise.

**Where a tap lands.** Kudos and comments open the post, and the exact comment
when there is one. A follow opens that person's profile. A Trybe event opens
that Trybe's Events tab. A message opens the chat. Invitations open the
notifications list — deliberately, because that is where Accept and Ignore
live. A tap that arrives before the app has drawn anything is held and honoured
once it has.

**Registration.** The app registers on every launch, not only the first: an
installation id changes on reinstall and on restore to a new phone. Registering
an id that already exists moves it to whoever is signed in now, so a shared or
resold phone stops receiving the previous owner's notifications. Signing out
gives the id up. A send FCM rejects prunes the row, which is the only reliable
way to learn an app was uninstalled.

**While a chat is open**, pushes about that conversation are suppressed, so
typing back and forth does not raise a banner over the messages it is
announcing.

---

## When it does not work

| What you see | Almost always |
| --- | --- |
| Android fine, iOS silent, sends "succeed" | The APNs key is not uploaded to Firebase (step 5 above) |
| `send failed (messaging/third-party-auth-error)` on iOS | Apple refused the key: limited to Sandbox, wrong Key ID or Team ID, or revoked. Fix the key in Firebase; no rebuild needed |
| Nothing anywhere, server logs say push is off | `FIREBASE_*` not set, or the private key's `\n` not escaped — `verify:push` names which |
| `BUILD FAILED … google-services` | `google-services.json` is in the wrong folder; it goes in `android/app/` |
| iOS build fails at signing | Push Notifications not enabled on the App ID in the Apple portal |
| Android 13+ shows nothing, no prompt appeared | Notifications denied for the app in system settings; the settings screen says so |
| Notification arrives but tapping opens the feed | The payload had no `entityId`; check the server log for that notification |

`npm run verify:push` answers most of these before a phone is involved.

---

## Still worth doing later

- **Quiet hours.** The switches are per category, not per time of day.
- **Grouping.** Twenty kudos arrive as twenty notifications on Android. Chat is
  already collapsed per conversation; the rest could be grouped the same way.
- **A test notification button** on the settings screen, so someone can check
  their own phone without the server-side script.
