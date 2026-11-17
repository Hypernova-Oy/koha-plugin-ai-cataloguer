package Koha::Plugin::Fi::Hypernova::AICataloguer::REST;

# Copyright 2026 Hypernova Oy

use Modern::Perl;

use Mojo::Base 'Mojolicious::Controller';

use MIME::Base64 qw(decode_base64);

use C4::Context;

use Koha::Plugin::Fi::Hypernova::AICataloguer::Config;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;
use Koha::Plugin::Fi::Hypernova::AICataloguer::ImageResizer;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Task;

# --- Prompt batches --------------------------------------------------------

sub list_batches {
    my $c = shift->openapi->valid_input or return;
    return $c->render( status => 200, openapi => Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_batches() );
}

sub create_batch {
    my $c = shift->openapi->valid_input or return;

    my $config = Koha::Plugin::Fi::Hypernova::AICataloguer::Config->get;
    my $body   = $c->req->json // {};

    my $batch_id = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::create_batch(
        {
            status        => 'open',
            ai_batch_size => $body->{ai_batch_size} // $config->{ai_batch_size},
            marc_format   => $body->{marc_format},
            marc_encoding => $body->{marc_encoding},
            prompt_code   => $body->{prompt_code},
            created_by    => _borrowernumber(),
        }
    );

    return $c->render( status => 201, openapi => Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_batch($batch_id) );
}

sub get_batch {
    my $c = shift->openapi->valid_input or return;
    my $batch = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_batch( $c->validation->param('batch_id') );
    return $c->render( status => 404, openapi => { error => 'Batch not found' } ) unless $batch;
    return $c->render( status => 200, openapi => $batch );
}

sub add_packages {
    my $c = shift->openapi->valid_input or return;

    my $batch_id = $c->validation->param('batch_id');
    return $c->render( status => 404, openapi => { error => 'Batch not found' } ) unless Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_batch($batch_id);

    my $body = $c->req->json // {};
    my $packages = $body->{packages} // [];
    return $c->render( status => 400, json => { error => '"packages" must be an array' } )
        unless ref($packages) eq 'ARRAY';
    my $config = Koha::Plugin::Fi::Hypernova::AICataloguer::Config->get;

    my @ids;
    for my $pkg (@$packages) {
        push @ids, _create_package( $batch_id, $pkg, $config );
    }

    return $c->render( status => 201, openapi => { created => \@ids } );
}

sub commit_batch {
    my $c = shift->openapi->valid_input or return;

    my $batch_id = $c->validation->param('batch_id');
    my $batch = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_batch($batch_id);
    return $c->render( status => 404, openapi => { error => 'Batch not found' } ) unless $batch;

    my $job_id = _commit_batch($batch_id);
    return $c->render( status => 200, openapi => { job_id => $job_id } );
}

# --- Prompt packages -------------------------------------------------------

sub list_packages {
    my $c = shift->openapi->valid_input or return;
    my %filter;
    $filter{aicat_prompt_batch_id} = $c->param('aicat_prompt_batch_id') if $c->param('aicat_prompt_batch_id');
    $filter{status} = $c->param('status') if $c->param('status');
    return $c->render( status => 200, openapi => Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_packages( \%filter ) );
}

sub get_package {
    my $c = shift->openapi->valid_input or return;
    my $pkg = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_package( $c->validation->param('package_id') );
    return $c->render( status => 404, openapi => { error => 'Package not found' } ) unless $pkg;
    $pkg->{images} = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_images( $pkg->{aicat_prompt_package_id} );
    $pkg->{report} = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::latest_report_for_package( $pkg->{aicat_prompt_package_id} );
    return $c->render( status => 200, openapi => $pkg );
}

sub create_package {
    my $c = shift->openapi->valid_input or return;

    my $config = Koha::Plugin::Fi::Hypernova::AICataloguer::Config->get;
    my $body   = $c->req->json // {};

    my $batch_id = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::create_batch(
        {
            status        => 'open',
            ai_batch_size => $config->{ai_batch_size},
            marc_format   => $body->{marc_format},
            marc_encoding => $body->{marc_encoding},
            prompt_code   => $body->{prompt_code},
            created_by    => _borrowernumber(),
        }
    );

    my $package_id = _create_package( $batch_id, $body, $config );
    my $job_id     = _commit_batch($batch_id);

    return $c->render( status => 201, openapi => { aicat_prompt_package_id => $package_id, aicat_prompt_batch_id => $batch_id, job_id => $job_id } );
}

sub delete_package {
    my $c = shift->openapi->valid_input or return;
    Koha::Plugin::Fi::Hypernova::AICataloguer::Store::delete_package( $c->validation->param('package_id') );
    return $c->render( status => 204, openapi => '' );
}

