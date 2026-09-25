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

my $plugin = Koha::Plugin::Fi::Hypernova::AICataloguer->new();

# Ensure a clean slate.
$plugin->uninstall();
ok( !$plugin->retrieve_data('__INSTALLED__'), 'plugin uninstalled at start' );

# Install (fresh).
$plugin = Koha::Plugin::Fi::Hypernova::AICataloguer->new();
ok( $plugin->retrieve_data('__INSTALLED__'), 'plugin installed' );

my $dbh = C4::Context->dbh;

my ($prompt_count) = $dbh->selectrow_array(
    'SELECT COUNT(*) FROM ' . $plugin->get_qualified_table_name('aicat_prompts') . " WHERE prompt_code = 'DEFAULT'"
);
ok( $prompt_count, 'default prompt seeded' );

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

# Cleanup.
$plugin->uninstall();
ok( !$plugin->retrieve_data('__INSTALLED__'), 'plugin uninstalled at end' );

done_testing();
