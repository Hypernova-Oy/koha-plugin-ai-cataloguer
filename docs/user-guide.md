# AI Cataloguer — User guide

AI Cataloguer turns photographs or scans of a piece of work into an RDA MARC21
bibliographic record using an AI model. You capture one or more images, give the
work a little context, and the plugin sends the image set to an
OpenAI-compatible AI endpoint. The result is staged in Koha's reservoir so you
can review the MARC card and notes before importing the record into the
catalogue.

The same guide is available inside Koha from the **Help** button in the top
right corner of the plugin pages (or the **Help** button in the plugin header).

## Before you start

### Permissions

AI Cataloguer uses Koha's `editcatalogue` permission with granular
sub-permissions:

- `aicat_read` — view packages, images, reports and cost information
- `aicat_create` — create/edit packages and prompts, resync item types
- `aicat_useai` — send packages to the AI, import reports, change AI config
- `aicat_delete` — delete packages and prompts

To open the plugin pages, a staff user also needs Koha's plugin permissions
(`plugins`: `tool` for cataloguing, `configure` for the configuration page).

### AI configuration

1. In the staff client open **Tools › Tool plugins** (or **Tools › Plugins**)
   and choose **AI Cataloguer**.
2. Open the **Configure AI** tab.
3. Enter:
   - **AI base URL** — an OpenAI-compatible endpoint, e.g.
     `https://api.mistral.ai/v1` or `https://api.deepseek.com`
   - **AI API key** — the key for that endpoint
   - **AI model** — e.g. `pixtral-12b-2409` or `deepseek-v4-flash`
   - **AI cataloguing batch size** — packages sent per AI request (default 10)
   - **Max image width/height** — stored image size (default 640×480)
   - Optional cost currency and per-1M-token price overrides (used when the
     provider does not report a cost and no built-in price matches)
4. Click **Save configuration**.
5. If you added or renamed Koha item types, click **Resync item types** so the
   item type drop-down in the catalogue form includes them.

A Koha background jobs worker must be running for submitted packages to be
processed. Without it, packages stay in status `new` and their batches stay
queued.

### Images and camera

- Accepted formats are JPEG, PNG and GIF. Images are downscaled to the
  configured maximum dimensions before storage; originals are not kept.
- Camera capture in the browser requires a secure context: HTTPS, or
  `http://localhost` / `http://127.0.0.1`.
- Upload from disk works without a camera and accepts multiple files at once.
- Each image has a **part** label (Cover, Back cover, Title page, Index page,
  Contents page by default) that is passed to the AI. Parts come from Koha's
  `AICat-PoW-parts` authorised value; edit them under **Administration ›
  Authorised values** if your workflows need different labels.

## Quick start in Koha

1. Open **AI Cataloguer** and stay on the **New batch** tab.
2. For each work:
   - add images by upload or camera and set each image's part;
   - optionally choose an **Item type** (seeded from Koha item types into
     `AICat-itemtypes`);
   - optionally add a **Description** (for example a shelfmark or a note about
     what the work is);
   - leave **MARC format / flavour** and **MARC serialization** at their
     defaults unless you need something else (MARCXML is required for staging
     into Koha);
   - choose a **Prompt template** (`DEFAULT` for normal cataloguing,
     `4-SEGMENT-CARD` for legacy four-segment cataloguing cards).
3. Click **Create & catalogue** (or **Create & catalogue batch** when there is
   more than one work). The plugin creates the packages, saves the images, and
   queues a background job.
4. Open **Packages**. The list refreshes automatically; use the status filter or
   **View** to inspect a package. Wait until the status is `done`.
5. On the package page use **Previous package** / **Next package** or the
   **←** / **→** arrow keys to move through packages in the same batch.
   Review **AI notes**, **Warnings**, and the side-by-side MARCXML /
   MARC card comparison. Click **Import into catalogue** to commit the staged record;
   the resulting biblionumber is linked on the page.
