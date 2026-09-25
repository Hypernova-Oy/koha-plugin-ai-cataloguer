package Koha::Plugin::Fi::Hypernova::AICataloguer::Controller;

# Copyright 2026 Hypernova Oy

use Modern::Perl;

use C4::Context;
use Koha::Token;

use Koha::Plugin::Fi::Hypernova::AICataloguer::Config;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;

=head2 tool

Interim staff page. The full GUI is a Vue SPA (Stage 5).

=cut

sub tool {
    my ( $self, $args ) = @_;

    my $template = $self->get_template( { file => 'tool.tt' } );
    $template->param(
        packages => Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_packages(),
        batches  => Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_batches(),
        config   => Koha::Plugin::Fi::Hypernova::AICataloguer::Config->get,
    );
    $self->output_html( $template->output() );
}

=head2 configure

Store AI configuration in plugin_data.

=cut

sub configure {
    my ( $self, $args ) = @_;
    my $cgi = $self->{'cgi'};

    if ( $cgi->param('save') ) {
        my $ok = Koha::Token->new->check_csrf(
            {
                session_id => scalar $cgi->cookie('CGISESSID'),
                token      => scalar $cgi->param('csrf_token'),
            }
        );
        die "Wrong CSRF token\n" unless $ok;

        Koha::Plugin::Fi::Hypernova::AICataloguer::Config->set(
            {
                ai_base_url         => $cgi->param('ai_base_url'),
                ai_api_key          => $cgi->param('ai_api_key'),
                ai_model            => $cgi->param('ai_model'),
                ai_batch_size       => $cgi->param('ai_batch_size'),
                ai_image_max_width  => $cgi->param('ai_image_max_width'),
                ai_image_max_height => $cgi->param('ai_image_max_height'),
            }
        );

        print $cgi->redirect(
            '/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Fi::Hypernova::AICataloguer&method=configure'
        );
        return;
    }

    my $template = $self->get_template( { file => 'configure.tt' } );
    $template->param( config => Koha::Plugin::Fi::Hypernova::AICataloguer::Config->get );
    $self->output_html( $template->output() );
}

1;
