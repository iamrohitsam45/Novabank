# Run on a device and distribute with TestFlight

**Status: not uploaded.** Nothing has been submitted to Apple.

## 1. Xcode
Install Xcode 16 or later from the Mac App Store, open it once, accept the licence and add an iOS platform. Then `sudo xcode-select -s /Applications/Xcode.app`.

## 2. Your settings
Create `ios/NovaBank-iOS/Config/Local.xcconfig` (git-ignored):
```text
DEVELOPMENT_TEAM = ABCDE12345
NOVABANK_BUNDLE_ID = com.yourname.novabank
NOVABANK_API_BASE_URL = http:/$()/192.168.1.20:4000
```
The last line is for a physical iPhone on your Wi-Fi: use your Mac's address. App Group names are unique across all developers, so also replace `group.com.novabank.demo` in both `.entitlements` files and in `WidgetSnapshot.appGroup`.

## 3. Signing
Signing is automatic: Xcode creates certificates and provisioning profiles.

| | Free Apple ID | Paid Apple Developer Program |
|---|---|---|
| Simulator and your own iPhone | Yes, reinstall every 7 days | Yes |
| Widgets, Live Activities, Face ID | Yes | Yes |
| Push, universal links, TestFlight, App Store | No | Yes |

With a paid team, set `NOVABANK_ENTITLEMENTS = Config/NovaBank-Full.entitlements`.

**Push:** in the developer portal create an APNs key, then set the `APNS_*` variables on the server. **Universal links:** the server already publishes `/.well-known/apple-app-site-association`, using `APNS_TEAM_ID` and `APNS_BUNDLE_ID`.

## 4. Environments
Debug uses `Debug.xcconfig` and may use HTTP on your local network. Release uses `Release.xcconfig`, refuses anything but HTTPS, and contains no demo server.

## 5. TestFlight
1. In App Store Connect: **Apps > + > New App**, with your bundle ID.
2. Raise `CURRENT_PROJECT_VERSION` for every upload.
3. In Xcode choose **Any iOS Device**, then **Product > Archive**.
4. In the Organizer: **Validate App**, then **Distribute App > TestFlight**.
5. Add internal testers. External testers need a short Beta App Review.
6. Give reviewers a demo account, and say clearly that the bank is simulated.

## 6. App Store preparation
- **Privacy answers** must match `PrivacyInfo.xcprivacy`: name, email and phone, linked to the user, for app functionality, no tracking. If you turn on AI summaries, also declare Financial Info.
- **Encryption:** `ITSAppUsesNonExemptEncryption` is `NO`, because only standard Apple encryption is used. Confirm this still fits your case.
- **Screenshots:** `ios/scripts/capture_screenshots.sh "iPhone 16 Pro Max"`. App Store Connect lists the sizes it currently needs.
- **Account deletion** exists in the app, which Apple requires.
- **Review risk:** Apple holds banking apps to stricter rules (guideline 3.2.1 expects them from the institution itself). A simulation needs an obvious label and may still be refused. TestFlight is the realistic goal for a portfolio.
