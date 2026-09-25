#!/usr/bin/perl

use Modern::Perl;
use Test::More;

use Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer;
my $Cataloguer = 'Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer';

subtest 'split_sections splits on ===== and trims' => sub {
    my $s = $Cataloguer->split_sections( "sec1\n=====\nsec2\n=====\nsec3", 3 );
    is( scalar @$s, 3, '3 sections' );
    is( $s->[0], 'sec1' );
    is( $s->[1], 'sec2' );
    is( $s->[2], 'sec3' );
};

subtest 'split_sections pads short output' => sub {
    my $s = $Cataloguer->split_sections( 'only one', 3 );
    is( scalar @$s, 3, 'padded to 3' );
    is( $s->[0], 'only one' );
    is( $s->[1], '' );
    is( $s->[2], '' );
};

subtest 'parse_section extracts a <record>' => sub {
    my $xml = '<record xmlns="http://www.loc.gov/MARC21/slim"><leader>00000nam a2200000 a 4500</leader><controlfield tag="001">123</controlfield></record>';
    my $p = $Cataloguer->parse_section( "Some notes\n-----\n$xml" );
    like( $p->{marcxml}, qr/<record/, 'marcxml is the record' );
    like( $p->{notes}, qr/Some notes/, 'notes preserved' );
};

subtest 'parse_section extracts a <record> from a <collection>' => sub {
    my $rec  = '<record><leader>00000nam a2200000 a 4500</leader></record>';
    my $coll = "<collection>$rec</collection>";
    my $p = $Cataloguer->parse_section( "notes\n$coll" );
    like( $p->{marcxml}, qr/<record>/, 'inner record extracted' );
    unlike( $p->{marcxml}, qr/<collection>/, 'collection wrapper removed' );
};

subtest 'parse_section fallback splits on -----' => sub {
    my $p = $Cataloguer->parse_section( "notes\n-----\nmarcxml-here" );
    is( $p->{notes}, 'notes', 'notes' );
    is( $p->{marcxml}, 'marcxml-here', 'marc' );
};

done_testing();
