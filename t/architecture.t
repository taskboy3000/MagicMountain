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

my @controller_files = grep { -f } glob("$FindBin::Bin/../lib/MagicMountain/Controller/*.pm");
for my $file (@controller_files) {
    open my $fh, '<', $file or die "Cannot open $file: $!";
    my $content = do { local $/; <$fh> };
    close $fh;

    (my $label = $file) =~ s|.*/lib/||;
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

# ── Boundary: tests do not poke internals ──────────────────────────
# Test files must not reach into private internals: _-prefixed method
# and attribute references (->_foo, including camelCase like _saveTable)
# or mutating ->table access (assignment into ->table->{...}, delete from
# ->table). Read-only iteration over ->table (keys/values/grep/values
# for batch loops) is ALLOWED per the AGENTS.md batch pattern.
#
# The exception list below pins the known violation count per file; a
# file may not gain new violations (count above the pin fails), and the
# pins only ever shrink — burn down by migrating to a public API or
# deleting the probe with the code it probes.

my %internals_exceptions = (
    # _load YAML-validation dies_ok probes; no public seam yet.
    't/service_random_events.t' => { privates => 42 },
    # _finds_summary text probes; public seam via calculate_climate.
    't/dominance_finds.t' => { privates => 18 },
    # _find_spec/_apply_defaults/_specs test-oracle probes.
    't/activity_prospecting.t' => { privates => 17 },
    # _pick_reaction (no public seam yet) via Activity::MarketVisit.
    't/market_visit.t' => { privates => 3 },
    # _rollover probes on DailyMaintenance.
    't/bot_window_fence.t' => { privates => 2 },
    't/maintenance.t' => { privates => 1 },
    # _saveTable batch-write calls; public save_table exists.
    't/bot_routine.t' => { privates => 1 },
    't/service_pvp.t' => { privates => 2 },
    # Model-layer tests exercise the model's own internals (the lib/
    # gate above exempts MagicMountain/Model.pm for the same reason).
    't/model.t' => { privates => 1, tables => 16 },
    't/model_save_table_edit.t' => { tables => 5 },
    # _item_view probe (controller-private; public seam is /shed route).
    't/shed.t' => { privates => 1 },
);

my @test_files;
find({
    wanted => sub {
        return unless -f $_ && ( /\.t$/ || /\.pm$/ );
        my $rel = $_;
        $rel =~ s|^\Q$FindBin::Bin/../\E|| or return;
        return unless $rel =~ m{^t/};
        return if $rel eq 't/architecture.t';   # the gate itself
        push @test_files, $_;
    },
    no_chdir => 1,
}, "$FindBin::Bin/../t");

for my $file (sort @test_files) {
    open my $fh, '<', $file or die "Cannot open $file: $!";
    my $content = do { local $/; <$fh> };
    close $fh;

    # Strip full-line comments so prose about internals doesn't trip the
    # gate (no trailing-comment hits exist today; re-check if that changes).
    $content =~ s/^\s*#.*\n//gm;

    (my $label = $file) =~ s|.*/t/||;
    $label = "t/$label";
    my $exc = $internals_exceptions{$label} // {};

    my $privates = () = $content =~ /->_\w+/g;
    ok($privates <= ($exc->{privates} // 0),
        "$label has no new private _member references (found $privates, pinned "
      . ($exc->{privates} // 0) . ')');

    my $table_mutations = () = $content =~ /->table->\{[^}]+\}\s*=(?!=)/g;
    my $table_deletes   = () = $content =~ /delete\s+[^;]*?->table->\{/g;
    my $tables          = $table_mutations + $table_deletes;
    ok($tables <= ($exc->{tables} // 0),
        "$label has no new ->table mutations (found $tables, pinned "
      . ($exc->{tables} // 0) . ')');
}

done_testing;
