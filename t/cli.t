#!/usr/bin/perl

use Modern::Perl;
use Test::More;

my $script = 'Koha/Plugin/Fi/Hypernova/AICataloguer/scripts/aicataloguer';

subtest 'CLI help' => sub {
    my $out = `$^X $script --help 2>&1`;
    is( $? >> 8, 0, 'help exits 0' );
    like( $out, qr/Usage: aicataloguer/, 'prints usage' );
    like( $out, qr#A manifest is a JSON array#, 'mentions manifest format' );

    $out = `$^X $script batch-add --help 2>&1`;
    is( $? >> 8, 0, 'batch-add --help exits 0' );
    like( $out, qr/Manifest fields per package:/, 'batch-add help lists manifest fields' );
    like( $out, qr#Image file not found|must exist#, 'batch-add help explains missing files' );

    $out = `$^X $script config set --help 2>&1`;
    is( $? >> 8, 0, 'config set --help exits 0' );
    like( $out, qr/--ai-cost-currency/, 'config set help lists cost currency' );
};

subtest 'CLI unknown command and bad manifest' => sub {
    my $out = `$^X $script no-such-command 2>&1`;
    isnt( $? >> 8, 0, 'unknown command exits non-zero' );
    like( $out, qr/Unknown command: no-such-command/, 'names unknown command' );

    $out = `$^X $script batch-add --batch-id 1 --manifest /no/such/manifest.json 2>&1`;
    isnt( $? >> 8, 0, 'missing manifest exits non-zero' );
    like( $out, qr/Cannot read manifest/, 'explains missing manifest' );
};

subtest 'CLI config get' => sub {
    my $out = `$^X $script config get 2>&1`;
    is( $? >> 8, 0, 'config get exits 0' );
    like( $out, qr/^ai_base_url=/m,   'prints ai_base_url' );
    like( $out, qr/^ai_batch_size=\d+/m, 'prints ai_batch_size' );
};

done_testing();
