package Koha::Plugin::Fi::Hypernova::AICataloguer::Store;

# Copyright 2026 Hypernova Oy
#
# Raw-DBI data access for the plugin tables. Kept in one place so services and
# transports (REST/CLI) do not embed SQL.

use Modern::Perl;

use C4::Context;
use DBI qw(:sql_types);

use constant PREFIX => 'koha_plugin_fi_hypernova_aicataloguer';

sub _table {
    my ($name) = @_;
    return PREFIX . '_' . $name;
}

sub dbh { return C4::Context->dbh; }

my %ALLOWED_COLUMNS = (
    aicat_prompt_batches => { map { $_ => 1 }
        qw(job_id status ai_batch_size marc_format marc_encoding prompt_code prompt committed_on created_by) },
    aicat_prompt_packages => { map { $_ => 1 }
        qw(aicat_prompt_batch_id description itemtype marc_format marc_encoding prompt_code prompt status error created_by) },
    aicat_reports => { map { $_ => 1 }
        qw(ai_notes warnings marcxml import_batch_id import_record_id biblionumber status) },
);

sub _check_columns {
    my ( $table, $fields ) = @_;
    my $ok = $ALLOWED_COLUMNS{$table};
    die "Unknown table '$table'\n" unless $ok;
    for my $c ( keys %$fields ) {
        die "Refusing to update unknown column '$c' in $table\n" unless $ok->{$c};
    }
}

# --- prompts ---------------------------------------------------------------

sub list_prompts {
    return dbh->selectall_arrayref(
        'SELECT prompt_code, title, prompt FROM ' . _table('aicat_prompts') . ' ORDER BY prompt_code',
        { Slice => {} }
    );
}

sub get_prompt {
    my ($code) = @_;
    return dbh->selectrow_hashref(
        'SELECT prompt_code, title, prompt FROM ' . _table('aicat_prompts') . ' WHERE prompt_code = ?',
        undef, $code
    );
}

sub save_prompt {
    my ($code, $title, $prompt) = @_;
    dbh->do(
        'REPLACE INTO ' . _table('aicat_prompts') . ' (prompt_code, title, prompt) VALUES (?,?,?)',
        undef, $code, $title, $prompt
    );
    return $code;
}

sub delete_prompt {
    my ($code) = @_;
    dbh->do( 'DELETE FROM ' . _table('aicat_prompts') . ' WHERE prompt_code = ?', undef, $code );
}

# --- batches ---------------------------------------------------------------

sub create_batch {
    my ($fields) = @_;
    my $dbh = dbh;
    my $sth = $dbh->prepare(
        'INSERT INTO ' . _table('aicat_prompt_batches') .
        ' (status, ai_batch_size, marc_format, marc_encoding, prompt_code, prompt, created_by, created_on)
         VALUES (?,?,?,?,?,?,?,NOW())'
    );
    $sth->execute(
        $fields->{status}       // 'open',
        $fields->{ai_batch_size} // 10,
        $fields->{marc_format},
        $fields->{marc_encoding},
        $fields->{prompt_code},
        $fields->{prompt},
        $fields->{created_by}   // 0,
    );
    return $dbh->{'mysql_insertid'};
}

sub get_batch {
    my ($id) = @_;
    return dbh->selectrow_hashref(
        'SELECT * FROM ' . _table('aicat_prompt_batches') . ' WHERE aicat_prompt_batch_id = ?',
        undef, $id
    );
}

sub list_batches {
    return dbh->selectall_arrayref(
        'SELECT * FROM ' . _table('aicat_prompt_batches') . ' ORDER BY aicat_prompt_batch_id DESC',
        { Slice => {} }
    );
}

sub delete_batch {
    my ($id) = @_;
    dbh->do( 'DELETE FROM ' . _table('aicat_prompt_batches') . ' WHERE aicat_prompt_batch_id = ?', undef, $id );
}

sub update_batch {
    my ($id, $fields) = @_;
    _check_columns( 'aicat_prompt_batches', $fields );
    my @cols = grep { $_ ne 'aicat_prompt_batch_id' } keys %$fields;
    return unless @cols;
    my $set = join ', ', map { "$_ = ?" } @cols;
    my @vals = map { $fields->{$_} } @cols;
    push @vals, $id;
    dbh->do( "UPDATE " . _table('aicat_prompt_batches') . " SET $set WHERE aicat_prompt_batch_id = ?", undef, @vals );
}

# --- packages --------------------------------------------------------------

