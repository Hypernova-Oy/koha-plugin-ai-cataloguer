#!/usr/bin/env perl

# This file is part of Koha.

BEGIN {
    $ENV{VERBOSE} = 1;
    $ENV{KOHA_PLUGIN_DEV_MODE} = 1;
}

use Modern::Perl;
use utf8;

use Test::More;
use Test::Mojo;
use MIME::Base64 qw(encode_base64);
use GD;
use C4::Context;

use t::lib::TestBuilder;
use t::lib::Mocks;
use t::db_dependent::Util qw(build_patron);

use Koha::Database;
use Koha::Plugin::Fi::Hypernova::AICataloguer;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;
BEGIN { *Store:: = *Koha::Plugin::Fi::Hypernova::AICataloguer::Store::; }

my $schema  = Koha::Database->schema;
my $builder = t::lib::TestBuilder->new;
$t::db_dependent::Util::builder = $builder;

Koha::Plugin::Fi::Hypernova::AICataloguer->new();

$schema->storage->txn_begin;

my $t = Test::Mojo->new('Koha::REST::V1');
t::lib::Mocks::mock_preference( 'RESTBasicAuth', 1 );

sub _png_b64 {
    my $img = GD::Image->new( 80, 60, 1 );
    my $white = $img->colorAllocate( 255, 255, 255 );
    $img->filledRectangle( 0, 0, 79, 59, $white );
    return encode_base64( $img->png(), '' );
}

my $dbh = C4::Context->dbh;
my ($editcatalogue_bit) = $dbh->selectrow_array(
    'SELECT bit FROM userflags WHERE flag = ?', undef, 'editcatalogue'
);
my @all_subperms = map { { module => $editcatalogue_bit, subpermission => $_ } }
    qw(aicat_read aicat_create aicat_useai aicat_delete);
my ( $patron, $host ) = build_patron( { permissions => \@all_subperms } );
my $base = $host . '/api/v1/contrib/aicataloguer';

subtest 'Invalid image payloads are rejected atomically' => sub {
    $t->post_ok("$base/prompt-batches" => json => {})->status_is(201);
    my $b = $t->tx->res->json->{aicat_prompt_batch_id};

    $t->post_ok("$base/prompt-batches/$b/packages" => json => {
        packages => [
            { description => 'good first', images => [ { part => 'Cover', mime_type => 'image/png', data_base64 => _png_b64() } ] },
            { description => 'bad mime', images => [ { part => 'Cover', mime_type => 'text/plain', data_base64 => encode_base64('not an image', '') } ] },
        ]
    })->status_is(400);

    is( scalar @{ Store::list_packages( { aicat_prompt_batch_id => $b } ) }, 0,
        'no partial packages created when a batch payload is invalid' );

    $t->post_ok("$base/prompt-batches/$b/packages" => json => {
        packages => [ { description => 'corrupt', images => [ { part => 'Cover', mime_type => 'image/png', data_base64 => encode_base64('garbage', '') } ] } ]
    })->status_is(400);

    my $batch_count = scalar @{ Store::list_batches() };
    $t->post_ok("$base/prompt-packages" => json => {
        description => 'bad gui package',
        images      => [ { part => 'Cover', mime_type => 'image/jpeg', data_base64 => encode_base64('garbage', '') } ],
    })->status_is(400);
    is( scalar @{ Store::list_batches() }, $batch_count, 'failed single create leaves no orphan batch' );
};

subtest 'Image access is scoped to its package' => sub {
    $t->post_ok("$base/prompt-batches" => json => {})->status_is(201);
    my $b = $t->tx->res->json->{aicat_prompt_batch_id};

    $t->post_ok("$base/prompt-batches/$b/packages" => json => {
        packages => [
            { description => 'p1', images => [ { part => 'Cover', mime_type => 'image/png', data_base64 => _png_b64() } ] },
            { description => 'p2', images => [ { part => 'Title page', mime_type => 'image/png', data_base64 => _png_b64() } ] },
        ]
    })->status_is(201);
    my $ids = $t->tx->res->json->{created};
    my $img1 = Store::list_images( $ids->[0] )->[0]{aicat_image_id};
    my $img2 = Store::list_images( $ids->[1] )->[0]{aicat_image_id};

    $t->get_ok("$base/prompt-packages/$ids->[0]/images/$img1")->status_is(200);
    $t->get_ok("$base/prompt-packages/$ids->[0]/images/$img2")->status_is(404);
    $t->get_ok("$base/prompt-packages/999999999/images/$img1")->status_is(404);
};

