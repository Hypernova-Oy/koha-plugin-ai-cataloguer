#!/usr/bin/perl

use Modern::Perl;
use Test::More;

use Koha::Plugin::Fi::Hypernova::AICataloguer::Controller;

my $base = 'Koha/Plugin/Fi/Hypernova/AICataloguer';

subtest 'help route URL' => sub {
    is(
        Koha::Plugin::Fi::Hypernova::AICataloguer::Controller::_run_url( 'tool', view => 'help' ),
        '/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Fi::Hypernova::AICataloguer&method=tool&view=help',
        'tool help URL uses view=help'
    );
    is(
        Koha::Plugin::Fi::Hypernova::AICataloguer::Controller::_run_url('configure'),
        '/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Fi::Hypernova::AICataloguer&method=configure',
        'configure URL'
    );
};

subtest 'local help page exists with onboarding content' => sub {
    my $help_file = "$base/help.tt";
    ok( -f $help_file, 'help.tt exists' );

    open my $fh, '<:encoding(UTF-8)', $help_file or die "Cannot read $help_file: $!";
    local $/;
    my $help = <$fh>;
    close $fh;

    like( $help, qr/AI Cataloguer help/, 'help page title' );
    like( $help, qr/Quick start in Koha/, 'has quick start section' );
    like( $help, qr/before-you-start/, 'has before-you-start section' );
    like( $help, qr/Configure AI/, 'explains configuration' );
    like( $help, qr/batch-add --help/, 'documents CLI help' );
    like( $help, qr/Troubleshooting/, 'has troubleshooting section' );
    like( $help, qr/data-help-url/, 'supports top-right Help redirect' );
};

subtest 'plugin pages redirect the Koha Help button to local help' => sub {
    for my $file ( 'tool.tt', 'configure.tt' ) {
        open my $fh, '<:encoding(UTF-8)', "$base/$file" or die "Cannot read $base/$file: $!";
        local $/;
        my $template = <$fh>;
        close $fh;

        like( $template, qr/data-help-url="\[\% help_url \| html \%\]"/, "$file passes help_url" );
        like( $template, qr/getElementById\('helper'\)/, "$file updates core Help link" );
    }
};

done_testing();
