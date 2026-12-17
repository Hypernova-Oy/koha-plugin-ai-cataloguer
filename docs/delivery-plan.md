# AI Cataloguer — Delivery plan

Each stage is independently testable and shippable.

## Stage 0 — Design (done)

`docs/decisions.md`, `architecture.md`, `database.md`, `api.md`, this file.

## Stage 1 — Scaffold + persistence (done)

- Main plugin class + metadata (namespace `aicataloguer`).
- `Install.pm`: DDL for the plugin tables, AV seeding (`AICat-itemtypes` from
  `itemtypes`, `AICat-PoW-parts` defaults), permission seeding, method
  registration, uninstall cleanup.
- Lifecycle tests (`install`/`upgrade`/`uninstall`).

## Stage 2 — Model + service + REST CRUD (done)

- `Store.pm` raw-DBI data access (prompts/batches/packages/images/reports).
- `ImageResizer` (GD downscale) + tests.
- REST CRUD (create/add/commit) + tests.

## Stage 3 — AI cataloguing (single package) (pipeline done; live AI pending)

- `AIClient` (OpenAI-compatible) + `Cataloguer` (prompt build, response parse,
  reservoir stage/commit).
- Synchronous single-package path + fixture-based parser tests.

## Stage 4 — Background jobs + CLI (done)

- `Task` background job; AI batching (`ai_batch_size`), chunked progress/resume.
- CLI script + tests.

## Stage 5 — Vue GUI (done)

- Vue 3 + Vite SPA in `src/`: multi-work batch builder (each work has its own
  camera/file images and metadata, saved as PromptPackages in one PromptBatch),
  package create/edit/list/detail (images, report, MARC card,
  import/retry/delete), batch list with one-shot package filter, readable
  status badges, prompt management, AI configuration and itemtype resync, plus
  AI usage cost analytics (per-call breakdown, batch total, allocated package
  cost) with provider currency/pricing handling.
- `npm run build` emits the bundle into the plugin root; `static_routes` serves
  it via `Koha::REST::V1::Static#get`; `tool`/`configure` are thin shells that
  read the manifest and load the bundle.
- REST endpoints for config, meta, prompts, itemtype resync and package updates.

## Stage 6 — Hardening + release (in progress)

- Error handling, docs, `build.sh`, kpz. REST permission enforcement is in
  place via `x-koha-authorization`, with a permission-matrix test.
- Done: live dev-instance setup in `pluginsdir`, full test suite including
  Stage 5 REST/static tests and hardening tests; browser end-to-end verification
  (login, config, camera + upload, background job with mock AI, MARC
  staging/import, retry, delete) with screenshots.
- Hardening: invalid image/package payloads rejected atomically (`400`), commit
  races/empty batches return `409` (`claim_batch` now returns a real boolean),
  image access is package-scoped, double-import is guarded, CLI bootstrap loads
  `C4::Context` correctly and is covered by `t/cli.t`, `build.sh` validates the
  built frontend manifest/assets before packaging.
- Release: package build verified (`.kpz` includes built SPA bundle and
  executable CLI script); tagged `v1.0.0`.
- QA pass: added MIME magic validation, memory-bounded per-image ingestion and
  rollback, chunked worker pending-package selection + `(batch_id, status)`
  index, batched/chunked usage summaries, package-list pagination (API + UI),
  and a guard preventing the destructive install/uninstall test from wiping
  populated plugin tables. Default prompt reverted to the original; new
  `4-SEGMENT-CARD` prompt seeded for legacy four-segment MARC cards.
- User onboarding QA: added the local Koha help page (`help.tt`, reachable from
  the top-right Help button on plugin pages and the SPA Help button), a new
  `docs/user-guide.md`, README quick start/help links, richer CLI `--help` with
  per-command help/examples, and reconciled docs (table counts, authorised-value
  codes, prompt placeholder behaviour, CLI options and manifest fields).
- Remaining: real-provider AI sample verification (requires API credentials).
