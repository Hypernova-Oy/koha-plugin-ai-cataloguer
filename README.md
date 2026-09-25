# koha-plugin-ai-cataloguer

A Koha plugin that takes pictures of a piece of work and uses an AI model to
create an RDA MARC21 record.

See `docs/` for the architecture, database schema, API contract and delivery
plan.

## Features

- Capture images from the browser camera or from disk, categorised by part
  (`AICat-PoW-parts` authorised value).
- Build a PromptPackage (images + itemtype + description + MARC format/encoding +
  prompt) and send it to an OpenAI-compatible AI endpoint.
- Parse the AI response (AI notes + MARCXML) and stage the record into Koha's
  reservoir.
- Import staged records into the catalogue, view the MARC card, or retry.
- Bulk feeding via a background job and a CLI script.

## Configuration

Open the plugin's Configuration page to set:

- AI base URL (e.g. `https://api.mistral.ai/v1`, `https://api.deepseek.com`)
- AI API key
- AI model (e.g. `pixtral-12b-2409`, `deepseek-v4-flash`)
- AI cataloguing batch size (default 10)
- Max image width/height (default 640x480)

## CLI

    Koha/Plugin/Fi/Hypernova/AICataloguer/scripts/aicataloguer batch-create
    ... batch-add --batch-id N --manifest FILE.json
    ... batch-commit --batch-id N
    ... status [--batch-id N]

A manifest is a JSON array of package objects:

    [ { "description": "...", "itemtype": "BOOK",
        "images": [ { "part": "Cover", "file": "/path/img.jpg" } ] } ]

## Installing

Package the plugin with `./build.sh` and upload the resulting `.kpz` from
Koha's plugin management page.

## Testing

    KOHA_CONF=/etc/koha/sites/demo_1/koha-conf.xml \
      PERL5LIB="$PERL5LIB:/usr/share/koha/lib/:." \
      prove t/00-load.t t/db_dependent/01-install.t
