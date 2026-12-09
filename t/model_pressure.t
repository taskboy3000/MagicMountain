use Modern::Perl;
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;
use Test::More;
use File::Temp qw(tempdir);
use File::Slurp qw(write_file);

use_ok('MagicMountain::Model::Pressure');

# Each subtest gets its own file + model: the model's load() caches by
# mtime/size and rows persist in the shared table, so a leftover active
# pressure from one subtest would legitimately match the next subtest's
# queries. Isolation keeps each assertion about its own rows.
sub fresh_model {
    my $dir  = tempdir(CLEANUP => 1);
    my $file = "$dir/pressures.json";
    write_file($file, '{}');
    return (MagicMountain::Model::Pressure->new(file => $file), $file);
}

sub mk_pressure {
    my ($model, %over) = @_;
    my %cols = (
        attacker_id => 'a1',
        target_id   => 'c1',
        faction_id  => 'syndicate',
        effect_type => 'pressure',
        %over,
    );
    my $row = $model->create(%cols);
    $row->save;
    return $row->getCol('id');
}

subtest 'active pressure is found and kept' => sub {
    my ($model, $file) = fresh_model();
    my $id = mk_pressure($model);
    my $found = $model->find_active_for_target('c1', 'syndicate');
    is(scalar @$found, 1, 'active pressure found');
    is($found->[0]->getCol('id'), $id, 'correct row');

    my $fresh = MagicMountain::Model::Pressure->new(file => $file);
    ok($fresh->get($id), 'active row survives the purge pass');
};

subtest 'stale pressure is purged, not returned' => sub {
    my ($model, $file) = fresh_model();
    my $id = mk_pressure($model, createdAt => time - (10 * 86400));

    my $found = $model->find_active_for_target('c1', 'syndicate', 5);
    is(scalar @$found, 0, 'stale pressure not active');

    my $fresh = MagicMountain::Model::Pressure->new(file => $file);
    is($fresh->get($id), undef, 'stale row purged from the table and file');
};

subtest 'fully consumed pressure is purged regardless of age' => sub {
    my ($model, $file) = fresh_model();
    my $id = mk_pressure($model, target_consumed => 1, attacker_consumed => 1);

    my $found = $model->find_active_for_target('c1', 'syndicate');
    is(scalar @$found, 0, 'consumed pressure not active');

    my $fresh = MagicMountain::Model::Pressure->new(file => $file);
    is($fresh->get($id), undef, 'fully consumed row purged');
};

subtest 'partially consumed pressure is kept for the other side' => sub {
    my ($model, $file) = fresh_model();
    my $id = mk_pressure($model, target_consumed => 1);

    my $as_target = $model->find_active_for_target('c1', 'syndicate');
    is(scalar @$as_target, 0, 'consumed on target side: not active as target');

    my $as_attacker = $model->find_active_for_attacker('a1', 'syndicate');
    is(scalar @$as_attacker, 1, 'still active on attacker side');

    my $fresh = MagicMountain::Model::Pressure->new(file => $file);
    ok($fresh->get($id), 'partially consumed row not purged');
};

subtest 'other factions and chars are untouched by the purge' => sub {
    my ($model, $file) = fresh_model();
    my $mine    = mk_pressure($model, createdAt => time - (10 * 86400));
    my $theirs  = mk_pressure($model, faction_id => 'faculty',
        createdAt => time - (10 * 86400));
    my $other_c = mk_pressure($model, target_id => 'c2',
        createdAt => time - (10 * 86400));

    $model->find_active_for_target('c1', 'syndicate', 5);

    my $fresh = MagicMountain::Model::Pressure->new(file => $file);
    is($fresh->get($mine),   undef,  'my stale row purged');
    ok($fresh->get($theirs), 'other faction row untouched');
    ok($fresh->get($other_c), 'other char row untouched');
};

subtest 'count_active_on delegates to find_active_for_target' => sub {
    my ($model) = fresh_model();
    mk_pressure($model);
    mk_pressure($model);
    is($model->count_active_on('c1', 'syndicate'), 2, 'count matches active rows');
};

done_testing;