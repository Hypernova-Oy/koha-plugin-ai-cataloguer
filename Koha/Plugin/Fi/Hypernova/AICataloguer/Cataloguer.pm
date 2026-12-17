package Koha::Plugin::Fi::Hypernova::AICataloguer::Cataloguer;

# Copyright 2026 Hypernova Oy

use Modern::Perl;

use MARC::Record;
use MARC::File::XML;

use C4::Context;
use C4::Charset qw(SetUTF8Flag);
use C4::ImportBatch qw(AddImportBatch AddBiblioToBatch BatchCommitRecords);

use Koha::Plugin::Fi::Hypernova::AICataloguer::Config;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Store;
use Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient;
use Koha::Plugin::Fi::Hypernova::AICataloguer::Usage;
use Koha::Plugin::Fi::Hypernova::AICataloguer::CoverImage;
use Koha::Logger;

=head2 catalogue_package

Synchronous convenience wrapper for a single package.

=cut

sub catalogue_package {
    my ( $class, $package_id ) = @_;
    return $class->catalogue_packages( [$package_id] );
}

=head2 catalogue_packages

Catalogue one or more packages in a single AI request (AI batching).

=cut

sub catalogue_packages {
    my ( $class, $package_ids ) = @_;

    my $config = Koha::Plugin::Fi::Hypernova::AICataloguer::Config->get;
    die "AI base URL is not configured\n" unless $config->{ai_base_url};
    die "AI model is not configured\n"    unless $config->{ai_model};

    my @packages = grep { defined } map { Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_package($_) } @$package_ids;
    die "No packages to catalogue\n" unless @packages;

    for my $p (@packages) {
        Koha::Plugin::Fi::Hypernova::AICataloguer::Store::update_package( $p->{aicat_prompt_package_id}, { status => 'processing', error => undef } );
    }

    my $messages = $class->build_messages( \@packages );
    my $ai_result = Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient->catalogue(
        {
            base_url => $config->{ai_base_url},
            api_key  => $config->{ai_api_key},
            model    => $config->{ai_model},
            messages => $messages,
        }
    );

    my ( $content, $ai_response );
    if ( ref($ai_result) eq 'HASH' ) {
        $content     = $ai_result->{content};
        $ai_response = $ai_result;
    }
    else {
        $content = $ai_result;
    }

    if ($ai_response) {
        my $batch_id = $packages[0]{aicat_prompt_batch_id};
        my $batch    = $batch_id ? Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_batch($batch_id) : undef;
        eval {
            Koha::Plugin::Fi::Hypernova::AICataloguer::Usage->record_ai_call(
                {
                    response => $ai_response,
                    packages => \@packages,
                    model    => $config->{ai_model},
                    config   => $config,
                    base_url => $config->{ai_base_url},
                    api_key  => $config->{ai_api_key},
                    batch_id => $batch_id,
                    job_id   => $batch ? $batch->{job_id} : undef,
                }
            );
            1;
        } or do {
            my $err = $@ || 'unknown error';
            chomp $err;
            Koha::Logger->get->warn("Failed to record AI usage: $err");
        };
    }

    my $sections = $class->split_sections( $content, scalar @packages );

    my @results;
    for my $i ( 0 .. $#packages ) {
        my $p        = $packages[$i];
        my $parsed   = $class->parse_section( $sections->[$i] // '' );
        my $marcxml  = $parsed->{marcxml};

        my ( $batch_id, $record_id, $err );
        if ( defined $marcxml && $marcxml =~ /<(?:record|collection)\b/i ) {
            eval {
                ( $batch_id, $record_id ) = $class->stage_marcxml($marcxml);
                1;
            } or do { $err = $@ // 'staging failed'; };
        }
        else {
            $err = 'No MARC record produced by the AI';
        }

        if ($err) {
            Koha::Plugin::Fi::Hypernova::AICataloguer::Store::update_package( $p->{aicat_prompt_package_id}, { status => 'failed', error => $err } );
            push @results, { package_id => $p->{aicat_prompt_package_id}, ok => 0, error => $err };
            next;
        }

        Koha::Plugin::Fi::Hypernova::AICataloguer::Store::create_report(
            {
                aicat_prompt_package_id => $p->{aicat_prompt_package_id},
                ai_notes               => $parsed->{notes},
                warnings               => $parsed->{warnings},
                marcxml                => $marcxml,
                import_batch_id        => $batch_id,
                import_record_id       => $record_id,
                status                 => 'draft',
            }
        );
        Koha::Plugin::Fi::Hypernova::AICataloguer::Store::update_package( $p->{aicat_prompt_package_id}, { status => 'done', error => undef } );
        push @results, { package_id => $p->{aicat_prompt_package_id}, ok => 1, import_record_id => $record_id };
    }

    return \@results;
}

=head2 build_messages

Build the OpenAI-compatible messages array for the given packages.

=cut

sub build_messages {
    my ( $class, $packages ) = @_;

    my $system = 'You are a MARC cataloguing agent. You will receive '
        . scalar(@$packages) . " cataloguing task(s).\n"
        . "For each task, produce a description of any uncertainties or issues regarding the cataloguing work, followed by the MARC record.\n"
        . "Separate the description and the MARC record with a line of exactly five hyphens (-----).\n"
        . "Separate each task's answer with a line of exactly five equals signs (=====).\n"
        . "Return only the requested sections, in task order.\n";

    my @messages = ( { role => 'system', content => $system } );

    for my $p (@$packages) {
        my $prompt = $class->resolve_prompt($p);
        my @content = ( { type => 'text', text => $prompt } );

        for my $img ( @{ Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_images( $p->{aicat_prompt_package_id} ) } ) {
            my $full = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_image( $img->{aicat_image_id} );
            next unless $full;
            push @content, Koha::Plugin::Fi::Hypernova::AICataloguer::AIClient->image_part( { data => $full->{data}, mime_type => $full->{mime_type} } );
        }

        push @messages, { role => 'user', content => \@content };
    }

    return \@messages;
}

=head2 resolve_prompt

Resolve the package's prompt template and substitute placeholders.

=cut

sub resolve_prompt {
    my ( $class, $package ) = @_;

    my $template = $package->{prompt};
    if ( !$template ) {
        my $row = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_prompt( $package->{prompt_code} // 'DEFAULT' )
            // Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_prompt('DEFAULT');
        $template = $row ? $row->{prompt} : '';
    }

    my @parts = map { $_->{part} // '(unlabelled)' } @{ Koha::Plugin::Fi::Hypernova::AICataloguer::Store::list_images( $package->{aicat_prompt_package_id} ) };

    my %vars = (
        'AICat-itemtype' => $package->{itemtype}    // '(none)',
        'description'    => $package->{description} // '(none)',
        'MARC-format'    => $package->{marc_format} // C4::Context->preference('marcflavour'),
        'MARC-encoding'  => $package->{marc_encoding} // 'MARCXML',
        'image-parts'    => join( ', ', @parts ),
    );

    my $out = $template // '';
    for my $k ( keys %vars ) {
        my $v = defined $vars{$k} ? $vars{$k} : '';
        $out =~ s/\Q<<$k>>\E/$v/g;
    }

    return $out;
}

=head2 split_sections

Split an AI response into per-package sections on the '=====' delimiter.

=cut

sub split_sections {
    my ( $class, $content, $expected ) = @_;
    $content //= '';

    my @sections = split( /={5,}/, $content );
    @sections = map { s/^\s+|\s+$//gr } @sections;

    while ( @sections < $expected ) {
        push @sections, '';
    }

    return [ @sections[ 0 .. $expected - 1 ] ];
}

=head2 parse_section

Extract the MARCXML and the AI notes from a single package section.

=cut

sub parse_section {
    my ( $class, $text ) = @_;
    $text //= '';

    my $marc;
    if ( $text =~ /(<record\b[^>]*>.*?<\/record>)/s ) {
        $marc = $1;
    }
    elsif ( $text =~ /(<collection\b[^>]*>.*?<\/collection>)/s ) {
        my $collection = $1;
        $marc = ( $collection =~ /(<record\b[^>]*>.*?<\/record>)/s ) ? $1 : $collection;
    }

    my @warnings;

    if ( defined $marc ) {
        my $notes = $text;
        $notes =~ s/\Q$marc\E//;
        my $warn_ref;
        ( $notes, $warn_ref ) = $class->_extract_warnings($notes);
        push @warnings, @$warn_ref;
        $notes =~ s/[-=]{5,}//g;
        $notes =~ s/^\s+|\s+$//g;
        return { notes => $notes, marcxml => $marc, warnings => join( "\n", @warnings ) };
    }

    my $notes = '';
    ( $notes, $marc ) = split( /-{5,}/, $text, 2 );
    $marc  //= '';
    $notes =~ s/^\s+|\s+$//g;
    $marc  =~ s/^\s+|\s+$//g;
    return { notes => $notes, marcxml => $marc, warnings => '' };
}

=head2 _extract_warnings

Remove XML fragments (XML prolog, <collection> wrappers and other stray
elements) from the notes and return them as warnings. These are kept for AI
prompt tuning.

=cut

sub _extract_warnings {
    my ( $class, $text ) = @_;
    my @warnings;

    # XML prolog / processing instructions
    while ( $text =~ /(<\?[^?]*\?>)/s ) {
        push @warnings, $1;
        $text =~ s/\Q$1\E//;
    }

    # <collection> wrappers
    while ( $text =~ /(<collection\b[^>]*>.*?<\/collection>)/s ) {
        push @warnings, $1;
        $text =~ s/\Q$1\E//;
    }

    # Any other well-formed XML element (open+close or self-closing)
    while ( $text =~ /(<[a-zA-Z_][\w:.-]*\b[^>]*>(?:.*?<\/[a-zA-Z_][\w:.-]*\b>|[^>]*\/>))/s ) {
        push @warnings, $1;
        $text =~ s/\Q$1\E//;
    }

    return ( $text, \@warnings );
}

=head2 stage_marcxml

Stage MARCXML into Koha's reservoir. Returns (batch_id, import_record_id).

=cut

sub parse_marcxml {
    my ( $class, $marcxml ) = @_;

    my $marcflavour = C4::Context->preference('marcflavour');
    my $format      = $marcflavour eq 'UNIMARC' ? 'UNIMARC' : 'USMARC';
    my $record      = MARC::Record->new_from_xml( $marcxml, 'UTF-8', $format );
    die "Could not parse MARCXML\n" unless $record;

    # MARCXML from the AI may omit the leader. A blank leader means MARC-8
    # encoding, causing MARC::Record to drop non-Latin characters when it
    # serialises USMARC/XML for the reservoir. Ensure a valid leader with the
    # UTF-8 encoding flag and UTF-8/NFC-normalised field values.
    my $leader = $record->leader // '';
    if ( length($leader) != 24 || $leader !~ /\S/ ) {
        $leader = '00000nam a2200000 a 4500';
        $record->leader($leader);
    }
    $record->encoding('UTF-8');
    SetUTF8Flag($record);

    return $record;
}

sub stage_marcxml {
    my ( $class, $marcxml ) = @_;

    my $record = $class->parse_marcxml($marcxml);

    my $batch_id = AddImportBatch(
        {
            overlay_action => 'create_new',
            import_status  => 'staging',
            batch_type     => 'batch',
            file_name      => 'aicataloguer',
            record_type    => 'biblio',
        }
    );
    my $import_record_id = AddBiblioToBatch( $batch_id, 1, $record, 'UTF-8', 1 );

    return ( $batch_id, $import_record_id );
}

=head2 import_report

Commit a report's staged record into the catalogue.

=cut

sub import_report {
    my ( $class, $report_id ) = @_;

    my $report = Koha::Plugin::Fi::Hypernova::AICataloguer::Store::get_report($report_id) or die "Report $report_id not found\n";
    die "Report has no import batch\n" unless $report->{import_batch_id};
    die "Report has already been imported\n" if $report->{status} eq 'imported' || $report->{biblionumber};

    my ($added) = BatchCommitRecords( { batch_id => $report->{import_batch_id}, framework => '' } );

    my $biblionumber = C4::Context->dbh->selectrow_array(
        'SELECT matched_biblionumber FROM import_biblios WHERE import_record_id = ?',
        undef, $report->{import_record_id}
    );

    Koha::Plugin::Fi::Hypernova::AICataloguer::Store::update_report( $report_id, { status => 'imported', biblionumber => $biblionumber } );
    Koha::Plugin::Fi::Hypernova::AICataloguer::Store::update_package( $report->{aicat_prompt_package_id}, { status => 'imported' } );

    my $cover_image = eval {
        Koha::Plugin::Fi::Hypernova::AICataloguer::CoverImage->attach_from_package(
            {
                package_id   => $report->{aicat_prompt_package_id},
                biblionumber => $biblionumber,
            }
        );
    };
    if ($@) {
        my $err = $@ || 'unknown error';
        chomp $err;
        $cover_image = { attached => 0, status => 'error', message => $err };
    }

    return { added => $added, biblionumber => $biblionumber, cover_image => $cover_image };
}

1;
