package Koha::Plugin::Fi::Hypernova::AICataloguer::Install;

# Copyright 2026 Hypernova Oy
#
# This file is part of Koha.
#
# Koha is free software; you can redistribute it and/or modify it under the
# terms of the GNU General Public License as published by the Free Software
# Foundation; either version 3 of the License, or (at your option) any later
# version.
#
# Koha is distributed in the hope that it will be useful, but WITHOUT ANY
# WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR
# A PARTICULAR PURPOSE.  See the GNU General Public License for more details.

use Modern::Perl;

use Class::Inspector;
use Data::Dumper;

use C4::Context;
use Koha::Logger;
use Koha::DateUtils;

use Koha::Plugins::Methods;
use Koha::Plugins::Method;

use Koha::Plugin::Fi::Hypernova::AICataloguer;

our $DEFAULT_PROMPT = <<'PROMPT';
You are a MARC cataloguing agent. Attached you find aptly named images from a piece-of-work.
Item type: <<AICat-itemtype>>
Description: <<description>>
MARC format: <<MARC-format>>
MARC serialization: <<MARC-encoding>>
Image parts: <<image-parts>>
Please create a MARC record out of it using the requested MARC format and serialization.
Return only a description of any uncertainties or issues regarding the cataloguing work, and the MARC record.
Separate the description and the MARC record with a line of exactly five hyphens (-----).
PROMPT

our $QA_TUNED_DEFAULT_PROMPT = <<'PROMPT';
You are an expert RDA/MARC cataloguing agent. You will receive a set of images from one piece-of-work and must create one bibliographic record from them.

Work context:
Item type: <<AICat-itemtype>>
Description: <<description>>
MARC format: <<MARC-format>>
MARC serialization: <<MARC-encoding>>
Images (order, part and filename): <<image-parts>>

Instructions:
1. Inspect and OCR all supplied images (cover, spine, title page, verso, contents, index, back cover, etc.). Combine information across all images for this one work.
2. Use only facts visible in the images or provided in the description. Never invent titles, names, ISBNs, dates, pagination, dimensions or subjects you cannot verify.
3. Create an RDA-compliant record in the requested MARC format and serialization. Supply appropriate leader/control fields and the key descriptive fields (e.g. 020/022, 041, 100/110/111, 245, 250, 264, 300, 336/337/338, 4xx/5xx, 6xx, 7xx, 856 when applicable). Use the item type context where appropriate.
4. Do not add holdings or item fields; catalog only the bibliographic work.
5. List any uncertainties, missing information or assumptions in your AI notes, then output a line of exactly five hyphens (-----), then only the MARC record.
6. For MARCXML return exactly one <record xmlns="http://www.loc.gov/MARC21/slim">...</record> element with no markdown fences, commentary or XML collection wrapper.
PROMPT

our $FOUR_SEGMENT_CARD_PROMPT = <<'PROMPT';
You are a MARC21 cataloguing assistant. This is an old MARC record cataloguing card.
Please turn this MARC card into a MARCXML record without a leader or control fields.
Do not infer any information; simply use the text that is available to you in the single card.
Return only the single MARCXML record without the <collection>-element, so I can easily parse the result.

The cataloguing card is split in 4 segments:
- the top left segment contains a running id number, then a /-separator, then the location code of a specific shelf. This should be in the 084 field, with subfield a containing the location code, and subfield b containing the item number.
- the top right segment contains the main heading, which is the surname of the author, or if there is no author, the main title of the work.
- the bottom left segment is typically empty. It is unknown what it is used for. Probably a general note. Sometimes it can be used to show the running id number and location code if there are multiple copies of the same work.
- the bottom right segment contains the main content of the MARC cataloguing card, following the MARC21 punctuation format.
In older cataloguing cards which were written using a manual typewriter, sometimes letter '1' can be written as letter 'I'. If you can reliably understand that it is a part of a number, such as I965 would actually mean the year 1965, transform I to 1.
Some cards do not have all four segments exactly as described; use the segment descriptions as guidance, rely on the visible labels and content, and catalog only the information that is actually present.
PROMPT

sub install {
    my ( $self, $args ) = @_;
    my $logger = Koha::Logger->get();

    eval {
        my $dbh = C4::Context->dbh;

        _create_tables($self);
        _seed_prompts($dbh);
        _seed_authorised_values($dbh);
        _seed_permissions($dbh);
        _register_methods($self);
    };
    if ($@) {
        $logger->error("Installing koha-plugin-ai-cataloguer failed: $@");
        die $@;
    }

    return 1;
}

