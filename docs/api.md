# AI Cataloguer — API & CLI

REST namespace: `aicataloguer` (mounted under `/api/v1/contrib/aicataloguer`).
Static assets: `/api/v1/contrib/aicataloguer/static/...`.

## REST endpoints

### Prompt batches

- `POST   /prompt-batches` — create open batch (body: optional defaults).
- `GET    /prompt-batches` — list.
- `GET    /prompt-batches/{id}` — get.
- `POST   /prompt-batches/{id}/packages` — bulk append packages + images.
- `POST   /prompt-batches/{id}/commit` — create/enqueue the background job.

### Prompt packages

- `POST   /prompt-packages` — create a single package + images; auto-creates a
  one-package batch and enqueues its job (GUI path).
- `GET    /prompt-packages` — list (filters: `aicat_prompt_batch_id`, `job_id`,
  `status`).
- `GET    /prompt-packages/{id}` — get (with images + latest report).
- `PUT    /prompt-packages/{id}` — update package metadata (`description`,
  `itemtype`, `marc_format`, `marc_encoding`, `prompt_code`, `prompt`).
- `POST   /prompt-packages/{id}/retry` — re-run AI for this package.
- `DELETE /prompt-packages/{id}` — delete.

### Reports

- `GET    /reports/{id}` — get (ai_notes, warnings, marcxml, status, reservoir refs).
- `POST   /reports/{id}/import` — import the staged record into the catalogue
  (`BatchCommitRecords`); stores `biblionumber`.

### Images

- `GET    /prompt-packages/{id}/images/{image_id}` — binary of the downscaled image.

### Configuration, metadata and prompts

- `GET    /config` — get AI configuration (defaults applied).
- `PUT    /config` — update one or more of `ai_base_url`, `ai_api_key`,
  `ai_model`, `ai_batch_size`, `ai_image_max_width`, `ai_image_max_height`;
  numeric limits must be positive integers.
- `GET    /meta` — itemtypes and parts authorised values, prompts, default MARC
  flavour/serialization, default prompt code.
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

Thin `Koha::Script` calling the service layer.

- `aicataloguer batch-create [--ai-batch-size N] [--marc-format X] [--marc-encoding X] [--prompt-code P]`
- `aicataloguer batch-add --batch-id N --manifest FILE.json`
- `aicataloguer batch-commit --batch-id N`
- `aicataloguer status [--batch-id N]`
- `aicataloguer config get`
- `aicataloguer config set [--ai-base-url X] [--ai-api-key K] [--ai-model M] [--ai-batch-size N] [--ai-image-max-width W] [--ai-image-max-height H]`

A manifest is a JSON array of package objects:

```json
[
  {
    "description": "...",
    "itemtype": "BOOK",
    "images": [ { "part": "Cover", "file": "/path/img.jpg" } ]
  }
]
```
