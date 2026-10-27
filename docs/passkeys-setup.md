# Self-hosted passkeys for ODG

ODG uses the open-source `go-webauthn/webauthn` backend library and Flutter `passkeys`
plugin. Credentials and challenges stay in ODG's PostgreSQL database. No Corbado,
Twilio or other hosted authentication account is required.

## What is implemented

Both apps share passwordless sign-in and Profile → Passkeys management. An existing
user signs in with their password, confirms that password to add a named passkey,
and can subsequently sign in with that passkey. Users can list and remove their own
passkeys (removal also requires their password). A maximum of ten passkeys is allowed.
Native cancellation does not issue a session or report enrollment success.

Password registration/login remains the onboarding and fallback path. This release
does not add passkey-only account creation, password reset, recovery codes, phone
identities or WhatsApp/Viber delivery. Existing app lock is separate from passkey login.
Removing a passkey blocks subsequent sign-ins with it; already issued JWT sessions
remain valid until their existing 24-hour expiry. Global session revocation is not added.

## Current no-domain state

Leave `WEBAUTHN_RP_ID` and `WEBAUTHN_ORIGINS` empty. The backend advertises passkeys as
disabled, hides the sign-in button and refuses ceremonies. Profile explains that
passkeys are unavailable. Existing login continues to work.

No domain is needed to run automated tests: backend tests generate real P-256
attestation/assertion responses and verify them against an isolated PostgreSQL fixture.
For browser-only development, explicitly configure `WEBAUTHN_RP_ID=localhost`,
`WEBAUTHN_ORIGINS=http://localhost:PORT` and `WEBAUTHN_DEV_LOCALHOST=true`, using the
actual browser page port. The browser must be served from that exact origin. This is
not a native Android/iOS bypass, and an arbitrary emulator IP is not a relying party.
Native device testing requires a reachable HTTPS domain you control and app associations.
A controlled development subdomain can be used, but its passkeys will not migrate to
an unrelated production RP ID.

## Enable after a domain is ready

1. Choose the stable relying-party hostname, for example `auth.your-domain.com`.
   Replace this example; it is not an ODG domain. Changing the RP ID later requires
   users to enroll new credentials.
2. Back up the database and apply migration `000009_passkeys`. It creates credential,
   challenge and rate-limit tables; it does not alter existing accounts. The migration
   is included in the normal Compose migration chain. It has not been applied to the
   running app database by this implementation work.
3. Configure the identity service through `.env` and rebuild:

   ```dotenv
   WEBAUTHN_RP_ID=auth.your-domain.com
   WEBAUTHN_ORIGINS=https://auth.your-domain.com,android:apk-key-hash:YOUR_BASE64URL_SHA256_CERTIFICATE_HASH
   WEBAUTHN_DEV_LOCALHOST=false
   ```

   Use unpadded base64url for the Android certificate hash. Add each approved signing
   certificate as a separate origin. Origins are an exact allowlist; wildcards, HTTP
   production origins and unrelated web hosts are rejected. Keep debug origins out
   of production. The API hostname can differ from the RP hostname.
4. Host `/.well-known/assetlinks.json` on the RP hostname with HTTP 200, JSON content
   type and no redirects. Associate both Android package IDs:
   `com.service_marketplace.customer_app` and `com.service_marketplace.provider_app`.
   Include `delegate_permission/common.get_login_creds` and the corresponding SHA-256
   certificate fingerprints. Use Play App Signing certificates for Play builds.
5. On macOS, enable Associated Domains for both Xcode Runner targets. Add
   `webcredentials:auth.your-domain.com`, ensure the entitlement is included in the
   provisioning profiles, and host `/.well-known/apple-app-site-association`:

   ```json
   {"webcredentials":{"apps":[
     "YOUR_TEAM_ID.com.servicemarketplace.customerApp",
     "YOUR_TEAM_ID.com.servicemarketplace.providerApp"
   ]}}
   ```

   Verify the actual application identifiers in the signed apps. No fake domain or
   team ID is wired into the Xcode projects. The plugin requires an iOS deployment
   target of at least 13; passkey availability is checked at runtime.
6. Build both apps with an HTTPS `API_BASE_URL`. Exercise enrollment, logout/login,
   cross-device sign-in, cancellation and removal on real devices before rollout.

## API (prefix `/api/v1/identity/auth/passkeys`)

| Route | Access | Purpose |
| --- | --- | --- |
| GET `/capabilities` | Public | Feature enabled status |
| POST `/login/begin` | Public | Discoverable login options + challenge ID |
| POST `/login/finish` | Public | Verify signed credential and issue existing JWT session |
| GET (base route) | Authenticated | Own credential names and dates, not public keys |
| POST `/register/begin` | Authenticated + password | Begin enrollment with `{label,password}` |
| POST `/register/finish` | Authenticated | Complete account-bound enrollment |
| POST `/remove` | Authenticated + password | Remove `{id,password}` |

Finish endpoints take `{challenge_id,credential}`; `credential` is the standard
WebAuthn response. Begin endpoints return `{challenge_id,options}` where `options`
is the public-key options object. Never send a password or token in a URL.

## Security and operations

- Challenges expire after five minutes and are atomically consumed on finish,
  including failed cryptographic verification. Enrollment is account/purpose bound.
- The library verifies signatures, RP ID, allowed origins, challenge and required user
  verification. Credential counter/backup data is retained; clone warnings are rejected.
- Credential updates use compare-and-swap so a concurrent revocation cannot be undone.
- PostgreSQL rate limits survive restarts: 60 operations per gateway-observed IP/minute,
  600 globally/minute, and five password confirmations per account/minute. Requests are
  limited to 64 KiB. Expired challenges and old limit buckets are cleaned every minute.
- The gateway overwrites the internal client-IP header using its TCP peer address.
  It does not trust client-supplied forwarded headers. Behind a reverse proxy, requests
  share that proxy's bucket: configure deliberate trusted-proxy handling before scaling.
- Backup credential tables with the database. Private keys never reach ODG. Avoid
  logging request bodies or enabling plugin debug diagnostics in production.
- Signing and validating native app associations and iOS compilation require the domain,
  certificates and a macOS toolchain; automated fixtures do not replace those checks.

## References

- https://github.com/go-webauthn/webauthn (BSD-3-Clause)
- https://pub.dev/packages/passkeys
- https://developer.android.com/identity/credential-manager/prerequisites
- https://developer.apple.com/documentation/authenticationservices/connecting-to-a-service-with-passkeys
