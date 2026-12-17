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
use Koha::Plugin::Fi::Hypernova::AICataloguer::Install;
use Koha::Plugin::Fi::Hypernova::AICataloguer::CoverImage;

# --- Prompt batches --------------------------------------------------------

sub list_batches {
    my $c = shift->openapi->valid_input or return;
    my $batches = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_batches();
    my @ids = map { $_->{aicat_prompt_batch_id} } @$batches;
    my $summaries = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::usage_summaries_for_batches( \@ids );
    for my $b (@$batches) {
        $b->{ai_usage} = $summaries->{ $b->{aicat_prompt_batch_id} }
            // { calls => 0, total_cost => 0, currency => undef, prompt_tokens => 0, completion_tokens => 0, total_tokens => 0 };
    }
    return $c->render( status => 200, openapi => $batches );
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
    $batch->{ai_usage}  = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::usage_summary_for_batch( $batch->{aicat_prompt_batch_id} );
    $batch->{ai_usages} = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_ai_usages_for_batch( $batch->{aicat_prompt_batch_id} );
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
    my $ok = eval {
        for my $pkg (@$packages) {
            push @ids, _insert_package_from_payload( $batch_id, $pkg, $config );
        }
        1;
    };
    if ( !$ok ) {
        my $err = $@ || 'Invalid package payload';
        chomp $err;
        Koha::Plugin::Fi::Hypernova::AICataloguer::Store::delete_package($_) for @ids;
        return $c->render( status => 400, json => { error => $err } );
    }

    return $c->render( status => 201, openapi => { created => \@ids } );
}

sub commit_batch {
    my $c = shift->openapi->valid_input or return;

    my $batch_id = $c->validation->param('batch_id');
    my $batch = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_batch($batch_id);
    return $c->render( status => 404, openapi => { error => 'Batch not found' } ) unless $batch;

    my $job_id = eval { _commit_batch($batch_id) };
    if ($@) {
        my $err = $@;
        chomp $err;
        return $c->render( status => 409, json => { error => $err } );
    }
    return $c->render( status => 200, openapi => { job_id => $job_id } );
}

# --- Configuration, metadata and prompts -----------------------------------

sub get_config {
    my $c = shift->openapi->valid_input or return;
    return $c->render( status => 200, openapi => Koha::Plugin::Fi::Hypernova::AICataloguer::Config->get );
}

