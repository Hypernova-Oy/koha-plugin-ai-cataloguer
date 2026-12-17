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
use GD;
use C4::Context;

use t::lib::TestBuilder;
use t::lib::Mocks;
use t::db_dependent::Util qw(build_patron);

use Koha::Database;
use Koha::Biblios;
use Koha::CoverImages;
use Koha::Plugin::Fi::Hypernova::AICataloguer;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Config;
use Koha::Plugin::Fi::Hypernova::AICataloguer::CoverImage;
BEGIN { *Store:: = *Koha::Plugin::Fi::Hypernova::AICataloguer::Store::; }

my $Config = 'Koha::Plugin::Fi::Hypernova::AICataloguer::Config';
my $Cover  = 'Koha::Plugin::Fi::Hypernova::AICataloguer::CoverImage';

my $schema  = Koha::Database->schema;
my $builder = t::lib::TestBuilder->new;
$t::db_dependent::Util::builder = $builder;

Koha::Plugin::Fi::Hypernova::AICataloguer->new();

$schema->storage->txn_begin;

my $t = Test::Mojo->new('Koha::REST::V1');
t::lib::Mocks::mock_preference( 'RESTBasicAuth', 1 );

sub _png {
    my $img = GD::Image->new( 120, 80, 1 );
    my $white = $img->colorAllocate( 255, 255, 255 );
    $img->filledRectangle( 0, 0, 119, 79, $white );
    return $img->png();
}

sub _create_package_with_images {
    my (@parts) = @_;
    my $batch_id = Store::create_batch( { status => 'open', created_by => 0 } );
    my $pkg_id = Store::create_package(
        { aicat_prompt_batch_id => $batch_id, description => 'cover test', status => 'new', created_by => 0 }
    );
    my $order = 0;
    for my $part (@parts) {
        Store::create_image(
            {
                aicat_prompt_package_id => $pkg_id,
                part                    => $part,
                mime_type               => 'image/png',
                filename                => "$order.png",
                data                    => _png(),
                sort_order              => $order++,
            }
        );
    }
    return $pkg_id;
}

my $dbh = C4::Context->dbh;
my ($edit_bit)  = $dbh->selectrow_array( 'SELECT bit FROM userflags WHERE flag = ?', undef, 'editcatalogue' );
my ($tools_bit) = $dbh->selectrow_array( 'SELECT bit FROM userflags WHERE flag = ?', undef, 'tools' );

my @aicat_perms = map { { module => $edit_bit, subpermission => $_ } }
    qw(aicat_read aicat_create aicat_useai aicat_delete);
my ( $patron, $host ) = build_patron(
    {
        permissions => [
            @aicat_perms,
            { module => $tools_bit, subpermission => 'upload_local_cover_images' },
        ],
    }
);
my $base = $host . '/api/v1/contrib/aicataloguer';

$Config->set(
    {
        ai_cover_image_policy         => 'ignore',
        ai_cover_image_fallback_first => '0',
    }
);

subtest 'Attaches Cover image and ignores Back cover' => sub {
    my $biblio = $builder->build_sample_biblio( { title => 'Cover test biblio' } );
    my $pkg_id = _create_package_with_images( 'Back cover', 'Cover' );
    my $result = $Cover->attach_from_package(
        {
            package_id   => $pkg_id,
            biblionumber => $biblio->biblionumber,
            userid       => $patron->userid,
        }
    );
    ok( $result->{attached}, 'cover attached' );
    is( $result->{source_part}, 'Cover', 'selected Cover part, not Back cover' );
    my $covers = $biblio->cover_images->search( { itemnumber => undef } );
    is( $covers->count, 1, 'one cover image row created' );
    my $cover = $covers->next;
    is( $cover->mimetype, 'image/png', 'mimetype stored' );
    ok( length $cover->imagefile, 'full image stored' );
    ok( length $cover->thumbnail, 'thumbnail stored' );
};

subtest 'Fallback to first image when configured' => sub {
    my $biblio = $builder->build_sample_biblio( { title => 'Fallback biblio' } );
    my $pkg_id = _create_package_with_images( 'Back cover', 'Title page' );
    $Config->set( { ai_cover_image_fallback_first => '0' } );
    my $res = $Cover->attach_from_package(
        { package_id => $pkg_id, biblionumber => $biblio->biblionumber, userid => $patron->userid }
    );
    is( $res->{status}, 'no_image', 'no image without fallback' );
    is( $biblio->cover_images->count, 0, 'no cover stored' );

    $Config->set( { ai_cover_image_fallback_first => '1' } );
    $res = $Cover->attach_from_package(
        { package_id => $pkg_id, biblionumber => $biblio->biblionumber, userid => $patron->userid }
    );
    ok( $res->{attached}, 'fallback attached first image' );
    is( $res->{source_part}, 'Back cover', 'fallback used first image' );
    ok( $res->{fallback_first}, 'fallback flag set' );
};

