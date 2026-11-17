# AI Cataloguer — Architecture

## Layers (MVC)

- **Model** — `Store.pm`, raw-DBI data access for the five plugin tables
  (`aicat_prompts`, `aicat_prompt_batches`, `aicat_prompt_packages`,
  `aicat_images`, `aicat_reports`). No `Koha::Object` subclasses are used.
- **Service** — business logic shared by REST and CLI:
  `ImageResizer` (GD downscale), `AIClient` (OpenAI-compatible HTTP),
  `Cataloguer` (prompt build + response parse + reservoir stage/commit).
  Batch create/commit orchestration is in the REST controller and CLI
  (`_commit_batch`); there is no separate `BatchService` class.
- **Transport** — thin REST controllers (`x-mojo-to` targets) and the CLI script.
  No business logic here.

## Components

- `AICataloguer.pm` — main plugin class; metadata (namespace `aicataloguer`),
  `install`/`uninstall`/`upgrade`, `api_routes`, `static_routes`,
  `background_tasks`, `tool`/`configure` (interim Template::Toolkit pages).
- `Install.pm` — DDL, authorised-value seeding, permission seeding, method
  registration, uninstall cleanup.
- `AIClient.pm` — `chat/completions` POST; configurable base URL/model/key;
  sends text + `image_url` (base64 data URI) parts.
- `Cataloguer.pm` — resolves prompt placeholders, calls `AIClient`, splits the
  batch response, stages MARCXML into the reservoir, stores reports.
- `Task.pm` — `Koha::BackgroundJob` subclass (`plugin_aicataloguer_ai_catalogue`).
- `ImageResizer.pm` — GD-based downscale to the configured max dimensions.
- `scripts/aicataloguer` — CLI (`Koha::Script`).
- `src/` — (Stage 5, not yet implemented) Vue 3 + Vite SPA, to be built to a
  `static` bundle inside the plugin.

## Use cases

### GUI — single PromptPackage

1. Vue SPA captures images (camera or file), assigns parts, sets itemtype,
   description, MARC format/encoding, prompt.
2. POST creates a `PromptPackage` (images downscaled and stored).
3. The service creates a `PromptBatch` of one package and enqueues its job.
4. The worker catalogues it (one AI batch) and stores a `Report` (reservoir refs).
5. The SPA shows the MARC card / notes and offers Import/Retry/Delete.

### CLI — bulk PromptPackages

1. `batch-create` -> new `PromptBatch` (status `open`).
2. `batch-add` (repeated, chunked by the caller) -> append packages + images.
3. `batch-commit` -> create/enqueue one `Koha::BackgroundJob` (size = package
   count), batch becomes `queued`.
4. Worker processes packages in AI batches of `ai_batch_size`, checkpointing
   progress per batch. Results appear in the PromptPackage CRUD view, filterable
   by batch/job.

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


## GUI serving

- Currently `tool`/`configure` render interim Template::Toolkit pages
  (`tool.tt`, `configure.tt`).
- (Stage 5, planned) Built SPA files will be served via `static_routes` ->
  `Static#get` under `/api/v1/contrib/aicataloguer/static/...`; `tool`/
  `configure` will then return a tiny HTML shell that loads the SPA bundle.