sub create_package {
    my ($fields) = @_;
    my $dbh = dbh;
    my $sth = $dbh->prepare(
        'INSERT INTO ' . _table('aicat_prompt_packages') .
        ' (aicat_prompt_batch_id, description, itemtype, marc_format, marc_encoding, prompt_code, prompt, status, created_by, created_on)
         VALUES (?,?,?,?,?,?,?,?,?,NOW())'
    );
    $sth->execute(
        $fields->{aicat_prompt_batch_id},
        $fields->{description},
        $fields->{itemtype},
        $fields->{marc_format},
        $fields->{marc_encoding},
        $fields->{prompt_code},
        $fields->{prompt},
        $fields->{status} // 'new',
        $fields->{created_by} // 0,
    );
    return $dbh->{'mysql_insertid'};
}

sub get_package {
    my ($id) = @_;
    return dbh->selectrow_hashref(
        'SELECT * FROM ' . _table('aicat_prompt_packages') . ' WHERE aicat_prompt_package_id = ?',
        undef, $id
    );
}

sub list_packages {
    my ($filter) = @_;
    $filter //= {};

    my @where;
    my @vals;
    if ( $filter->{aicat_prompt_batch_id} ) {
        push @where, 'aicat_prompt_batch_id = ?';
        push @vals, $filter->{aicat_prompt_batch_id};
    }
    if ( $filter->{status} ) {
        push @where, 'status = ?';
        push @vals, $filter->{status};
    }
    if ( $filter->{job_id} ) {
        push @where, 'aicat_prompt_batch_id IN (SELECT aicat_prompt_batch_id FROM ' . _table('aicat_prompt_batches') . ' WHERE job_id = ?)';
        push @vals, $filter->{job_id};
    }

    my $sql = 'SELECT * FROM ' . _table('aicat_prompt_packages');
    $sql .= ' WHERE ' . join(' AND ', @where) if @where;
    $sql .= ' ORDER BY aicat_prompt_package_id DESC';
    if ( $filter->{limit} ) {
        $sql .= ' LIMIT ? OFFSET ?';
        push @vals, int( $filter->{limit} ), int( $filter->{offset} // 0 );
    }

    return dbh->selectall_arrayref( $sql, { Slice => {} }, @vals );
}

sub update_package {
    my ($id, $fields) = @_;
    _check_columns( 'aicat_prompt_packages', $fields );
    my @cols = grep { $_ ne 'aicat_prompt_package_id' } keys %$fields;
    return unless @cols;
    my $set = join ', ', map { "$_ = ?" } @cols;
    my @vals = map { $fields->{$_} } @cols;
    push @vals, $id;
    dbh->do( "UPDATE " . _table('aicat_prompt_packages') . " SET $set WHERE aicat_prompt_package_id = ?", undef, @vals );
}

sub delete_package {
    my ($id) = @_;
    dbh->do( 'DELETE FROM ' . _table('aicat_prompt_packages') . ' WHERE aicat_prompt_package_id = ?', undef, $id );
}

sub next_pending_package_ids_in_batch {
    my ( $batch_id, $limit ) = @_;
    $limit ||= 10;
    return dbh->selectcol_arrayref(
        'SELECT aicat_prompt_package_id FROM ' . _table('aicat_prompt_packages') .
        " WHERE aicat_prompt_batch_id = ? AND status = 'new' ORDER BY aicat_prompt_package_id LIMIT ?",
        undef, $batch_id, $limit
    );
}

sub adjacent_package_id {
    my ( $package_id, $batch_id, $direction ) = @_;
    my $op    = $direction && $direction eq 'prev' ? '<' : '>';
    my $order = $direction && $direction eq 'prev' ? 'DESC' : 'ASC';
    my @where = ("aicat_prompt_package_id $op ?");
    my @vals  = ($package_id);
    if ( defined $batch_id ) {
        push @where, 'aicat_prompt_batch_id = ?';
        push @vals, $batch_id;
    }
    my $sql = 'SELECT aicat_prompt_package_id FROM ' . _table('aicat_prompt_packages')
        . ' WHERE ' . join( ' AND ', @where )
        . " ORDER BY aicat_prompt_package_id $order LIMIT 1";
    return dbh->selectrow_array( $sql, undef, @vals );
}

sub pending_packages_in_batch {
    my ($batch_id) = @_;
    return dbh->selectall_arrayref(
        'SELECT * FROM ' . _table('aicat_prompt_packages') .
        " WHERE aicat_prompt_batch_id = ? AND status = 'new' ORDER BY aicat_prompt_package_id",
        { Slice => {} }, $batch_id
    );
}

sub package_counts {
    return dbh->selectrow_hashref(
        'SELECT
           SUM(status = \'new\') AS new,
           SUM(status = \'processing\') AS processing,
           SUM(status = \'done\') AS done,
           SUM(status = \'failed\') AS failed,
           SUM(status = \'imported\') AS imported
         FROM ' . _table('aicat_prompt_packages')
    );
}

# --- images ----------------------------------------------------------------

sub create_image {
    my ($fields) = @_;
    my $dbh = dbh;
    my $sth = $dbh->prepare(
        'INSERT INTO ' . _table('aicat_images') .
        ' (aicat_prompt_package_id, part, mime_type, filename, data, sort_order, created_on)
         VALUES (?,?,?,?,?,?,NOW())'
    );
    $sth->bind_param( 1, $fields->{aicat_prompt_package_id} );
    $sth->bind_param( 2, $fields->{part} );
    $sth->bind_param( 3, $fields->{mime_type} );
    $sth->bind_param( 4, $fields->{filename} );
    $sth->bind_param( 5, $fields->{data}, { TYPE => SQL_BLOB } );
    $sth->bind_param( 6, $fields->{sort_order} // 0 );
    $sth->execute;
    return $dbh->{'mysql_insertid'};
}

sub list_images {
    my ($package_id) = @_;
    return dbh->selectall_arrayref(
        'SELECT aicat_image_id, aicat_prompt_package_id, part, mime_type, filename, sort_order
         FROM ' . _table('aicat_images') . ' WHERE aicat_prompt_package_id = ? ORDER BY sort_order',
        { Slice => {} }, $package_id
    );
}

sub get_image {
    my ($image_id) = @_;
    my $row = dbh->selectrow_hashref(
        'SELECT * FROM ' . _table('aicat_images') . ' WHERE aicat_image_id = ?',
        undef, $image_id
    );
    return $row;
}

# --- reports ---------------------------------------------------------------

sub create_report {
    my ($fields) = @_;
    my $dbh = dbh;
    my $sth = $dbh->prepare(
        'INSERT INTO ' . _table('aicat_reports') .
        ' (aicat_prompt_package_id, ai_notes, warnings, marcxml, import_batch_id, import_record_id, biblionumber, status, created_on)
         VALUES (?,?,?,?,?,?,?,?,NOW())'
    );
    $sth->bind_param( 1, $fields->{aicat_prompt_package_id} );
    $sth->bind_param( 2, $fields->{ai_notes} );
    $sth->bind_param( 3, $fields->{warnings} );
    $sth->bind_param( 4, $fields->{marcxml} );
    $sth->bind_param( 5, $fields->{import_batch_id} );
    $sth->bind_param( 6, $fields->{import_record_id} );
    $sth->bind_param( 7, $fields->{biblionumber} );
    $sth->bind_param( 8, $fields->{status} // 'draft' );
    $sth->execute;
    return $dbh->{'mysql_insertid'};
}

sub get_report {
    my ($id) = @_;
    return dbh->selectrow_hashref(
        'SELECT * FROM ' . _table('aicat_reports') . ' WHERE aicat_report_id = ?',
        undef, $id
    );
}

sub latest_report_for_package {
    my ($package_id) = @_;
    return dbh->selectrow_hashref(
        'SELECT * FROM ' . _table('aicat_reports') .
        ' WHERE aicat_prompt_package_id = ? ORDER BY aicat_report_id DESC LIMIT 1',
        undef, $package_id
    );
}

sub update_report {
    my ($id, $fields) = @_;
    _check_columns( 'aicat_reports', $fields );
    my @cols = grep { $_ ne 'aicat_report_id' } keys %$fields;
    return unless @cols;
    my $set = join ', ', map { "$_ = ?" } @cols;
    my @vals = map { $fields->{$_} } @cols;
    push @vals, $id;
    dbh->do( "UPDATE " . _table('aicat_reports') . " SET $set WHERE aicat_report_id = ?", undef, @vals );
}


# --- AI usage / cost analytics --------------------------------------------

sub create_ai_usage {
    my ($fields) = @_;
    my $dbh = dbh;
    my $sth = $dbh->prepare(
        'INSERT INTO ' . _table('aicat_ai_usages') .
        ' (aicat_prompt_batch_id, job_id, model, response_id, package_count,
           prompt_tokens, completion_tokens, total_tokens, cached_tokens,
           cache_miss_tokens, reasoning_tokens, cost, currency, cost_source,
           raw_usage, created_on)
         VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,NOW())'
    );
    $sth->execute(
        $fields->{aicat_prompt_batch_id},
        $fields->{job_id},
        $fields->{model},
        $fields->{response_id},
        $fields->{package_count} // 0,
        $fields->{prompt_tokens} // 0,
        $fields->{completion_tokens} // 0,
        $fields->{total_tokens} // 0,
        $fields->{cached_tokens} // 0,
        $fields->{cache_miss_tokens} // 0,
        $fields->{reasoning_tokens} // 0,
        $fields->{cost},
        $fields->{currency},
        $fields->{cost_source},
        $fields->{raw_usage},
    );
    return $dbh->{'mysql_insertid'};
}

sub create_ai_usage_package {
    my ($fields) = @_;
    my $dbh = dbh;
    my $sth = $dbh->prepare(
        'INSERT INTO ' . _table('aicat_ai_usage_packages') .
        ' (aicat_ai_usage_id, aicat_prompt_package_id, allocated_cost,
           allocated_prompt_tokens, allocated_completion_tokens,
           allocated_total_tokens, created_on)
         VALUES (?,?,?,?,?,?,NOW())'
    );
    $sth->execute(
        $fields->{aicat_ai_usage_id},
        $fields->{aicat_prompt_package_id},
        $fields->{allocated_cost},
        $fields->{allocated_prompt_tokens} // 0,
        $fields->{allocated_completion_tokens} // 0,
        $fields->{allocated_total_tokens} // 0,
    );
    return $dbh->{'mysql_insertid'};
}

sub list_ai_usages_for_batch {
    my ($batch_id) = @_;
    return dbh->selectall_arrayref(
        'SELECT * FROM ' . _table('aicat_ai_usages') . ' WHERE aicat_prompt_batch_id = ? ORDER BY aicat_ai_usage_id',
        { Slice => {} }, $batch_id
    );
}

sub list_package_usages {
    my ($package_id) = @_;
    return dbh->selectall_arrayref(
        'SELECT u.*, up.allocated_cost, up.allocated_prompt_tokens,
                up.allocated_completion_tokens, up.allocated_total_tokens
         FROM ' . _table('aicat_ai_usage_packages') . ' up
         JOIN ' . _table('aicat_ai_usages') . ' u ON u.aicat_ai_usage_id = up.aicat_ai_usage_id
         WHERE up.aicat_prompt_package_id = ?
         ORDER BY u.aicat_ai_usage_id',
        { Slice => {} }, $package_id
    );
}

sub usage_summary_for_batch {
    my ($batch_id) = @_;
    my $rows = dbh->selectall_arrayref(
        'SELECT currency, COUNT(*) AS calls, COALESCE(SUM(cost),0) AS total_cost,
                COALESCE(SUM(prompt_tokens),0) AS prompt_tokens,
                COALESCE(SUM(completion_tokens),0) AS completion_tokens,
                COALESCE(SUM(total_tokens),0) AS total_tokens
         FROM ' . _table('aicat_ai_usages') . '
         WHERE aicat_prompt_batch_id = ?
         GROUP BY currency
         ORDER BY calls DESC, currency',
        { Slice => {} }, $batch_id
    );
    return _merge_usage_rows($rows);
}

sub usage_summary_for_package {
    my ($package_id) = @_;
    my $rows = dbh->selectall_arrayref(
        'SELECT u.currency, COUNT(*) AS calls, COALESCE(SUM(up.allocated_cost),0) AS total_cost,
                COALESCE(SUM(up.allocated_prompt_tokens),0) AS prompt_tokens,
                COALESCE(SUM(up.allocated_completion_tokens),0) AS completion_tokens,
                COALESCE(SUM(up.allocated_total_tokens),0) AS total_tokens
         FROM ' . _table('aicat_ai_usage_packages') . ' up
         JOIN ' . _table('aicat_ai_usages') . ' u ON u.aicat_ai_usage_id = up.aicat_ai_usage_id
         WHERE up.aicat_prompt_package_id = ?
         GROUP BY u.currency
         ORDER BY calls DESC, u.currency',
        { Slice => {} }, $package_id
    );
    return _merge_usage_rows($rows);
}

sub usage_summaries_for_packages {
    my ($package_ids) = @_;
    return {} unless $package_ids && @$package_ids;

    my %by_pkg;
    my @all = @$package_ids;
    while (@all) {
        my @chunk = splice( @all, 0, 500 );
        my $placeholders = join(',', ('?') x @chunk);
        my $rows = dbh->selectall_arrayref(
            'SELECT up.aicat_prompt_package_id AS package_id, u.currency, COUNT(*) AS calls,
                    COALESCE(SUM(up.allocated_cost),0) AS total_cost,
                    COALESCE(SUM(up.allocated_prompt_tokens),0) AS prompt_tokens,
                    COALESCE(SUM(up.allocated_completion_tokens),0) AS completion_tokens,
                    COALESCE(SUM(up.allocated_total_tokens),0) AS total_tokens
             FROM ' . _table('aicat_ai_usage_packages') . ' up
             JOIN ' . _table('aicat_ai_usages') . ' u ON u.aicat_ai_usage_id = up.aicat_ai_usage_id
             WHERE up.aicat_prompt_package_id IN (' . $placeholders . ')
             GROUP BY up.aicat_prompt_package_id, u.currency',
            { Slice => {} }, @chunk
        );
        for my $row (@$rows) {
            push @{ $by_pkg{ $row->{package_id} } }, $row;
        }
    }
    return { map { $_ => _merge_usage_rows( $by_pkg{$_} ) } keys %by_pkg };
}

sub usage_summaries_for_batches {
    my ($batch_ids) = @_;
    return {} unless $batch_ids && @$batch_ids;

    my %by_batch;
    my @all = @$batch_ids;
    while (@all) {
        my @chunk = splice( @all, 0, 500 );
        my $placeholders = join(',', ('?') x @chunk);
        my $rows = dbh->selectall_arrayref(
            'SELECT aicat_prompt_batch_id AS batch_id, currency, COUNT(*) AS calls,
                    COALESCE(SUM(cost),0) AS total_cost,
                    COALESCE(SUM(prompt_tokens),0) AS prompt_tokens,
                    COALESCE(SUM(completion_tokens),0) AS completion_tokens,
                    COALESCE(SUM(total_tokens),0) AS total_tokens
             FROM ' . _table('aicat_ai_usages') . '
             WHERE aicat_prompt_batch_id IN (' . $placeholders . ')
             GROUP BY aicat_prompt_batch_id, currency',
            { Slice => {} }, @chunk
        );
        for my $row (@$rows) {
            push @{ $by_batch{ $row->{batch_id} } }, $row;
        }
    }
    return { map { $_ => _merge_usage_rows( $by_batch{$_} ) } keys %by_batch };
}

sub _merge_usage_rows {
    my ($rows) = @_;
    if ( !$rows || !@$rows ) {
        return { calls => 0, total_cost => 0, currency => undef, prompt_tokens => 0, completion_tokens => 0, total_tokens => 0 };
    }
    my %summary = (
        calls => 0, total_cost => 0, currency => $rows->[0]{currency},
        prompt_tokens => 0, completion_tokens => 0, total_tokens => 0,
    );
    for my $row (@$rows) {
        $summary{calls}             += $row->{calls}             // 0;
        $summary{total_cost}        += $row->{total_cost}        // 0;
        $summary{prompt_tokens}     += $row->{prompt_tokens}     // 0;
        $summary{completion_tokens} += $row->{completion_tokens} // 0;
        $summary{total_tokens}      += $row->{total_tokens}      // 0;
    }
    return \%summary;
}

sub commit_batch {
    my ( $batch_id, $job_id ) = @_;
    dbh->do(
        'UPDATE ' . _table('aicat_prompt_batches') . ' SET status = ?, job_id = ?, committed_on = NOW() WHERE aicat_prompt_batch_id = ?',
        undef, 'queued', $job_id, $batch_id
    );
}

sub claim_batch {
    my ($batch_id) = @_;
    my $rows = dbh->do(
        'UPDATE ' . _table('aicat_prompt_batches') .
        " SET status = 'queued', committed_on = NOW() WHERE aicat_prompt_batch_id = ? AND status NOT IN ('queued','running') AND EXISTS (SELECT 1 FROM " . _table('aicat_prompt_packages') . " WHERE aicat_prompt_batch_id = ? AND status = 'new')",
        undef, $batch_id, $batch_id
    );
    return ( defined $rows && $rows > 0 ) ? 1 : 0;
}

1;
