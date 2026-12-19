# Ichthys — Service Marketplace Platform

Ichthys connects customers with local service providers and micro, small, and medium enterprises (MSMEs). Customers describe the work they need, propose a price, compare provider offers, and manage a booking through completion. Providers discover nearby opportunities, negotiate offers, track assigned work, and build their reputation.

The repository contains two Flutter apps, a Go microservices backend, an administrative web dashboard, and PostgreSQL/PostGIS storage. The platform is under active development; some features require deployment configuration or further integrations before production use.

## Contents

- [Features](#features)
- [Booking workflow](#booking-workflow)
- [Architecture and technology](#architecture-and-technology)
- [Repository structure](#repository-structure)
- [Backend setup](#backend-setup)
- [Mobile app setup](#mobile-app-setup)
- [Configuration](#configuration)
- [API overview](#api-overview)
- [Payments and provider boosts](#payments-and-provider-boosts)
- [Testing](#testing)
- [Database and operations](#database-and-operations)
- [Current limitations](#current-limitations)
- [Further documentation](#further-documentation)

## Features

### Customer app

- **Service discovery:** Category shortcuts for home repair, personal care and household services, automotive repair, device repair, and appliance repair.
- **Guided bookings:** Service-specific forms, job descriptions, contact and address fields, current-location support, immediate or future scheduling, end times, provider counts where applicable, price offers, and payment selection.
- **Personal-service intake:** Dedicated forms for massage, nail care, tailoring, housekeeping, landscaping, babysitting, caregiving/nursing, pet care, and tutorials. Conditional questions capture relevant tasks, quantities, preferences, measurements, ages, or care information.
- **Repair intake:** Vehicle, appliance, and device details with conditional towing or pickup questions. Home-repair and landscaping totals account for the requested number of providers.
- **Photo attachments:** Up to five JPEG/PNG photos per booking, each up to 2 MB. Photo content is persisted with the request.
- **Booking review and retry:** Review service answers, schedule, photos, and totals before submission. Retrying the same unchanged draft reuses its request identity to avoid duplicate bookings within that app session.
- **Offers and negotiation:** Review provider bids, accept or reject offers, and exchange counteroffers.
- **Job management:** View request history and saved details, follow progress, cancel eligible jobs, and create a linked rebooking from an earlier request.
- **Communication and tracking:** Job chat with stored history and a map for tracking an assigned provider.
- **Payments and feedback:** Cash after service or hosted card checkout, payment-status refresh, completion confirmation, and provider ratings/reviews.
- **Account and help:** Profile management, supported-device biometric app lock, optional passkeys, help screens, and invitation-message sharing.

### Provider app

The ICHTHYS provider app uses Discover, Jobs, Offers, and Profile tabs. Jobs separates active work (including disputes), completed services, and cancelled assignments.

- **Nearby opportunities:** Map-based discovery and job lists with service-radius controls.
- **Offers:** Accept a customer's offer directly or submit a proposed price; review submitted bids and counteroffers.
- **Work management:** Assigned-job views and progress actions for travelling to the customer, starting work, and completing work.
- **Location sharing:** Permission-controlled tracking and location updates for dispatch and customer tracking.
- **Customer communication:** Job chat and access to authorized booking details after assignment.
- **Profile and reputation:** Completed-job counts, average ratings, wallet/profile information, and verification requests.
- **Paid reach boosts:** Time-limited coverage and roam benefits, subject to available wallet funds and backend eligibility rules.

### Administration and shared platform

- **Operations dashboard:** Platform statistics and provider verification review in a Basic Auth protected web interface.
- **Verification decisions:** Administrators approve or reject requests with a review note. Providers cannot approve their own verification.
- **Authentication:** Password registration/login, JWT sessions, role checks, and secure storage in the mobile clients.
- **Optional passwordless login:** Self-hosted WebAuthn passkeys, shared by both apps, with credential enrollment, listing, and removal. Password onboarding and fallback remain available.
- **Booking privacy:** Private contact, health, measurement, and photo details are available to the job owner and accepted provider. Unassigned viewers receive public details and approximate coordinates.
- **Payment reconciliation:** Persistent checkout/capture/refund state with retries and provider idempotency keys.
- **Spatial services:** PostGIS-backed location queries, dispatch, nearby-partner lookup, and marketplace insights endpoints.

## Booking workflow

1. A customer selects a service and enters the scope, location, schedule, proposed price, and payment method.
2. The customer reviews the request and submits it to the marketplace.
3. Providers discover the opportunity and accept the offer or negotiate through bids and counteroffers.
4. The customer accepts a provider's bid. Authorized participants can access private service details and communicate through job chat.
5. For card bookings, the customer completes hosted checkout and the backend confirms authorization. Selecting card during request creation does not charge it.
6. The provider updates progress through accepted, en route, and in progress states. The booking exposes completion, payment confirmation, and cancellation actions according to its state and the participant's role.
7. The customer can rate the completed service and begin a linked rebooking.

Cash bookings are paid after service as agreed. Card authorization, capture, and refund behavior is described under [Payments and provider boosts](#payments-and-provider-boosts).

## Architecture and technology

The mobile apps call the API gateway, which validates sessions and routes requests to services on the private Docker network. Backend services share PostgreSQL/PostGIS storage; chat uses WebSockets.

| Component | Responsibility | Internal port | Gateway prefix |
| --- | --- | --- | --- |
| `api-gateway` | Authentication boundary, routing, reverse proxy | 8080 | `/api/v1` |
| `identity-service` | Accounts, profiles, verification requests, boosts, passkeys | 8081 | `/api/v1/identity` |
| `marketplace-service` | Jobs, bids, counters, lifecycle, insights | 8082 | `/api/v1/marketplace` |
| `communication-service` | Job chat and message history | 8083 | `/api/v1/communication` |
| `payment-service` | Hosted checkout, authorization, capture, refunds | 8084 | `/api/v1/payment` |
| `admin-service` | Dashboard, statistics, verification decisions | 8085 | `/api/v1/admin` |
| `dispatch-service` | Provider location, dispatch, nearby partners | 8086 | `/api/v1/dispatch` |

| Layer | Technology |
| --- | --- |
| Backend | Go, Gin, pgx, shared Go contracts/middleware |
| Database | PostgreSQL 15 with PostGIS 3.4; versioned SQL migrations |
| Apps | Flutter/Dart with a shared `shared_core` package |
| Networking | Dio HTTP client and WebSockets |
| Maps and location | flutter_map, OpenStreetMap, geolocator, geocoding |
| Device authentication | local_auth, flutter_secure_storage, passkeys |
| Card payments | Stripe hosted checkout with manual capture in PHP currency |
| Local infrastructure | Docker Compose |
| Automation | GitHub Actions for backend, database, and Flutter checks |

## Repository structure

```text
.
├── api-gateway/             # Public backend entry point
├── identity-service/        # Accounts, profiles, verification, boosts, passkeys
├── marketplace-service/     # Jobs, bids, booking details, lifecycle
├── communication-service/   # WebSocket chat and history
├── payment-service/         # Checkout and reconciliation
├── admin-service/           # Admin API and static dashboard
├── dispatch-service/        # Location and dispatch
├── shared-contracts/        # Shared Go contracts and middleware
├── database/
│   ├── migrations/         # Versioned up/down migrations
│   ├── schema.sql          # Schema reference; use migrations for setup
│   └── seed.sql            # Opt-in development accounts
├── mobile/
│   ├── customer_app/        # Customer Flutter application
│   ├── provider_app/        # Provider Flutter application
│   └── shared_core/         # Shared screens, models, clients, theme, auth
├── load-tester/             # Load-simulation utility; review before use
├── scripts/                 # Backend checks, backup, restore, migration preflight
├── docs/                    # Feature reviews, deployment notes, plans, terms
├── releases/                # Release artifacts directory
├── .github/workflows/       # Continuous integration
├── docker-compose.yml
├── .env.example
└── go.work                  # Multi-module Go workspace
```

## Backend setup

### Prerequisites

- Docker with Docker Compose support.
- Go 1.25.10 or a compatible newer toolchain for local backend checks, as declared in `go.work`.
- Flutter and the platform SDKs if running either app.

### Start the services

```bash
cp .env.example .env
```

Set `POSTGRES_PASSWORD`, `JWT_SECRET`, `GATEWAY_SECRET`, and `ADMIN_PASSWORD` in `.env`. Use independent values; run `openssl rand -hex 32` separately for each secret. JWT and gateway secrets must contain at least 32 characters. A hex database password is URL-safe for the Compose connection strings.

```bash
docker compose up --build
```

Compose waits for database health, applies migrations through `db-migrate`, and starts the services. Data persists in the named `marketplace-data` volume.

| Local entry point | URL / credentials |
| --- | --- |
| API base | `http://localhost:8080/api/v1` |
| Gateway health | `http://localhost:8080/health` |
| Admin dashboard | `http://localhost:8080/api/v1/admin/dashboard/` |
| Direct admin dashboard | `http://localhost:8085/dashboard/` |
| Admin login | Username `admin`; password from `ADMIN_PASSWORD` |

The gateway and direct admin port bind to loopback by default. Other backend service ports and the database are internal to Compose.

### Optional development accounts

```bash
docker compose --profile dev up --build
```

Wait for `db-seed` to finish before signing in. The seed is idempotent and creates verified development accounts:

| Role | Email | Password |
| --- | --- | --- |
| Customer | `customer1@odg.test` | `OdgTest123!` |
| Customer | `customer2@odg.test` | `OdgTest123!` |
| Provider | `provider1@odg.test` | `OdgTest123!` |

Use this profile only for development environments.

## Mobile app setup

Both apps share implementation through the local `mobile/shared_core` package. Android and iOS are the primary mobile targets; the repository also contains Flutter web and desktop scaffolding, whose device-plugin behavior needs platform-specific verification.

Run the customer app from the repository root:

```bash
cd mobile/customer_app
flutter pub get
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080/api/v1
```

Run the provider app in another terminal:

```bash
cd mobile/provider_app
flutter pub get
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080/api/v1
```

| Environment | API URL |
| --- | --- |
| Android emulator | `http://10.0.2.2:8080/api/v1` |
| iOS simulator on the backend host | `http://localhost:8080/api/v1` |
| Physical development device | `http://<backend-host-LAN-IP>:8080/api/v1` |
| Release build | `https://<your-api-host>/api/v1` |

For physical-device development, configure `GATEWAY_BIND_ADDRESS` to a reachable host interface and restart the gateway. The device must be able to reach that host. Release builds require HTTPS. WebSocket URLs are derived automatically from the API URL using `ws` or `wss`.

Location, photo selection, biometric authentication, and native passkeys depend on device permissions, platform configuration, and hardware support. Follow [passkey setup](docs/passkeys-setup.md) before enabling native passkey sign-in.

### Build both apps together

From the repository root, build customer and provider Android release APKs concurrently:

```bash
scripts/build-mobile.sh android --api-base-url https://your-api-host/api/v1
```

For local debug APKs, use `scripts/build-mobile.sh android --debug`. Use `--android-format appbundle` for Android App Bundles. You can also set `API_BASE_URL` in your shell and select the Flutter executable with `FLUTTER_BIN`.

On macOS with Xcode and the required Flutter platform tooling, build both iOS apps or both platforms:

```bash
scripts/build-mobile.sh ios --no-codesign --api-base-url https://your-api-host/api/v1
scripts/build-mobile.sh both --api-base-url https://your-api-host/api/v1
```

`--no-codesign` produces unsigned iOS `.app` bundles. Omit it for configured signing; IPA export and distribution remain separate steps. For `both`, each app builds Android then iOS while the two apps run concurrently. Dependencies are resolved before the builds start. The script waits for both apps and exits with an error if either fails.

Choose a destination for finished artifacts with `--output-dir`:

```bash
scripts/build-mobile.sh android --debug --output-dir ./builds
# On macOS, collect both Android and iOS outputs:
scripts/build-mobile.sh both --no-codesign --api-base-url https://your-api-host/api/v1 --output-dir /path/to/mobile-artifacts
```

Android APK builds create branded copies such as `Ichthys_Customer_v1.0.0+1-debug.apk` and `Ichthys_Provider_v1.0.0+1-debug.apk` in each app's default `build/app/outputs/flutter-apk/` directory. The version comes from that app's `pubspec.yaml`; split APKs retain their architecture suffix. Flutter's standard `app-debug.apk` / `app-release.apk` files stay available for tooling. Custom naming runs after a successful Flutter build, without Gradle output-name overrides. When `--output-dir` is supplied, the script exports the branded APKs.

Artifacts are copied into `<output-dir>/<timestamp-pid>/<customer_app|provider_app>/<android|ios>/<debug|profile|release>/`. Android exports contain APKs or AABs; iOS exports contain `.app` bundles. Each run has its own directory to preserve earlier outputs. Relative destinations resolve from the directory where you invoke the script. Flutter's intermediate files remain in each app's `build/` directory; without `--output-dir`, the script reports those original locations.

Separate build logs are saved under `build/mobile-builds/`; the script prints their location and the artifact directories. Build directories and Android/iOS packages are excluded by `.gitignore`, including the suggested `./builds` destination. Run `scripts/build-mobile.sh --help` for all options.

## Configuration

Keep backend secrets in `.env`; never include them in mobile build defines or commit them.

| Variable | Purpose |
| --- | --- |
| `POSTGRES_PASSWORD` | Required database password; keep URL-safe |
| `JWT_SECRET` | Required session signing secret, at least 32 characters |
| `GATEWAY_SECRET` | Required private gateway-to-service authentication secret, at least 32 characters |
| `ADMIN_PASSWORD` | Required administrator Basic Auth password |
| `GATEWAY_BIND_ADDRESS` | Published gateway interface; defaults to `127.0.0.1` |
| `STRIPE_SECRET_KEY` | Optional until card checkout is enabled; use test credentials for development |
| `CHECKOUT_RETURN_URL` | Checkout return page; use a reachable HTTPS URL for device payment testing |
| `WS_ALLOWED_ORIGINS` | Comma-separated browser origins allowed for chat; native clients need no origin entry |
| `WEBAUTHN_RP_ID` | Stable passkey relying-party hostname; empty disables passkeys |
| `WEBAUTHN_ORIGINS` | Exact allowed passkey origins; configure with the RP ID |
| `WEBAUTHN_DEV_LOCALHOST` | Browser-only localhost passkey development; keep `false` in production |
| `API_BASE_URL` | Flutter `--dart-define` for the gateway URL, including `/api/v1` |
| `NETWORK_LOGS` | Optional Flutter boolean `--dart-define` for network logging |
| `TEST_DATABASE_URL` | Optional connection for backend database regression tests |

Compose supplies each backend service's `DATABASE_URL` using its internal database host. Deployment HTTPS termination and native domain associations require environment-specific configuration.

## API overview

Most API routes require `Authorization: Bearer <JWT>`. Login, registration, passkey capabilities/login, gateway health, and checkout return have public entry points; admin routes use their own Basic Auth. Services enforce participant ownership and role restrictions for protected operations.

Representative gateway routes:

| Area | Routes |
| --- | --- |
| Accounts | `POST /api/v1/identity/auth/register`, `POST /api/v1/identity/auth/login` |
| Profile | `GET /api/v1/identity/auth/profile`, `PUT /api/v1/identity/auth/profile` |
| Verification | `POST /api/v1/identity/auth/verification/request` |
| Passkeys | `/api/v1/identity/auth/passkeys` and its registration/login subroutes |
| Jobs | `GET /api/v1/marketplace/jobs/`, `POST /api/v1/marketplace/jobs/`, `GET /api/v1/marketplace/jobs/:id` |
| Offers | `/api/v1/marketplace/jobs/:id/bids`, `POST /api/v1/marketplace/jobs/:id/accept/:bidId`, `POST /api/v1/marketplace/jobs/bids/:bidId/counter` |
| Progress | `POST /api/v1/marketplace/jobs/:id/status`, `POST /api/v1/marketplace/jobs/:id/complete`, `POST /api/v1/marketplace/jobs/:id/cancel` |
| Chat | `GET /api/v1/communication/chat/history/:jobId`, WebSocket `/api/v1/communication/chat/ws` |
| Card payment | `POST /api/v1/payment/escrow/init`, `GET /api/v1/payment/escrow/:jobId`, `POST /api/v1/payment/escrow/release`, `POST /api/v1/payment/escrow/refund` |
| Dispatch | `POST /api/v1/dispatch/location`, `POST /api/v1/dispatch/dispatch`, `POST /api/v1/dispatch/partners` |

These are an orientation guide. Request payloads, validation, and additional endpoints are defined in each service's routes and handlers; the shared Flutter service clients show how the apps consume them.

## Payments and provider boosts

### Customer payments

- **Cash:** Paid after service; no online authorization is required.
- **Card:** Stripe hosted checkout authorizes the accepted bid amount in Philippine pesos. The backend determines the authoritative amount in integer minor units.
- **Payment states:** `PENDING` means authorization is unconfirmed; `HELD` means authorized; `RELEASED` means capture confirmed; `REFUNDED` means a refund or authorization cancellation succeeded.
- **Reconciliation:** A background worker checks persistent state every 30 seconds and retries capture/refund operations using idempotency keys. Ambiguous old attempts and prolonged failures require operator review.

The API and some screens use the term “escrow,” but this implementation is card authorization/manual capture, not a separate escrow account. Card authorizations expire, so completion must fit the payment provider's authorization window. Capture does not mean that a provider bank payout has occurred; Stripe Connect onboarding and provider payouts are not implemented.

### Provider boosts

| Boost | Price | Duration |
| --- | --- | --- |
| Coverage | PHP 199 | Seven days |
| Roam | PHP 299 | Seven days |

Boost purchases atomically debit available wallet funds and create ledger records. Repeating a purchase request during an active benefit does not charge twice; toggling coverage preserves its expiry. Wallet funding needs a reconciled operator process and is not provided by profile editing or a self-service funding integration.

## Testing

Run backend race tests and static checks across the workspace:

```bash
scripts/test-backend.sh
```

To include database regression cases, set `TEST_DATABASE_URL` to a disposable test database before running the script. Database fixtures use isolated schemas. CI also applies the full migration chain against PostGIS, checks migration rollback/reapplication, and runs the development seed.

Run each Flutter package's tests:

```bash
(cd mobile/shared_core && flutter pub get && flutter test)
(cd mobile/customer_app && flutter pub get && flutter test)
(cd mobile/provider_app && flutter pub get && flutter test)
```

Coverage includes booking forms, conditional/private answers, validation, submission retries, network contracts, passkeys, and app navigation/authentication behavior. Payment adapter tests use injected HTTP responses and do not make real charges. Device permissions, live card payments, and deployment need separate environment verification.

The `load-tester` directory contains simulation code with fixed sample identifiers and requests that need review against current authentication requirements before use; it is not a ready-made production benchmark.

## Database and operations

- Use `database/migrations/` for database setup and upgrades. Compose runs the migration service before dependent services start.
- Read [security and release notes](docs/security-and-release-notes.md) before upgrading an existing database, changing volumes, or enabling real payments.
- Back up before migration. The named `marketplace-data` volume does not import older anonymous-volume data automatically.
- Changing `POSTGRES_PASSWORD` in `.env` does not rotate the PostgreSQL role password in an existing database.
- Review `scripts/migration-preflight.sql` against a database copy before migration `000007`; it checks financial and relational integrity assumptions.
- Booking-detail persistence is introduced by migration `000008`; passkey storage by `000009`.

Create a backup and test its restoration into a new database:

```bash
scripts/backup-db.sh /secure/path/backup.dump
scripts/restore-db.sh /secure/path/backup.dump restore_check
```

The backup script prevents overwriting an existing file. The restore script creates a new database whose name must start with `restore_`. Off-host storage and backup scheduling require deployment configuration.

For local service inspection:

```bash
docker compose ps
docker compose logs -f api-gateway marketplace-service payment-service
docker compose down
```

`docker compose down` stops the stack while retaining the named database volume.

## Current limitations

- **Promotions and rewards:** No promotion rules, reward redemption, or referral attribution APIs. Sharing an invitation does not award credit.
- **Support:** Help content is available; support messaging has no configured destination or ticket integration.
- **Notifications:** The existing in-app notification interface does not provide push delivery.
- **Payments:** GCash and Maya are not implemented. Provider payouts and self-service wallet funding are not implemented. Live payment behavior must be verified with the deployment's account.
- **Verification:** Admin review is implemented; automated KYC, document uploads, and professional-qualification integrations are not.
- **Passkeys:** Disabled until configured. Native use requires a controlled HTTPS domain and Android/iOS app associations. Passkey-only registration, account recovery, and global session revocation are not included.
- **Booking persistence:** Submitted requests persist on the backend; unfinished drafts and retry identifiers do not survive closing the app.
- **Addresses and photos:** Address fields have no authoritative address-directory integration. Photos are stored inline with bookings; object storage and thumbnails are future scaling work.
- **Terms and privacy:** Booking terms remain an unapproved draft with no recorded acceptance. Final terms, operator details, policies, and a separate privacy notice need completion before publication.

## Further documentation

| Document | Scope |
| --- | --- |
| [Security and release notes](docs/security-and-release-notes.md) | Secrets, upgrades, backups, payment reconciliation, verification, release checks |
| [Customer screen review](docs/odg-screen-review.md) | Detailed service-form coverage, booking persistence, privacy, UI behavior |
| [Passkey setup](docs/passkeys-setup.md) | Self-hosted WebAuthn configuration, domain associations, device setup |
| [Passwordless authentication plan](docs/passwordless-auth-plan.md) | Planning context; consult passkey setup for implemented behavior |
| [Booking terms draft](docs/booking-terms-draft.md) | Proposed wording and decisions still required before approval |
| [Philippine operating-cost canvass](docs/operations-cost-canvass-ph.md) | Operating-cost planning assumptions |

Ichthys's marketplace approach emphasizes negotiated pricing, reputation-based trust, and opportunities for local MSMEs.
