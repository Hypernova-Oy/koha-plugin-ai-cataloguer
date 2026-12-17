# AI Cataloguer — API & CLI

REST namespace: `aicataloguer` (mounted under `/api/v1/contrib/aicataloguer`).
Static assets: `/api/v1/contrib/aicataloguer/static/...`.

## REST endpoints

### Prompt batches

- `POST   /prompt-batches` — create open batch (body: optional defaults).
- `GET    /prompt-batches` — list; each batch includes `ai_usage` totals (cost,
  currency, calls, tokens).
- `GET    /prompt-batches/{id}` — get; includes `ai_usage` totals and
  `ai_usages` per-AI-call breakdown (tokens, cost, currency, cost_source,
  package_count).
- `POST   /prompt-batches/{id}/packages` — bulk append packages + images.
- `POST   /prompt-batches/{id}/commit` — create/enqueue the background job.

### Prompt packages

- `POST   /prompt-packages` — create a single package + images; auto-creates a
  one-package batch and enqueues its job (GUI path).
- `GET    /prompt-packages` — list (filters: `aicat_prompt_batch_id`, `job_id`,
  `status`; pagination: `limit`, `offset`); each package includes allocated
  `ai_usage` totals.
- `GET    /prompt-packages/{id}` — get (with images, latest report, allocated
  `ai_usage`, `ai_usages` breakdown and `batch_ai_usage` complete batch total).
- `PUT    /prompt-packages/{id}` — update package metadata (`description`,
  `itemtype`, `marc_format`, `marc_encoding`, `prompt_code`, `prompt`).
- `POST   /prompt-packages/{id}/retry` — re-run AI for this package.
- `DELETE /prompt-packages/{id}` — delete.

### Reports

- `GET    /reports/{id}` — get (ai_notes, warnings, marcxml, status, reservoir refs).
- `POST   /reports/{id}/import` — import the staged record into the catalogue
  (`BatchCommitRecords`); stores `biblionumber`. Also attempts to attach the
  package's Cover image as a Koha local cover image and returns `cover_image`
  status (`attached`, `skipped_existing`, `skipped_permission`, `no_image`,
  `error`).
- `POST   /reports/{id}/cover-image` — manually attach the Cover image (or
  first image when fallback is enabled) to the imported biblio. Optional body:
  `{ "image_id": N, "replace": true }`. Requires permission
  `tools.upload_local_cover_images` in addition to `editcatalogue.aicat_useai`.

### Images

- `GET    /prompt-packages/{id}/images/{image_id}` — binary of the downscaled image.

### Configuration, metadata and prompts

- `GET    /config` — get AI configuration (defaults applied).
- `PUT    /config` — update one or more of `ai_base_url`, `ai_api_key`,
  `ai_model`, `ai_batch_size`, `ai_image_max_width`, `ai_image_max_height`,
  `ai_cost_currency`, `ai_price_cache_hit`, `ai_price_cache_miss`,
  `ai_price_output`, `ai_cover_image_policy` (`ignore`/`replace`/`add`),
  `ai_cover_image_fallback_first` (`0`/`1`); numeric limits must be positive
  integers, prices are per 1M tokens, and currency is an optional 3-letter code.
- `GET    /meta` — itemtypes and parts authorised values, prompts, default MARC
  flavour/serialization, default prompt code, `cover_image_preferences`
  (`LocalCoverImages`, `OPACLocalCoverImages`, `AllowMultipleCovers`) and
  `cover_image_warnings` shown on the configuration page.
- `POST   /itemtypes/resync` — re-sync `AICat-itemtypes` from Koha's itemtypes.
- `GET    /prompts` — list prompt templates.
- `POST   /prompts` — create/update a prompt (`prompt_code`, `title`, `prompt`).
- `DELETE /prompts/{prompt_code}` — delete a non-DEFAULT prompt.

### Static assets

- `GET    /static/{filename}` — files at the plugin bundle root (e.g.
  `manifest.json`, `index.html`).
- `GET    /static/assets/{filename}` — built JS/CSS assets.

Served via `static_routes` using Koha's `Koha::REST::V1::Static#get`.

## Error handling

- Invalid package/image payloads (unsupported MIME type, undecodable image,
  malformed package objects) return `400` and do not leave partial packages or
  orphan batches behind.
