# AI Cataloguer — Database

All tables use the plugin-qualified prefix
`koha_plugin_fi_hypernova_aicataloguer_` (via `get_qualified_table_name`).

## aicat_prompts

| column       | type         | notes                          |
|--------------|--------------|--------------------------------|
| prompt_code  | varchar(80)  | PK                             |
| title        | varchar(200) | human name                     |
| prompt       | mediumtext   | template (with <<...>> places)|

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

## Authorised values (seeded on install)

- `AICat-itemtypes` — from `itemtypes` (itemtype -> authorised_value,
  description -> lib truncated to 200).
- `AICat-PoW-parts` — Cover, Back cover, Title page, Index page, Contents page.

## Permissions (flag `editcatalogue`)

`aicat_read`, `aicat_delete`, `aicat_useai`, `aicat_create`.