subtest 'Commit and delete error handling' => sub {
    $t->post_ok("$base/prompt-batches" => json => {})->status_is(201);
    my $empty = $t->tx->res->json->{aicat_prompt_batch_id};
    $t->post_ok("$base/prompt-batches/$empty/commit")->status_is(409);

    $t->post_ok("$base/prompt-batches/$empty/packages" => json => {
        packages => [ { description => 'commit once', images => [ { part => 'Cover', mime_type => 'image/png', data_base64 => _png_b64() } ] } ]
    })->status_is(201);
    my $pkg_id = $t->tx->res->json->{created}[0];

    $t->post_ok("$base/prompt-batches/$empty/commit")->status_is(200);
    $t->post_ok("$base/prompt-batches/$empty/commit")->status_is(409);

    $t->delete_ok("$base/prompt-packages/999999999")->status_is(404);
    $t->delete_ok("$base/prompt-packages/$pkg_id")->status_is(204);
    $t->delete_ok("$base/prompt-packages/$pkg_id")->status_is(404);
};

subtest 'Import guard rails' => sub {
    $t->post_ok("$base/reports/999999999/import")->status_is(404);

    $t->post_ok("$base/prompt-batches" => json => {})->status_is(201);
    my $b = $t->tx->res->json->{aicat_prompt_batch_id};
    $t->post_ok("$base/prompt-batches/$b/packages" => json => {
        packages => [ { description => 'report pkg', images => [ { part => 'Cover', mime_type => 'image/png', data_base64 => _png_b64() } ] } ]
    })->status_is(201);
    my $pkg_id = $t->tx->res->json->{created}[0];

    my $report_id = Store::create_report(
        {
            aicat_prompt_package_id => $pkg_id,
            ai_notes               => 'notes',
            marcxml                => '<record><leader>00000nam a2200000 a 4500</leader></record>',
            status                 => 'draft',
        }
    );

    $t->post_ok("$base/reports/$report_id/import")->status_is(400);

    Store::update_report( $report_id, { status => 'imported', biblionumber => 123 } );
    $t->post_ok("$base/reports/$report_id/import")->status_is(409);
};

subtest 'Permission matrix' => sub {
    my ( $ro, $ro_host ) = build_patron(
        { permissions => [ { module => $editcatalogue_bit, subpermission => 'aicat_read' } ] }
    );
    my $ro_base = $ro_host . '/api/v1/contrib/aicataloguer';
    my $ro_t    = Test::Mojo->new('Koha::REST::V1');

    $ro_t->get_ok("$ro_base/meta")->status_is(200);
    $ro_t->get_ok("$ro_base/config")->status_is(200);
    $ro_t->put_ok("$ro_base/config" => json => { ai_batch_size => 5 })->status_is(403);
    $ro_t->post_ok("$ro_base/prompts" => json => { prompt_code => 'RO', prompt => 'x' })->status_is(403);
    $ro_t->post_ok("$ro_base/prompt-batches" => json => {})->status_is(403);

    my ( $creator, $creator_host ) = build_patron(
        { permissions => [ { module => $editcatalogue_bit, subpermission => 'aicat_create' } ] }
    );
    my $creator_base = $creator_host . '/api/v1/contrib/aicataloguer';
    my $creator_t    = Test::Mojo->new('Koha::REST::V1');

    $creator_t->post_ok("$creator_base/prompt-batches" => json => {})->status_is(201);
    my $b = $creator_t->tx->res->json->{aicat_prompt_batch_id};
    $creator_t->post_ok("$creator_base/prompt-batches/$b/packages" => json => {
        packages => [ { description => 'creator pkg', images => [ { part => 'Cover', mime_type => 'image/png', data_base64 => _png_b64() } ] } ]
    })->status_is(201);
    my $pkg_id = $creator_t->tx->res->json->{created}[0];
    $creator_t->post_ok("$creator_base/prompt-batches/$b/commit")->status_is(403);
    $creator_t->post_ok("$creator_base/prompt-packages/$pkg_id/retry")->status_is(403);
    $creator_t->delete_ok("$creator_base/prompt-packages/$pkg_id")->status_is(403);
};

$schema->storage->txn_rollback;

done_testing();