- Committing an empty or already queued/running batch returns `409`.
- Deleting a missing package/report and requesting an image under the wrong
  package return `404`.
- Importing a report twice returns `409`; an import failure returns `400`.
- Image results are scoped to the `{package_id}` in the URL (an image id from a
  different package is treated as not found).

## AI usage & cost accounting

Each successful AI request is recorded in `aicat_ai_usages` with token counts
(prompt, completion, total, cache hit/miss, reasoning), provider-reported cost
when available, currency, and `cost_source`:

- `api` — provider response exposed a cost (supports `usage.cost`,
  `usage.total_cost`, `meta.usage.usd_spent`, etc.); its currency is used.
- `pricing` — cost computed from token counts using configured per-1M-token
  prices or built-in published pricing for known DeepSeek models (peak/off-peak
  rates included).
- `unknown` — tokens recorded, no cost available.

Currency resolution: explicit `ai_cost_currency` config; otherwise the provider
balance endpoint (`GET /user/balance`) currency/currencies, choosing Koha's base
currency when the API exposes multiple; otherwise Koha's base currency
(`SELECT currency FROM currency WHERE rate = 1`). If pricing currency differs
from the target currency, Koha's `currency` exchange rates are used when
available.

Costs and tokens of multi-package AI calls are split evenly across the packages
in that call (`aicat_ai_usage_packages`); a complete PromptBatch total is the
sum of its AI calls.

## Permission mapping (`x-koha-authorization`)

| operation            | permission           |
|----------------------|----------------------|
| read                 | editcatalogue.aicat_read   |
| create/update local  | editcatalogue.aicat_create |
| send to AI / commit  | editcatalogue.aicat_useai  |
| delete               | editcatalogue.aicat_delete |

Configuration writes require `editcatalogue.aicat_useai`; prompt writes require
`editcatalogue.aicat_create` and prompt deletion requires
`editcatalogue.aicat_delete`.

## Batch response protocol

Request: one instruction + N tasks. Each task carries itemtype, description,
MARC format, MARC serialization, and its images (labelled by part).

Response: N sections delimited by a line of exactly five equals signs (`=====`); within a section, AI notes then
MARCXML delimited by a line of exactly five hyphens (`-----`). Parsing prefers extracting
`<record>...</record>` / `<collection>...</collection>`; delimiters are fallback.

## CLI (`scripts/aicataloguer`)

Thin `Koha::Script` calling the service layer. Run it as the Koha instance
user. Help is available globally and per command:

- `aicataloguer --help` / `aicataloguer help [command]`
- `aicataloguer <command> --help` (e.g. `aicataloguer batch-add --help`)

Commands:

- `aicataloguer batch-create [--ai-batch-size N] [--marc-format X] [--marc-encoding X] [--prompt-code P]`
  — creates an open batch and prints its id.
- `aicataloguer batch-add --batch-id N --manifest FILE.json` — appends packages
  and images from a JSON manifest, prints one package id per line. Missing or
  unreadable image files, non-object packages and a non-array manifest are
  rejected and the whole add is rolled back.
- `aicataloguer batch-commit --batch-id N` — enqueues one background job for the
  batch's pending packages and prints the job id.
- `aicataloguer status [--batch-id N]` — without an id lists
  `batch_id<TAB>status<TAB>job_id`; with an id prints batch status and package
  counts by status.
- `aicataloguer config get` — print all configuration keys as `key=value`.
- `aicataloguer config set [--ai-base-url URL] [--ai-api-key KEY] [--ai-model MODEL] [--ai-batch-size N] [--ai-image-max-width W] [--ai-image-max-height H] [--ai-cost-currency CUR] [--ai-price-cache-hit P] [--ai-price-cache-miss P] [--ai-price-output P]`
  — update the supplied keys and print the resulting configuration.

A manifest is a JSON array of package objects; all fields except `images` are
optional (image `part` values are `AICat-PoW-parts` values such as `COVER`):

```json
[
  {
    "description": "...",
    "itemtype": "BOOK",
    "marc_format": "MARC21",
    "marc_encoding": "MARCXML",
    "prompt_code": "4-SEGMENT-CARD",
    "images": [ { "part": "COVER", "file": "/path/img.jpg" } ]
  }
]
```
