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
use Time::Local qw(timegm);
use C4::Context;
use Koha::Database;

use t::lib::TestBuilder;
use t::lib::Mocks;
use t::db_dependent::Util qw(build_patron);

use Koha::Plugin::Fi::Hypernova::AICataloguer;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Config;
use Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Usage;
BEGIN { *Store:: = *Koha::Plugin::Fi::Hypernova::AICataloguer::Store::; }

my $Config     = 'Koha::Plugin::Fi::Hypernova::AICataloguer::Config';
my $AIClient   = 'Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient';
my $Cataloguer = 'Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer';
my $Usage      = 'Koha::Plugin::Fi::Hypernova::AICataloguer::Usage';

my $schema  = Koha::Database->schema;
my $builder = t::lib::TestBuilder->new;
$t::db_dependent::Util::builder = $builder;

Koha::Plugin::Fi::Hypernova::AICataloguer->new();

$schema->storage->txn_begin;

my $t = Test::Mojo->new('Koha::REST::V1');
t::lib::Mocks::mock_preference( 'RESTBasicAuth', 1 );

sub _create_package {
    my ( $batch_id, $desc ) = @_;
    my $pid = Store::create_package(
        { aicat_prompt_batch_id => $batch_id, description => $desc, itemtype => 'BK', status => 'new', created_by => 0 }
    );
    Store::create_image(
        { aicat_prompt_package_id => $pid, part => 'Cover', mime_type => 'image/png', data => 'fake', sort_order => 0 }
    );
    return $pid;
}

subtest 'Pricing, peak hours and cost arithmetic' => sub {
    my $thursday_0200_utc = timegm( 0, 0, 2, 17, 11, 2026 );
    my $thursday_0500_utc = timegm( 0, 0, 5, 17, 11, 2026 );
    my $saturday_0200_utc = timegm( 0, 0, 2, 19, 11, 2026 );

    ok( $Usage->is_peak_time($thursday_0200_utc), 'Thursday 02:00 UTC is peak' );
    ok( !$Usage->is_peak_time($thursday_0500_utc), 'Thursday 05:00 UTC is off-peak' );
    ok( !$Usage->is_peak_time($saturday_0200_utc), 'Saturday 02:00 UTC is off-peak' );

    my $peak = $Usage->pricing_for( 'deepseek-flash', { %{ $Config->get } }, $thursday_0200_utc );
    is( $peak->{currency}, 'USD', 'DeepSeek pricing currency is USD' );
    is( $peak->{rates}{cache_miss}, 0.30, 'peak cache miss rate' );

    my $off = $Usage->pricing_for( 'deepseek-flash', { %{ $Config->get } }, $thursday_0500_utc );
    is( $off->{rates}{cache_miss}, 0.15, 'off-peak cache miss rate' );

    my %tokens = ( cached_tokens => 100_000, cache_miss_tokens => 200_000, completion_tokens => 50_000 );
    my $cost = $Usage->calculate_cost( $peak->{rates}, \%tokens );
    is( sprintf( '%.6f', $cost ), '0.120600', 'cost calculation matches published rates' );

    my $override = $Usage->pricing_for(
        'my-custom-model',
        { %{ $Config->get }, ai_cost_currency => 'EUR', ai_price_cache_hit => '1', ai_price_cache_miss => '2', ai_price_output => '3' },
        $thursday_0200_utc
    );
    is( $override->{currency}, 'EUR', 'config override currency' );
    is( $override->{rates}{cache_miss}, 2, 'config override rate' );
};

subtest 'Provider cost extraction' => sub {
    my ( $cost, $currency ) = $AIClient->extract_cost(
        { usage => { cost => '0.0123', currency => 'usd', prompt_tokens => 10 } }
    );
    is( $cost, 0.0123, 'usage.cost extracted' );
    is( $currency, 'USD', 'usage.currency extracted' );

    ( $cost, $currency ) = $AIClient->extract_cost(
        { usage => { prompt_tokens => 10 }, meta => { usage => { usd_spent => 0.06 } } }
    );
    is( $cost, 0.06, 'meta.usage.usd_spent extracted' );
    is( $currency, 'USD', 'usd_spent defaults to USD' );

    ( $cost, $currency ) = $AIClient->extract_cost( { usage => { prompt_tokens => 10 } } );
    ok( !defined $cost && !defined $currency, 'no cost when provider does not expose it' );
};

