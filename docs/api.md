# AI Cataloguer — API & CLI

REST namespace: `aicataloguer` (mounted under `/api/v1/contrib/aicataloguer`).
Static assets: `/api/v1/contrib/aicataloguer/static/...`.

## REST endpoints

### Prompt batches

- `POST   /prompt-batches` — create open batch (body: optional defaults).
- `GET    /prompt-batches` — list.
- `GET    /prompt-batches/{id}` — get (with counts).
- `POST   /prompt-batches/{id}/packages` — bulk append packages + images.
- `POST   /prompt-batches/{id}/commit` — create/enqueue the background job.

### Prompt packages

- `POST   /prompt-packages` — create a single package + images; auto-creates a
  one-package batch and enqueues its job (GUI path).
- `GET    /prompt-packages` — list (filters: batch id, job id, status).
- `GET    /prompt-packages/{id}` — get (with images + latest report).
- `POST   /prompt-packages/{id}/retry` — re-run AI for this package.
- `DELETE /prompt-packages/{id}` — delete.

### Reports

- `GET    /reports/{id}` — get (ai_notes, marcxml, status, reservoir refs).
- `POST   /reports/{id}/import` — import the staged record into the catalogue
  (`BatchCommitRecords`); stores `biblionumber`.

### Images

- `GET    /prompt-packages/{id}/images/{image_id}` — binary of the downscaled image.

## Permission mapping (`x-koha-authorization`)

| operation            | permission           |
|----------------------|----------------------|
| read                 | editcatalogue.aicat_read   |
| create (local)       | editcatalogue.aicat_create |
| send to AI / commit  | editcatalogue.aicat_useai  |
| delete               | editcatalogue.aicat_delete |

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
