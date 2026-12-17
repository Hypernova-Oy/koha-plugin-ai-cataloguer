h1. Koha::Plugin::Fi::Hypernova::AICataloguer

A Koha plugin for taking pictures of a piece of work and using an online AI model
to create a MARC record out of it.

h3. Koha's source code

Koha's source code is available at ../Koha

h3. Design documents

The detailed design lives in the docs/ directory:

* docs/user-guide.md — new-user guide, quick start, CLI and troubleshooting
* docs/decisions.md — the locked decisions (D1..D16) and their rationale
* docs/architecture.md — layers, use cases, background-job flow, GUI serving
* docs/database.md — table DDL and authorised-value/permission seeding
* docs/api.md — REST endpoints, batch response protocol, CLI contract
* docs/delivery-plan.md — Stage 0..6 with acceptance criteria

h1. Functional requirements

h2. The PromptPackage

A PromptPackage is the unit of work sent to the AI agent. It contains:

* images, each with a part/category for context
* an optional itemtype (from the authorised value list 'AICat-itemtypes')
* an optional freeform description
* an optional MARC format/flavour (default = Koha's marcflavour, freeform)
* an optional MARC serialization/encoding (default = 'MARCXML', freeform)
* a prompt template (from the plugin table aicat_prompts) with placeholders
* the AI response (MARCXML + AI notes)

h2. Image capture

* Use the browser camera (selectable if multiple cameras are present) with a preview.
* Buttons categorise each image into a part of the piece-of-work (Cover, Index page, Back cover, ...), edited via the authorised value list 'AICat-PoW-parts'.
* Alternatively images can be uploaded from the local hard drive, with the same categorisation.
* Previously taken images remain visible in the set.
* Images are downscaled (GD) to fit within the configured maximum dimensions (default 640x480). Only JPEG/PNG/GIF are accepted and only the downscaled image is stored.

h2. Prompts and placeholder substitution

* Prompt templates live in the plugin table aicat_prompts (single source of truth) and are managed from the GUI Prompts view / REST prompt endpoints. The 'AICat-Prompts' authorised value is intentionally not used (the AV 'lib' column is varchar(200), too short for a full prompt).
* Placeholders use <<PLACEHOLDER>> syntax: <<AICat-itemtype>>, <<MARC-format>>, <<MARC-encoding>>, <<description>>, <<image-parts>>.
* The resolved prompt text is stored on the PromptPackage for reproducibility.

h2. AI cataloguing (batching)

* The plugin calls an OpenAI-compatible chat/completions endpoint with multimodal image_url parts.
* base URL, API key and model are configurable (e.g. Mistral pixtral-12b-2409, DeepSeek deepseek-v4-flash).
* Multiple PromptPackages are sent in a single request (AI batching) to reduce token consumption; the batch size is configurable ('AI cataloguing batch size', default 10).

h2. Batch response protocol

* The AI returns one section per PromptPackage.
* A line of exactly five equals signs (=====) separates PromptPackages.
* A line of exactly five hyphens (-----) separates a package's AI notes from its MARC record.
* Parsing prefers extracting <record>...</record> / <collection>...</collection>; the delimiters are the fallback.

h2. The Report

The AI response becomes a Report, attached to the PromptPackage. A Report contains:

* the MARC record (MARCXML, also kept in the plugin)
* the AI notes
* a reference to Koha's reservoir (import_batch_id / import_record_id)
* a biblionumber after import

AI usage analytics:

* Each AI HTTP call records tokens, provider cost (when exposed) or computed token pricing, currency and per-package allocation.
* Batches view shows complete batch cost, per-AI-call usage breakdown and tokens; Packages list/detail show allocated package cost and complete batch total.

Report actions:

* View the MARC card (reuse catalogue/showmarc.pl?importid=...&viewas=card).
* Retry (re-run the AI on the PromptPackage).
* Import the record into the Koha catalogue (C4::ImportBatch::BatchCommitRecords).

There is deliberately no MARC-editor round-trip: the plugin does not track editor
saves back into the report.

h2. PromptPackage CRUD and GUI

* There must be a GUI for the CRUD operations of PromptPackages.
* The GUI is a Vue 3 + Vite SPA (source in src/, built bundle in the plugin root) served as plugin static assets and talking to the plugin REST API. tool.tt/configure.tt are thin Template::Toolkit shells that load the SPA.
* Views: New batch (add one or more works, each with its own camera/file images, parts, itemtype, description, MARC format/encoding, prompt; submitted as one PromptBatch of PromptPackages), Packages (filters by batch/job/status, edit/retry/delete), Batches (View packages applies a one-shot batch filter), Prompts (prompt templates), Configure AI (config + itemtype resync).
* Help: help.tt is a local Koha staff page with a new-user guide, reachable via `view=help` on tool/configure. The Koha top-right Help button is redirected on plugin pages to this local help, and the SPA navigation also has a Help link.

h2. Use cases

h3. GUI — single PromptPackage

# Capture images, assign parts, set itemtype/description/MARC/prompt.
# Create the PromptPackage (images downscaled and stored).
# A PromptBatch of one package is created and its background job enqueued.
# The worker catalogues it and stores a Report.
# The GUI shows the MARC card/notes and offers Import/Retry/Delete.

h3. CLI — bulk PromptPackages

# Create a PromptBatch (status open).
# Add packages (chunked) via the CLI or REST API.
# Commit the batch: one Koha::BackgroundJob is enqueued.
# The worker processes packages in AI batches of ai_batch_size, checkpointing progress.

h1. Architecture

Three layers (MVC):

* Model — Store.pm (raw-DBI data access for the plugin tables).
* Service — ImageResizer (GD), AIClient (OpenAI-compatible HTTP), Cataloguer (prompt build + response parse + reservoir stage/commit).
* Transport — REST controller (thin) and scripts/aicataloguer CLI (thin), both calling the same service/model layer.

The background job (Task.pm) subclasses Koha::BackgroundJob (type plugin_aicataloguer_ai_catalogue).

The Vue SPA (src/) is built with Vite (`npm run build`) into the plugin bundle root (index.html, manifest.json, assets/) and served via static_routes under `/api/v1/contrib/aicataloguer/static/...`. Controller::tool/configure render thin TT shells that read manifest.json and load the bundle; tool.tt/configure.tt no longer contain application logic. Controller also renders help.tt when `view=help` is passed.

h1. Data model

Seven plugin tables (prefix koha_plugin_fi_hypernova_aicataloguer_):

* aicat_prompts — prompt templates
* aicat_prompt_batches — 1:1 with a Koha::BackgroundJob
* aicat_prompt_packages — the PromptPackage
* aicat_images — downscaled images (LONGBLOB)
* aicat_reports — AI result + reservoir references
* aicat_ai_usages — AI call tokens/cost/currency/raw usage
* aicat_ai_usage_packages — per-package allocation of AI usage

See docs/database.md for full DDL.

h1. Permissions

Granular sub-permissions under the editcatalogue flag:

* aicat_read — read PromptPackages and reports
* aicat_create — create local data objects (not sent to the AI)
* aicat_useai — send PromptPackages to the AI agent
* aicat_delete — delete PromptPackages

h1. Configuration

Stored in plugin_data. Configurable via the CLI (see below) or via the Vue
Configuration page / REST config endpoint.

* ai_base_url
* ai_api_key
* ai_model
* ai_batch_size (default 10)
* ai_image_max_width (default 640)
* ai_image_max_height (default 480)
* ai_cost_currency (optional; defaults to API currency / Koha base currency)
* ai_price_cache_hit / ai_price_cache_miss / ai_price_output (optional per-1M-token overrides; built-in DeepSeek pricing otherwise)

h2. CLI configuration

* `aicataloguer config get` — print all configuration values.
* `aicataloguer config set [--ai-base-url X] [--ai-api-key K] [--ai-model M] [--ai-batch-size N] [--ai-image-max-width W] [--ai-image-max-height H] [--ai-cost-currency CUR] [--ai-price-cache-hit P] [--ai-price-cache-miss P] [--ai-price-output P]` — set the given values and print the result.
* `aicataloguer --help` and `aicataloguer <command> --help` show usage and examples.

h1. Delivery plan

* Stage 0 — design documents (done)
* Stage 1 — scaffold, schema, authorised values, permissions, install/uninstall
* Stage 2 — model + service + REST CRUD + image downscaling
* Stage 3 — AI client + cataloguer (single package) + reservoir stage/commit
* Stage 4 — background jobs + AI batching + CLI
* Stage 5 — Vue GUI (done): capture (camera/file), CRUD, batch/job view, config, prompt management
* Stage 6 — permissions enforcement, hardening, packaging (in progress)
