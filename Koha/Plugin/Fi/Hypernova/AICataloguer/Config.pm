package Koha::Plugin::Fi::Hypernova::AICataloguer::Config;

# Copyright 2026 Hypernova Oy

use Modern::Perl;

use C4::Context;

use constant PLUGIN_CLASS => 'Koha::Plugin::Fi::Hypernova::AICataloguer';

our %DEFAULTS = (
    ai_base_url         => '',
    ai_api_key          => '',
    ai_model            => '',
    ai_batch_size       => 10,
    ai_image_max_width  => 640,
    ai_image_max_height => 480,
    ai_cost_currency    => '',
    ai_price_cache_hit  => '',
    ai_price_cache_miss => '',
    ai_price_output     => '',
    ai_cover_image_policy => 'ignore',
    ai_cover_image_fallback_first => '0',
);

=head2 get

Returns a hashref of all configuration values (with defaults applied).
Reads directly from plugin_data so it works without instantiating the plugin.

=cut

sub get {
    my ($class) = @_;

    my $dbh = C4::Context->dbh;
    my $rows = $dbh->selectall_arrayref(
        'SELECT plugin_key, plugin_value FROM plugin_data WHERE plugin_class = ?',
        { Slice => {} },
        PLUGIN_CLASS
    );

    my %stored = map { $_->{plugin_key} => $_->{plugin_value} } @$rows;

    my %cfg = %DEFAULTS;
    for my $k ( keys %DEFAULTS ) {
        $cfg{$k} = $stored{$k} if defined $stored{$k} && $stored{$k} ne '';
    }

    return \%cfg;
}

=head2 base_currency

Return Koha's base currency (the currency row whose rate is 1).

=cut

sub base_currency {
    my ($class) = @_;

    my $dbh    = C4::Context->dbh;
    my $currency;
    eval {
        ($currency) = $dbh->selectrow_array(
            'SELECT currency FROM currency WHERE rate = 1 LIMIT 1'
        );
    };
    return $currency || 'USD';
}

=head2 set

Stores the given configuration values in plugin_data.

=cut

sub set {
    my ( $class, $values ) = @_;

    my $dbh = C4::Context->dbh;
    my $sth = $dbh->prepare(
        'REPLACE INTO plugin_data (plugin_class, plugin_key, plugin_value) VALUES (?,?,?)'
    );

    for my $k ( keys %DEFAULTS ) {
        next unless exists $values->{$k};
        $sth->execute( PLUGIN_CLASS, $k, $values->{$k} // '' );
    }

    return $class->get;
}

1;
