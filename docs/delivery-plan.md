# AI Cataloguer — Delivery plan

Each stage is independently testable and shippable.

## Stage 0 — Design (done)

`docs/decisions.md`, `architecture.md`, `database.md`, `api.md`, this file.

## Stage 1 — Scaffold + persistence (done)

- Main plugin class + metadata (namespace `aicataloguer`).
- `Install.pm`: DDL for the five tables, AV seeding (`AICat-itemtypes` from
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

## Stage 5 — Vue GUI

- Vue 3 + Vite SPA: capture (camera/file), CRUD, batch/job view, config.
- `static_routes` serving + thin `tool`/`configure` mounts.

## Stage 6 — Hardening + release

- Error handling, docs, `build.sh`, kpz. (REST permission enforcement is now in
  place via `x-koha-authorization`.)
