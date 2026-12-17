# AI Cataloguer — Architecture

## Layers (MVC)

- **Model** — `Store.pm`, raw-DBI data access for the plugin tables
  (`aicat_prompts`, `aicat_prompt_batches`, `aicat_prompt_packages`,
  `aicat_images`, `aicat_reports`, `aicat_ai_usages`,
  `aicat_ai_usage_packages`). No `Koha::Object` subclasses are used.
- **Service** — business logic shared by REST and CLI:
  `ImageResizer` (GD downscale), `AIClient` (OpenAI-compatible HTTP, usage
  and provider cost extraction, balance currency lookup), `Usage` (token
  normalisation, pricing/currency resolution, cost allocation), `Cataloguer`
  (prompt build + response parse + reservoir stage/commit).
  Batch create/commit orchestration is in the REST controller and CLI
  (`_commit_batch`); there is no separate `BatchService` class.
- **Transport** — thin REST controllers (`x-mojo-to` targets), the CLI script,
  and the Vue SPA in `src/` (built with Vite into the plugin bundle root). No
  business logic in transport beyond input validation and orchestration.

## Components

- `AICataloguer.pm` — main plugin class; metadata (namespace `aicataloguer`),
  `install`/`uninstall`/`upgrade`, `api_routes`, `static_routes`,
  `background_tasks`, `tool`/`configure` (thin SPA shells).
- `Controller.pm` — reads the Vite manifest and renders the thin TT shells
  (`tool.tt`, `configure.tt`) that load the Vue bundle, plus the local
  `help.tt` user guide when `view=help` is requested on either page.
- `Install.pm` — DDL, authorised-value seeding, permission seeding, method
  registration, uninstall cleanup.
- `AIClient.pm` — `chat/completions` POST; configurable base URL/model/key;
  sends text + `image_url` (base64 data URI) parts; returns content, token
  usage, provider cost/currency and metadata; can query `/user/balance` for the
  provider currency.
- `Usage.pm` — records each AI call's tokens/cost/currency, computes costs from
  built-in/configured token prices when the provider does not expose cost, and
  allocates call cost/tokens to the packages in the call.
- `CoverImage.pm` — selects a package Cover image (or first image fallback),
  checks `tools.upload_local_cover_images`, applies the existing-cover policy
  (`ignore`/`replace`/`add`) and stores a biblio-level `Koha::CoverImage`.
- `Cataloguer.pm` — resolves prompt placeholders, calls `AIClient`, records
  usage, splits the batch response, stages MARCXML into the reservoir, stores
  reports, and attaches covers on import.
- `Task.pm` — `Koha::BackgroundJob` subclass (`plugin_aicataloguer_ai_catalogue`).
- `ImageResizer.pm` — GD-based downscale to the configured max dimensions;
  validates declared MIME against image magic bytes.
- `scripts/aicataloguer` — CLI (`Koha::Script`).
- `src/` — Vue 3 + Vite SPA source (`App.vue`, views, API client, styles).
  `npm run build` emits `index.html`, `manifest.json` and `assets/` into the
  plugin bundle root so `static_routes` can serve them via
  `Koha::REST::V1::Static#get`.

## REST transport additions

Beyond the original package/batch/report endpoints, the SPA uses:

- `GET/PUT /config` — read/update AI configuration.
- `GET /meta` — authorised values (itemtypes, parts), prompts and defaults.
- `POST /itemtypes/resync` — refresh `AICat-itemtypes` from Koha itemtypes.
- `GET/POST /prompts`, `DELETE /prompts/{code}` — manage prompt templates.
- `PUT /prompt-packages/{id}` — edit package metadata.
- Usage/cost summaries and per-AI-call breakdowns are attached to batch and
  package responses (`ai_usage`, `ai_usages`, `batch_ai_usage`).

## Use cases

### GUI — one or more PromptPackages in a batch

1. Vue SPA batch builder adds one or more works; each work captures images
   (camera or file), assigns parts, and sets itemtype, description, MARC
   format/encoding and prompt.
2. For a single work, POST `/prompt-packages` creates the package, its
   one-package batch and enqueues the job. For multiple works, the SPA creates
   a `PromptBatch`, bulk-appends the packages (images downscaled and stored),
   and commits the batch.
3. The worker catalogues packages in AI batches of `ai_batch_size`, storing a
   `Report` (reservoir refs) per package.
4. The SPA shows packages (with a one-shot batch filter when coming from
   Batches -> View packages), package details, MARC card / notes and offers
   Import/Retry/Delete.

### CLI — bulk PromptPackages (large collections / server image files)

1. `batch-create` -> new `PromptBatch` (status `open`).
2. `batch-add` (repeated, chunked by the caller) -> append packages + images.
3. `batch-commit` -> create/enqueue one `Koha::BackgroundJob` (size = package
   count), batch becomes `queued`.
4. Worker processes packages in AI batches of `ai_batch_size`, checkpointing
   progress per batch. Results appear in the PromptPackage CRUD view, filterable
   by batch/job.

Packages added via REST or CLI are stored one image at a time after resizing,
so ingestion memory is bounded per image; failed package payloads are cleaned
up. Worker chunk selection queries pending package ids with LIMIT using the
`(batch_id, status)` index. The packages list endpoint/view is paginated
(limit/offset, 100 per page). For thousands of server-side files prefer the CLI
manifest route (file paths) and chunked `batch-add` calls.

## Background job flow

`Task::process`:

1. `start`; load batch + pending packages.
2. Loop while pending remain:
   a. take up to `ai_batch_size` packages;
   b. `Cataloguer->catalogue_packages(\@package_ids)`;
   c. store reports / mark packages done or failed;
   d. `step` per package; persist counts every batch (checkpoint/resume).
3. `finish` with a summary report.
## Running the background job worker

Koha processes background jobs via `background_jobs_worker.pl`
(on Debian: `/usr/share/koha/bin/workers/background_jobs_worker.pl`). This
instance uses the **polling** notification method (`JobsNotificationMethod`),
so no STOMP message broker is required; the worker polls the `background_jobs`
table for `new` jobs every 10s.

    /usr/share/koha/bin/workers/background_jobs_worker.pl --queue default

Or process a single job synchronously (useful for tests/debug):

    Koha::BackgroundJobs->find($job_id)->process($args);


## GUI serving and help

- `tool` and `configure` render thin Template::Toolkit shells (`tool.tt`,
  `configure.tt`) that load the SPA bundle. `Controller.pm` reads
  `manifest.json` from the plugin bundle root and passes the hashed JS/CSS URLs
  to the template.
- The Koha staff-client Help button (top right) is redirected on plugin pages
  to the local `help.tt` user guide at `method=tool&view=help` (or
  `method=configure&view=help` from the configuration page). The SPA header also
  links to the same page via a **Help** button.
- Built SPA files (`index.html`, `manifest.json`, `assets/`) live in the plugin
  bundle root and are served via `static_routes` -> `Koha::REST::V1::Static#get`
  under `/api/v1/contrib/aicataloguer/static/...`.
- `src/` is the source of truth; run `npm install && npm run build` after
  frontend changes.
