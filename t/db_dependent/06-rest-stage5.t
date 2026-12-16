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
use JSON qw(decode_json);

use t::lib::TestBuilder;
use t::lib::Mocks;
use t::db_dependent::Util qw(build_patron);

use Koha::Database;
use Koha::Plugin::Fi::Hypernova::AICataloguer;

my $schema  = Koha::Database->schema;
my $builder = t::lib::TestBuilder->new;
$t::db_dependent::Util::builder = $builder;

my $plugin = Koha::Plugin::Fi::Hypernova::AICataloguer->new();

$schema->storage->txn_begin;

my $t = Test::Mojo->new('Koha::REST::V1');
t::lib::Mocks::mock_preference( 'RESTBasicAuth', 1 );

sub _png {
    my $img = GD::Image->new( 100, 100, 1 );
    my $white = $img->colorAllocate( 255, 255, 255 );
    $img->filledRectangle( 0, 0, 99, 99, $white );
    return $img->png();
}

my $dbh = C4::Context->dbh;
my ($editcatalogue_bit) = $dbh->selectrow_array(
    'SELECT bit FROM userflags WHERE flag = ?', undef, 'editcatalogue'
);
my @all_subperms = (
    { module => $editcatalogue_bit, subpermission => 'aicat_read' },
    { module => $editcatalogue_bit, subpermission => 'aicat_create' },
    { module => $editcatalogue_bit, subpermission => 'aicat_useai' },
    { module => $editcatalogue_bit, subpermission => 'aicat_delete' },
);
my ( $patron, $host ) = build_patron( { permissions => \@all_subperms } );
my $base = $host . '/api/v1/contrib/aicataloguer';

subtest 'Static bundle is served through static_routes' => sub {
    my $manifest = $plugin->bundle_path . '/manifest.json';
    ok( -f $manifest, 'built manifest.json exists' );
    open my $fh, '<:encoding(UTF-8)', $manifest or die "Cannot read $manifest: $!";
    local $/;
    my $data = <$fh>;
    close $fh;

    $t->get_ok("$host/api/v1/contrib/aicataloguer/static/manifest.json")
        ->status_is(200)
        ->content_is($data);

    my $entry = -f $manifest ? decode_json($data)->{'index.html'} : undef;
    if ($entry) {
        $t->get_ok("$host/api/v1/contrib/aicataloguer/static/$entry->{file}")->status_is(200);
        for my $css ( @{ $entry->{css} // [] } ) {
            $t->get_ok("$host/api/v1/contrib/aicataloguer/static/$css")->status_is(200);
        }
    }
};

subtest 'Metadata endpoint exposes authorised values and prompts' => sub {
    $t->get_ok("$base/meta")->status_is(200)
        ->json_has('/itemtypes/0/value')
        ->json_has('/parts/0/value')
        ->json_has('/prompts/0/prompt_code')
        ->json_is('/marc_encoding' => 'MARCXML');
};

subtest 'Configuration CRUD with validation' => sub {
    $t->get_ok("$base/config")->status_is(200)->json_has('/ai_batch_size');

    $t->put_ok("$base/config" => json => { ai_batch_size => 0 })->status_is(400);
    $t->put_ok("$base/config" => json => { ai_batch_size => -5 })->status_is(400);

    $t->put_ok("$base/config" => json => {
        ai_base_url        => 'http://example.test/v1',
        ai_model           => 'mock-model',
        ai_batch_size      => 7,
        ai_image_max_width => 800,
    })->status_is(200)
      ->json_is('/ai_base_url' => 'http://example.test/v1')
      ->json_is('/ai_model' => 'mock-model')
      ->json_is('/ai_batch_size' => 7)
      ->json_is('/ai_image_max_width' => 800);

    $t->get_ok("$base/config")->status_is(200)
        ->json_is('/ai_model' => 'mock-model')
        ->json_is('/ai_image_max_width' => 800);
};

subtest 'Prompt CRUD' => sub {
    $t->post_ok("$base/prompts" => json => {
        prompt_code => 'TEST5',
        title       => 'Test prompt 5',
        prompt      => 'Hello <<description>>',
    })->status_is(200)
      ->json_is('/prompt_code' => 'TEST5')
      ->json_is('/prompt' => 'Hello <<description>>');

    $t->post_ok("$base/prompts" => json => { prompt_code => 'BAD CODE!', prompt => 'x' })->status_is(400);
    $t->post_ok("$base/prompts" => json => { prompt_code => 'EMPTY', prompt => '' })->status_is(400);

    $t->get_ok("$base/prompts")->status_is(200);
    my @codes = map { $_->{prompt_code} } @{ $t->tx->res->json };
    ok( ( grep { $_ eq 'TEST5' } @codes ), 'saved prompt is listed' );

    $t->delete_ok("$base/prompts/DEFAULT")->status_is(400);
    $t->delete_ok("$base/prompts/TEST5")->status_is(204);
    $t->delete_ok("$base/prompts/TEST5")->status_is(404);
};

subtest 'Package update and job_id filter' => sub {
    $t->post_ok("$base/prompt-batches" => json => {})->status_is(201);
    my $batch_id = $t->tx->res->json->{aicat_prompt_batch_id};

    $t->post_ok("$base/prompt-batches/$batch_id/packages" => json => {
        packages => [
            {
                description => 'Original',
                itemtype    => 'BOOK',
                images      => [ { part => 'Cover', mime_type => 'image/png', data_base64 => encode_base64( _png(), '' ) } ],
            }
        ]
    })->status_is(201);
    my $pkg_id = $t->tx->res->json->{created}[0];

    $t->put_ok("$base/prompt-packages/$pkg_id" => json => {
        description   => 'Updated',
        marc_format   => 'MARC21',
        marc_encoding => 'MARCXML',
    })->status_is(200)
      ->json_is('/description' => 'Updated')
      ->json_is('/marc_format' => 'MARC21');

    $t->put_ok("$base/prompt-packages/999999999" => json => { description => 'x' })->status_is(404);

    $t->post_ok("$base/prompt-batches/$batch_id/commit")->status_is(200);
    my $job_id = $t->tx->res->json->{job_id};
    ok( $job_id, 'batch committed' );

    $t->get_ok("$base/prompt-packages?job_id=$job_id")->status_is(200);
    my @ids = map { $_->{aicat_prompt_package_id} } @{ $t->tx->res->json };
    ok( ( grep { $_ == $pkg_id } @ids ), 'package found by job_id' );
};

subtest 'Itemtypes resync' => sub {
    $t->post_ok("$base/itemtypes/resync")->status_is(200)->json_has('/count');
};

subtest 'Unauthenticated request gets 401' => sub {
    my $anon = Test::Mojo->new('Koha::REST::V1');
    $anon->get_ok('/api/v1/contrib/aicataloguer/meta')->status_is(401);
};

$schema->storage->txn_rollback;

done_testing();
