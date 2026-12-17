# koha-plugin-ai-cataloguer

A Koha plugin that takes pictures of a piece of work and uses an AI model to
create an RDA MARC21 record.

New users: read **[docs/user-guide.md](docs/user-guide.md)** or open the
in-staff **AI Cataloguer help** page (the staff-client Help button in the top
right corner of the plugin pages, or the **Help** button in the plugin header).

See `docs/` for the architecture, database schema, API contract and delivery
plan.

## Quick start

1. **Configure the AI.** In the staff client open **Tools › Tool plugins** (or
   **Tools › Plugins**) and choose AI Cataloguer. On the **Configure AI** tab
   enter the AI base URL, API key and model, then save. A typical DeepSeek
   setup is `https://api.deepseek.com`, model `deepseek-v4-flash`; a vision
   model such as `pixtral-12b-2409` works with `https://api.mistral.ai/v1`.
2. **Catalogue a work.** On the **New batch** tab add at least one image (upload
   a JPEG/PNG/GIF or use the browser camera), choose its part (Cover, Title
   page, ...), optionally set item type, description, MARC format/serialization
   and prompt template, then click **Create & catalogue**. Add several works to
   submit them in one batch.
3. **Review the result.** Open **Packages**, wait for the background worker to
   finish (status `done`), then open the package. Review AI notes, warnings and
   the MARC card; click **Import into catalogue** to create the bibliographic
   record, or **Retry** to run the AI again.
4. **Track cost and progress.** **Batches** shows batches, jobs, token totals and
   per-AI-call cost details; **Prompts** manages prompt templates.

Permissions: users need the `editcatalogue` permission plus the `aicat_read`,
`aicat_create`, `aicat_useai` and/or `aicat_delete` sub-permissions for the
actions they perform. To open the plugin tool they also need Koha's plugin tool
permission (`plugins` › `tool`, and `plugins` › `configure` for the
configuration page). A Koha background jobs worker must be running for queued
packages to be processed.

## Features

- Vue 3 + Vite GUI served as plugin static assets: batch builder for one or
  more works, each with its own metadata and images (camera capture with camera
  selection and preview, or upload from disk), categorised by part
  (`AICat-PoW-parts` authorised value). Works are saved as PromptPackages in
  one PromptBatch and processed in configured AI batches.
- Build a PromptPackage (images + itemtype + description + MARC format/encoding +
  prompt) and send it to an OpenAI-compatible AI endpoint.
- Parse the AI response (AI notes + MARCXML), stage the record into Koha's
  reservoir, view the MARC card, import it into the catalogue, or retry.
- Prompt template management in the GUI (`aicat_prompts`), including the seeded
  `4-segment card` prompt for legacy four-segment MARC cataloguing cards.
- AI configuration and itemtype resync in the GUI.
- AI usage cost analytics: per-AI-call (batch) cost/token breakdown and totals
  per complete batch and per package (allocated share), with provider-reported
  cost or computed pricing in the API/Koha currency.
- Koha local cover image integration: a package's Cover image can be attached
  to the imported biblio as a Koha local cover (automatic on import and via a
  package action). Requires Koha permission `tools › upload_local_cover_images`.
- Bulk feeding via a background job and a CLI script.

## Configuration

Open the plugin's **Configure AI** page (or use the CLI) to set:

- AI base URL (e.g. `https://api.mistral.ai/v1`, `https://api.deepseek.com`)
- AI API key
- AI model (e.g. `pixtral-12b-2409`, `deepseek-v4-flash`)
- AI cataloguing batch size (default 10): PromptPackages sent in one AI request
- Max image width/height (default 640x480)
- Optional AI cost currency (3-letter code) and per-1M-token price overrides
  (cache hit, cache miss, output); built-in published DeepSeek pricing is used
  when prices are not overridden.
- Existing Koha cover image policy: `ignore` (default), `replace` or `add`
  (parallel cover). Optional fallback to the first uploaded image when no
  image has part Cover. Configuration warns when `LocalCoverImages`,
  `OPACLocalCoverImages` (or `AllowMultipleCovers` when policy is `add`) are
  disabled.

The **Resync item types** button on the same page refreshes the
`AICat-itemtypes` authorised value from Koha's item types. Image parts come from
the `AICat-PoW-parts` authorised value (seeded as `COVER`, `BACKCOVER`,
`TITLEPAGE`, `INDEXPAGE`, `CONTENTSPAGE`); edit them under **Administration ›
Authorised values**.

## CLI

Run the CLI as the Koha instance user. Show all commands or command-specific
help with `--help`:

    CLI=/var/lib/koha/koha-dev-1/plugins/Koha/Plugin/Fi/Hypernova/AICataloguer/scripts/aicataloguer
    sudo koha-shell koha-dev-1 -c "perl $CLI --help"
    sudo koha-shell koha-dev-1 -c "perl $CLI batch-add --help"

