package Koha::Plugin::Fi::Hypernova::AICataloguer::Usage;

# Copyright 2026 Hypernova Oy
#
# AI usage and cost accounting for chat/completions calls.

use Modern::Perl;

use JSON qw(encode_json);

use C4::Context;

use Koha::Plugin::Fi::Hypernova::AICataloguer::Config;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;
use Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient;

# Published DeepSeek prices per 1M tokens (USD). Off-peak is half of peak.
# Peak hours: 01:00-04:00 and 06:00-10:00 UTC, Monday-Friday.
my %BUILTIN_PRICES = (
    'deepseek-flash' => {
        currency => 'USD',
        peak     => { cache_hit => 0.006, cache_miss => 0.30, output => 1.20 },
        off_peak => { cache_hit => 0.003, cache_miss => 0.15, output => 0.60 },
    },
    'deepseek-v4-flash' => {
        currency => 'USD',
        peak     => { cache_hit => 0.006, cache_miss => 0.30, output => 1.20 },
        off_peak => { cache_hit => 0.003, cache_miss => 0.15, output => 0.60 },
    },
    'deepseek-v4-flash-vision-exp' => {
        currency => 'USD',
        peak     => { cache_hit => 0.006, cache_miss => 0.30, output => 1.20 },
        off_peak => { cache_hit => 0.003, cache_miss => 0.15, output => 0.60 },
    },
    'deepseek-v4-pro' => {
        currency => 'USD',
        peak     => { cache_hit => 0.044, cache_miss => 1.32, output => 3.96 },
        off_peak => { cache_hit => 0.022, cache_miss => 0.66, output => 1.98 },
    },
);

=head2 record_ai_call

Record one AI HTTP request's token usage, cost and per-package allocation.
Returns the new aicat_ai_usage_id, or undef when the response carries no usage.

=cut