sub upgrade {
    my ( $self, $args ) = @_;
    my $logger = Koha::Logger->get();

    eval {
        my $dbh = C4::Context->dbh;

        # Idempotent: ensure schema and seed data exist on upgrade too.
        _create_tables($self);
        _seed_prompts($dbh);
        _seed_authorised_values($dbh);
        _seed_permissions($dbh);
        _register_methods($self);

        my $dt = Koha::DateUtils::dt_from_string();
        $self->store_data( { last_upgraded => $dt->ymd('-') . ' ' . $dt->hms(':') } );
    };
    if ($@) {
        $logger->error("Upgrading koha-plugin-ai-cataloguer failed: $@");
        die $@;
    }

    return 1;
}

sub uninstall {
    my ( $self, $args ) = @_;
    my $logger = Koha::Logger->get();

    eval {
        my $dbh = C4::Context->dbh;

        for my $t (qw( aicat_ai_usage_packages aicat_ai_usages aicat_reports aicat_images aicat_prompt_packages aicat_prompt_batches aicat_prompts )) {
            my $table = $self->get_qualified_table_name($t);
            $dbh->do("DROP TABLE IF EXISTS $table");
        }

        $dbh->do("DELETE FROM authorised_values WHERE category IN ('AICat-itemtypes','AICat-PoW-parts')");
        $dbh->do("DELETE FROM authorised_value_categories WHERE category_name IN ('AICat-itemtypes','AICat-PoW-parts')");
        $dbh->do("DELETE FROM permissions WHERE code IN ('aicat_read','aicat_delete','aicat_useai','aicat_create')");

        $dbh->do( "DELETE FROM plugin_data WHERE plugin_class = ?", undef, ($self->{class}) );
        Koha::Plugins::Methods->search({ plugin_class => $self->{class} })->delete();
    };
    if ($@) {
        $logger->error("Uninstalling koha-plugin-ai-cataloguer failed: $@");
        die $@;
    }

    return 1;
}