Typical bulk workflow:

    ... aicataloguer batch-create --marc-format MARC21 --marc-encoding MARCXML --prompt-code DEFAULT
    ... aicataloguer batch-add --batch-id N --manifest FILE.json
    ... aicataloguer batch-commit --batch-id N
    ... aicataloguer status [--batch-id N]
    ... aicataloguer config get
    ... aicataloguer config set --ai-base-url URL --ai-model MODEL --ai-cost-currency USD ...

A manifest is a JSON array of package objects (all fields except `images` are
optional; every image file must exist and be readable by the Koha user,
otherwise the whole manifest is rejected):

    [
      {
        "description": "Old Finnish novel",
        "itemtype": "BOOK",
        "marc_format": "MARC21",
        "marc_encoding": "MARCXML",
        "prompt_code": "DEFAULT",
        "images": [
          { "part": "COVER", "file": "/srv/images/book-001/cover.jpg" },
          { "part": "TITLEPAGE", "file": "/srv/images/book-001/title.jpg" }
        ]
      }
    ]

See `docs/api.md` for the full CLI option reference, REST API and manifest
details.

## Help and documentation

- **In Koha (new users):** the staff-client **Help** button in the top right
  corner of the plugin pages opens the local **AI Cataloguer help** page. The
  same page is linked from the **Help** button in the plugin navigation and is
  available directly at
  `/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Fi::Hypernova::AICataloguer&method=tool&view=help`.
- **User guide:** [docs/user-guide.md](docs/user-guide.md)
- **Design and reference:** [docs/architecture.md](docs/architecture.md),
  [docs/database.md](docs/database.md), [docs/api.md](docs/api.md),
  [docs/decisions.md](docs/decisions.md),
  [docs/delivery-plan.md](docs/delivery-plan.md)

## Installing

Build the frontend first if you changed anything under `src/`:

    npm install
    npm run build

The built bundle (`index.html`, `manifest.json`, `assets/`) is committed under
`Koha/Plugin/Fi/Hypernova/AICataloguer/` so a plain checkout is deployable.

Package the plugin with `./build.sh` and install/upgrade using Koha's plugin
management page or the `koha-plugins` CLI helper:

    sudo koha-shell koha-dev-1 -c "perl /var/lib/koha/git/bin/devel/koha-plugins -l -f json"
    sudo koha-shell koha-dev-1 -c "perl /var/lib/koha/git/bin/devel/koha-plugins -U /path/to/koha-plugin-ai-cataloguer-1.2.0.kpz"

## Development environment

The development checkout is installed as the plugin bundle itself, directly
under Koha's `pluginsdir`:

    /var/lib/koha/koha-dev-1/plugins

Ensure `<enable_plugins>1</enable_plugins>` is set in
`/etc/koha/sites/koha-dev-1/koha-conf.xml`. The Koha instance user
(`koha-dev-1-koha`) must be able to read the checkout. Restart services after
backend changes:

    sudo koha-plack --restart koha-dev-1
    sudo koha-worker --restart koha-dev-1

The frontend source lives in `src/` and builds into the plugin root (the core
`Koha::REST::V1::Static#get` handler serves plugin-bundle files under
`/api/v1/contrib/aicataloguer/static/...`).

### Running the tests

Run the test suite as the Koha user (needed for `KOHA_CONF` and database
access; the repo path is also on `PERL5LIB` via `.`):

    sudo koha-shell koha-dev-1 -c 'cd /var/lib/koha/koha-dev-1/plugins && \
      PERL5LIB="/usr/share/koha/lib:." prove t/00-load.t t/help.t t/image-resizer.t t/parse.t t/cli.t t/db_dependent/'

The REST tests use Koha's test helpers (`t/lib/TestBuilder.pm`, `t/lib/Mocks.pm`
and `t/lib/Mocks/`) which are ignored in git; copy them from the Koha source
tree's `t/lib/` if they are missing. The dependent tests create and roll back
their own database fixtures, but `t/db_dependent/01-install.t` exercises
install/uninstall and therefore drops/recreates the plugin tables. It refuses
to run while plugin tables contain data unless
`KOHA_PLUGIN_ALLOW_DESTRUCTIVE_TESTS=1` is set — do not set that on a populated
instance.

### Scale notes

- Images are downscaled (default 640x480 / configured max) and stored as
  `LONGBLOB` rows (typically tens of KB each). Thousands of images fit in
  MariaDB, but plan database backup/disk capacity and consider external image
  storage if volume grows into many GB.
- For thousands of server-side image files, prefer the CLI manifest path
  (`batch-add --manifest`) in chunks over browser JSON uploads. Images are
  resized and stored one at a time, so worker memory stays bounded per image.
- Packages are sent to the AI in chunks of `ai_batch_size`; keep the number of
  images per work within model token/context limits and use multiple works
  (PromptPackages) for large collections.

### Live browser check

Log in to the staff interface, then open **Tools › Tool plugins › AI Cataloguer**
or the plugin tool page
(`/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Fi::Hypernova::AICataloguer&method=tool`),
the configuration page (`...&method=configure`) and the local help page
(`...&method=tool&view=help`). Camera capture requires a secure context (HTTPS
or `localhost`/`127.0.0.1`).
