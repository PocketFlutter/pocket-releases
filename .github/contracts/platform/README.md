# Pocket Open Platform Shared JSON Schemas (Central CI Baseline)

This directory mirrors the 6 public Draft 2020-12 JSON Schemas from `PocketFlutter/Pocket` (`sdk/contracts/platform/*.schema.json`) so [`platform-source-ci.yml`](../../workflows/platform-source-ci.yml) can verify `PocketFlutter/pocket-platform` schema compatibility using only the platform-scoped read credential (`POCKET_PLATFORM_SOURCE_SSH_KEY`).

## Schema Inventory

| Schema File | Schema `$id` | Purpose |
| --- | --- | --- |
| [`signed-envelope.schema.json`](signed-envelope.schema.json) | `https://pocketjs.dev/schema/platform/signed-envelope-1.json` | `{ keyId, payload, signature }` Ed25519 signature envelope over exact UTF-8 payload bytes. |
| [`catalog-entry.schema.json`](catalog-entry.schema.json) | `https://pocketjs.dev/schema/platform/catalog-entry-1.json` | Admitted third-party mini-app (`3p.*`) descriptor inside a signed platform catalog. |
| [`platform-catalog.schema.json`](platform-catalog.schema.json) | `https://pocketjs.dev/schema/platform/platform-catalog-1.json` | Versioned (`schemaVersion: 1`), monotonic `epoch` dynamic catalog snapshot. |
| [`launch-permit.schema.json`](launch-permit.schema.json) | `https://pocketjs.dev/schema/platform/launch-permit-1.json` | Short-lived signed online launch permit binding `appId`, `releaseId`, `packageDigest`, `env`, `channel`, `sessionNonce`, `notBefore`, `notAfter`, and `policyEpoch`. |
| [`release-manifest.schema.json`](release-manifest.schema.json) | `https://pocketjs.dev/schema/platform/release-manifest-1.json` | Frozen submission snapshot produced for review before signing. |
| [`platform-error.schema.json`](platform-error.schema.json) | `https://pocketjs.dev/schema/platform/platform-error-1.json` | Normalized `{ code, message, retryable }` error envelope with 35 canonical error codes. |

See [`docs/PLATFORM_SOURCE_CI.md`](../../../docs/PLATFORM_SOURCE_CI.md) for how central CI validates `pocket-platform` against these contracts.
