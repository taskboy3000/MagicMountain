use Modern::Perl;
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;
use Test::More;
use File::Temp qw(tempfile);
use File::Slurp qw(write_file);

use_ok('MagicMountain::Model::Character');

my ($fh, $file) = tempfile(SUFFIX => '.json', UNLINK => 1);
write_file($file, '{}');

my $model = MagicMountain::Model::Character->new(file => $file);

subtest 'delete with explicit id' => sub {
    my $c = $model->create(name => 'alice', account_id => 'a1', season_id => 's1');
    $c->save;
    my $id = $c->getCol('id');
    ok($id, 'id assigned');

    my $result = $model->delete($id);
    ok($result, 'delete returns true');

    my $loaded = $model->get($id);
    is($loaded, undef, 'row gone after delete');
};

subtest 'delete with no arg on instance' => sub {
    my $c = $model->create(name => 'bob', account_id => 'a2', season_id => 's1');
    $c->save;
    my $id = $c->getCol('id');

    my $result = $c->delete;
    ok($result, 'instance delete returns true');

    my $loaded = $model->get($id);
    is($loaded, undef, 'row gone after instance delete');
};

subtest 'delete on unsaved instance' => sub {
    my $c = $model->create(name => 'carol', account_id => 'a3', season_id => 's1');
    is($c->getCol('id'), undef, 'no id before save');

    my $result = $c->delete;
    is($result, undef, 'delete on unsaved returns undef');
};

subtest 'delete backward compatible with explicit id' => sub {
    my $c = $model->create(name => 'dave', account_id => 'a4', season_id => 's1');
    $c->save;
    my $id = $c->getCol('id');

    my $result = $model->delete($id);
    ok($result, 'delete with id still works');
};

subtest 'delete_many removes rows in one batch' => sub {
    my $ids;
    for my $name (qw(frank grace heidi)) {
        my $c = $model->create(name => $name, account_id => "a_$name", season_id => 's1');
        $c->save;
        push @$ids, $c->getCol('id');
    }

    my $removed = $model->delete_many(@$ids);
    is($removed, 3, 'delete_many reports rows removed');

    is($model->get($_), undef, "row $_ gone") for @$ids;

    # Rows not in the batch survive.
    my $keep = $model->create(name => 'ivan', account_id => 'a_ivan', season_id => 's1');
    $keep->save;
    ok($model->get($keep->getCol('id')), 'untouched row survives delete_many');
};

subtest 'delete_many ignores unknown ids and empty batches' => sub {
    my $c = $model->create(name => 'judy', account_id => 'a_judy', season_id => 's1');
    $c->save;

    my $removed = $model->delete_many('nonexistent-id', $c->getCol('id'));
    is($removed, 1, 'only real rows count');
    is($model->get($c->getCol('id')), undef, 'real row gone');

    my $none = $model->delete_many('also-nonexistent');
    is($none, 0, 'no rows removed returns 0');

    is($model->delete_many(), 0, 'empty batch returns 0');
};

subtest 'delete_many persists to disk' => sub {
    my $c = $model->create(name => 'ken', account_id => 'a_ken', season_id => 's1');
    $c->save;
    my $id = $c->getCol('id');

    $model->delete_many($id);

    # A fresh model instance reading the same file must see the deletion.
    my $fresh = MagicMountain::Model::Character->new(file => $file);
    is($fresh->get($id), undef, 'deletion visible after reload');
};

done_testing;