subtest 'Cataloguer records call usage and allocates to packages' => sub {
    $Config->set(
        {
            ai_base_url      => 'http://mock.test/v1',
            ai_api_key       => '',
            ai_model         => 'deepseek-flash',
            ai_batch_size    => 10,
            ai_cost_currency => 'USD',
        }
    );

    my $batch_id = Store::create_batch( { status => 'queued', ai_batch_size => 10, created_by => 0 } );
    my $pkg1     = _create_package( $batch_id, 'book one' );
    my $pkg2     = _create_package( $batch_id, 'book two' );
    my $off_peak = timegm( 0, 0, 5, 17, 11, 2026 );    # Thursday 05:00 UTC

    my $calls = 0;
    local *Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient::catalogue = sub {
        my ( $class, $args ) = @_;
        $calls++;
        my @sections;
        for my $i ( 1 .. 2 ) {
            push @sections,
                "AI notes $i\n-----\n"
                . '<record xmlns="http://www.loc.gov/MARC21/slim">'
                . '<leader>00000nam a2200000 a 4500</leader>'
                . "<controlfield tag=\"001\">USAGE$i</controlfield>"
                . '</record>';
        }
        return {
            content     => join( "\n=====\n", @sections ),
            model       => 'deepseek-flash',
            created     => $off_peak,
            response_id => 'resp-1',
            usage       => {
                prompt_tokens             => 1000,
                completion_tokens         => 200,
                total_tokens              => 1200,
                prompt_cache_hit_tokens   => 200,
                prompt_cache_miss_tokens  => 800,
                prompt_tokens_details     => { cached_tokens => 200 },
                completion_tokens_details => { reasoning_tokens => 50 },
            },
        };
    };

    my $results = $Cataloguer->catalogue_packages( [ $pkg1, $pkg2 ] );
    is( $calls, 1, 'one AI call made' );
    ok( ( grep { $_->{ok} } @$results ) == 2, 'both packages catalogued' );

    my $usages = Store::list_ai_usages_for_batch($batch_id);
    is( scalar @$usages, 1, 'one usage record stored' );
    my $u = $usages->[0];
    is( $u->{package_count}, 2, 'package count' );
    is( $u->{prompt_tokens}, 1000, 'prompt tokens stored' );
    is( $u->{completion_tokens}, 200, 'completion tokens stored' );
    is( $u->{total_tokens}, 1200, 'total tokens stored' );
    is( $u->{cached_tokens}, 200, 'cached tokens stored' );
    is( $u->{cache_miss_tokens}, 800, 'cache miss tokens stored' );
    is( $u->{reasoning_tokens}, 50, 'reasoning tokens stored' );
    is( $u->{model}, 'deepseek-flash', 'model stored' );
    is( $u->{currency}, 'USD', 'currency resolved' );
    is( $u->{cost_source}, 'pricing', 'cost source pricing' );
    is( sprintf( '%.7f', $u->{cost} ), '0.0002406', 'off-peak cost computed' );

    my $pkg_usage = Store::usage_summary_for_package($pkg1);
    is( $pkg_usage->{calls}, 1, 'package usage call count' );
    is( sprintf( '%.7f', $pkg_usage->{total_cost} ), '0.0001203', 'package cost is half the call cost' );
    is( $pkg_usage->{total_tokens}, 600, 'package tokens allocated evenly' );

    my $batch_usage = Store::usage_summary_for_batch($batch_id);
    is( $batch_usage->{calls}, 1, 'batch call count' );
    is( sprintf( '%.7f', $batch_usage->{total_cost} ), '0.0002406', 'batch total cost' );
    is( $batch_usage->{total_tokens}, 1200, 'batch total tokens' );

    my $summaries = Store::usage_summaries_for_packages( [ $pkg1, $pkg2 ] );
    is( $summaries->{$pkg1}{total_tokens}, 600, 'list summary for pkg1' );
    is( $summaries->{$pkg2}{total_tokens}, 600, 'list summary for pkg2' );

    my $batch_summaries = Store::usage_summaries_for_batches( [$batch_id] );
    is( $batch_summaries->{$batch_id}{calls}, 1, 'batched summary call count' );
    is( $batch_summaries->{$batch_id}{total_tokens}, 1200, 'batched summary tokens' );
};

