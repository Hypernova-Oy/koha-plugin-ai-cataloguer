package Koha::Plugin::Fi::Hypernova::AICataloguer::Controller;

# Copyright 2026 Hypernova Oy

use Modern::Perl;

use Mojo::JSON qw(decode_json);

use Koha::Plugin::Fi::Hypernova::AICataloguer::Config;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;

sub _spa_assets {
    my ($self) = @_;

    my $base      = '/api/v1/contrib/aicataloguer/static/';
    my $manifest_path = $self->bundle_path . '/manifest.json';

    my ( @js, @css );
    if ( -f $manifest_path ) {
        my $raw = do {
            open my $fh, '<:encoding(UTF-8)', $manifest_path or die "Cannot read $manifest_path: $!";
            local $/;
            <$fh>;
        };
        my $manifest = eval { decode_json($raw) } // {};
        my $entry    = $manifest->{'index.html'}
            // ( values %$manifest )[0];
        if ($entry) {
            push @js, $base . $entry->{file} if $entry->{file};
            push @css, map { $base . $_ } @{ $entry->{css} // [] };
        }
    }

    return ( \@js, \@css );
}

sub _render_spa {
    my ( $self, $template_file, $initial_tab ) = @_;

    my ( $js, $css ) = _spa_assets($self);
    my $template = $self->get_template( { file => $template_file } );
    $template->param(
        script_urls       => $js,
        style_urls        => $css,
        initial_tab       => $initial_tab,
        plugin_http_path  => '/api/v1/contrib/aicataloguer',
    );
    $self->output_html( $template->output() );
}

=head2 tool

Serve the Vue 3 SPA shell for cataloguing PromptPackages.

=cut

sub tool {
    my ( $self, $args ) = @_;
    return _render_spa( $self, 'tool.tt', 'catalogue' );
}

=head2 configure

Serve the Vue 3 SPA shell, opening the configuration view.

=cut

sub configure {
    my ( $self, $args ) = @_;
    return _render_spa( $self, 'configure.tt', 'config' );
}

1;