sub set_config {
    my $c = shift->openapi->valid_input or return;

    my $body = $c->req->json // {};
    my @keys = qw(ai_base_url ai_api_key ai_model ai_batch_size ai_image_max_width ai_image_max_height
        ai_cost_currency ai_price_cache_hit ai_price_cache_miss ai_price_output
        ai_cover_image_policy ai_cover_image_fallback_first);
    my @int_keys = qw(ai_batch_size ai_image_max_width ai_image_max_height);
    my @price_keys = qw(ai_price_cache_hit ai_price_cache_miss ai_price_output);

    my %values;
    for my $k (@keys) {
        next unless exists $body->{$k};
        my $v = $body->{$k};
        if ( grep { $_ eq $k } @int_keys ) {
            return $c->render( status => 400, json => { error => "$k must be a positive integer" } )
                unless defined $v && $v =~ /^\d+$/ && $v > 0;
            $v = int($v);
        }
        elsif ( grep { $_ eq $k } @price_keys ) {
            return $c->render( status => 400, json => { error => "$k must be a non-negative number" } )
                if defined $v && $v ne '' && $v !~ /^\d+(?:\.\d+)?$/;
        }
        elsif ( $k eq 'ai_cost_currency' ) {
            if ( defined $v && $v ne '' ) {
                return $c->render( status => 400, json => { error => 'ai_cost_currency must be a 3-letter currency code' } )
                    unless $v =~ /^[A-Za-z]{3}$/;
                $v = uc($v);
            }
        }
        elsif ( $k eq 'ai_cover_image_policy' ) {
            $v = lc( $v // 'ignore' );
            $v = 'ignore' if $v eq '';
            return $c->render( status => 400, json => { error => 'ai_cover_image_policy must be ignore, replace or add' } )
                unless $v =~ /^(?:ignore|replace|add)$/;
        }
        elsif ( $k eq 'ai_cover_image_fallback_first' ) {
            if ( ref($v) ) {
                $v = $v ? '1' : '0';
            }
            elsif ( !defined $v || $v eq '' || $v =~ /^(?:0|false|no|off)$/i ) {
                $v = '0';
            }
            elsif ( $v =~ /^(?:1|true|yes|on)$/i ) {
                $v = '1';
            }
            else {
                return $c->render( status => 400, json => { error => 'ai_cover_image_fallback_first must be 0 or 1' } );
            }
        }
        $v = '' unless defined $v;
        $values{$k} = $v;
    }

    my $cfg = Koha::Plugin::Fi::Hypernova::AICataloguer::Config->set( \%values );
    return $c->render( status => 200, openapi => $cfg );
}

sub get_meta {
    my $c = shift->openapi->valid_input or return;

    my $dbh = C4::Context->dbh;
    my $itemtypes = $dbh->selectall_arrayref(
        "SELECT authorised_value AS value, lib AS label FROM authorised_values WHERE category = 'AICat-itemtypes' ORDER BY lib",
        { Slice => {} }
    );
    my $parts = $dbh->selectall_arrayref(
        "SELECT authorised_value AS value, lib AS label FROM authorised_values WHERE category = 'AICat-PoW-parts' ORDER BY authorised_value",
        { Slice => {} }
    );
    my $prompts = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_prompts();
    my ( $cover_prefs, $cover_warnings ) = _cover_image_meta();

    return $c->render(
        status  => 200,
        openapi => {
            itemtypes           => $itemtypes,
            parts               => $parts,
            prompts             => $prompts,
            marc_flavour        => C4::Context->preference('marcflavour'),
            marc_encoding       => 'MARCXML',
            default_prompt_code => 'DEFAULT',
            cover_image_preferences => $cover_prefs,
            cover_image_warnings    => $cover_warnings,
        }
    );
}

sub _cover_image_meta {
    my %prefs = (
        LocalCoverImages      => C4::Context->preference('LocalCoverImages')      ? 1 : 0,
        OPACLocalCoverImages  => C4::Context->preference('OPACLocalCoverImages')  ? 1 : 0,
        AllowMultipleCovers   => C4::Context->preference('AllowMultipleCovers')   ? 1 : 0,
    );
    my @warnings;
    push @warnings, 'LocalCoverImages is disabled: Koha cover images will be stored but not displayed in the staff interface.'
        unless $prefs{LocalCoverImages};
    push @warnings, 'OPACLocalCoverImages is disabled: Koha cover images will not be displayed in the OPAC.'
        unless $prefs{OPACLocalCoverImages};
    my $config = Koha::Plugin::Fi::Hypernova::AICataloguer::Config->get;
    if ( ( $config->{ai_cover_image_policy} // '' ) eq 'add' && !$prefs{AllowMultipleCovers} ) {
        push @warnings, 'AllowMultipleCovers is disabled: the configured policy is to add parallel cover images, but Koha is configured to allow only one cover image.';
    }
    return ( \%prefs, \@warnings );
}

sub resync_itemtypes {
    my $c = shift->openapi->valid_input or return;
    my $count = Koha::Plugin::Fi::Hypernova::AICataloguer::Install::resync_itemtypes();
    return $c->render( status => 200, openapi => { count => $count } );
}

sub list_prompts {
    my $c = shift->openapi->valid_input or return;
    return $c->render( status => 200, openapi => Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_prompts() );
}

sub save_prompt {
    my $c = shift->openapi->valid_input or return;

    my $body = $c->req->json // {};
    my $code = $body->{prompt_code};
    my $prompt = $body->{prompt};
    return $c->render( status => 400, json => { error => 'prompt_code is required' } )
        unless defined $code && $code =~ /^[A-Za-z0-9_-]{1,80}$/;
    return $c->render( status => 400, json => { error => 'prompt is required' } )
        unless defined $prompt && length $prompt;

    Koha::Plugin::Fi::Hypernova::AICataloguer::Store::save_prompt( $code, $body->{title} // $code, $prompt );
    return $c->render( status => 200, openapi => Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_prompt($code) );
}

sub delete_prompt {
    my $c = shift->openapi->valid_input or return;

    my $code = $c->validation->param('prompt_code');
    return $c->render( status => 400, json => { error => 'Cannot delete the DEFAULT prompt' } )
        if $code eq 'DEFAULT';
    return $c->render( status => 404, openapi => { error => 'Prompt not found' } )
        unless Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_prompt($code);

    Koha::Plugin::Fi::Hypernova::AICataloguer::Store::delete_prompt($code);
    return $c->render( status => 204, openapi => '' );
}

# --- Prompt packages -------------------------------------------------------

sub list_packages {
    my $c = shift->openapi->valid_input or return;
    my %filter;
    $filter{aicat_prompt_batch_id} = $c->param('aicat_prompt_batch_id') if $c->param('aicat_prompt_batch_id');
    $filter{status} = $c->param('status') if $c->param('status');
    $filter{job_id} = $c->param('job_id') if $c->param('job_id');
    my $limit  = $c->param('limit');
    my $offset = $c->param('offset');
    $filter{limit}  = int($limit)  if defined $limit  && $limit  =~ /^\d+$/ && $limit  > 0;
    $filter{offset} = int($offset) if defined $offset && $offset =~ /^\d+$/;
    my $packages = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_packages( \%filter );
    my @ids = map { $_->{aicat_prompt_package_id} } @$packages;
    my $summaries = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::usage_summaries_for_packages( \@ids );
    for my $p (@$packages) {
        $p->{ai_usage} = $summaries->{ $p->{aicat_prompt_package_id} }
            // { calls => 0, total_cost => 0, currency => undef, prompt_tokens => 0, completion_tokens => 0, total_tokens => 0 };
    }
    return $c->render( status => 200, openapi => $packages );
}

sub get_package {
    my $c = shift->openapi->valid_input or return;
    my $pkg = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_package( $c->validation->param('package_id') );
    return $c->render( status => 404, openapi => { error => 'Package not found' } ) unless $pkg;
    $pkg->{images} = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_images( $pkg->{aicat_prompt_package_id} );
    $pkg->{report} = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::latest_report_for_package( $pkg->{aicat_prompt_package_id} );
    $pkg->{ai_usage}  = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::usage_summary_for_package( $pkg->{aicat_prompt_package_id} );
    $pkg->{ai_usages} = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_package_usages( $pkg->{aicat_prompt_package_id} );
    if ( $pkg->{aicat_prompt_batch_id} ) {
        $pkg->{batch_ai_usage} = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::usage_summary_for_batch( $pkg->{aicat_prompt_batch_id} );
    }
    $pkg->{prev_package_id} = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::adjacent_package_id(
        $pkg->{aicat_prompt_package_id}, $pkg->{aicat_prompt_batch_id}, 'prev'
    );
    $pkg->{next_package_id} = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::adjacent_package_id(
        $pkg->{aicat_prompt_package_id}, $pkg->{aicat_prompt_batch_id}, 'next'
    );
    return $c->render( status => 200, openapi => $pkg );
}

sub update_package {
    my $c = shift->openapi->valid_input or return;
    my $package_id = $c->validation->param('package_id');
    return $c->render( status => 404, openapi => { error => 'Package not found' } )
        unless Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_package($package_id);

    my $body = $c->req->json // {};
    my %fields;
    for my $k (qw(description itemtype marc_format marc_encoding prompt_code prompt)) {
        $fields{$k} = $body->{$k} if exists $body->{$k};
    }
    Koha::Plugin::Fi::Hypernova::AICataloguer::Store::update_package( $package_id, \%fields ) if %fields;
    return $c->render( status => 200, openapi => Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_package($package_id) );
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

    my ( $package_id, $job_id );
    my $created = eval {
        $package_id = _insert_package_from_payload( $batch_id, $body, $config );
        $job_id     = _commit_batch($batch_id);
        1;
    };
    if ( !$created ) {
        my $err = $@ || 'Failed to create package';
        chomp $err;
        Koha::Plugin::Fi::Hypernova::AICataloguer::Store::delete_package($package_id) if $package_id;
        Koha::Plugin::Fi::Hypernova::AICataloguer::Store::delete_batch($batch_id);
        return $c->render( status => 400, json => { error => $err } );
    }

    return $c->render( status => 201, openapi => { aicat_prompt_package_id => $package_id, aicat_prompt_batch_id => $batch_id, job_id => $job_id } );
}

sub delete_package {
    my $c = shift->openapi->valid_input or return;
    my $package_id = $c->validation->param('package_id');
    return $c->render( status => 404, openapi => { error => 'Package not found' } )
        unless Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_package($package_id);
    Koha::Plugin::Fi::Hypernova::AICataloguer::Store::delete_package($package_id);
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

    my $committed = eval {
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
        1;
    };
    if ( !$committed ) {
        my $err = $@ || 'Could not enqueue retry';
        chomp $err;
        return $c->render( status => 409, json => { error => $err } );
    }

    return $c->render( status => 200, openapi => { job_id => $job_id } );
}

# --- Images ----------------------------------------------------------------

sub get_image {
    my $c = shift->openapi->valid_input or return;
    my $package_id = $c->validation->param('package_id');
    my $image = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_image( $c->validation->param('image_id') );
    return $c->render( status => 404, openapi => { error => 'Image not found' } )
        unless $image && $image->{aicat_prompt_package_id} == $package_id;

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
    my $report_id = $c->validation->param('report_id');
    my $report = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_report($report_id);
    return $c->render( status => 404, openapi => { error => 'Report not found' } ) unless $report;
    return $c->render( status => 409, json => { error => 'Report has already been imported' } )
        if $report->{status} eq 'imported' || $report->{biblionumber};

    my $result = eval { Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer->import_report($report_id) };
    if ($@) {
        my $err = $@;
        chomp $err;
        return $c->render( status => 400, json => { error => $err } );
    }
    return $c->render( status => 200, openapi => $result );
}

sub attach_cover_image {
    my $c = shift->openapi->valid_input or return;
    my $report_id = $c->validation->param('report_id');
    my $report = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_report($report_id);
    return $c->render( status => 404, openapi => { error => 'Report not found' } ) unless $report;
    return $c->render( status => 409, json => { error => 'Report has not been imported yet' } )
        unless $report->{biblionumber};

    my $body = $c->req->json // {};
    my $result = eval {
        Koha::Plugin::Fi::Hypernova::AICataloguer::CoverImage->attach_from_package(
            {
                package_id   => $report->{aicat_prompt_package_id},
                biblionumber => $report->{biblionumber},
                image_id     => $body->{image_id},
                replace      => $body->{replace} ? 1 : 0,
            }
        );
    };
    if ($@) {
        my $err = $@ || 'unknown error';
        chomp $err;
        return $c->render( status => 500, json => { error => $err } );
    }
    return $c->render( status => 403, json => { error => $result->{message} // 'Permission denied', cover_image => $result } )
        if ( $result->{status} // '' ) eq 'skipped_permission';
    return $c->render( status => 400, json => { error => $result->{message} // 'Could not attach cover image', cover_image => $result } )
        if ( $result->{status} // '' ) eq 'error' || ( $result->{status} // '' ) eq 'no_image';
    return $c->render( status => 200, openapi => $result );
}

# --- helpers ---------------------------------------------------------------

sub _borrowernumber {
    return C4::Context->userenv ? C4::Context->userenv->{number} : undef;
}

sub _insert_package_from_payload {
    my ( $batch_id, $pkg, $config ) = @_;

    die "Each package must be an object\n" unless ref($pkg) eq 'HASH';
    my $images = $pkg->{images} // [];
    die "images must be an array\n" unless ref($images) eq 'ARRAY';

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

    my $ok = eval {
        my $order = 0;
        for my $img (@$images) {
            die "Each image must be an object\n" unless ref($img) eq 'HASH';

            my $binary = $img->{data_base64} ? decode_base64( $img->{data_base64} ) : $img->{data};
            next unless defined $binary && length $binary;

            my $mime = $img->{mime_type} // 'image/jpeg';
            die "Unsupported image type '$mime'\n" unless $mime =~ m{^image/(?:jpeg|png|gif)$};

            my $resized;
            my $resize_ok = eval {
                $resized = Koha::Plugin::Fi::Hypernova::AICataloguer::ImageResizer->resize(
                    {
                        data       => $binary,
                        mime_type  => $mime,
                        max_width  => $config->{ai_image_max_width},
                        max_height => $config->{ai_image_max_height},
                    }
                );
                1;
            };
            if ( !$resize_ok ) {
                my $err = $@ || 'Cannot decode image';
                chomp $err;
                die "Invalid image: $err\n";
            }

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
        1;
    };
    if ( !$ok ) {
        my $err = $@ || 'Invalid package payload';
        chomp $err;
        Koha::Plugin::Fi::Hypernova::AICataloguer::Store::delete_package($package_id);
        die "$err\n";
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
