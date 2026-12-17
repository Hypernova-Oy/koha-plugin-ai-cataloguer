package Koha::Plugin::Fi::Hypernova::AICataloguer::ImageResizer;

# Copyright 2026 Hypernova Oy

use Modern::Perl;

use GD;
use File::Temp qw(tempfile);

=head2 resize

Downscale the given image (binary) to fit within max_width x max_height,
preserving aspect ratio. Accepts JPEG, PNG and GIF. GIF is normalised to PNG.

Returns { data => $binary, mime_type => $mime, width => $w, height => $h }.

=cut

sub resize {
    my ( $class, $args ) = @_;

    my $data  = $args->{data};
    my $max_w = $args->{max_width}  // 640;
    my $max_h = $args->{max_height} // 480;
    my $mime  = $args->{mime_type} // 'image/jpeg';

    die "Unsupported image type '$mime'\n" unless $mime =~ m{^image/(?:jpeg|png|gif)$};
    my $magic_ok =
          ( $mime eq 'image/jpeg' && $data =~ /^\xFF\xD8\xFF/ )
        || ( $mime eq 'image/png'  && $data =~ /^\x89PNG\r\n\x1a\n/ )
        || ( $mime eq 'image/gif'  && $data =~ /^GIF8[79]a/ );
    die "File content does not match declared image type $mime\n" unless $magic_ok;

    # GD's C library needs a real file descriptor, so decode from a temp file
    # rather than an in-memory scalar filehandle.
    my ( $tmpfh, $tmpfile ) = tempfile();
    binmode $tmpfh;
    print $tmpfh $data;
    close $tmpfh;

    my $src = GD::Image->new($tmpfile);
    unlink $tmpfile;
    die 'Cannot decode image' unless $src;

    my ( $w, $h ) = $src->getBounds();
    my ( $nw, $nh ) = _fit( $w, $h, $max_w, $max_h );

    my $out_mime = $mime;
    $out_mime = 'image/png' if $mime eq 'image/gif';

    my $img = $src;
    if ( $nw != $w || $nh != $h ) {
        $img = GD::Image->new( $nw, $nh, 1 );    # true colour
        $img->alphaBlending(0);
        $img->saveAlpha(1);
        $img->copyResampled( $src, 0, 0, 0, 0, $nw, $nh, $w, $h );
    }

    my $out = _encode( $img, $out_mime );

    return { data => $out, mime_type => $out_mime, width => $nw, height => $nh };
}

sub _fit {
    my ( $w, $h, $max_w, $max_h ) = @_;
    return ( $w, $h ) if $w <= $max_w && $h <= $max_h;

    my $ratio = $w / $h;
    if ( $w > $max_w ) {
        $w = $max_w;
        $h = int( $w / $ratio + 0.5 );
    }
    if ( $h > $max_h ) {
        $h = $max_h;
        $w = int( $h * $ratio + 0.5 );
    }
    return ( $w, $h );
}

sub _encode {
    my ( $img, $mime ) = @_;

    return $img->png()    if $mime eq 'image/png';
    return $img->jpeg(85) if $mime eq 'image/jpeg';
    return $img->png();
}

1;
