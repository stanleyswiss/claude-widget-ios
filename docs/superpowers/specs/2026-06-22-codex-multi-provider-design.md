# Design: Multi-provider widget (add Codex/ChatGPT alongside Claude)

Date: 2026-06-22
Project: claude-widget-ios
Status: approved, ready for implementation
**Distribution hold:** stays LOCAL (feature branch, local commits only) — no push,
no PR — until validated on the user's device.

## Context

v1.1 shows Claude 5H/7D usage in home + lock-screen widgets via an in-`WKWebView`
`fetch` of `claude.ai/api/organizations/{org}/usage`, cached to an App Group and
rendered by a WidgetKit extension. Core logic (models, parsing, classification,
store) lives in the Foundation-only `ClaudeUsageCore` package (34 tests).

Goal: add **Codex** (OpenAI/ChatGPT) usage as a second provider, and let the
user choose **per widget** whether each widget shows Claude, Codex, or both.

### Feasibility findings (researched, not assumed)

- **Codex usage IS reachable with the same cookie/webview pattern as Claude** — no
  OAuth/PKCE required. Endpoint: `GET https://chatgpt.com/backend-api/wham/usage`,
  returning `rate_limit.primary_window` (5h) + `secondary_window` (weekly), each
  with `used_percent` + `reset_at` (epoch), plus `plan_type`. Auth: a Bearer token
  minted from session cookies via `GET /api/auth/session`, plus a
  `ChatGPT-Account-Id` header (from the token's JWT claim
  `https://api.openai.com/auth.chatgpt_account_id`, or the page's `__NEXT_DATA__`).
  A shipping app (CodexBar) already reads this from a logged-in chatgpt.com session.
- **Residual unknown:** whether a *web-session* token returns `200` vs `403` on
  `/wham/usage`. Mitigation: a DOM-scrape of `chatgpt.com/codex/settings/usage`
  (CodexBar's proven path) as a fallback; an on-device check is Phase 2's first task.
- **Consumer ChatGPT message caps are NOT reachable** (only surface as 429s). Out
  of scope — "Codex usage" is the ChatGPT-plan coding allowance, which is what
  `/wham/usage` reports.

## Build in two phases

To never break the working Claude path, build in two shippable phases:

- **Phase 1 — provider refactor, no behavior change.** Generalize storage,
  service, auth-state, and accent to be **provider-keyed**, with Claude as the
  only provider. Verify Claude still works identically.
- **Phase 2 — add Codex.** Add the Codex provider config + parser, per-widget
  configuration, "both" layouts, and Codex background refresh.

## Core model (Foundation-only)

- New `enum Provider: String, CaseIterable, Codable, Sendable { case claude, codex }`.
- `UsageSnapshot`/`UsageWindow` are unchanged and serve both providers
  (`primary_window`→`fiveHour`, `secondary_window`→`sevenDay`,
  `used_percent`→`utilization`, `reset_at`→`resetsAt`).
- `SharedStore` becomes **provider-keyed**: `snapshot(for:)`/`saveSnapshot(_:for:)`,
  `authState(for:)`, `accentColorHex(for:)` using keys
  `usage.snapshot.<provider>`, `usage.authState.<provider>`,
  `usage.accentColorHex.<provider>`. `orgId` stays Claude-specific; add
  `accountId` (Codex). One-time migration: copy the legacy global
  `usage.snapshot` / `usage.authState` / `usage.accentColorHex` into the
  `.claude` keys if the new keys are empty.
- New `CodexUsageParser.parse(_ data: Data, now: Date) throws -> UsageSnapshot`
  for the `/wham/usage` shape (epoch `reset_at` → `Date(timeIntervalSince1970:)`).
  Reuses the existing `UsageWindow`/`UsageSnapshot` types. Unit-tested (success,
  missing-window, malformed).
- New `CodexUsageRequest.build(accountId:token:) -> URLRequest` for the background
  `URLSession` path (`/wham/usage` + `Authorization` + `ChatGPT-Account-Id`).
  Unit-tested for URL + headers.

## App: provider services

- A `ProviderConfig` describing each provider: `provider`, `displayName`,
  `loginURL`, the in-webview fetch routine producing a `UsageSnapshot`, and the
  default accent hex.
- `UsageService` is generalized to take a `ProviderConfig` (own `WKWebView` and
  own website data store per provider — claude.ai and chatgpt.com sessions are
  separate). `AppModel` holds one service per provider and per-provider
  `@Published` state (snapshot, needsLogin, accent).
- **Claude config:** existing logic (resolve org → `/api/.../usage` →
  `UsageParser`).
- **Codex config:** in-page JS — `fetch('/api/auth/session')` → `accessToken`;
  derive `ChatGPT-Account-Id` from the JWT claim (fallback: `__NEXT_DATA__`); then
  `fetch('/backend-api/wham/usage', { Authorization, 'ChatGPT-Account-Id' })` →
  `CodexUsageParser`. **Fallback** on non-200: load
  `https://chatgpt.com/codex/settings/usage` and scrape the rendered rate-limit
  numbers into a `UsageSnapshot`.

## Per-widget configuration

- Migrate the widget from `StaticConfiguration` to **`AppIntentConfiguration`**
  (iOS 17+). One parameter via a `WidgetConfigurationIntent`:
  `ProviderChoice: AppEnum { claude, codex, both }`.
- The provider becomes an **`AppIntentTimelineProvider`**; `getTimeline` reads the
  selected provider(s)' snapshot(s) from the App Group.
- **Deployment target bumps to iOS 17** for app + widget (`project.yml`). Accepted.

## Widget rendering

- **Per-provider header + accent.** Claude keeps `✳ CLAUDE` (orange default);
  Codex shows a `CODEX` header with its own mark and a teal/green default accent,
  so the two are visually distinct when shown together. The red ≥90% override
  applies to both.
- **Single provider:** today's richer bar layouts, unchanged.
- **"Both" layouts:**
  - `systemMedium`: two labeled blocks (provider per block), each with its 5H +
    weekly bars.
  - `systemSmall`: condensed — one line per provider:
    `<mark> 5H 17% · WK 8%` in the provider's accent.
  - `accessoryRectangular` "both": a compact two-provider line
    (`C 17/8 · O 12/30`); `accessoryCircular` can't show two meaningfully, so for
    "both" it shows Claude's 5H (documented limitation).

## Background refresh

Generalize the harvest + `URLSession` background path to loop over providers with
stored credentials:

- **Harvest** (per provider, on a successful foreground fetch): cookies + UA → the
  Keychain, keyed by provider (service `com.<id>.claudeusage.creds.<provider>`).
  For Codex also store the resolved `accountId`.
- **Background fetch:** Claude = existing cookie replay. Codex = `URLSession` with
  chatgpt.com cookies → `GET /api/auth/session` → token → `CodexUsageRequest`
  (`/wham/usage`) → `CodexUsageParser`. Transient/403/Cloudflare keeps the last
  snapshot and leaves auth untouched (same rule as Claude).

## Testing

- `CodexUsageParser` — success, missing window, malformed, epoch reset conversion.
- `CodexUsageRequest.build` — URL + `Authorization` + `ChatGPT-Account-Id` headers.
- `SharedStore` provider-keyed round-trips + legacy→`.claude` migration.
- Existing 34 tests stay green. Same TDD flow as v1.1. WebKit/AppIntent/Keychain
  glue stays thin in the app layer.

## Risks & open items

- **`/wham/usage` token acceptance (200 vs 403)** — settled by an on-device check
  early in Phase 2; the DOM-scrape fallback covers the negative case.
- **Undocumented endpoints** (`/wham/usage`, `/api/auth/session`) can change —
  acknowledged; this is a personal sideloaded tool.
- **`AppIntentConfiguration` migration** — placed widgets may need re-adding once
  the configuration type changes; acceptable for a personal install.

## Implementation note (2026-06-22) — Codex auth pivot

The webview/cookie approach for Codex (above) proved unworkable on real, current
ChatGPT and was replaced:

- `/backend-api/wham/usage` is **sentinel/proof-of-work gated** for web sessions:
  cookie-only returns `401`, `/api/auth/session` no longer exposes an access
  token, and no token is recoverable from the page. The web Codex usage pages
  also redirect to home for accounts without web Codex Cloud.
- Confirmed against **CodexBar** (the reference app): its API path reuses the
  **Codex CLI token from `~/.codex/auth.json`**; its web path only DOM-scrapes.
- **Shipped approach:** the user pastes their `~/.codex/auth.json` once
  (`Set Codex token`); the app stores the OAuth token in the Keychain
  (`CodexTokenStore`), calls `/wham/usage` with `Authorization: Bearer` +
  `ChatGPT-Account-Id`, and refreshes on `401` via `auth.openai.com/oauth/token`
  (`CodexAuth`, `CodexUsageClient`). No ChatGPT webview login for Codex; Codex
  background refresh works (plain `URLSession`). `ProviderConfig.usesWebView`
  distinguishes web-login (Claude) from token-paste (Codex) providers.

## Out of scope

- Consumer ChatGPT message caps (no data source).
- OAuth/PKCE (not needed — cookie/webview path works).
- Publishing anywhere (App Store already ruled out; GitHub push deferred until
  on-device validation).
