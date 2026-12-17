#!/usr/bin/env perl

# This file is part of Koha.

BEGIN { $ENV{KOHA_PLUGIN_DEV_MODE} = 1; }

use Modern::Perl;
use utf8;
use Encode;

use Test::More;
use C4::Context;
use MARC::Record;

use Koha::Plugin::Fi::Hypernova::AICataloguer;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer;
BEGIN { *Store:: = *Koha::Plugin::Fi::Hypernova::AICataloguer::Store::; }
my $Cataloguer = 'Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer';

Koha::Plugin::Fi::Hypernova::AICataloguer->new();

my $dbh = C4::Context->dbh;
$dbh->begin_work;

subtest 'resolve_prompt substitutes placeholders' => sub {
    Store::save_prompt( 'TEST', 'Test', 'Item type <<AICat-itemtype>> / format <<MARC-format>> / desc <<description>> / parts <<image-parts>>.' );

    my $batch_id = Store::create_batch( { status => 'open', created_by => 0 } );
    my $pkg_id   = Store::create_package(
        { aicat_prompt_batch_id => $batch_id, description => 'A novel', itemtype => 'BOOK', marc_format => 'MARC21', prompt_code => 'TEST', status => 'new', created_by => 0 }
    );
    Store::create_image( { aicat_prompt_package_id => $pkg_id, part => 'Cover', mime_type => 'image/png', data => 'x', sort_order => 0 } );
    Store::create_image( { aicat_prompt_package_id => $pkg_id, part => 'Back cover', mime_type => 'image/png', data => 'y', sort_order => 1 } );

    my $pkg    = Store::get_package($pkg_id);
    my $prompt = $Cataloguer->resolve_prompt($pkg);
    is( $prompt, 'Item type BOOK / format MARC21 / desc A novel / parts Cover, Back cover.', 'resolved' );
};

subtest 'build_messages builds multimodal messages' => sub {
    my $batch_id = Store::create_batch( { status => 'open', created_by => 0 } );
    my $pkg_id   = Store::create_package(
        { aicat_prompt_batch_id => $batch_id, itemtype => 'BOOK', status => 'new', created_by => 0 }
    );
    Store::create_image( { aicat_prompt_package_id => $pkg_id, part => 'Cover', mime_type => 'image/png', data => 'binary', sort_order => 0 } );

    my $messages = $Cataloguer->build_messages( [ Store::get_package($pkg_id) ] );
    is( scalar @$messages, 2, 'system + user message' );
    is( $messages->[0]{role}, 'system', 'system role' );
    is( $messages->[1]{role}, 'user', 'user role' );

    my $content = $messages->[1]{content};
    is( $content->[0]{type}, 'text', 'text part first' );
    is( $content->[1]{type}, 'image_url', 'image part second' );
    like( $content->[1]{image_url}{url}, qr/^data:image\/png;base64,/, 'base64 data URI' );
};

subtest 'stage_marcxml stores record in reservoir' => sub {
    my $record = MARC::Record->new();
    $record->leader('00000nam a2200000 a 4500');
    $record->append_fields( MARC::Field->new( '245', '1', '0', a => 'Test title' ) );

    my ( $batch_id, $record_id ) = $Cataloguer->stage_marcxml( $record->as_xml('USMARC') );
    ok( $batch_id,  'import batch created' );
    ok( $record_id, 'import record created' );

    my ($count) = $dbh->selectrow_array(
        'SELECT COUNT(*) FROM import_records WHERE import_record_id = ?', undef, $record_id
    );
    is( $count, 1, 'reservoir row present' );
};

subtest 'stage_marcxml preserves Cyrillic from leaderless MARCXML' => sub {
    my $xml = '<record xmlns="http://www.loc.gov/MARC21/slim">'
        . '<datafield tag="100" ind1="1" ind2=" "><subfield code="a">Антоний,</subfield><subfield code="c">игумен</subfield></datafield>'
        . '<datafield tag="245" ind1="1" ind2="0"><subfield code="a">Вечныя загробныя тайны :</subfield></datafield>'
        . '</record>';
    my ( $batch_id, $record_id ) = $Cataloguer->stage_marcxml($xml);
    ok( $batch_id,  'import batch created' );
    ok( $record_id, 'import record created' );
    my ($marcxml) = $dbh->selectrow_array(
        'SELECT marcxml FROM import_records WHERE import_record_id = ?', undef, $record_id
    );
    like( $marcxml, qr/Антоний/, 'staged MARCXML keeps Cyrillic 100$a' );
    like( $marcxml, qr/Вечныя загробныя тайны/, 'staged MARCXML keeps Cyrillic 245$a' );
    my ($marc) = $dbh->selectrow_array(
        'SELECT marc FROM import_records WHERE import_record_id = ?', undef, $record_id
    );
    ok( index( $marc, Encode::encode('UTF-8', 'Антоний') ) >= 0, 'staged USMARC blob keeps UTF-8 bytes' );
};

$dbh->rollback;

done_testing();