sub record_ai_call {
    my ( $class, $args ) = @_;

    my $response = $args->{response};
    return unless ref($response) eq 'HASH';

    my $usage = ref( $response->{usage} ) eq 'HASH' ? $response->{usage} : {};
    my $provider_cost = $response->{provider_cost};
    return unless %$usage || defined $provider_cost;

    my $config = $args->{config} // Koha::Plugin::Fi::Hypernova::AICataloguer::Config->get;
    my @packages = @{ $args->{packages} // [] };
    my $model    = $response->{model} // $args->{model} // $config->{ai_model};
    my $created  = $response->{created};

    my %tokens = $class->normalize_tokens($usage);

    my ( $cost, $currency, $source );
    if ( defined $provider_cost ) {
        $cost     = 0 + $provider_cost;
        $currency = uc( $response->{provider_currency} // 'USD' );
        $source   = 'api';
    }
    else {
        my $pricing = $class->pricing_for( $model, $config, $created );
        my $target  = $class->target_currency( $config, $args );
        if ($pricing) {
            my $price_cost = $class->calculate_cost( $pricing->{rates}, \%tokens );
            ( $cost, $currency ) = $class->convert_currency(
                $price_cost, $pricing->{currency}, $target
            );
            $source = 'pricing';
        }
        else {
            $currency = $target;
            $source   = 'unknown';
        }
    }

    my $batch_id = $args->{batch_id};
    for my $p (@packages) {
        if ( !defined $batch_id && defined $p->{aicat_prompt_batch_id} ) {
            $batch_id = $p->{aicat_prompt_batch_id};
            last;
        }
    }

    my $raw = eval {
        encode_json(
            {
                usage           => $usage,
                meta            => $response->{meta},
                provider_cost   => $provider_cost,
                provider_currency => $response->{provider_currency},
                created         => $created,
            }
        );
    } // '';

    my $usage_id = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::create_ai_usage(
        {
            aicat_prompt_batch_id => $batch_id,
            job_id                => $args->{job_id},
            model                 => $model,
            response_id           => $response->{response_id},
            package_count         => scalar @packages,
            prompt_tokens         => $tokens{prompt_tokens},
            completion_tokens     => $tokens{completion_tokens},
            total_tokens          => $tokens{total_tokens},
            cached_tokens         => $tokens{cached_tokens},
            cache_miss_tokens     => $tokens{cache_miss_tokens},
            reasoning_tokens      => $tokens{reasoning_tokens},
            cost                  => $cost,
            currency              => $currency,
            cost_source           => $source,
            raw_usage             => $raw,
        }
    );

    my @package_ids = map { $_->{aicat_prompt_package_id} } @packages;
    $class->allocate_to_packages( $usage_id, \@package_ids, $cost, \%tokens ) if @package_ids;

    return $usage_id;
}

=head2 normalize_tokens

Normalise provider-specific usage token fields.

=cut

sub normalize_tokens {
    my ( $class, $usage ) = @_;

    my $prompt = int( $usage->{prompt_tokens} // 0 );
    my $completion = int( $usage->{completion_tokens} // 0 );
    my $total = int( $usage->{total_tokens} // ( $prompt + $completion ) );

    my $cached = $usage->{prompt_cache_hit_tokens}
        // $usage->{prompt_tokens_details}{cached_tokens}
        // 0;
    $cached = int($cached);
    my $miss = $usage->{prompt_cache_miss_tokens} // ( $prompt - $cached );
    $miss = int($miss);
    $miss = 0 if $miss < 0;

    my $reasoning = $usage->{completion_tokens_details}{reasoning_tokens} // 0;
    $reasoning = int($reasoning);

    return (
        prompt_tokens     => $prompt,
        completion_tokens => $completion,
        total_tokens      => $total,
        cached_tokens     => $cached,
        cache_miss_tokens => $miss,
        reasoning_tokens  => $reasoning,
    );
}

=head2 pricing_for

Return pricing rates for a model. Explicit config prices override built-in
prices. Returns undef when no pricing is known.

=cut

sub pricing_for {
    my ( $class, $model, $config, $created ) = @_;

    $model //= '';
    my $normalized = lc($model);
    $normalized =~ s{^.*/}{};
    my $builtin = $BUILTIN_PRICES{$normalized};

    my ( $override_hit, $override_miss, $override_out );
    if ( defined $config ) {
        for my $key (qw(ai_price_cache_hit ai_price_cache_miss ai_price_output)) {
            my $v = $config->{$key};
            next unless defined $v && $v =~ /^\d+(?:\.\d+)?$/;
            if    ( $key eq 'ai_price_cache_hit' )  { $override_hit  = 0 + $v }
            elsif ( $key eq 'ai_price_cache_miss' ) { $override_miss = 0 + $v }
            else                                    { $override_out  = 0 + $v }
        }
    }

    if ( defined $override_hit || defined $override_miss || defined $override_out ) {
        my $currency = uc( $config->{ai_cost_currency} // '' );
        $currency = 'USD' unless $currency =~ /^[A-Z]{3}$/;
        return {
            currency => $currency,
            rates    => {
                cache_hit  => $override_hit  // ( $builtin ? $builtin->{off_peak}{cache_hit}  : 0 ),
                cache_miss => $override_miss // ( $builtin ? $builtin->{off_peak}{cache_miss} : 0 ),
                output     => $override_out  // ( $builtin ? $builtin->{off_peak}{output}     : 0 ),
            },
        };
    }

    return unless $builtin;

    my $peak = $class->is_peak_time($created) ? 'peak' : 'off_peak';
    return {
        currency => $builtin->{currency},
        rates    => { %{ $builtin->{$peak} } },
    };
}

=head2 is_peak_time

DeepSeek peak hours are 01:00-04:00 and 06:00-10:00 UTC, Monday-Friday.

=cut

sub is_peak_time {
    my ( $class, $timestamp ) = @_;

    my $t = ( defined $timestamp && $timestamp =~ /^\d+$/ ) ? int($timestamp) : time();
    my ( undef, undef, $hour, undef, undef, undef, $wday ) = gmtime($t);
    return 0 if $wday == 0 || $wday == 6;
    return ( ( $hour >= 1 && $hour < 4 ) || ( $hour >= 6 && $hour < 10 ) ) ? 1 : 0;
}

=head2 calculate_cost

Compute cost from rates (per 1M tokens) and normalized tokens.

=cut

sub calculate_cost {
    my ( $class, $rates, $tokens ) = @_;

    my $hit    = $tokens->{cached_tokens}     // 0;
    my $miss   = $tokens->{cache_miss_tokens} // 0;
    my $output = $tokens->{completion_tokens} // 0;

    my $cost = (
          $hit    * ( $rates->{cache_hit}  // 0 )
        + $miss   * ( $rates->{cache_miss} // 0 )
        + $output * ( $rates->{output}     // 0 )
    ) / 1_000_000;

    return $cost;
}

=head2 target_currency

Resolve display currency:
- explicit ai_cost_currency config;
- otherwise currency exposed by the provider balance API (preferring Koha's
  base currency if multiple are exposed);
- otherwise Koha's base currency (currency where rate = 1).

=cut

sub target_currency {
    my ( $class, $config, $args ) = @_;

    if ( defined $config->{ai_cost_currency} && $config->{ai_cost_currency} =~ /^[A-Za-z]{3}$/ ) {
        return uc( $config->{ai_cost_currency} );
    }

    my $api_currency = Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient->balance_currency(
        {
            base_url => $args->{base_url},
            api_key  => $args->{api_key},
        }
    );
    return uc($api_currency) if $api_currency;

    return uc( Koha::Plugin::Fi::Hypernova::AICataloguer::Config->base_currency() );
}

=head2 convert_currency

Convert an amount between currencies using Koha's currency table. If rates are
missing, returns the amount in the source currency unchanged.

=cut

sub convert_currency {
    my ( $class, $amount, $from, $to ) = @_;

    return ( $amount, $from ) unless defined $amount;
    $from = uc( $from // '' );
    $to   = uc( $to   // '' );
    return ( $amount, $from ) if !$from || !$to || $from eq $to;

    my $dbh = C4::Context->dbh;
    my $rows = $dbh->selectall_arrayref(
        'SELECT currency, rate FROM currency WHERE UPPER(currency) IN (?, ?)',
        { Slice => {} }, $from, $to
    );
    my %rate = map { uc( $_->{currency} ) => $_->{rate} } @$rows;
    if ( $rate{$from} && $rate{$to} && $rate{$from} > 0 && $rate{$to} > 0 ) {
        return ( $amount * $rate{$to} / $rate{$from}, $to );
    }
    return ( $amount, $from );
}

=head2 allocate_to_packages

Split a call's cost and tokens across the packages in the AI batch.

=cut

sub allocate_to_packages {
    my ( $class, $usage_id, $package_ids, $cost, $tokens ) = @_;

    my $n = scalar @$package_ids;
    return unless $n;

    my $allocated_cost = defined $cost ? $cost / $n : undef;
    my %base;
    my %remainder;
    for my $field (qw(prompt_tokens completion_tokens total_tokens)) {
        my $total = $tokens->{$field} // 0;
        $base{$field}      = int( $total / $n );
        $remainder{$field} = $total - $base{$field} * $n;
    }

    for my $i ( 0 .. $#{$package_ids} ) {
        my %counts;
        for my $field (qw(prompt_tokens completion_tokens total_tokens)) {
            $counts{$field} = $base{$field} + ( $i < $remainder{$field} ? 1 : 0 );
        }
        Koha::Plugin::Fi::Hypernova::AICataloguer::Store::create_ai_usage_package(
            {
                aicat_ai_usage_id       => $usage_id,
                aicat_prompt_package_id => $package_ids->[$i],
                allocated_cost          => $allocated_cost,
                allocated_prompt_tokens => $counts{prompt_tokens},
                allocated_completion_tokens => $counts{completion_tokens},
                allocated_total_tokens  => $counts{total_tokens},
            }
        );
    }
}

1;
