# JetKVM Cloud development preview

## Status and plan

1. Implement official fixed-origin cloud HTTP API, opaque session model and Keychain store — done.
2. Integrate cloud device selection, WebSocket signaling and ICE/TURN into native WebRTC — implemented, macOS build checked; operator reports successful native cloud control.
3. Add browser-assisted login — implemented; operator reports successful browser login and native handoff.
4. Validate cancellation, stale callbacks, login expiry, native frames and TURN-only cross-network connectivity — pending.
5. Package a signed helper/runtime and establish a maintainable upstream authorization agreement — pending.

Existing local connections remain available. Cloud devices use a separate cloud ID and do not call device-local authentication endpoints. The preview uses the current official web-session protocol, not a supported native OAuth SDK. Older firmware requiring legacy HTTP signaling is not yet supported by this preview.

## Build

Requirements: macOS 14+, Xcode, XcodeGen, Node (tested with Node 26), npm.

```sh
npm ci --prefix BrowserHelper --ignore-scripts
xcodegen generate
xcodebuild -project JetKVM.xcodeproj -scheme JetKVM -destination 'platform=macOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

For development, configure the helper location (these are paths, not credentials):

```sh
defaults write coops.jetkvm cloudBrowserNodePath -string "$(command -v node)"
defaults write coops.jetkvm cloudBrowserHelperDirectory -string "$PWD/BrowserHelper"
```

Or run `./scripts/run-macos.sh` to configure these paths and open the built app.

Open `build/Build/Products/Debug/OrbitKVM.app` manually. This unsigned build is for local development, not distribution. The configured helper directory is trusted executable code: do not point it at downloaded/untrusted directories. A distributable build must embed a reviewed helper, its dependencies and runtime instead of relying on local paths.

## Login UX

Click **Sign In to JetKVM Cloud…**. OrbitKVM launches one independent, visible CloakBrowser with an in-memory browser context. Complete Google login manually on the official site. Do not enter credentials into OrbitKVM. The helper checks applicable official API cookies against `/me`. After verification it closes its browser and returns one bounded JSON message over its private stdout pipe. OrbitKVM validates the session again and saves it in Keychain (WhenUnlockedThisDeviceOnly).

No proxy, proxy CA, TLS bypass, public callback server, debug port, existing browser profile import or Google-cookie export is involved. The helper suppresses library logs and never writes credentials to files. The session is not passed as a process argument or environment variable. Successful login has a five-minute deadline after the page opens; Cancel Login terminates the owned helper. Closing the login browser is also cancellation. CloakBrowser licensing/session limits and Google browser acceptance can still prevent login. First launch may require the browser library to download its runtime.

Select an online cloud device to start native remote control. This can replace an existing browser remote-control session, and the existing client enables keyboard/mouse capture when its channels open. Do not select a device during unattended work. There is no automatic connection after login.

**Forget Cloud Session** removes the local Keychain entry and deselects the current cloud device. It does not revoke the official browser/cloud account session. A 401 on refresh clears stale local state and requests login again; transparent token renewal is not implemented.

## Validation

```sh
swift test
npm test --prefix BrowserHelper
npm audit --prefix BrowserHelper
```

These tests cover cookie validation/filtering, official endpoint construction and ICE payload variants. They do not prove native remote-control behavior or live Google login. Earlier independent Chrome protocol testing decoded 1080p video, but used host candidates, not TURN; do not claim cross-network relay or Swift native video verification from that evidence.

Manual acceptance still required:
- Click login, complete Google auth, confirm browser closes and account/devices appear.
- Cancel before/after login, close browser, test timeout and app exit without leaking owned processes.
- Restart app and restore Keychain state; expire/revoke session and verify re-login.
- Select cloud device, confirm native frames; test keyboard only with explicit operator approval.
- Switch devices/disconnect during signaling; ensure old callbacks cannot reactivate capture.
- Test actual TURN relay from a separate network and local-connection regression.
- Package, sign and notarize runtime/helper before sharing builds.


## Session persistence and recovery (second iteration)

- Startup performs one Keychain restore and validates against the official API. Network failures retain the saved session; a confirmed HTTP 401 clears it and asks for login. No refresh-token flow is claimed.
- A connection-time HTTP 401 also invalidates the account state, deselecting a cloud device through the existing sidebar observation.
- Transient connection failures close the old media/signaling transports and release input state before finite retries after 2, 5 and 10 seconds. Each connection has a 35-second watchdog. Successful WebRTC connection resets the budget.
- Manual disconnect, view disappearance and device switching cancel pending retries. The disconnect button is available while connecting and while waiting to retry.
- Native WebRTC callbacks reject events from old peer/channel objects. Model callbacks additionally check connection generation.
- On the device's `otherSessionConnected` JSON-RPC event, recovery stops instead of fighting another client. If firmware does not emit that event, only the finite retry limit protects against repeated takeover.
- Keyboard/mouse are detached and local held-button state reset on teardown. Release reports are best-effort: a broken link cannot guarantee delivery of remote key-up. On macOS focus loss, keyboard capture stops and mouse service detaches; focus return resumes input only for an active connection.

Validation for this iteration: seven Swift core tests (including backoff exhaustion/reset) and macOS build. Keychain restart restoration, real network-loss recovery, another-session handoff, held-input release and repeated rapid device switching still require manual live testing. Automated policy tests are not end-to-end connection tests.


## Operator validation update

The operator reported successful browser-assisted login, native cloud remote control,
use after quitting/reopening and logging in, and successful connection over mobile data.
These are manual operator observations, not automated integration tests. Silent Keychain
restoration without another login remains unconfirmed. Mobile-data success does not
establish TURN relay selection or automatic recovery during an in-progress network switch.
No iPad build or end-to-end iPad login test has been performed.
