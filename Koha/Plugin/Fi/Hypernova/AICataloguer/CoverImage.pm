package Koha::Plugin::Fi::Hypernova::AICataloguer::CoverImage;

# Copyright 2026 Hypernova Oy
#
# Attach a prompt package's Cover image to a Koha biblio as a local cover image.

use Modern::Perl;

use File::Temp qw(tempfile);
use GD;

use C4::Auth;
use C4::Context;
use Koha::Biblios;
use Koha::CoverImage;
use Koha::Logger;

use Koha::Plugin::Fi::Hypernova::AICataloguer::Config;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;

my @ALLOWED_POLICIES = qw(ignore replace add);

sub _current_userid {
    my ($args) = @_;
    return $args->{userid} if defined $args->{userid} && length $args->{userid};
    my $userenv = C4::Context->userenv;
    return $userenv->{userid} if $userenv && defined $userenv->{userid} && length $userenv->{userid};
    if ( $userenv && $userenv->{number} ) {
        my ($userid) = C4::Context->dbh->selectrow_array(
            'SELECT userid FROM borrowers WHERE borrowernumber = ?',
            undef, $userenv->{number}
        );
        return $userid if defined $userid;
    }
    return;
}

sub is_cover_part {
    my ( $class, $part ) = @_;
    return 0 unless defined $part && length $part;
    my $key = lc($part);
    return 1 if $key eq 'cover';
    my $values = C4::Context->dbh->selectcol_arrayref(
        q{SELECT authorised_value FROM authorised_values
          WHERE category = 'AICat-PoW-parts'
            AND (LOWER(authorised_value) = 'cover' OR LOWER(lib) = 'cover')}
    );
    return 1 if grep { lc($_) eq $key } @$values;
    return 0;
}

sub select_image {
    my ( $class, $package_id, $fallback_first ) = @_;
    my $images = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_images($package_id);
    @$images = sort { ( $a->{sort_order} // 0 ) <=> ( $b->{sort_order} // 0 ) || $a->{aicat_image_id} <=> $b->{aicat_image_id} } @$images;
    for my $image (@$images) {
        return $image if $class->is_cover_part( $image->{part} );
    }
    if ( $fallback_first && @$images ) {
        return $images->[0];
    }
    return;
}

sub attach_from_package {
    my ( $class, $args ) = @_;

    my $package_id   = $args->{package_id};
    my $biblionumber = $args->{biblionumber};
    return { attached => 0, status => 'error', message => 'Missing package_id or biblionumber' }
        unless $package_id && $biblionumber;

    my $userid = _current_userid($args);
    if ( !$userid || !C4::Auth::haspermission( $userid, { tools => 'upload_local_cover_images' } ) ) {
        return {
            attached => 0,
            status   => 'skipped_permission',
            message  => 'Missing Koha permission tools/upload_local_cover_images',
        };
    }

    my $config = Koha::Plugin::Fi::Hypernova::AICataloguer::Config->get;
    my $biblio = Koha::Biblios->find($biblionumber);
    return { attached => 0, status => 'error', message => "Biblio $biblionumber not found" }
        unless $biblio;

    my ( $image_row, $fallback_used );
    if ( $args->{image_id} ) {
        my $img = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_image( $args->{image_id} );
        return { attached => 0, status => 'error', message => "Image $args->{image_id} not found" }
            unless $img;
        return { attached => 0, status => 'error', message => 'Image does not belong to this package' }
            unless ( $img->{aicat_prompt_package_id} // 0 ) == $package_id;
        $image_row = $img;
    }
    else {
        my $fallback = ( $config->{ai_cover_image_fallback_first} // '0' ) eq '1';
        my $selected = $class->select_image( $package_id, $fallback );
        return { attached => 0, status => 'no_image', message => 'No Cover image found for this package' }
            unless $selected;
        $fallback_used = !$class->is_cover_part( $selected->{part} );
        $image_row = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_image( $selected->{aicat_image_id} );
        return { attached => 0, status => 'error', message => 'Image data not found' } unless $image_row;
    }

    my $policy = lc( $args->{policy} // $config->{ai_cover_image_policy} // 'ignore' );
    $policy = 'ignore' unless grep { $_ eq $policy } @ALLOWED_POLICIES;
    $policy = 'replace' if $args->{replace};

    my $cover_rs = $biblio->cover_images->search( { itemnumber => undef } );
    my $existing = $cover_rs->count;
    if ( $existing && $policy eq 'ignore' ) {
        return {
            attached   => 0,
            status     => 'skipped_existing',
            existing   => $existing,
            policy     => $policy,
            message    => 'Biblio already has a cover image; incoming cover ignored',
        };
    }
    my $replaced = 0;
    if ( $existing && $policy eq 'replace' ) {
        $replaced = $cover_rs->delete;
    }

    my $mime = $image_row->{mime_type} // 'image/png';
    $mime = 'image/png' unless $mime =~ m{^image/(?:jpeg|png)$};

    my $src;
    my ( $fh, $tmpfile ) = tempfile();
    binmode $fh;
    print $fh $image_row->{data};
    close $fh;
    GD::Image->trueColor(1);
    $src = eval { GD::Image->new($tmpfile) };
    unlink $tmpfile;
    if ( !$src ) {
        return { attached => 0, status => 'error', message => 'Could not decode Cover image' };
    }

    my $cover;
    my $ok = eval {
        $cover = Koha::CoverImage->new(
            {
                biblionumber => $biblionumber,
                itemnumber   => undef,
                src_image    => $src,
                mimetype     => $mime,
            }
        )->store;
        1;
    };
    if ( !$ok ) {
        my $err = $@ || 'unknown error';
        chomp $err;
        Koha::Logger->get->warn("Failed to attach Koha cover image: $err");
        return { attached => 0, status => 'error', message => $err };
    }

    return {
        attached         => 1,
        status           => 'attached',
        imagenumber      => $cover->imagenumber,
        biblionumber     => $biblionumber,
        mimetype         => $cover->mimetype,
        source_image_id  => $image_row->{aicat_image_id},
        source_part      => $image_row->{part},
        fallback_first   => $fallback_used ? 1 : 0,
        policy           => $policy,
        replaced         => $replaced,
    };
}

1;
