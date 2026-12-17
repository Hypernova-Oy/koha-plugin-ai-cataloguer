#!/usr/bin/perl

use Modern::Perl;
use Test::More;

use GD;
use File::Temp qw(tempfile);
use Koha::Plugin::Fi::Hypernova::AICataloguer::ImageResizer;
my $ImageResizer = 'Koha::Plugin::Fi::Hypernova::AICataloguer::ImageResizer';

sub _png {
    my ( $w, $h ) = @_;
    my $img = GD::Image->new( $w, $h, 1 );
    my $white = $img->colorAllocate( 255, 255, 255 );
    $img->filledRectangle( 0, 0, $w - 1, $h - 1, $white );
    return $img->png();
}

sub _decode {
    my ($data) = @_;
    my ( $fh, $file ) = tempfile();
    binmode $fh;
    print $fh $data;
    close $fh;
    my $img = GD::Image->new($file);
    unlink $file;
    return $img;
}

subtest 'downscale 800x600 PNG to 640x480' => sub {
    my $res = $ImageResizer->resize(
        { data => _png( 800, 600 ), mime_type => 'image/png', max_width => 640, max_height => 480 }
    );
    is( $res->{width},  640, 'width' );
    is( $res->{height}, 480, 'height' );
    is( $res->{mime_type}, 'image/png', 'mime preserved' );

    my $dec = _decode( $res->{data} );
    ok( $dec, 'output is a decodable image' );
    my ( $w, $h ) = $dec->getBounds();
    is( $w, 640, 'decoded width' );
    is( $h, 480, 'decoded height' );
};

subtest 'aspect ratio preserved for wide image' => sub {
    my $res = $ImageResizer->resize(
        { data => _png( 800, 400 ), mime_type => 'image/png', max_width => 640, max_height => 480 }
    );
    is( $res->{width},  640, 'width limited' );
    is( $res->{height}, 320, 'height scaled proportionally' );
};

subtest 'small image not upscaled' => sub {
    my $res = $ImageResizer->resize(
        { data => _png( 100, 80 ), mime_type => 'image/png', max_width => 640, max_height => 480 }
    );
    is( $res->{width},  100, 'width unchanged' );
    is( $res->{height}, 80,  'height unchanged' );
};

subtest 'JPEG input produces JPEG output' => sub {
    my $img = GD::Image->new( 800, 600, 1 );
    my $white = $img->colorAllocate( 255, 255, 255 );
    $img->filledRectangle( 0, 0, 799, 599, $white );
    my $jpg = $img->jpeg(80);

    my $res = $ImageResizer->resize(
        { data => $jpg, mime_type => 'image/jpeg', max_width => 640, max_height => 480 }
    );
    is( $res->{mime_type}, 'image/jpeg', 'jpeg mime' );
    is( $res->{width},  640 );
    is( $res->{height}, 480 );
};

subtest 'declared mime must match image content' => sub {
    my $ok = eval { $ImageResizer->resize( { data => 'not a png', mime_type => 'image/png', max_width => 640, max_height => 480 } ); 1 };
    ok( !$ok, 'garbage rejected' );
    like( $@, qr/match(?:es)? declared image type|Cannot decode/, 'helpful error' );

    my $png = _png( 20, 20 );
    my $ok2 = eval { $ImageResizer->resize( { data => $png, mime_type => 'image/jpeg', max_width => 640, max_height => 480 } ); 1 };
    ok( !$ok2, 'PNG with JPEG mime rejected' );
};

done_testing();
