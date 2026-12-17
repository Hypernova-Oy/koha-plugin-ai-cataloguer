# AI Cataloguer — Database

All tables use the plugin-qualified prefix
`koha_plugin_fi_hypernova_aicataloguer_` (via `get_qualified_table_name`).

## aicat_prompts

| column       | type         | notes                          |
|--------------|--------------|--------------------------------|
| prompt_code  | varchar(80)  | PK                             |
| title        | varchar(200) | human name                     |
| prompt       | mediumtext   | template (with <<...>> placeholders) |

Seeded templates: `DEFAULT` (Default RDA MARC cataloguing prompt) and
`4-SEGMENT-CARD` (4-segment card).

## aicat_prompt_batches

| column              | type      | notes                                     |
|---------------------|-----------|-------------------------------------------|
| aicat_prompt_batch_id | int(11) | PK AUTO_INCREMENT                         |
| job_id              | int(11)   | FK background_jobs.job_id (nullable)      |
| status              | varchar(32) | open/queued/running/finished/failed     |
| ai_batch_size       | int(11)   | snapshot of config at commit              |
| marc_format         | varchar(80) | default MARC flavour                     |
| marc_encoding       | varchar(80) | default MARC serialization               |
| prompt_code         | varchar(80) | default prompt                           |
| prompt              | mediumtext | resolved default template                 |
| created_by          | int(11)   | borrowernumber                            |
| created_on          | datetime  |                                           |
| committed_on        | datetime  |                                           |

## aicat_prompt_packages

| column                 | type      | notes                               |
|------------------------|-----------|-------------------------------------|
| aicat_prompt_package_id | int(11)  | PK AUTO_INCREMENT                   |
| aicat_prompt_batch_id  | int(11)   | FK batch (nullable; GUI single)     |
| description            | text      | freeform                            |
| itemtype               | varchar(80) | AICat-itemtypes value              |
| marc_format            | varchar(80) | override                          |
| marc_encoding          | varchar(80) | override                          |
| prompt_code            | varchar(80) | override                          |
| prompt                 | mediumtext | resolved prompt                    |
| status                 | varchar(32) | new/processing/done/failed/imported |
| error                  | text      | failure reason                      |
| created_by             | int(11)   |                                     |
| created_on             | datetime  |                                     |

## aicat_images

| column                 | type       | notes                    |
|------------------------|------------|--------------------------|
| aicat_image_id         | int(11)    | PK AUTO_INCREMENT        |
| aicat_prompt_package_id | int(11)   | FK package               |
| part                   | varchar(80)| AICat-PoW-parts value    |
| mime_type              | varchar(100)| image/jpeg|png|gif     |
| filename               | varchar(255)|                         |
| data                   | longblob   | downscaled binary        |
| sort_order             | int(11)    |                         |
| created_on             | datetime   |                         |

## aicat_reports

| column                 | type       | notes                    |
|------------------------|------------|--------------------------|
| aicat_report_id        | int(11)    | PK AUTO_INCREMENT        |
| aicat_prompt_package_id | int(11)   | FK package               |
| ai_notes               | text       | AI uncertainties/issues  |
| warnings               | text       | XML fragments (prolog, <collection>, stray elements) kept for prompt tuning |
| marcxml                | longtext   | plugin's copy of MARCXML |
| import_batch_id        | int(11)    | reservoir batch          |
| import_record_id       | int(11)    | reservoir record         |
| biblionumber           | int(11)    | after import             |
| status                 | varchar(32)| draft/imported           |
| created_on             | datetime   |                          |

## aicat_ai_usages

One row per AI HTTP `chat/completions` call (per worker AI batch).

| column                | type         | notes                                         |
|-----------------------|--------------|-----------------------------------------------|
| aicat_ai_usage_id     | int(11)      | PK AUTO_INCREMENT                             |
| aicat_prompt_batch_id | int(11)      | FK batch (nullable)                           |
| job_id                | int(11)      | background job id                             |
| model                 | varchar(120) | model reported by API / configured            |
| response_id           | varchar(200) | provider response id                          |
| package_count         | int(11)      | packages included in the call                 |
| prompt_tokens         | int(11)      |                                               |
| completion_tokens     | int(11)      |                                               |
| total_tokens          | int(11)      |                                               |
| cached_tokens         | int(11)      | cache-hit input tokens                        |
| cache_miss_tokens     | int(11)      | cache-miss input tokens                       |
| reasoning_tokens      | int(11)      | reasoning output tokens                       |
| cost                  | decimal(20,10) | nullable if unknown                         |
| currency              | varchar(10)  | ISO code resolved for this call               |
| cost_source           | varchar(32)  | `api` (response), `pricing` (computed), `unknown` |
| raw_usage             | longtext     | raw usage/meta JSON for audit                 |
| created_on            | datetime     |                                               |

## aicat_ai_usage_packages

Allocation of each AI call's cost/tokens to the PromptPackages in that call
(equal split; single-package calls are exact).

| column                       | type         | notes                              |
|------------------------------|--------------|------------------------------------|
| aicat_ai_usage_package_id    | int(11)      | PK AUTO_INCREMENT                  |
| aicat_ai_usage_id            | int(11)      | FK usage (cascade)                 |
| aicat_prompt_package_id      | int(11)      | FK package (cascade)               |
| allocated_cost               | decimal(20,10) | nullable                         |
| allocated_prompt_tokens      | int(11)      |                                    |
| allocated_completion_tokens  | int(11)      |                                    |
| allocated_total_tokens       | int(11)      |                                    |
| created_on                   | datetime     |                                    |

Indexes include `aicat_prompt_packages(batch_id, status)` to keep worker
chunk selection fast with large batches. Images are stored as downscaled
`LONGBLOB`s; list endpoints never select image data.

## Authorised values (seeded on install)

- `AICat-itemtypes` — from `itemtypes` (itemtype -> authorised_value,
  description -> lib truncated to 200).
- `AICat-PoW-parts` — `COVER` (Cover), `BACKCOVER` (Back cover), `TITLEPAGE`
  (Title page), `INDEXPAGE` (Index page), `CONTENTSPAGE` (Contents page).

## Permissions (flag `editcatalogue`)

`aicat_read`, `aicat_delete`, `aicat_useai`, `aicat_create`.