subtest 'Existing cover policies: ignore, replace, add' => sub {
    my $biblio = $builder->build_sample_biblio( { title => 'Policy biblio' } );
    my $pkg1   = _create_package_with_images('Cover');
    my $pkg2   = _create_package_with_images('Cover');
    $Config->set( { ai_cover_image_policy => 'ignore' } );
    my $r1 = $Cover->attach_from_package( { package_id => $pkg1, biblionumber => $biblio->biblionumber, userid => $patron->userid } );
    ok( $r1->{attached}, 'initial cover attached' );
    my $r2 = $Cover->attach_from_package( { package_id => $pkg2, biblionumber => $biblio->biblionumber, userid => $patron->userid } );
    is( $r2->{status}, 'skipped_existing', 'ignore policy skips existing cover' );
    is( $biblio->cover_images->search( { itemnumber => undef } )->count, 1, 'still one cover' );

    $Config->set( { ai_cover_image_policy => 'add' } );
    my $r3 = $Cover->attach_from_package( { package_id => $pkg2, biblionumber => $biblio->biblionumber, userid => $patron->userid } );
    ok( $r3->{attached}, 'add policy attaches parallel cover' );
    is( $biblio->cover_images->search( { itemnumber => undef } )->count, 2, 'two covers now' );

    $Config->set( { ai_cover_image_policy => 'replace' } );
    my $r4 = $Cover->attach_from_package( { package_id => $pkg2, biblionumber => $biblio->biblionumber, userid => $patron->userid } );
    ok( $r4->{attached}, 'replace policy attaches cover' );
    is( $r4->{replaced}, 2, 'two existing covers replaced' );
    is( $biblio->cover_images->search( { itemnumber => undef } )->count, 1, 'one cover remains' );
};

subtest 'Requires upload_local_cover_images permission' => sub {
    my ( $no_tools, $no_tools_host ) = build_patron( { permissions => \@aicat_perms } );
    my $biblio = $builder->build_sample_biblio( { title => 'Permission biblio' } );
    my $pkg_id = _create_package_with_images('Cover');
    my $res = $Cover->attach_from_package(
        { package_id => $pkg_id, biblionumber => $biblio->biblionumber, userid => $no_tools->userid }
    );
    is( $res->{status}, 'skipped_permission', 'skipped without tools permission' );
    is( $biblio->cover_images->count, 0, 'no cover stored' );
};

subtest 'REST meta warnings, config validation and cover endpoint' => sub {
    t::lib::Mocks::mock_preference( 'LocalCoverImages',     0 );
    t::lib::Mocks::mock_preference( 'OPACLocalCoverImages', 0 );

    $t->get_ok("$base/meta")->status_is(200)
        ->json_has('/cover_image_warnings/0')
        ->json_is('/cover_image_preferences/LocalCoverImages' => 0);

    $t->put_ok("$base/config" => json => { ai_cover_image_policy => 'bogus' })->status_is(400);
    $t->put_ok("$base/config" => json => { ai_cover_image_fallback_first => 'bogus' })->status_is(400);
    $t->put_ok("$base/config" => json => {
        ai_cover_image_policy         => 'replace',
        ai_cover_image_fallback_first => 1,
    })->status_is(200)
      ->json_is('/ai_cover_image_policy' => 'replace')
      ->json_is('/ai_cover_image_fallback_first' => '1');

    my $biblio = $builder->build_sample_biblio( { title => 'REST cover biblio' } );
    my $pkg_id = _create_package_with_images('Cover');
    my $report_id = Store::create_report(
        {
            aicat_prompt_package_id => $pkg_id,
            ai_notes                => 'notes',
            marcxml                 => '<record><leader>00000nam a2200000 a 4500</leader></record>',
            status                  => 'imported',
            biblionumber            => $biblio->biblionumber,
        }
    );
    $t->post_ok("$base/reports/$report_id/cover-image" => json => {})->status_is(200)
        ->json_is('/attached' => 1);
    is( $biblio->cover_images->search( { itemnumber => undef } )->count, 1, 'REST endpoint attached cover' );

    my ( $ro, $ro_host ) = build_patron(
        { permissions => [ map { { module => $edit_bit, subpermission => $_ } } qw(aicat_read aicat_useai) ] }
    );
    my $ro_t = Test::Mojo->new('Koha::REST::V1');
    my $ro_base = $ro_host . '/api/v1/contrib/aicataloguer';
    $ro_t->post_ok("$ro_base/reports/$report_id/cover-image" => json => {})->status_is(403);
};

$schema->storage->txn_rollback;

done_testing();
