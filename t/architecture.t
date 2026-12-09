use Modern::Perl;
use Test::More;
use File::Find;
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

# ── Boundary: Activities and Transcript ────────────────────────────
# Activities must not call $self->app->transcript directly.
# They inherit _log_event() from MagicMountain::Activity for transcript writes.

my @activity_files = grep { -f } glob("$FindBin::Bin/../lib/MagicMountain/Activity/*.pm");
for my $file (@activity_files) {
    open my $fh, '<', $file or die "Cannot open $file: $!";
    my $content = do { local $/; <$fh> };
    close $fh;

    (my $label = $file) =~ s|.*/lib/||;
    ok($content !~ /\$self->app->transcript/,
        "$label does not call \$self->app->transcript directly");
}

# ── Boundary: Controller row access ────────────────────────────────
# Controllers must not access ->row directly; they should use getCol/setCol.
# Exception: Controller/Game.pm reads $char_model->row for pending_activity_id.

my @controller_files = grep { -f } glob("$FindBin::Bin/../lib/MagicMountain/Controller/*.pm");
for my $file (@controller_files) {
    open my $fh, '<', $file or die "Cannot open $file: $!";
    my $content = do { local $/; <$fh> };
    close $fh;

    (my $label = $file) =~ s|.*/lib/||;
    next if $label eq 'MagicMountain/Controller/Game.pm';  # known exception
    ok($content !~ /->row\b/,
        "$label does not access ->row directly");
}

# ── Boundary: Template model mutations ─────────────────────────────
# Templates are pure renderers. They must not call model mutation methods.

my @template_files = grep { -f } glob("$FindBin::Bin/../templates/**/*.html.ep");
for my $file (@template_files) {
    open my $fh, '<', $file or die "Cannot open $file: $!";
    my $content = do { local $/; <$fh> };
    close $fh;

    (my $label = $file) =~ s|.*/templates/||;
    ok($content !~ /->(save|delete|create|setCol|nullCol)\b/,
        "$label does not call model mutation methods");
}

# ── Boundary: table mutation and _saveTable are model-internal ────
# Only the base Model and Model subclasses may delete rows from ->table
# directly or call the private _saveTable. Everyone else uses the public
# API (get/setCol/sync_row/save_table/delete/delete_many). Iterating
# `keys %{ $model->table }` for batch loops is allowed (AGENTS.md batch
# pattern); mutating cells or calling _saveTable is not.
# Exception: MagicMountain/Activity.pm owns the documented _saveTable
# delegation to its store for deferred-write batching.

my @lib_files;
find({
    wanted => sub {
        return unless -f $_ && /\.pm$/;
        my $rel = $_;
        $rel =~ s|^\Q$FindBin::Bin/../lib/\E|| or return;
        return unless $rel =~ m{^MagicMountain(?:\.pm|/)};
        push @lib_files, $_;
    },
    no_chdir => 1,
}, "$FindBin::Bin/../lib");
for my $file (sort @lib_files) {
    open my $fh, '<', $file or die "Cannot open $file: $!";
    my $content = do { local $/; <$fh> };
    close $fh;

    (my $label = $file) =~ s|.*/lib/||;
    next if $label eq 'MagicMountain/Model.pm';

    my $allow_saveTable = ($label eq 'MagicMountain/Activity.pm') ? 1 : 0;

    ok($content !~ /delete\s+\$\w+(?:->\w+)*->table->\{/,
        "$label does not delete rows from ->table directly");
    ok($content !~ /->table->\{[^}]+\}\s*=(?!=)/,
        "$label does not assign into ->table directly");
    ok($allow_saveTable || $content !~ /_saveTable\b/,
        "$label does not call the private _saveTable");
}

done_testing;