6. If the result is wrong, edit the package details and click **Retry** to send
   it to the AI again (a batch that is currently queued/running cannot be
   retried until it finishes). **Delete** removes the package and its data.
7. Use **Batches** to see progress, job ids, AI batch size, token totals, cost,
   and **Usage details** per AI call.

## Prompts and placeholders

Prompt templates are stored in the plugin's `aicat_prompts` table and managed on
the **Prompts** tab. Two templates are seeded:

- `DEFAULT` — general RDA/MARC cataloguing prompt
- `4-SEGMENT-CARD` — for old four-segment MARC cataloguing cards (084 shelf
  parsing, typewriter I/1 normalisation)

Templates can use these placeholders (resolved when a package is sent to the
AI):

- `<<AICat-itemtype>>` — the package item type (or `(none)`)
- `<<description>>` — the package description (or `(none)`)
- `<<MARC-format>>` — the MARC format/flavour
- `<<MARC-encoding>>` — the MARC serialization (default `MARCXML`)
- `<<image-parts>>` — comma-separated list of image parts

Unknown placeholders are left in the prompt text unchanged. `DEFAULT` cannot be
deleted; other prompt codes can be created and deleted. The resolved prompt is
stored on the package for reproducibility.

## CLI for bulk cataloguing

Run the CLI as the Koha instance user (for example with `sudo koha-shell
koha-dev-1`). The script is
`Koha/Plugin/Fi/Hypernova/AICataloguer/scripts/aicataloguer` inside the plugin.

    aicataloguer --help
    aicataloguer batch-add --help

Typical workflow:

1. Create a batch:

       aicataloguer batch-create --marc-format MARC21 --marc-encoding MARCXML --prompt-code DEFAULT

   The command prints the new batch id.
2. Write a manifest JSON file. All fields except `images` are optional; each
   image needs a `part` and an existing local `file` path:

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

3. Add packages (can be repeated with chunks of the manifest):

       aicataloguer batch-add --batch-id N --manifest FILE.json

   If any package or image is invalid or a file is missing, the whole manifest
   is rolled back and no partial packages remain.
4. Commit the batch to queue one background job:

       aicataloguer batch-commit --batch-id N

5. Check progress:

       aicataloguer status --batch-id N

6. Results appear in the GUI **Packages** view, where you can review and
   import them as usual.

Configuration can also be managed from the CLI:

    aicataloguer config get
    aicataloguer config set --ai-base-url https://api.deepseek.com \
      --ai-model deepseek-v4-flash --ai-api-key YOUR_KEY

## AI usage and cost

Every successful AI call records token usage (prompt, completion, total,
cache-hit/miss, reasoning) and a cost when the provider reports one or when the
model has built-in published pricing / configured per-1M-token overrides. Costs
for a multi-package AI call are split evenly across the packages in that call.
The **Batches** view shows the complete batch total and per-call details;
package pages show the allocated package share and the complete batch total.

## Troubleshooting

- **Package stays `new`, batch stays `queued`** — check that the Koha background
  jobs worker is running and inspect the job in **Administration › Background
  jobs**. For CLI-created batches, also check `aicataloguer status --batch-id N`.
- **AI error on a package** — open the package; the failure reason is shown in
  the error banner. Check the base URL, API key, model and that the model
  accepts images, then **Retry**.
- **Camera button reports camera unavailable** — use HTTPS or localhost, allow
  camera permission in the browser, and make sure a camera is connected.
- **Image rejected** — only JPEG, PNG and GIF are accepted, and the file must be
  a decodable image. For CLI manifests, check that the path exists and is
  readable by the Koha instance user.
- **Item type missing from the form** — open **Configure AI** and click
  **Resync item types**.
- **Import fails** — check the AI notes and warnings first; the MARCXML must be
  MARCXML and valid for the configured MARC flavour. Use **Retry** if the AI
  produced an unusable record.
- **Missing menu or permission errors** — confirm the user has `editcatalogue`
  with the required `aicat_*` sub-permissions and the plugin `tool`/`configure`
  permissions.
