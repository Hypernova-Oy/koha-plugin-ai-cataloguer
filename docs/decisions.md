# AI Cataloguer — Decisions

Plugin: `Koha::Plugin::Fi::Hypernova::AICataloguer` (lowercase `Fi`).

This document records the architectural decisions for the AI Cataloguer plugin.
It is the single source of truth for the design. When a decision changes, update
this file.

## D1. Scope

Full replacement of the old `Koha::Plugin::Fi::KohaSuomi::SelfService` plugin.
All Self-Service code, tables (`borrower_ss_blocks`), REST API and tests are
removed.

## D2. AI backend

OpenAI-compatible `chat/completions` endpoint with multimodal `image_url`
content parts. The client is configurable via three freeform values stored in
`plugin_data`:

- `ai_base_url` (e.g. `https://api.mistral.ai/v1`, `https://api.deepseek.com`)
- `ai_api_key`
- `ai_model` (e.g. `pixtral-12b-2409`, `deepseek-v4-flash`)

Both Mistral (pixtral) and DeepSeek are OpenAI-compatible for this purpose. The
message shape is isolated in `AIClient` so provider quirks can be adjusted in one
place.

## D3. AI batch size

`ai_batch_size`, default 10: number of PromptPackages sent to the AI in a single
HTTP request. This amortises prompt/token overhead across cataloguing tasks.

## D4. Images

- Accepted types: JPEG, PNG, GIF (the formats Koha's `GD` tooling can decode).
- Downscaled to fit within `ai_image_max_width` x `ai_image_max_height`
  (default 640x480), preserving aspect ratio.
- Only the downscaled image is stored (DB LONGBLOB). Originals are discarded.

## D5. MARC

- "MARC format / flavour": freeform text, default = Koha `marcflavour`.
- "MARC serialization": freeform text, default = `MARCXML`.
- Both are context passed to the AI. Only MARCXML can be staged into Koha's
  reservoir in the first release; other serializations require conversion (future).

## D6. Prompts

Single source of truth is the plugin table `aicat_prompts`
(`prompt_code`, `title`, `prompt` MEDIUMTEXT). The `AICat-Prompts` authorised
value category is intentionally dropped (the AV `lib` column is `varchar(200)`,
too short for a full prompt). Prompts are managed in the plugin's config screen.

Placeholder substitution uses `<<PLACEHOLDER>>`:
`<<AICat-itemtype>>`, `<<MARC-format>>`, `<<MARC-encoding>>`, `<<description>>`,
`<<image-parts>>`. Unknown placeholders are left verbatim. The resolved prompt
text is stored on the PromptPackage for reproducibility.
`<<image-parts>>` lists the image parts comma-separated. In addition to
`DEFAULT`, the plugin seeds a `4-SEGMENT-CARD` prompt (title `4-segment card`)
for legacy four-segment MARC cataloguing cards (MARCXML without leader/control
fields, 084 local shelf/location parsing, typewriter I/1 normalisation). Prompt
templates are editable in the GUI; seeding/upgrade only reverts an uncustomised
QA-variant built-in DEFAULT prompt and never overwrites custom prompts.

## D7. Authorised values

- `AICat-itemtypes`: seeded from Koha's `itemtypes` (`itemtype` ->
  `authorised_value`, `description` -> `lib` truncated to 200). A re-sync action
  is exposed in the config screen (`POST /itemtypes/resync`).
- `AICat-PoW-parts`: defaults `COVER` (Cover), `BACKCOVER` (Back cover),
  `TITLEPAGE` (Title page), `INDEXPAGE` (Index page), `CONTENTSPAGE`
  (Contents page).

## D8. Permissions

Four granular sub-permissions under the `editcatalogue` flag:
`aicat_read`, `aicat_delete`, `aicat_useai`, `aicat_create`.

## D9. No MARC editor round-trip

The plugin does not track editor saves back into the report. Report actions:

- View MARC card (`catalogue/showmarc.pl?importid=...&viewas=card`)
- Retry (re-run AI on the package)
- Import to catalogue (`C4::ImportBatch::BatchCommitRecords`)

A report tracks `status` (staged -> imported) and `biblionumber` after import.

## D10. Background jobs

A `PromptBatch` maps 1:1 to a `Koha::BackgroundJob` (`job_id`).

