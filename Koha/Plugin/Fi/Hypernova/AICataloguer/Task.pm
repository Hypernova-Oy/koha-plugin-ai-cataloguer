package Koha::Plugin::Fi::Hypernova::AICataloguer::Task;

# Copyright 2026 Hypernova Oy

use Modern::Perl;

use base 'Koha::BackgroundJob';

use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer;

sub job_type { return 'plugin_aicataloguer_ai_catalogue'; }

sub enqueue {
    my ( $self, $args ) = @_;

    $self->SUPER::enqueue(
        {
            job_size => $args->{size} // 1,
            job_args => { aicat_prompt_batch_id => $args->{aicat_prompt_batch_id} },
        }
    );
}

sub process {
    my ( $self, $args ) = @_;

    $self->start;

    my $data     = $self->decoded_data // {};
    my $batch_id = $data->{aicat_prompt_batch_id};

    my $batch = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_batch($batch_id) or die "Batch $batch_id not found\n";
    my $ai_batch_size = $batch->{ai_batch_size} || 10;

    Koha::Plugin::Fi::Hypernova::AICataloguer::Store::update_batch( $batch_id, { status => 'running' } );

    my ( $done, $failed ) = ( 0, 0 );
    my @errors;

    while (1) {
        my @pending = @{ Koha::Plugin::Fi::Hypernova::AICataloguer::Store::pending_packages_in_batch($batch_id) };
        last unless @pending;

        my @chunk = splice( @pending, 0, $ai_batch_size );
        my $ids   = [ map { $_->{aicat_prompt_package_id} } @chunk ];

        my ($ok, $err);
        eval {
            my $results = Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer->catalogue_packages($ids);
            for my $r (@$results) {
                $r->{ok} ? $done++ : $failed++;
                push @errors, $r->{error} if $r->{error};
                $self->step;
            }
            $ok = 1;
        } or do { $err = $@; };

        unless ($ok) {
            chomp $err;
            for my $pid (@$ids) {
                Koha::Plugin::Fi::Hypernova::AICataloguer::Store::update_package( $pid, { status => 'failed', error => $err } );
                $failed++;
                push @errors, $err;
                $self->step;
            }
        }
    }

    Koha::Plugin::Fi::Hypernova::AICataloguer::Store::update_batch( $batch_id, { status => 'finished' } );

    my $out = { %$data, report => { total => $done + $failed, done => $done, failed => $failed } };
    if (@errors) {
        $out->{messages} = [ map { { type => 'error', code => 'catalogue_failed', message => $_ } } @errors ];
    }
    $self->finish($out);
}

1;
