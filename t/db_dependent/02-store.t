#!/usr/bin/env perl

# This file is part of Koha.

BEGIN { $ENV{KOHA_PLUGIN_DEV_MODE} = 1; }

use Modern::Perl;
use utf8;

use Test::More;
use C4::Context;

use Koha::Plugin::Fi::Hypernova::AICataloguer;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;
BEGIN { *Store:: = *Koha::Plugin::Fi::Hypernova::AICataloguer::Store::; }

# Ensure the plugin tables exist.
Koha::Plugin::Fi::Hypernova::AICataloguer->new();

my $dbh = C4::Context->dbh;
$dbh->begin_work;

subtest 'batch CRUD' => sub {
    my $id = Store::create_batch( { status => 'open', ai_batch_size => 10, created_by => 0 } );
    ok( $id > 0, 'batch created' );

    my $batch = Store::get_batch($id);
    is( $batch->{status}, 'open', 'status' );
    is( $batch->{ai_batch_size}, 10, 'ai_batch_size' );

    Store::update_batch( $id, { status => 'queued' } );
    is( Store::get_batch($id)->{status}, 'queued', 'batch updated' );

    my $batches = Store::list_batches();
    ok( ( grep { $_->{aicat_prompt_batch_id} == $id } @$batches ), 'batch listed' );

    Store::commit_batch( $id, 123 );
    is( Store::get_batch($id)->{status}, 'queued', 'committed status' );
    is( Store::get_batch($id)->{job_id},  123, 'job id stored' );
};

subtest 'package + image + report CRUD' => sub {
    my $batch_id = Store::create_batch( { status => 'open', created_by => 0 } );

    my $pkg_id = Store::create_package(
        { aicat_prompt_batch_id => $batch_id, description => 'A book', itemtype => 'BOOK', status => 'new', created_by => 0 }
    );
    ok( $pkg_id > 0, 'package created' );
    is( Store::get_package($pkg_id)->{itemtype}, 'BOOK', 'itemtype' );

    my $img_id = Store::create_image(
        { aicat_prompt_package_id => $pkg_id, part => 'COVER', mime_type => 'image/png', data => 'fake-binary', sort_order => 0 }
    );
    ok( $img_id > 0, 'image created' );
    is( scalar @{ Store::list_images($pkg_id) }, 1, 'one image' );
    is( Store::get_image($img_id)->{part}, 'COVER', 'image part' );

    my $rep_id = Store::create_report(
        { aicat_prompt_package_id => $pkg_id, ai_notes => 'notes', marcxml => '<record/>', status => 'draft' }
    );
    ok( $rep_id > 0, 'report created' );
    is( Store::latest_report_for_package($pkg_id)->{ai_notes}, 'notes', 'report notes' );
    is( Store::get_report($rep_id)->{status}, 'draft', 'report status' );

    Store::update_report( $rep_id, { status => 'imported', biblionumber => 99 } );
    is( Store::get_report($rep_id)->{biblionumber}, 99, 'report updated' );

    Store::update_package( $pkg_id, { status => 'done' } );
    is( Store::get_package($pkg_id)->{status}, 'done', 'package updated' );

    my $list = Store::list_packages( { aicat_prompt_batch_id => $batch_id } );
    is( scalar @$list, 1, 'package listed by batch' );

    my $done = Store::list_packages( { status => 'done' } );
    ok( ( grep { $_->{aicat_prompt_package_id} == $pkg_id } @$done ), 'package filtered by status' );

    Store::update_package( $pkg_id, { status => 'new' } );
    my $pending = Store::pending_packages_in_batch($batch_id);
    is( scalar @$pending, 1, 'pending package found' );

    Store::delete_package($pkg_id);
    is( Store::get_package($pkg_id), undef, 'package deleted' );
    is( scalar @{ Store::list_images($pkg_id) }, 0, 'images cascaded' );
    is( Store::latest_report_for_package($pkg_id), undef, 'reports cascaded' );
};

subtest 'prompt CRUD' => sub {
    Store::save_prompt( 'T', 'Title', 'the prompt' );
    is( Store::get_prompt('T')->{prompt}, 'the prompt', 'prompt stored' );
    my $list = Store::list_prompts();
    ok( ( grep { $_->{prompt_code} eq 'T' } @$list ), 'prompt listed' );
    Store::delete_prompt('T');
    is( Store::get_prompt('T'), undef, 'prompt deleted' );
};

$dbh->rollback;

done_testing();