subtest 'Provider-reported cost is used directly' => sub {
    $Config->set( { ai_base_url => 'http://mock.test/v1', ai_model => 'custom-provider', ai_cost_currency => '' } );
    my $batch_id = Store::create_batch( { status => 'queued', created_by => 0 } );
    my $pkg_id   = _create_package( $batch_id, 'provider cost book' );

    my $usage_id = $Usage->record_ai_call(
        {
            response => {
                model             => 'custom-provider',
                provider_cost     => 0.42,
                provider_currency => 'EUR',
                usage             => { prompt_tokens => 100, completion_tokens => 50, total_tokens => 150 },
            },
            packages => [ Store::get_package($pkg_id) ],
            config   => $Config->get,
        }
    );
    ok( $usage_id, 'usage recorded' );
    my $u = Store::list_ai_usages_for_batch($batch_id)->[0];
    is( 0 + $u->{cost}, 0.42, 'provider cost stored directly' );
    is( $u->{currency}, 'EUR', 'provider currency stored directly' );
    is( $u->{cost_source}, 'api', 'cost source api' );
};

subtest 'REST endpoints expose usage summaries and breakdowns' => sub {
    my ($editcatalogue_bit) = C4::Context->dbh->selectrow_array(
        'SELECT bit FROM userflags WHERE flag = ?', undef, 'editcatalogue'
    );
    my ( $patron, $host ) = build_patron(
        {
            permissions => [
                map { { module => $editcatalogue_bit, subpermission => $_ } }
                    qw(aicat_read aicat_create aicat_useai aicat_delete)
            ]
        }
    );
    my $base = $host . '/api/v1/contrib/aicataloguer';

    my $batch_id = Store::create_batch( { status => 'finished', created_by => 0 } );
    my $pkg_id   = _create_package( $batch_id, 'rest usage book' );
    $Usage->record_ai_call(
        {
            response => {
                model         => 'deepseek-flash',
                provider_cost => 0.5,
                provider_currency => 'USD',
                usage         => { prompt_tokens => 80, completion_tokens => 20, total_tokens => 100 },
            },
            packages => [ Store::get_package($pkg_id) ],
            config   => { %{ $Config->get }, ai_cost_currency => 'USD' },
        }
    );

    $t->get_ok("$base/prompt-batches/$batch_id")->status_is(200)
        ->json_is( '/ai_usage/calls' => 1 )
        ->json_is( '/ai_usage/currency' => 'USD' )
        ->json_has('/ai_usages/0/aicat_ai_usage_id');
    is( 0 + $t->tx->res->json->{ai_usage}{total_cost}, 0.5, 'batch REST total cost' );

    $t->get_ok("$base/prompt-packages/$pkg_id")->status_is(200)
        ->json_is( '/ai_usage/calls' => 1 )
        ->json_has('/ai_usages/0/aicat_ai_usage_id');
    is( 0 + $t->tx->res->json->{ai_usage}{total_cost}, 0.5, 'package REST total cost' );
    is( 0 + $t->tx->res->json->{batch_ai_usage}{total_cost}, 0.5, 'batch total visible from package' );

    $t->get_ok("$base/prompt-packages?aicat_prompt_batch_id=$batch_id")->status_is(200);
    is( 0 + $t->tx->res->json->[0]{ai_usage}{total_cost}, 0.5, 'package list includes usage summary' );

    my $pkg2 = _create_package( $batch_id, 'second page book' );
    my $pkg3 = _create_package( $batch_id, 'third page book' );
    $t->get_ok("$base/prompt-packages?aicat_prompt_batch_id=$batch_id&limit=1&offset=0")->status_is(200);
    is( scalar @{ $t->tx->res->json }, 1, 'limit=1 returns one package' );
    is( $t->tx->res->json->[0]{aicat_prompt_package_id}, $pkg3, 'offset=0 returns newest package' );
    $t->get_ok("$base/prompt-packages?aicat_prompt_batch_id=$batch_id&limit=1&offset=1")->status_is(200);
    is( $t->tx->res->json->[0]{aicat_prompt_package_id}, $pkg2, 'offset=1 returns the middle package' );

    $t->get_ok("$base/prompt-packages/$pkg2")->status_is(200);
    my $nav = $t->tx->res->json;
    is( $nav->{prev_package_id}, $pkg_id, 'prev_package_id points to previous package in batch' );
    is( $nav->{next_package_id}, $pkg3, 'next_package_id points to next package in batch' );
    $t->get_ok("$base/prompt-packages/$pkg_id")->status_is(200);
    ok( !$t->tx->res->json->{prev_package_id}, 'first package has no previous package' );
    is( $t->tx->res->json->{next_package_id}, $pkg2, 'first package next points to second' );
    $t->get_ok("$base/prompt-packages/$pkg3")->status_is(200);
    ok( !$t->tx->res->json->{next_package_id}, 'last package has no next package' );

    $t->get_ok("$base/prompt-batches")->status_is(200);
};

$schema->storage->txn_rollback;

done_testing();
