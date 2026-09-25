h1. Koha::Plugin::Fi::Hypernova::AICataloguer

A Koha plugin for taking pictures of a piece of work, and using a online AI model to create a MARC record out of it.

h3. Koha's source code

Koha's source code is available at directory ../Koha

h1. Functional requirements

h2. Building a Prompt package for the AI agent.

The Prompt package is a set of:
* images and their context
* a optional itemtype
* a optional freeform description
* a prompt for the AI agent (from authorised_values AICat-Prompts)
* a AI Response from the AI agent (MARCXML + AI notes)
to turn the contents into a RDA MARCXML Record + a description of issues or uncertainties.
The Prompt package is stored in Koha's DB.

* Needs to use the user's browser's (Browser) camera (selectable if multiple cameras present) to take pictures.
** The user sees the preview of the picture on the Browser and is presented with multiple buttons to press, each taking a picture of a specific category.
*** Buttons categorize the image to different parts of a book/piece-of-work, such as [Cover, Index page, Back cover, ...]. These categories are a quick way of defining which part of a piece-of-work the image is from, providing context for the AI agent to excell.
*** These buttons are edited using the authorised_values -list named 'AICat-PoW-parts'
* Alternatively images can be sent from the local hard drive, with the same categorization options.
* The item type of the piece-of-work can be defined as extra context. This comes from a authorised_values -list in Koha, named 'AICat-itemtypes'
* As new images are taken, the previously taken images are visible in this set regarding the piece-of-work.
* Once a batch of images is taken, the set is sent to an AI model for processing with the proper AI prompt.
** The prompt by default could be something like "You are a MARC cataloguing agent. Attached you find aptly named images from a piece-of-work. The item type of the piece-of-work is <<AICat-itemtype>>. Please create a RDA MARC21 XML record out of it. Return only a description of any uncertainties or issues regarding the cataloguing work, and the MARCXML Record. Separate the description and the MARCXML Record with the string '\n-----\n'"

h2. Prompt package is catalogued with the AI Agent and a response is returned.

AI agent returns a response, which becomes the Report.
The Report is a part of the Prompt package.
The Report is a set of:
* the MARC Record
* the AI notes
* a reference to the reservoir, where the MARCXML is actually stored in the Koha DB.

The Report has actions, such as:
* Editing the MARC using Koha's editor.
* Editing the Prompt package and retrying.
* Accepting the MARCXML Record (and the Prompt package and Report) into the Koha catalogue.

* The response is parsed and the MARC Record is placed in Koha's reservoir.
* The MARC Record together with the AI description is shown to the user. Look for any Koha code which could be reused to show the MARCXML in human-readable form. For example the Z39.50 search interface has a view for showing the MARC cataloguing card.
** There is a link to open the Record in Koha's MARC editor. This opens a new Browser tab where the editor is loaded.
** When the editor saves changes, they need to be updated in the AI cataloguing report.
** There is a button to import this specific Record to Koha's catalog. Make sure to include the changes from the MARC editor.

h2. Prompt package CRUD

There must be a GUI for the CRUD-operations of Prompt packages.
This is best achieved using Koha's DataTables, following the standard Koha GUI practices.
