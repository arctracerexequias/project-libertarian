# Ichthys — Service Marketplace Platform

Ichthys connects customers with local service providers and micro, small, and medium enterprises (MSMEs). Customers describe the work they need, propose a price, compare provider offers, and manage a booking through completion. Providers discover nearby opportunities, negotiate offers, track assigned work, and build their reputation.

The repository contains two Flutter apps, a Go microservices backend, an administrative web dashboard, and PostgreSQL/PostGIS storage. The platform is under active development; some features require deployment configuration or further integrations before production use.

## Contents

- [Features](#features)
- [Booking workflow](#booking-workflow)
- [Architecture and technology](#architecture-and-technology)
- [Repository structure](#repository-structure)
- [Getting started](#getting-started)
- [Payments and provider boosts](#payments-and-provider-boosts)
- [Testing](#testing)
- [Current limitations](#current-limitations)
- [Further documentation](#further-documentation)

## Features

### Customer app

- **Service discovery:** Category shortcuts for home repair, personal care and household services, automotive repair, device repair, and appliance repair.
- **Guided bookings:** Service-specific forms, job descriptions, contact and address fields, current-location support, immediate or future scheduling, end times, provider counts where applicable, price offers, and payment selection.
- **Personal-service intake:** Dedicated forms for massage, nail care, tailoring, housekeeping, landscaping, babysitting, caregiving/nursing, pet care, and tutorials. Conditional questions capture relevant tasks, quantities, preferences, measurements, ages, or care information.
- **Repair intake:** Vehicle, appliance, and device details with conditional towing or pickup questions. Home-repair and landscaping totals account for the requested number of providers.
- **Photo attachments:** Up to five JPEG/PNG photos per booking, each up to 2 MB.
- **Booking review:** Review service answers, schedule, photos, and totals before submission.
- **Offers and negotiation:** Review provider bids, accept or reject offers, and exchange counteroffers.
- **Job management:** View request history and saved details, follow progress, cancel eligible jobs, and create a linked rebooking from an earlier request.
- **Communication and tracking:** Job chat with stored history and a map for tracking an assigned provider.
- **Payments and feedback:** Cash after service or hosted card checkout, completion confirmation, and provider ratings/reviews.
- **Account and help:** Profile management, biometric app lock on supported devices, optional passkey sign-in, help screens, and invitation-message sharing.

### Provider app

The ICHTHYS provider app uses Discover, Jobs, Offers, and Profile tabs. Jobs separates active work (including disputes), completed services, and cancelled assignments.

- **Nearby opportunities:** Map-based discovery and job lists with service-radius controls.
- **Offers:** Accept a customer's offer directly or submit a proposed price; review submitted bids and counteroffers.
- **Work management:** Assigned-job views and progress actions for travelling to the customer, starting work, and completing work.
- **Location sharing:** Permission-controlled tracking and location updates for dispatch and customer tracking.
- **Customer communication:** Job chat and access to authorized booking details after assignment.
- **Profile and reputation:** Completed-job counts, average ratings, wallet/profile information, and verification requests.
- **Paid reach boosts:** Optional time-limited coverage and roam benefits.

### Administration and shared platform

- **Operations dashboard:** Platform statistics and provider verification review in a protected web interface.
- **Verification decisions:** Administrators approve or reject requests with a review note. Providers cannot approve their own verification.
- **Authentication:** Secure account registration and login, role-based access, and secure credential storage in the mobile clients.
- **Optional passwordless login:** Self-hosted WebAuthn passkeys shared by both apps, with password onboarding and fallback available.
- **Booking privacy:** Private contact, health, measurement, and photo details are available only to the job owner and the accepted provider.
- **Payments:** Hosted card checkout with persistent payment state and reconciliation.
- **Spatial services:** PostGIS-backed location queries, dispatch, and nearby-partner lookup.

## Booking workflow

1. A customer selects a service and enters the scope, location, schedule, proposed price, and payment method.
2. The customer reviews the request and submits it to the marketplace.
3. Providers discover the opportunity and accept the offer or negotiate through bids and counteroffers.
4. The customer accepts a provider's bid. Authorized participants can access private service details and communicate through job chat.
5. For card bookings, the customer completes hosted checkout. Selecting card during request creation does not charge it.
6. The provider updates progress through accepted, en route, and in progress states. Completion, payment confirmation, and cancellation actions follow the booking's state and the participant's role.
7. The customer can rate the completed service and begin a linked rebooking.

Cash bookings are paid after service as agreed.

## Architecture and technology

The mobile apps call an API gateway, which authenticates requests and routes them to backend microservices on a private network. Services share PostgreSQL/PostGIS storage; chat uses WebSockets.

Backend services cover identity (accounts, profiles, verification, passkeys), marketplace (jobs, bids, booking lifecycle), communication (chat), payments (hosted checkout), administration (dashboard and verification decisions), and dispatch (provider location and nearby partners).

| Layer | Technology |
| --- | --- |
| Backend | Go, Gin, pgx, shared Go contracts/middleware |
| Database | PostgreSQL with PostGIS; versioned SQL migrations |
| Apps | Flutter/Dart with a shared `shared_core` package |
| Networking | Dio HTTP client and WebSockets |
| Maps and location | flutter_map, OpenStreetMap, geolocator, geocoding |
| Device authentication | local_auth, flutter_secure_storage, passkeys |
| Card payments | Stripe hosted checkout (PHP) |
| Local infrastructure | Docker Compose |
| Automation | GitHub Actions for backend, database, and Flutter checks |

## Repository structure

```text
.
├── api-gateway/             # Public backend entry point
├── identity-service/        # Accounts, profiles, verification, passkeys
├── marketplace-service/     # Jobs, bids, booking details, lifecycle
├── communication-service/   # Chat and history
├── payment-service/         # Checkout and reconciliation
├── admin-service/           # Admin API and dashboard
├── dispatch-service/        # Location and dispatch
├── shared-contracts/        # Shared Go contracts and middleware
├── database/                # Versioned migrations and schema
├── mobile/
│   ├── customer_app/        # Customer Flutter application
│   ├── provider_app/        # Provider Flutter application
│   └── shared_core/         # Shared screens, models, clients, theme, auth
├── scripts/                 # Build, test, and maintenance utilities
├── docs/                    # Feature reviews, deployment notes, plans, terms
└── .github/workflows/       # Continuous integration
```

## Getting started

Prerequisites: Docker with Compose support, a Go toolchain compatible with `go.work`, and Flutter with the relevant platform SDKs for mobile development.

Backend services are orchestrated with Docker Compose; database migrations run automatically at startup. All environment-specific configuration (secrets, endpoints, and optional integrations) is supplied through environment variables — see `.env.example` for the required variables and `docs/` for deployment notes. Never commit secrets or bake them into mobile builds.

Run either mobile app with Flutter from `mobile/customer_app` or `mobile/provider_app`; the API endpoint is supplied at build time. To build both apps together:

```bash
scripts/build-mobile.sh --help
```

The build script produces Android APKs/App Bundles and iOS bundles, with options for debug/release modes and artifact output directories.

## Payments and provider boosts

- **Cash:** Paid after service; no online authorization is required.
- **Card:** Stripe hosted checkout in Philippine pesos. Card authorization, capture, and refund behavior is managed by the backend.
- **Provider boosts:** Optional time-limited coverage and roam benefits, purchased from wallet funds.

Provider payouts and self-service wallet funding are not yet implemented; wallet operations require a reconciled operator process.

## Testing

Backend checks (race tests and static analysis) run across the Go workspace:

```bash
scripts/test-backend.sh
```

Run each Flutter package's tests:

```bash
(cd mobile/shared_core && flutter pub get && flutter test)
(cd mobile/customer_app && flutter pub get && flutter test)
(cd mobile/provider_app && flutter pub get && flutter test)
```

Coverage includes booking forms, validation, network contracts, passkeys, and app navigation/authentication behavior. Payment adapter tests use injected HTTP responses and do not make real charges. Device permissions, live card payments, and deployment need separate environment verification.

## Current limitations

- **Promotions and rewards:** No promotion rules, reward redemption, or referral attribution. Sharing an invitation does not award credit.
- **Support:** Help content is available; support messaging has no configured destination or ticket integration.
- **Notifications:** The in-app notification interface does not provide push delivery.
- **Payments:** GCash and Maya are not implemented. Provider payouts and self-service wallet funding are not implemented.
- **Verification:** Admin review is implemented; automated KYC, document uploads, and professional-qualification integrations are not.
- **Addresses and photos:** Address fields have no authoritative address-directory integration. Object storage and thumbnails for photos are future scaling work.
- **Terms and privacy:** Booking terms remain a draft pending approval. Final terms, operator details, policies, and a separate privacy notice need completion before publication.

## Further documentation

Feature reviews, deployment notes, and planning documents live in `docs/`, including the customer screen review, passkey setup guide, booking terms draft, and operating-cost canvass.

Ichthys's marketplace approach emphasizes negotiated pricing, reputation-based trust, and opportunities for local MSMEs.