sub _create_tables {
    my ($self) = @_;
    my $dbh = C4::Context->dbh;

    my $prompts  = $self->get_qualified_table_name('aicat_prompts');
    my $batches  = $self->get_qualified_table_name('aicat_prompt_batches');
    my $packages = $self->get_qualified_table_name('aicat_prompt_packages');
    my $images   = $self->get_qualified_table_name('aicat_images');
    my $reports  = $self->get_qualified_table_name('aicat_reports');
    my $usages   = $self->get_qualified_table_name('aicat_ai_usages');
    my $usage_packages = $self->get_qualified_table_name('aicat_ai_usage_packages');

    $dbh->do(qq{
CREATE TABLE IF NOT EXISTS `$prompts` (
  `prompt_code` varchar(80) NOT NULL,
  `title` varchar(200) DEFAULT NULL,
  `prompt` mediumtext NOT NULL,
  PRIMARY KEY (`prompt_code`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
    });

    $dbh->do(qq{
CREATE TABLE IF NOT EXISTS `$batches` (
  `aicat_prompt_batch_id` int(11) NOT NULL AUTO_INCREMENT,
  `job_id` int(11) DEFAULT NULL,
  `status` varchar(32) NOT NULL DEFAULT 'open',
  `ai_batch_size` int(11) NOT NULL DEFAULT 10,
  `marc_format` varchar(80) DEFAULT NULL,
  `marc_encoding` varchar(80) DEFAULT NULL,
  `prompt_code` varchar(80) DEFAULT NULL,
  `prompt` mediumtext,
  `created_by` int(11) NOT NULL,
  `created_on` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `committed_on` datetime DEFAULT NULL,
  PRIMARY KEY (`aicat_prompt_batch_id`),
  KEY `job_id` (`job_id`),
  KEY `status` (`status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
    });

    $dbh->do(qq{
CREATE TABLE IF NOT EXISTS `$packages` (
  `aicat_prompt_package_id` int(11) NOT NULL AUTO_INCREMENT,
  `aicat_prompt_batch_id` int(11) DEFAULT NULL,
  `description` text,
  `itemtype` varchar(80) DEFAULT NULL,
  `marc_format` varchar(80) DEFAULT NULL,
  `marc_encoding` varchar(80) DEFAULT NULL,
  `prompt_code` varchar(80) DEFAULT NULL,
  `prompt` mediumtext,
  `status` varchar(32) NOT NULL DEFAULT 'new',
  `error` text,
  `created_by` int(11) NOT NULL,
  `created_on` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`aicat_prompt_package_id`),
  KEY `aicat_prompt_batch_id` (`aicat_prompt_batch_id`),
  KEY `status` (`status`),
  KEY `batch_status` (`aicat_prompt_batch_id`, `status`),
  CONSTRAINT `fk_packages_batch` FOREIGN KEY (`aicat_prompt_batch_id`)
    REFERENCES `$batches` (`aicat_prompt_batch_id`) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
    });

    $dbh->do(qq{
CREATE TABLE IF NOT EXISTS `$images` (
  `aicat_image_id` int(11) NOT NULL AUTO_INCREMENT,
  `aicat_prompt_package_id` int(11) NOT NULL,
  `part` varchar(80) DEFAULT NULL,
  `mime_type` varchar(100) NOT NULL,
  `filename` varchar(255) DEFAULT NULL,
  `data` longblob NOT NULL,
  `sort_order` int(11) NOT NULL DEFAULT 0,
  `created_on` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`aicat_image_id`),
  KEY `aicat_prompt_package_id` (`aicat_prompt_package_id`),
  CONSTRAINT `fk_images_package` FOREIGN KEY (`aicat_prompt_package_id`)
    REFERENCES `$packages` (`aicat_prompt_package_id`) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
    });

    $dbh->do(qq{
CREATE TABLE IF NOT EXISTS `$reports` (
  `aicat_report_id` int(11) NOT NULL AUTO_INCREMENT,
  `aicat_prompt_package_id` int(11) NOT NULL,
  `ai_notes` text,
  `warnings` text,
  `marcxml` longtext,
  `import_batch_id` int(11) DEFAULT NULL,
  `import_record_id` int(11) DEFAULT NULL,
  `biblionumber` int(11) DEFAULT NULL,
  `status` varchar(32) NOT NULL DEFAULT 'draft',
  `created_on` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`aicat_report_id`),
  KEY `aicat_prompt_package_id` (`aicat_prompt_package_id`),
  KEY `import_record_id` (`import_record_id`),
  CONSTRAINT `fk_reports_package` FOREIGN KEY (`aicat_prompt_package_id`)
    REFERENCES `$packages` (`aicat_prompt_package_id`) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
    });

    # For installs created before the warnings column was added.
    unless ( _column_exists( $dbh, $reports, 'warnings' ) ) {
        $dbh->do("ALTER TABLE `$reports` ADD COLUMN `warnings` text NULL AFTER `ai_notes`");
    }

    $dbh->do(qq{
CREATE TABLE IF NOT EXISTS `$usages` (
  `aicat_ai_usage_id` int(11) NOT NULL AUTO_INCREMENT,
  `aicat_prompt_batch_id` int(11) DEFAULT NULL,
  `job_id` int(11) DEFAULT NULL,
  `model` varchar(120) DEFAULT NULL,
  `response_id` varchar(200) DEFAULT NULL,
  `package_count` int(11) NOT NULL DEFAULT 0,
  `prompt_tokens` int(11) NOT NULL DEFAULT 0,
  `completion_tokens` int(11) NOT NULL DEFAULT 0,
  `total_tokens` int(11) NOT NULL DEFAULT 0,
  `cached_tokens` int(11) NOT NULL DEFAULT 0,
  `cache_miss_tokens` int(11) NOT NULL DEFAULT 0,
  `reasoning_tokens` int(11) NOT NULL DEFAULT 0,
  `cost` decimal(20,10) DEFAULT NULL,
  `currency` varchar(10) DEFAULT NULL,
  `cost_source` varchar(32) DEFAULT NULL,
  `raw_usage` longtext,
  `created_on` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`aicat_ai_usage_id`),
  KEY `batch_id` (`aicat_prompt_batch_id`),
  KEY `job_id` (`job_id`),
  CONSTRAINT `fk_usage_batch` FOREIGN KEY (`aicat_prompt_batch_id`)
    REFERENCES `$batches` (`aicat_prompt_batch_id`) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
    });

    $dbh->do(qq{
CREATE TABLE IF NOT EXISTS `$usage_packages` (
  `aicat_ai_usage_package_id` int(11) NOT NULL AUTO_INCREMENT,
  `aicat_ai_usage_id` int(11) NOT NULL,
  `aicat_prompt_package_id` int(11) NOT NULL,
  `allocated_cost` decimal(20,10) DEFAULT NULL,
  `allocated_prompt_tokens` int(11) NOT NULL DEFAULT 0,
  `allocated_completion_tokens` int(11) NOT NULL DEFAULT 0,
  `allocated_total_tokens` int(11) NOT NULL DEFAULT 0,
  `created_on` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`aicat_ai_usage_package_id`),
  KEY `usage_id` (`aicat_ai_usage_id`),
  KEY `package_id` (`aicat_prompt_package_id`),
  CONSTRAINT `fk_usage_package_usage` FOREIGN KEY (`aicat_ai_usage_id`)
    REFERENCES `$usages` (`aicat_ai_usage_id`) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_usage_package_package` FOREIGN KEY (`aicat_prompt_package_id`)
    REFERENCES `$packages` (`aicat_prompt_package_id`) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
    });

    unless ( _index_exists( $dbh, $packages, 'batch_status' ) ) {
        $dbh->do("ALTER TABLE `$packages` ADD KEY `batch_status` (`aicat_prompt_batch_id`, `status`)");
    }
}

sub _seed_prompts {
    my ($dbh) = @_;
    my $prompts = _qualified( $dbh, 'aicat_prompts' );

    $dbh->do(
        "INSERT IGNORE INTO $prompts (prompt_code, title, prompt) VALUES (?,?,?)",
        undef,
        'DEFAULT',
        'Default RDA MARC cataloguing prompt',
        $DEFAULT_PROMPT
    );

    # Revert the QA-tuned default prompt if it was not customised by a user.
    $dbh->do(
        "UPDATE $prompts SET title = ?, prompt = ? WHERE prompt_code = 'DEFAULT' AND prompt = ?",
        undef,
        'Default RDA MARC cataloguing prompt',
        $DEFAULT_PROMPT,
        $QA_TUNED_DEFAULT_PROMPT
    );

    $dbh->do(
        "INSERT IGNORE INTO $prompts (prompt_code, title, prompt) VALUES (?,?,?)",
        undef,
        '4-SEGMENT-CARD',
        '4-segment card',
        $FOUR_SEGMENT_CARD_PROMPT
    );
}

sub _seed_authorised_values {
    my ($dbh) = @_;

    for my $category ('AICat-PoW-parts', 'AICat-itemtypes') {
        $dbh->do(
            "INSERT IGNORE INTO authorised_value_categories (category_name, is_system) VALUES (?,0)",
            undef, $category
        );
    }

    my @parts = (
        [ 'COVER',        'Cover' ],
        [ 'BACKCOVER',    'Back cover' ],
        [ 'TITLEPAGE',    'Title page' ],
        [ 'INDEXPAGE',    'Index page' ],
        [ 'CONTENTSPAGE', 'Contents page' ],
    );
    for my $p (@parts) {
        $dbh->do(
            "INSERT IGNORE INTO authorised_values (category, authorised_value, lib) VALUES ('AICat-PoW-parts',?,?)",
            undef, $p->[0], $p->[1]
        );
    }

    # Seed AICat-itemtypes from Koha's itemtypes.
    $dbh->do(q{
        INSERT IGNORE INTO authorised_values (category, authorised_value, lib, lib_opac)
        SELECT 'AICat-itemtypes', itemtype, LEFT(IFNULL(description,''),200), LEFT(IFNULL(description,''),200)
        FROM itemtypes
        WHERE itemtype IS NOT NULL AND itemtype <> ''
    });
}

sub resync_itemtypes {
    my $dbh = C4::Context->dbh;
    my $rows = $dbh->do(q{
        INSERT INTO authorised_values (category, authorised_value, lib, lib_opac)
        SELECT 'AICat-itemtypes', itemtype, LEFT(IFNULL(description,''),200), LEFT(IFNULL(description,''),200)
        FROM itemtypes
        WHERE itemtype IS NOT NULL AND itemtype <> ''
        ON DUPLICATE KEY UPDATE lib = VALUES(lib), lib_opac = VALUES(lib_opac)
    });
    return $rows + 0;
}

sub _seed_permissions {
    my ($dbh) = @_;

    my @perms = (
        [ 'aicat_read',   'AI Cataloguer: read PromptPackages and reports' ],
        [ 'aicat_create', 'AI Cataloguer: create local PromptPackages' ],
        [ 'aicat_useai',  'AI Cataloguer: send PromptPackages to the AI agent' ],
        [ 'aicat_delete', 'AI Cataloguer: delete PromptPackages' ],
    );

    for my $p (@perms) {
        $dbh->do(q{
            INSERT IGNORE INTO permissions (module_bit, code, description)
            SELECT bit, ?, ? FROM userflags WHERE flag = 'editcatalogue'
        }, undef, $p->[0], $p->[1]);
    }
}

sub _register_methods {
    my ($self) = @_;

    foreach my $method ( @{ Class::Inspector->methods( $self->{class}, 'public' ) } ) {
        next if Koha::Plugins::Methods->find( { plugin_class => $self->{class}, plugin_method => $method } );
        Koha::Plugins::Method->new(
            {
                plugin_class  => $self->{class},
                plugin_method => $method,
            }
        )->store();
    }
}

sub _index_exists {
    my ( $dbh, $table, $index_name ) = @_;
    my ($count) = $dbh->selectrow_array(
        'SELECT COUNT(*) FROM information_schema.statistics WHERE table_schema = DATABASE() AND table_name = ? AND index_name = ?',
        undef, $table, $index_name
    );
    return $count ? 1 : 0;
}

sub _column_exists {
    my ( $dbh, $table, $column ) = @_;
    my ($count) = $dbh->selectrow_array(
        'SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = ? AND column_name = ?',
        undef, $table, $column
    );
    return $count ? 1 : 0;
}

sub _qualified {
    my ($dbh, $name) = @_;
    return 'koha_plugin_fi_hypernova_aicataloguer_' . $name;
}

1;
