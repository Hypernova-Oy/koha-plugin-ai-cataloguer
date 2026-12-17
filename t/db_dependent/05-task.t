#!/usr/bin/env perl

# This file is part of Koha.

BEGIN {
    $ENV{VERBOSE} = 1;
    $ENV{KOHA_PLUGIN_DEV_MODE} = 1;
}

use Modern::Perl;
use utf8;

use Test::More;
use C4::Context;
use Koha::Database;
use Koha::BackgroundJobs;

use Koha::Plugin::Fi::Hypernova::AICataloguer;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Config;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Task;
use Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient;
BEGIN { *Store:: = *Koha::Plugin::Fi::Hypernova::AICataloguer::Store::; }

my $Config     = 'Koha::Plugin::Fi::Hypernova::AICataloguer::Config';
my $Cataloguer = 'Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer';
my $Task       = 'Koha::Plugin::Fi::Hypernova::AICataloguer::Task';

my $schema = Koha::Database->schema;

# Ensure the plugin tables exist before starting a transaction.
Koha::Plugin::Fi::Hypernova::AICataloguer->new();

$schema->storage->txn_begin;

# Dummy config so catalogue_packages does not die on the config check.
$Config->set(
    { ai_base_url => 'http://mock.test', ai_model => 'mock-model', ai_batch_size => 10 }
);

sub _mock_impl {
    my ($calls) = @_;
    return sub {
        my ( $class, $args ) = @_;
        push @$calls, $args;
        my $messages = $args->{messages};
        my $n        = scalar(@$messages) - 1;    # subtract the system message
        my @sections;
        for my $i ( 1 .. $n ) {
            push @sections,
                "AI notes $i\n-----\n"
                . '<record xmlns="http://www.loc.gov/MARC21/slim">'
                . '<leader>00000nam a2200000 a 4500</leader>'
                . '<controlfield tag="001">MOCK' . $i . '</controlfield>'
                . '</record>';
        }
        return join( "\n=====\n", @sections );
    };
}

sub _create_package {
    my ( $batch_id, $desc ) = @_;
    my $pid = Store::create_package(
        { aicat_prompt_batch_id => $batch_id, description => $desc, itemtype => 'BOOK', status => 'new', created_by => 0 }
    );
    Store::create_image(
        { aicat_prompt_package_id => $pid, part => 'Cover', mime_type => 'image/png', data => 'fake', sort_order => 0 }
    );
    return $pid;
}

subtest 'AI batching: catalogue_packages sends N packages in one AI call' => sub {
    my $batch_id = Store::create_batch( { status => 'open', created_by => 0 } );
    my @ids = map { _create_package( $batch_id, "book $_" ) } ( 1 .. 3 );

    my $calls = [];
    local *Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient::catalogue = _mock_impl($calls);

    my $results = $Cataloguer->catalogue_packages( \@ids );

    is( scalar @$calls, 1, 'AI called exactly once for the batch' );
    is( scalar @{ $calls->[0]{messages} }, 4, 'system + 3 user messages' );
    is( scalar @$results, 3, 'three results returned' );
    ok( ( grep { $_->{ok} } @$results ) == 3, 'all three succeeded' );

    for my $id (@ids) {
        is( Store::get_package($id)->{status}, 'done', "package $id done" );
        ok( Store::latest_report_for_package($id), "report created for $id" );
    }
};

subtest 'Task processes a batch and finishes the job' => sub {
    my $batch_id = Store::create_batch( { status => 'open', created_by => 0, ai_batch_size => 5 } );
    my @ids = map { _create_package( $batch_id, "book $_" ) } ( 1 .. 2 );

    my $calls = [];
    local *Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient::catalogue = _mock_impl($calls);

    my $job_id = $Task->new->enqueue(
        { size => scalar @ids, aicat_prompt_batch_id => $batch_id }
    );
    Store::commit_batch( $batch_id, $job_id );

    my $job = Koha::BackgroundJobs->find($job_id);
    ok( $job, 'job found' );
    is( $job->status, 'new', 'job starts as new' );

    $job->process( {} );

    my $finished = Koha::BackgroundJobs->find($job_id);
    is( $finished->status, 'finished', 'job finished' );
    is( scalar @$calls, 1, 'AI called once' );

    for my $id (@ids) {
        is( Store::get_package($id)->{status}, 'done', "package $id done" );
    }
};

subtest 'catalogue_packages captures AI garbage as warnings' => sub {
    my $batch_id = Store::create_batch( { status => 'open', created_by => 0 } );
    my $pkg_id   = _create_package( $batch_id, 'garbage book' );

    my $calls = [];
    local *Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient::catalogue = sub {
        my ( $class, $args ) = @_;
        push @$calls, $args;
        return "notes here\n<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<collection></collection>\n"
            . '<record xmlns="http://www.loc.gov/MARC21/slim"><leader>00000nam a2200000 a 4500</leader><controlfield tag="001">G1</controlfield></record>';
    };

    my $results = $Cataloguer->catalogue_packages( [$pkg_id] );
    ok( $results->[0]{ok}, 'catalogued' );

    my $rep = Store::latest_report_for_package($pkg_id);
    ok( $rep, 'report created' );
    is( $rep->{ai_notes}, 'notes here', 'notes clean' );
    like( $rep->{warnings}, qr/<\?xml/, 'XML prolog captured in warnings' );
    like( $rep->{warnings}, qr/<collection>/, 'collection captured in warnings' );
};

subtest 'Task processes more packages than one AI batch chunk' => sub {
    my $batch_id = Store::create_batch( { status => 'open', created_by => 0, ai_batch_size => 2 } );
    my @ids = map { _create_package( $batch_id, "chunk book $_" ) } ( 1 .. 3 );

    my $calls = [];
    local *Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient::catalogue = _mock_impl($calls);

    my $job_id = $Task->new->enqueue( { size => scalar @ids, aicat_prompt_batch_id => $batch_id } );
    Store::commit_batch( $batch_id, $job_id );
    Koha::BackgroundJobs->find($job_id)->process( {} );

    is( scalar @$calls, 2, 'two AI calls for 3 packages at batch size 2' );
    for my $id (@ids) {
        is( Store::get_package($id)->{status}, 'done', "package $id done" );
    }
};

$schema->storage->txn_rollback;

done_testing();