sub retry_package {
    my $c = shift->openapi->valid_input or return;
    my $pkg = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_package( $c->validation->param('package_id') );
    return $c->render( status => 404, openapi => { error => 'Package not found' } ) unless $pkg;

    my $job_id;
    if ( $pkg->{aicat_prompt_batch_id} ) {
        my $batch = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_batch( $pkg->{aicat_prompt_batch_id} );
        if ( $batch && ( $batch->{status} eq 'queued' || $batch->{status} eq 'running' ) ) {
            return $c->render( status => 409, json => { error => 'Batch is already being processed' } );
        }
    }

    Koha::Plugin::Fi::Hypernova::AICataloguer::Store::update_package( $pkg->{aicat_prompt_package_id}, { status => 'new', error => undef } );

    if ( $pkg->{aicat_prompt_batch_id} ) {
        $job_id = _commit_batch( $pkg->{aicat_prompt_batch_id} );
    }
    else {
        my $batch_id = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::create_batch(
            {
                status        => 'open',
                ai_batch_size => Koha::Plugin::Fi::Hypernova::AICataloguer::Config->get->{ai_batch_size},
                created_by    => _borrowernumber(),
            }
        );
        Koha::Plugin::Fi::Hypernova::AICataloguer::Store::update_package( $pkg->{aicat_prompt_package_id}, { aicat_prompt_batch_id => $batch_id } );
        $job_id = _commit_batch($batch_id);
    }

    return $c->render( status => 200, openapi => { job_id => $job_id } );
}

# --- Images ----------------------------------------------------------------

sub get_image {
    my $c = shift->openapi->valid_input or return;
    my $image = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_image( $c->validation->param('image_id') );
    return $c->render( status => 404, openapi => { error => 'Image not found' } ) unless $image;

    $c->res->headers->content_type( $image->{mime_type} // 'application/octet-stream' );
    return $c->render( data => $image->{data} );
}

# --- Reports ---------------------------------------------------------------

sub get_report {
    my $c = shift->openapi->valid_input or return;
    my $report = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_report( $c->validation->param('report_id') );
    return $c->render( status => 404, openapi => { error => 'Report not found' } ) unless $report;
    return $c->render( status => 200, openapi => $report );
}

sub import_report {
    my $c = shift->openapi->valid_input or return;
    my $result = Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer->import_report( $c->validation->param('report_id') );
    return $c->render( status => 200, openapi => $result );
}

# --- helpers ---------------------------------------------------------------

sub _borrowernumber {
    return C4::Context->userenv ? C4::Context->userenv->{number} : undef;
}

sub _create_package {
    my ( $batch_id, $pkg, $config ) = @_;

    my $package_id = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::create_package(
        {
            aicat_prompt_batch_id => $batch_id,
            description           => $pkg->{description},
            itemtype              => $pkg->{itemtype},
            marc_format           => $pkg->{marc_format},
            marc_encoding         => $pkg->{marc_encoding},
            prompt_code           => $pkg->{prompt_code},
            status                => 'new',
            created_by            => _borrowernumber(),
        }
    );

    my $images = $pkg->{images} // [];
    my $order  = 0;
    for my $img (@$images) {
        my $binary = $img->{data_base64} ? decode_base64( $img->{data_base64} ) : $img->{data};
        next unless defined $binary && length $binary;

        my $mime = $img->{mime_type} // 'image/jpeg';
        my $resized = Koha::Plugin::Fi::Hypernova::AICataloguer::ImageResizer->resize(
            {
                data       => $binary,
                mime_type  => $mime,
                max_width  => $config->{ai_image_max_width},
                max_height => $config->{ai_image_max_height},
            }
        );

        Koha::Plugin::Fi::Hypernova::AICataloguer::Store::create_image(
            {
                aicat_prompt_package_id => $package_id,
                part                    => $img->{part},
                mime_type               => $resized->{mime_type},
                filename                => $img->{filename},
                data                    => $resized->{data},
                sort_order              => $order++,
            }
        );
    }

    return $package_id;
}

sub _commit_batch {
    my ($batch_id) = @_;

    die "Batch $batch_id has no pending packages or is already being processed\n"
        unless Koha::Plugin::Fi::Hypernova::AICataloguer::Store::claim_batch($batch_id);

    my @pending = @{ Koha::Plugin::Fi::Hypernova::AICataloguer::Store::pending_packages_in_batch($batch_id) };

    my $job_id = Koha::Plugin::Fi::Hypernova::AICataloguer::Task->new->enqueue(
        {
            size                  => scalar @pending,
            aicat_prompt_batch_id => $batch_id,
        }
    );

    Koha::Plugin::Fi::Hypernova::AICataloguer::Store::commit_batch( $batch_id, $job_id );
    return $job_id;
}

1;
