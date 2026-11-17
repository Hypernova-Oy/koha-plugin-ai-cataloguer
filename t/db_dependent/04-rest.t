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
use JSON qw(encode_json);

use MIME::Base64 qw(encode_base64);
use GD;
use C4::Context;

use t::lib::TestBuilder;
use t::lib::Mocks;
use t::db_dependent::Util qw(build_patron);

use Koha::Database;
use Koha::Plugin::Fi::Hypernova::AICataloguer;

my $schema  = Koha::Database->schema;
my $builder = t::lib::TestBuilder->new;
$t::db_dependent::Util::builder = $builder;

# Ensure the plugin tables exist before starting a transaction (DDL is not
# transactional).
Koha::Plugin::Fi::Hypernova::AICataloguer->new();

$schema->storage->txn_begin;

my $t = Test::Mojo->new('Koha::REST::V1');
t::lib::Mocks::mock_preference( 'RESTBasicAuth', 1 );

sub _png {
    my $img = GD::Image->new( 320, 240, 1 );
    my $white = $img->colorAllocate( 255, 255, 255 );
    $img->filledRectangle( 0, 0, 319, 239, $white );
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

my ( $patron, $host, $password ) = build_patron( { permissions => \@all_subperms } );
my $base = $host . '/api/v1/contrib/aicataloguer';

subtest 'PromptBatch CRUD' => sub {
    $t->post_ok("$base/prompt-batches" => json => {})->status_is(201);
    my $batch_id = $t->tx->res->json->{aicat_prompt_batch_id};
    ok( $batch_id, 'batch id returned' );

    $t->get_ok("$base/prompt-batches/$batch_id")->status_is(200)->json_is( '/aicat_prompt_batch_id' => $batch_id );
    $t->get_ok("$base/prompt-batches")->status_is(200);

    return $batch_id;
};

subtest 'Add packages to a batch, list, fetch image, delete' => sub {

    # Create a fresh batch for clarity.
    $t->post_ok("$base/prompt-batches" => json => {})->status_is(201);
    my $b = $t->tx->res->json->{aicat_prompt_batch_id};

    my $payload = {
        packages => [
            {
                description => 'A test book',
                itemtype    => 'BOOK',
                images      => [ { part => 'Cover', mime_type => 'image/png', data_base64 => encode_base64( _png(), '' ) } ],
            }
        ]
    };

    $t->post_ok("$base/prompt-batches/$b/packages" => json => $payload)->status_is(201);
    my $created = $t->tx->res->json->{created};
    is( scalar @$created, 1, 'one package created' );
    my $pkg_id = $created->[0];

    $t->get_ok("$base/prompt-packages?aicat_prompt_batch_id=$b")->status_is(200)->json_is( '/0/aicat_prompt_package_id' => $pkg_id );

    $t->get_ok("$base/prompt-packages/$pkg_id")->status_is(200);
    my $image_id = $t->tx->res->json->{images}[0]{aicat_image_id};
    ok( $image_id, 'image id present' );

    $t->get_ok("$base/prompt-packages/$pkg_id/images/$image_id")->status_is(200);

    $t->delete_ok("$base/prompt-packages/$pkg_id")->status_is(204);
    $t->get_ok("$base/prompt-packages/$pkg_id")->status_is(404);
};

subtest 'Commit a batch' => sub {
    $t->post_ok("$base/prompt-batches" => json => {})->status_is(201);
    my $b = $t->tx->res->json->{aicat_prompt_batch_id};

    my $payload = {
        packages => [
            { description => 'commit me', itemtype => 'BOOK', images => [ { part => 'Cover', mime_type => 'image/png', data_base64 => encode_base64( _png(), '' ) } ] }
        ]
    };
    $t->post_ok("$base/prompt-batches/$b/packages" => json => $payload)->status_is(201);

    $t->post_ok("$base/prompt-batches/$b/commit")->status_is(200);
    my $job_id = $t->tx->res->json->{job_id};
    ok( $job_id, 'job enqueued' );
};

subtest 'Authorization: read-only patron cannot create' => sub {
    my ( $readonly, $ro_host, $ro_pw ) = build_patron(
        { permissions => [ { module => $editcatalogue_bit, subpermission => 'aicat_read' } ] }
    );
    my $ro_t    = Test::Mojo->new('Koha::REST::V1');
    my $ro_base = $ro_host . '/api/v1/contrib/aicataloguer';
    $ro_t->post_ok("$ro_base/prompt-batches" => json => {})->status_is(403);
};

$schema->storage->txn_rollback;

done_testing();
