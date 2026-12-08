use Modern::Perl;
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;
use Test::More;
use File::Basename;
use File::Temp qw(tempdir);
use File::Slurp qw(write_file);
use Mojo::JSON qw(encode_json);
use POSIX qw(strftime);

use MagicMountain::Maintenance;

# Exercises the production MagicMountain::Maintenance::backup_data.
# (This file previously re-implemented the backup logic inline and tested
# its own copy — see docs/review/ACTION_ITEMS.md P0.3.)

# Minimal stub app: backup_data only reads app->dataDir.
{
    package StubApp;
    sub new {
        my ($class, %args) = @_;
        return bless { dataDir => $args{dataDir} }, $class;
    }
    sub dataDir { $_[0]{dataDir} }
}

sub maintenance_for {
    my ($data_dir) = @_;
    return MagicMountain::Maintenance->new(app => StubApp->new(dataDir => $data_dir));
}

subtest 'backup creates timestamped copies of JSON files' => sub {
    my $data_dir = tempdir(CLEANUP => 1);

    write_file("$data_dir/accounts.json", encode_json({ a1 => { id => 'a1' } }));
    write_file("$data_dir/characters.json", encode_json({ c1 => { id => 'c1' } }));

    maintenance_for($data_dir)->backup_data;

    my @backup_files = glob "$data_dir/backups/*/*.json";
    is(scalar @backup_files, 2, 'two backup files created');

    my @basenames = map { (fileparse($_, '.json'))[0] } @backup_files;
    for my $expected (qw(accounts characters)) {
        ok(grep { /^\Q$expected\E\.\d{8}_\d{6}$/ } @basenames,
            "backup file for $expected exists");
    }

    ok(-f "$data_dir/accounts.json", 'original accounts.json still exists');
    ok(-f "$data_dir/characters.json", 'original characters.json still exists');
};

subtest 'backup failure warns but does not block' => sub {
    my $data_dir = tempdir(CLEANUP => 1);

    write_file("$data_dir/game.json", encode_json({ g1 => { id => 'g1' } }));

    my $warn_count = 0;
    local $SIG{__WARN__} = sub { $warn_count++ };

    # First call creates the backups tree; it must succeed without warnings.
    maintenance_for($data_dir)->backup_data;
    is($warn_count, 0, 'no warnings on normal backup');

    # Make the day dir read-only so the production copy fails, then back up
    # again and assert the failure path: warn, do not die.
    my $day_dir = "$data_dir/backups/" . strftime('%Y-%m-%d', gmtime);
    chmod 0555, $day_dir;

    write_file("$data_dir/more.json", encode_json({ m1 => { id => 'm1' } }));

    my $warn_before = $warn_count;
    eval { maintenance_for($data_dir)->backup_data };
    is($@, '', 'backup failure does not die');
    ok($warn_count > $warn_before, 'backup failure warns');

    chmod 0755, $day_dir;
};

done_testing;