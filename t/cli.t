#!/usr/bin/perl

use Modern::Perl;
use Test::More;

my $script = 'Koha/Plugin/Fi/Hypernova/AICataloguer/scripts/aicataloguer';

subtest 'CLI help' => sub {
    my $out = `$^X $script --help 2>&1`;
    is( $? >> 8, 0, 'help exits 0' );
    like( $out, qr/Usage: aicataloguer/, 'prints usage' );
};

subtest 'CLI config get' => sub {
    my $out = `$^X $script config get 2>&1`;
    is( $? >> 8, 0, 'config get exits 0' );
    like( $out, qr/^ai_base_url=/m,   'prints ai_base_url' );
    like( $out, qr/^ai_batch_size=\d+/m, 'prints ai_batch_size' );
};

done_testing();
