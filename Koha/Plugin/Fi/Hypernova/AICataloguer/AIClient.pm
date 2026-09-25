package Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient;

# Copyright 2026 Hypernova Oy

use Modern::Perl;

use Mojo::UserAgent;
use Mojo::JSON qw(encode_json decode_json);
use MIME::Base64 qw(encode_base64);
use Try::Tiny;

=head2 catalogue

Send an OpenAI-compatible chat/completions request and return the assistant's
content string.

=cut

sub catalogue {
    my ( $class, $args ) = @_;

    my $base_url = $args->{base_url};
    my $api_key  = $args->{api_key};
    my $model    = $args->{model};
    my $messages = $args->{messages};

    die "AI base URL is not configured\n" unless $base_url;
    die "AI model is not configured\n"    unless $model;

    $base_url =~ s{/\z}{};
    my $url = $base_url . '/chat/completions';

    my %headers = ( 'Content-Type' => 'application/json' );
    $headers{Authorization} = "Bearer $api_key" if $api_key;

    my $ua = Mojo::UserAgent->new;
    $ua->connect_timeout(30);
    $ua->inactivity_timeout(900);    # allow long generations

    my $body = encode_json( { model => $model, messages => $messages } );

    my $tx = $ua->post( $url, \%headers, $body );

    my $res = $tx->res;
    if ( $res && $res->is_success ) {
        my $decoded;
        try {
            $decoded = decode_json( $res->body );
        }
        catch {
            my $b = defined $res->body ? substr( $res->body, 0, 500 ) : '(no body)';
            die "AI returned a non-JSON response: $_\nBody: $b\n";
        };
        my $content = $decoded->{choices}[0]{message}{content};
        die "AI response missing content\n" unless defined $content && length $content;
        return $content;
    }

    my ( $err, $code ) = $tx->error;
    my $detail = ref($err) ? ( $err->{message} // 'unknown error' ) : ( $err // 'unknown error' );
    my $resbody = $res ? $res->body : '';
    $detail .= ' | body: ' . substr( $resbody, 0, 500 ) if $resbody;
    die "AI request failed (HTTP $code): $detail\n";
}

=head2 image_part

Build an OpenAI-compatible multimodal content part for one image.

=cut

sub image_part {
    my ( $class, $image ) = @_;

    my $b64 = encode_base64( $image->{data}, '' );
    return {
        type      => 'image_url',
        image_url => { url => 'data:' . $image->{mime_type} . ';base64,' . $b64 },
    };
}

1;
