#!/usr/bin/env perl

# This file is part of Koha.
#
# Koha is free software; you can redistribute it and/or modify it under the
# terms of the GNU General Public License as published by the Free Software
# Foundation; either version 3 of the License, or (at your option) any later
# version.

BEGIN {
    $ENV{VERBOSE} = 1;
    $ENV{KOHA_PLUGIN_DEV_MODE} = 1;
}

use Modern::Perl;
use utf8;

use Test::More;
use C4::Context;
use Koha::Plugin::Fi::Hypernova::AICataloguer;

my $dbh = C4::Context->dbh;

# This test drops and recreates the plugin tables (install/uninstall lifecycle).
# Refuse to wipe an existing, populated plugin database unless explicitly allowed.
unless ( $ENV{KOHA_PLUGIN_ALLOW_DESTRUCTIVE_TESTS} ) {
    my @related = (
        'aicat_prompt_batches', 'aicat_prompt_packages',
        'aicat_images', 'aicat_reports', 'aicat_ai_usages', 'aicat_ai_usage_packages'
    );
    my $existing_rows = 0;
    for my $name (@related) {
        my $table = "koha_plugin_fi_hypernova_aicataloguer_$name";
        my $exists = $dbh->selectrow_array( "SHOW TABLES LIKE ?", undef, $table );
        next unless $exists;
        my $count = $dbh->selectrow_array("SELECT COUNT(*) FROM `$table`");
        $existing_rows += $count // 0;
    }
    my $prompts_table = 'koha_plugin_fi_hypernova_aicataloguer_aicat_prompts';
    if ( $dbh->selectrow_array( "SHOW TABLES LIKE ?", undef, $prompts_table ) ) {
        my $custom_prompts = $dbh->selectrow_array("SELECT COUNT(*) FROM `$prompts_table` WHERE prompt_code NOT IN ('DEFAULT','4-SEGMENT-CARD')");
        $existing_rows += $custom_prompts // 0;
    }
    plan skip_all => 'Refusing destructive install/uninstall test while plugin tables contain data; set KOHA_PLUGIN_ALLOW_DESTRUCTIVE_TESTS=1 to force'
        if $existing_rows > 0;
}

# Snapshot the plugin's configuration (everything except the internal
# __INSTALLED__/__INSTALLED_VERSION__ markers) so the lifecycle test does not
# destroy a real AI configuration.
my $config_snapshot = $dbh->selectall_arrayref(
    "SELECT plugin_key, plugin_value FROM plugin_data WHERE plugin_class = ? AND plugin_key NOT LIKE '\\_\\_%'",
    { Slice => {} }, 'Koha::Plugin::Fi::Hypernova::AICataloguer'
);

my $plugin = Koha::Plugin::Fi::Hypernova::AICataloguer->new();

# Ensure a clean slate.
$plugin->uninstall();
ok( !$plugin->retrieve_data('__INSTALLED__'), 'plugin uninstalled at start' );

# Install (fresh).
$plugin = Koha::Plugin::Fi::Hypernova::AICataloguer->new();
ok( $plugin->retrieve_data('__INSTALLED__'), 'plugin installed' );

my ($prompt_count) = $dbh->selectrow_array(
    'SELECT COUNT(*) FROM ' . $plugin->get_qualified_table_name('aicat_prompts') . " WHERE prompt_code = 'DEFAULT'"
);
ok( $prompt_count, 'default prompt seeded' );

my ($default_prompt) = $dbh->selectrow_array(
    'SELECT prompt FROM ' . $plugin->get_qualified_table_name('aicat_prompts') . " WHERE prompt_code = 'DEFAULT'"
);
like( $default_prompt, qr/Please create a MARC record out of it/, 'original default prompt seeded' );

my ($card_prompt) = $dbh->selectrow_array(
    'SELECT prompt FROM ' . $plugin->get_qualified_table_name('aicat_prompts') . " WHERE prompt_code = '4-SEGMENT-CARD'"
);
ok( $card_prompt, '4-segment card prompt seeded' );
like( $card_prompt, qr/split in 4 segments/, '4-segment card prompt content' );

my ($usage_table) = $dbh->selectrow_array(
    "SHOW TABLES LIKE '" . $plugin->get_qualified_table_name('aicat_ai_usages') . "'"
);
ok( $usage_table, 'AI usage table exists' );

my ($parts) = $dbh->selectrow_array(
    "SELECT COUNT(*) FROM authorised_values WHERE category = 'AICat-PoW-parts'"
);
ok( $parts, 'AICat-PoW-parts seeded' );

my ($itemtypes) = $dbh->selectrow_array(
    "SELECT COUNT(*) FROM authorised_values WHERE category = 'AICat-itemtypes'"
);
ok( $itemtypes, 'AICat-itemtypes seeded from itemtypes' );

my ($perm) = $dbh->selectrow_array(
    "SELECT COUNT(*) FROM permissions WHERE code = 'aicat_read'"
);
ok( $perm, 'aicat_read permission seeded' );

# Upgrade.
$plugin->store_data( { '__INSTALLED_VERSION__' => '0.0.0' } );
$plugin = Koha::Plugin::Fi::Hypernova::AICataloguer->new();
is( $plugin->get_metadata->{version}, $plugin->retrieve_data('__INSTALLED_VERSION__'), 'plugin upgraded' );

# Upgrade reverts the QA-tuned built-in default prompt only if it was not customised.
my $prompts_table = $plugin->get_qualified_table_name('aicat_prompts');
$dbh->do(
    "UPDATE `$prompts_table` SET prompt = ? WHERE prompt_code = 'DEFAULT'",
    undef, $Koha::Plugin::Fi::Hypernova::AICataloguer::Install::QA_TUNED_DEFAULT_PROMPT
);
$plugin->upgrade();
my ($migrated_prompt) = $dbh->selectrow_array("SELECT prompt FROM `$prompts_table` WHERE prompt_code = 'DEFAULT'");
like( $migrated_prompt, qr/Please create a MARC record out of it/, 'upgrade reverts QA default prompt' );

$dbh->do( "UPDATE `$prompts_table` SET prompt = ? WHERE prompt_code = 'DEFAULT'", undef, 'my custom prompt' );
$plugin->upgrade();
my ($custom_prompt) = $dbh->selectrow_array("SELECT prompt FROM `$prompts_table` WHERE prompt_code = 'DEFAULT'");
is( $custom_prompt, 'my custom prompt', 'upgrade leaves customised default prompt unchanged' );

# Uninstall (test it), then restore config and leave the plugin installed.
$plugin->uninstall();
ok( !$plugin->retrieve_data('__INSTALLED__'), 'plugin uninstalled at end' );

my $sth = $dbh->prepare('REPLACE INTO plugin_data (plugin_class, plugin_key, plugin_value) VALUES (?,?,?)');
for my $row (@$config_snapshot) {
    $sth->execute( 'Koha::Plugin::Fi::Hypernova::AICataloguer', $row->{plugin_key}, $row->{plugin_value} );
}

Koha::Plugin::Fi::Hypernova::AICataloguer->new();

done_testing();
