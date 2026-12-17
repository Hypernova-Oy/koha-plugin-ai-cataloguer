package Koha::Plugin::Fi::Hypernova::AICataloguer;

# Copyright 2026 Hypernova Oy
#
# This file is part of Koha.
#
# Koha is free software; you can redistribute it and/or modify it under the
# terms of the GNU General Public License as published by the Free Software
# Foundation; either version 3 of the License, or (at your option) any later
# version.
#
# Koha is distributed in the hope that it will be useful, but WITHOUT ANY
# WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR
# A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License along
# with Koha; if not, write to the Free Software Foundation, Inc.,
# 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.

use Modern::Perl;

use base qw(Koha::Plugins::Base);

use Mojo::JSON qw(decode_json);

use Koha::Plugin::Fi::Hypernova::AICataloguer::Install;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Controller;

our $metadata = {
    name            => 'AI Cataloguer',
    author          => 'Hypernova Oy',
    date_authored   => '2026-09-25',
    date_updated    => '2026-12-17',
    minimum_version => '24.11.00.000',
    maximum_version => undef,
    version         => '1.1.0',
    description     => 'Take pictures of a piece of work and use an AI model to create an RDA MARC21 record.',
    namespace       => 'aicataloguer',
};

our $VERSION = $metadata->{version};

sub new {
    my ( $class, $args ) = @_;

    $args->{'metadata'}               = $metadata;
    $args->{'metadata'}->{'class'}    = $class;

    my $self = $class->SUPER::new($args);

    return $self;
}

sub install {
    return Koha::Plugin::Fi::Hypernova::AICataloguer::Install::install(@_);
}

sub uninstall {
    return Koha::Plugin::Fi::Hypernova::AICataloguer::Install::uninstall(@_);
}

sub upgrade {
    return Koha::Plugin::Fi::Hypernova::AICataloguer::Install::upgrade(@_);
}

sub tool {
    return Koha::Plugin::Fi::Hypernova::AICataloguer::Controller::tool(@_);
}

sub configure {
    return Koha::Plugin::Fi::Hypernova::AICataloguer::Controller::configure(@_);
}

sub api_namespace {
    return 'aicataloguer';
}

sub api_routes {
    my ( $self, $args ) = @_;

    my $spec_str = $self->mbf_read('openapi.json');
    my $spec     = decode_json($spec_str);

    return $spec;
}

sub static_routes {
    my ( $self, $args ) = @_;

    my $spec_str = $self->mbf_read('staticapi.json');
    my $spec     = decode_json($spec_str);

    return $spec;
}

sub background_tasks {
    return {
        ai_catalogue => 'Koha::Plugin::Fi::Hypernova::AICataloguer::Task',
    };
}

1;
