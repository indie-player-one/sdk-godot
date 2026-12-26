# Indie Player One for Godot 4

Sign players in through the system browser using the device authorization
flow. No redirect URL, local HTTP server or game server key is required.
Download [ipo_login.gd](https://github.com/indie-player-one/sdk-godot/blob/main/ipo_login.gd) using GitHub’s Download raw file button. Copy it to
res://addons/ipo/ipo_login.gd and check that it starts with "extends Node".
Tested with Godot 4.8.

## Before changing the game

Read the project instructions. Trace the existing flow from the sign-in
button through session management, profiles and saves to protected server
calls. Reuse the account menu and translation system. Preserve guest access,
sign-out, existing providers and local saves. Keep public configuration
separate from the short-lived player session.

## Connect the account menu

Copy both public client IDs and the IPO origin from the prompt. Omit the
trailing slash. Set the custom feature ipo_prod only on production export
presets. Editor runs, debug builds and tests should use Dev.

This example expects a Control with uniquely named nodes %Login, %Status,
%Browser and %Cancel. Adapt the names to your UI. Merge the code into
existing lifecycle methods to avoid duplicate definitions.

```gdscript
const DEV := "<Dev client ID>"
const PROD := "<Prod client ID>"
const ORIGIN := "https://indieplayerone.com"
var ipo := preload("res://addons/ipo/ipo_login.gd").new()
var verification_url := ""

func _ready() -> void:
    add_child(ipo)
    %Browser.hide()
    %Login.pressed.connect(_start_ipo)
    %Cancel.pressed.connect(_cancel_ipo)
    %Browser.pressed.connect(func(): OS.shell_open(verification_url))
    ipo.challenge.connect(_show_code)
    ipo.authenticated.connect(_signed_in)
    ipo.failed.connect(_failed)

func _start_ipo() -> void:
    %Login.disabled = true
    %Status.text = tr("Signing in …")
    var prod := OS.has_feature("ipo_prod") and not OS.is_debug_build()
    ipo.login(PROD if prod else DEV, ORIGIN)

func _show_code(url: String, code: String) -> void:
    verification_url = url
    %Status.text = tr("Compare this code in the browser: %s") % code
    %Browser.show()

func _cancel_ipo() -> void:
    ipo.cancel()
    verification_url = ""
    %Browser.hide()
    %Login.disabled = false
    %Status.text = ""

func _failed(_reason: String) -> void:
    _cancel_ipo()
    %Status.text = tr("Sign-in failed. Please try again.")

func _signed_in(player_id: String, access_token: String, expires_in: int) -> void:
    _cancel_ipo()
    %Status.text = tr("Signed in to Indie Player One")
    # Call the existing session service here. See server verification below.
```

Open the browser on a user click, especially in web exports. Keep the
comparison code visible until the player approves. Test returning from the
browser on real web and iOS targets. The SDK polls automatically and handles
slow_down, expiration and cancellation. Call _cancel_ipo() when hiding the
dialog. Store the successful session in the session service so it outlives
the dialog. Ask the player to sign in again on expiry or HTTP 401.

## Integrating with Nakama

Trace the account dialog, authentication service, session restore, guest
device, cloud sync and co-op paths. Add a separate sign-in button to the
existing dialog and connect the signals before calling login(). Keep the
existing provider available as a fallback.

An IPO token cannot serve as a NakamaSession. Never pass the public player
ID to authenticate_custom as an unverified credential or use it as a device
ID. Implement a verified exchange in the backend using the checks below.
Verify the current Nakama session before linking an existing account. Stop
on conflicts and preserve both saves. Run the existing restore and sync
flow only after Nakama has issued a valid session. If the backend is outside
your scope, show IPO sign-in separately, keep co-op access unchanged and
report that the server exchange is still required.

## Verify the player on your server

For a local sign-in indicator, use the SDK result. For account linking,
multiplayer or cloud saves, send the access token to your own backend over
HTTPS. From that backend, call GET /api/v1/identity on the trusted IPO origin
configured on the server. Set the Authorization header to Bearer <access_token>.

Accept only HTTP 200. Compare both clientId and environment ("dev" or "prod")
with the server configuration. Take playerId exclusively from this response.
Map each (clientId, playerId) pair to one internal account. Require proof of
both sessions and explicit consent before linking an existing account. Never
merge by email address, display name or device ID.

Keep tokens in memory. Never log them or write them to save files. Clear the
session on logout, expiry or HTTP 401. The SDK requests only the openid scope.
It does not refresh tokens automatically or request access to cloud saves.

## Test the integration

1. Start a draft game with the Dev client ID. Compare the code in the browser
   with the one in the game and approve with a player account. Sign in again
   and check that the player ID is stable. A new game's live player count
   should remain zero. Anyone with the Dev ID can test the draft.
2. Cancel, deny access, disconnect the network and retry. A late response
   must not create a session. Existing save files must remain unchanged.
3. Publish a dedicated test game to enable Prod. The same player should get
   a different ID in Prod. Verify that the production backend rejects Dev
   tokens and tokens issued to other games.
4. For invalid_client, check the origin, client ID, environment and publication
   status. For network errors, test from the target device. On a phone,
   localhost refers to the phone itself.