- GUI: one PromptPackage = one batch/job.
- CLI: create batch -> add packages (chunked) -> commit batch -> job runs.

The job processes packages in AI batches of `ai_batch_size` and checkpoints
progress per batch so it is resumable and the UI shows granular progress without
thousands of jobs.

## D11. Batch response protocol

- A line of exactly five equals signs (`=====`) delimits PromptPackages in the AI response.
- A line of exactly five hyphens (`-----`) delimits a package's attributes (AI notes then MARCXML).
- Primary parse is robust `<record>...</record>` (or `<collection>...</collection>`)
  extraction; the delimiters are the fallback.

## D12. CLI

`Koha/Plugin/Fi/Hypernova/AICataloguer/scripts/aicataloguer`, a thin
`Koha::Script`. It calls the same service layer as the REST controllers
(MVC: Model / Service / Transport).

## D13. GUI

Vue 3 + Vite SPA. Source lives in `src/`; `npm run build` emits
`index.html`, `manifest.json` and `assets/` into the plugin bundle root (the
directory `Koha::REST::V1::Static#get` serves). Assets are served via
`static_routes` -> `Static#get` under
`/api/v1/contrib/aicataloguer/static/...`, talking to REST under
`/api/v1/contrib/aicataloguer/...`. `tool.tt`/`configure.tt` are thin shells
that load the bundle; views cover capture (camera/file), package CRUD,
batch/job view, prompts, and AI configuration.

## D14. Tables

`aicat_prompts`, `aicat_prompt_batches`, `aicat_prompt_packages`,
`aicat_images`, `aicat_reports`, `aicat_ai_usages`, `aicat_ai_usage_packages`.

## D15. Reservoir integration

- Stage: `C4::ImportBatch::AddImportBatch` + `AddBiblioToBatch`.
- Import: `C4::ImportBatch::BatchCommitRecords`.
- Card view: `catalogue/showmarc.pl?importid=...&viewas=card`.

## D16. AI usage and cost analytics

- Every successful AI HTTP call records token usage (prompt, completion, total,
  cache-hit/miss, reasoning) and any provider-exposed cost/currency in
  `aicat_ai_usages`; per-package allocations are stored in
  `aicat_ai_usage_packages`.
- Cost source: provider-reported cost when present (`usage.cost`,
  `meta.usage.usd_spent`, etc.); otherwise computed from token counts using
  built-in published DeepSeek pricing (peak/off-peak) or configured per-token
  price overrides.
- Currency: use the currency exposed by the API calls (provider response or
  `/user/balance`); if multiple currencies are exposed choose Koha's base
  currency; explicit `ai_cost_currency` overrides; fallback is Koha's base
  currency (`SELECT currency FROM currency WHERE rate = 1`). Convert between
  pricing and target currency with Koha's currency rates when available.
- A single AI call is the worker's AI batch (up to `ai_batch_size` packages) and
  shows its own cost; a complete PromptBatch total is the sum of its calls. For
  bundled calls, cost/tokens are split evenly across the packages in that call
  (exact when one package per call).

## D17. Koha local cover images

- On import a plugin Cover-part image (matching `AICat-PoW-parts` Cover value or
  label) is attached to the new biblionumber as a biblio-level Koha local cover
  image via `Koha::CoverImage`. Optional config
  `ai_cover_image_fallback_first` uses the first uploaded image if no Cover
  image exists.
- Existing covers policy config `ai_cover_image_policy`: `ignore` (default),
  `replace` (delete existing biblio-level cover images then attach), or `add`
  (attach a parallel cover image).
- Cover attachment requires Koha permission `tools › upload_local_cover_images`;
  failures/skips are reported but never fail the MARC import. A manual
  `POST /reports/{id}/cover-image` endpoint/action is available for imported
  reports.
- Configuration shows warnings when `LocalCoverImages`, `OPACLocalCoverImages`
  (or `AllowMultipleCovers` with policy `add`) are disabled; it does not change
  system preferences automatically.

## Risks

- LLM output parsing (D11) is experimental; covered by fixture-based unit tests
  and one real response sample is desirable to lock the parser.
- Provider prices and currencies change; cost analytics records raw usage and
  supports per-token price/currency overrides so rates can be corrected without
  code changes.
