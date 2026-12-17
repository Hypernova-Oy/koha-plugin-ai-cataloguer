package Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient;

# Copyright 2026 Hypernova Oy

use Modern::Perl;

use Mojo::UserAgent;
use Mojo::JSON qw(encode_json decode_json);
use MIME::Base64 qw(encode_base64);
use Try::Tiny;

use Koha::Plugin::Fi::Hypernova::AICataloguer::Config;

my %BALANCE_CURRENCY_CACHE;

=head2 catalogue

Send an OpenAI-compatible chat/completions request.

Returns a hashref:
  {
    content          => assistant content string,
    usage            => API usage hashref (when provided),
    meta             => API meta hashref (when provided),
    created          => response timestamp,
    model            => model name reported by the API,
    response_id      => response id,
    provider_cost    => numeric cost when the API exposes one,
    provider_currency => currency of provider_cost,
  }

=cut

sub catalogue {
    my ( $class, $args ) = @_;

    my $base_url = $args->{base_url};
    my $api_key  = $args->{api_key};
    my $model    = $args->{model};
    my $messages = $args->{messages};

    die "AI base URL is not configured\n" unless $base_url;
    die "AI model is not configured\n"    unless $model;

    $base_url =~ s{/\z}{};
    my $url = $base_url . '/chat/completions';

    my %headers = ( 'Content-Type' => 'application/json' );
    $headers{Authorization} = "Bearer $api_key" if $api_key;

    my $ua = Mojo::UserAgent->new;
    $ua->connect_timeout(30);
    $ua->inactivity_timeout(900);    # allow long generations

    my $body = encode_json( { model => $model, messages => $messages } );

    my $tx = $ua->post( $url, \%headers, $body );

    my $res = $tx->res;
    if ( $res && $res->is_success ) {
        my $decoded;
        try {
            $decoded = decode_json( $res->body );
        }
        catch {
            my $b = defined $res->body ? substr( $res->body, 0, 500 ) : '(no body)';
            die "AI returned a non-JSON response: $_\nBody: $b\n";
        };
        my $content = $decoded->{choices}[0]{message}{content};
        die "AI response missing content\n" unless defined $content && length $content;

        my ( $provider_cost, $provider_currency ) = $class->extract_cost($decoded);
        my %result = (
            content => $content,
            usage   => $decoded->{usage},
            meta    => $decoded->{meta},
            created => $decoded->{created},
            model   => $decoded->{model},
            response_id => $decoded->{id},
            provider_cost     => $provider_cost,
            provider_currency => $provider_currency,
        );
        return \%result;
    }

    my ( $err, $code ) = $tx->error;
    my $detail = ref($err) ? ( $err->{message} // 'unknown error' ) : ( $err // 'unknown error' );
    my $resbody = $res ? $res->body : '';
    $detail .= ' | body: ' . substr( $resbody, 0, 500 ) if $resbody;
    die "AI request failed (HTTP $code): $detail\n";
}

=head2 extract_cost

Extract provider-reported cost and currency from an OpenAI-compatible response.
Supports common response extensions (usage.cost/currency, meta.usage.usd_spent,
etc.). Returns ($cost, $currency); both undef when not exposed.

=cut

sub extract_cost {
    my ( $class, $decoded ) = @_;

    return unless ref($decoded) eq 'HASH';

    my $usage = ref( $decoded->{usage} ) eq 'HASH' ? $decoded->{usage} : {};
    my $meta  = ref( $decoded->{meta} )  eq 'HASH' ? $decoded->{meta}  : {};
    my $meta_usage = ref( $meta->{usage} ) eq 'HASH' ? $meta->{usage} : {};

    my $currency = $class->_find_currency($decoded);

    my $cost;
    for my $field ( $usage->{cost}, $usage->{total_cost}, $usage->{cost_total},
        $meta_usage->{cost}, $decoded->{cost}, $decoded->{total_cost} )
    {
        if ( defined $field && $field =~ /^\d+(?:\.\d+)?$/ ) {
            $cost = 0 + $field;
            last;
        }
    }
    if ( !defined $cost && defined $meta_usage->{usd_spent} && $meta_usage->{usd_spent} =~ /^\d+(?:\.\d+)?$/ ) {
        $cost     = 0 + $meta_usage->{usd_spent};
        $currency //= 'USD';
    }

    return ( $cost, defined($cost) ? ( $currency // 'USD' ) : undef );
}

sub _find_currency {
    my ( $class, $decoded ) = @_;

    my $usage = ref( $decoded->{usage} ) eq 'HASH' ? $decoded->{usage} : {};
    my $meta  = ref( $decoded->{meta} )  eq 'HASH' ? $decoded->{meta}  : {};
    my $meta_usage = ref( $meta->{usage} ) eq 'HASH' ? $meta->{usage} : {};

    for my $c ( $usage->{currency}, $usage->{cost_currency}, $decoded->{currency},
        $decoded->{cost_currency}, $meta->{currency}, $meta_usage->{currency} )
    {
        return uc($c) if defined $c && $c =~ /^[A-Za-z]{3}$/;
    }
    return;
}

=head2 balance_currency

Ask the provider's balance endpoint for the account currency/currencies. If the
API exposes multiple currencies and Koha's base currency is among them, choose
Koha's currency. Returns undef when the endpoint is unavailable or unsupported.

=cut

sub balance_currency {
    my ( $class, $args ) = @_;

    my $base_url = $args->{base_url} // return;
    my $api_key  = $args->{api_key};
    return unless $base_url;

    my $root = $base_url;
    $root =~ s{/\z}{};
    $root =~ s{/v1\z}{};
    my $cache_key = join( "\0", $root, $api_key // '' );
    return $BALANCE_CURRENCY_CACHE{$cache_key} if exists $BALANCE_CURRENCY_CACHE{$cache_key};

    my $ua = Mojo::UserAgent->new;
    $ua->connect_timeout(5);
    $ua->inactivity_timeout(10);

    my %headers = ( Accept => 'application/json' );
    $headers{Authorization} = "Bearer $api_key" if $api_key;

    my $currency;
    try {
        my $tx = $ua->get( $root . '/user/balance', \%headers );
        my $res = $tx->res;
        if ( $res && $res->is_success ) {
            my $decoded = decode_json( $res->body );
            my @currencies = map { uc( $_->{currency} ) }
                grep { ref($_) eq 'HASH' && defined $_->{currency} && $_->{currency} =~ /^[A-Za-z]{3}$/ }
                @{ $decoded->{balance_infos} // [] };
            if (@currencies) {
                my $koha_currency = uc( Koha::Plugin::Fi::Hypernova::AICataloguer::Config->base_currency() );
                $currency = ( grep { $_ eq $koha_currency } @currencies )
                    ? $koha_currency
                    : $currencies[0];
            }
        }
    }
    catch {
        $currency = undef;
    };

    $BALANCE_CURRENCY_CACHE{$cache_key} = $currency;
    return $currency;
}

=head2 image_part

Build an OpenAI-compatible multimodal content part for one image.

=cut

sub image_part {
    my ( $class, $image ) = @_;

    my $b64 = encode_base64( $image->{data}, '' );
    return {
        type      => 'image_url',
        image_url => { url => 'data:' . $image->{mime_type} . ';base64,' . $b64 },
    };
}

1;
