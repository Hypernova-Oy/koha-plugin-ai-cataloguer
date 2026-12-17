package Koha::Plugin::Fi::Hypernova::AICataloguer::Controller;

# Copyright 2026 Hypernova Oy

use Modern::Perl;

use Mojo::JSON qw(decode_json);

use Koha::Plugin::Fi::Hypernova::AICataloguer::Config;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;

my $PLUGIN_CLASS = 'Koha::Plugin::Fi::Hypernova::AICataloguer';

sub _run_url {
    my ( $method, %params ) = @_;

    my $url = "/cgi-bin/koha/plugins/run.pl?class=$PLUGIN_CLASS&method=$method";
    $url .= "&view=$params{view}" if $params{view};
    return $url;
}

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
    my ( $self, $template_file, $initial_tab, $active_method ) = @_;

    my ( $js, $css ) = _spa_assets($self);
    my $template = $self->get_template( { file => $template_file } );
    $template->param(
        script_urls       => $js,
        style_urls        => $css,
        initial_tab       => $initial_tab,
        plugin_http_path  => '/api/v1/contrib/aicataloguer',
        help_url          => _run_url( $active_method, view => 'help' ),
    );
    $self->output_html( $template->output() );
}

sub _render_help {
    my ( $self, $active_method ) = @_;

    my $template = $self->get_template( { file => 'help.tt' } );
    $template->param(
        active_method => $active_method,
        help_url      => _run_url( $active_method, view => 'help' ),
        tool_url      => _run_url('tool'),
        config_url    => _run_url('configure'),
    );
    $self->output_html( $template->output() );
}

=head2 tool

Serve the Vue 3 SPA shell for cataloguing PromptPackages. With
C<view=help>, serve the local user guide instead.

=cut

sub tool {
    my ( $self, $args ) = @_;
    return _render_help( $self, 'tool' )
        if ( $self->{cgi}->param('view') // '' ) eq 'help';
    return _render_spa( $self, 'tool.tt', 'catalogue', 'tool' );
}

=head2 configure

Serve the Vue 3 SPA shell, opening the configuration view. With
C<view=help>, serve the local user guide instead.

=cut

sub configure {
    my ( $self, $args ) = @_;
    return _render_help( $self, 'configure' )
        if ( $self->{cgi}->param('view') // '' ) eq 'help';
    return _render_spa( $self, 'configure.tt', 'config', 'configure' );
}

1;
